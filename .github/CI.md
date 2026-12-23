# CI per pull request

Il workflow `pull-request.yml` esegue tre job indipendenti per ogni pull request
verso `main` (apertura, aggiornamento dei commit e riapertura), anche senza modifiche
a file Dart. Non effettua build release, deploy o merge e non configura protezioni
del branch: i required checks si impostano separatamente nel ruleset di `main`.

## Required checks attuali

Il ruleset di `main` richiede `Autonomous Flutter tests`, `Flutter analyze` e
`Autonomous Deno tests`. Verificare lo stato con
`gh api repos/xmattjus/moliseis/rules/branches/main`. I test di contratto e di
architettura Sentry (`test/config/sentry_configuration_test.dart`,
`test/utils/logging/sdk_boundary_test.dart`) fanno parte del job
`Autonomous Flutter tests` e sono quindi già obbligatori per il merge.

Un nuovo job va reso obbligatorio solo dopo il merge su `main` del workflow che
lo definisce. GitHub esegue il workflow delle PR dal loro merge commit con `main`:
finché il job esiste solo in un branch, le altre PR non lo eseguono e il required
check resta in attesa, bloccando il merge. Le PR aperte prima del merge del job lo
eseguono solo dopo un aggiornamento del branch.

## Controlli automatici

- **Flutter analyze**: `flutter analyze --no-pub` sull'intero progetto, con le
  opzioni già presenti in `analysis_options.yaml`. Errori, warning e info conservano
  il comportamento di fallimento predefinito; nessuna diagnostica viene soppressa.
- **Autonomous Flutter tests**: `flutter test --no-pub --reporter expanded` con
  tutti i file `test/**/*_test.dart`, tranne quelli in `test/integration/`.
  Alla preparazione della CI sono 144 file: unit test, widget test, repository e
  persistenza con store ObjectBox temporanei reali. I nuovi test fuori da
  `test/integration/` vengono inclusi automaticamente. Una selezione vuota fallisce.
- **Autonomous Deno tests**: Deno **2.9.7** sui file `*_test.ts` in
  `supabase/functions/` e `supabase/tools/`. La selezione è automatica e
  fallisce se non trova test. Questo step concede solo gli accessi Deno necessari
  ai test correnti: variabili d'ambiente nominate, lettura del runbook e di `/tmp`,
  scrittura su `/tmp` e avvio del binario Deno per il test CLI che crea un
  subprocesso. Il job avvia poi uno stack Supabase locale (CLI **3.8.0**, senza
  segreti), applica tutte le migration ed esegue in sequenza gli script
  `supabase/tests/run_*_test.sh`. Un nuovo test in `supabase/tests/` è incluso
  solo se ha il proprio script. Il nome del job è un required status check:
  rinominarlo richiede di aggiornare anche il ruleset di `main`.

I job sono indipendenti: un fallimento di analyze non impedisce l'esecuzione dei
test. Nessun `continue-on-error`, esclusione per nome di test fallito o neutralizzazione
degli exit code. Gli skip già dichiarati nei test restano visibili nel reporter;
questa CI non li rimuove e non equivale a copertura di quei casi.

Tutti i job usano `ubuntu-latest`, `permissions: contents: read`
e checkout v6. I job Flutter usano flutter-action v2, Flutter **3.47.5**,
canale stable e cache come `build-release.yml`. Dart è quello incluso in
Flutter (3.13.4 nella verifica locale), senza un'installazione indipendente.
Il job Deno usa `denoland/setup-deno@v2` con versione esplicita **2.9.7**.
La cache Deno non è abilitata, dato che attualmente non è presente un lockfile
Deno nel repository. Nei soli job Flutter, le dipendenze vengono installate con
`flutter pub get --enforce-lockfile`: un lockfile non valido fallisce invece di
risolvere nuove versioni. Java 17 serve solo ad `android-build.yml`; Xcode del
workflow release non serve a questi controlli. `build-release.yml` rimane invariato.

Il job test imposta `TZ=Europe/Rome`: alcune fixture esistenti costruiscono
`DateTime` locali e li confrontano con istanti/orari della policy Roma. Sul runner
UTC predefinito il primo run ha mostrato sette fallimenti di queste aspettative,
riprodotti localmente con `TZ=UTC`. Il fuso è quindi un prerequisito esplicito
della suite attuale; questa prima CI non verifica la portabilità dei test a fusi
diversi e non cambia la policy applicativa o le aspettative dei test.

I test ObjectBox richiedono la libreria nativa anche se non richiedono servizi:
`flutter test` non compila il plugin Linux. Il job scarica l'archivio ufficiale
Linux x64 di ObjectBox C **5.3.2**, coerente con `objectbox` e
`objectbox_flutter_libs` nel lockfile e nel CMake del plugin, verifica il checksum
SHA-256 e ne estrae solo `lib/libobjectbox.so`. Download, checksum o caricamento
falliti fanno fallire il job. Quando si aggiorna ObjectBox vanno rivalutati versione
e checksum del runtime di test. Non è una nuova dipendenza applicativa.

Il checkout contiene già i sorgenti generati Envied, ObjectBox e dart_mappable:
non viene eseguito `build_runner`, non si crea `.env` e non si configurano segreti
di produzione. I test autonomi usano stub HTTP, fake e fixture gestite dal test
(incluso un fake server Cloudinary su loopback), senza backend esterni.

## Build Android su modifiche native

Il workflow `android-build.yml` esegue il job `Android Debug build` sulle PR che
modificano `android/**`, `pubspec.yaml`, `pubspec.lock` o il workflow stesso, e si può
avviare a mano da Actions. GitHub valuta il filtro sull'intera PR, non sul singolo
commit. Compila `flutter build apk --debug` con Java 17, cache Gradle e dipendenze
bloccate dal lockfile: intercetta errori di compilazione nativa e di manifest.
`FLUTTER_VERSION` va aggiornata insieme agli altri workflow; la modifica avvia la build.

Dopo la build elenca le voci `io.sentry` del merged manifest Debug e fallisce se un
nome contiene `profil`, qualunque sia il valore: l'SDK Android applica quei metadati
anche quando lo inizializza Flutter. Le altre voci sono solo elencate, compreso un
eventuale `SentryInitProvider`: vanno lette quando si aggiorna l'SDK. Vale solo per il
manifest Debug, e l'assenza dei metadati non dimostra che il profiling sia spento a
runtime. Non sostituisce l'acceptance nativa OFF/ON su Android, che resta manuale.

Non è un required check e non va aggiunto al ruleset: sulle PR escluse dal filtro
resterebbe in attesa, bloccando il merge. Se fallisce, distinguere un errore di
compilazione da un disservizio dei repository Maven, per cui basta rieseguire il job.

## Verifica iOS manuale

Il workflow `ios-verification.yml` (`macos-26`, Xcode 26.6) si avvia a mano da
Actions quando cambiano l'SDK Sentry, la configurazione nativa iOS o il bootstrap
della telemetria. Senza firma, compila iOS Profile e Release e verifica che
l'`Info.plist` della build Release non contenga chiavi Sentry o di profiling.
Poi esegue `integration_test/sentry_consent_native_test.dart` su un simulatore iOS
nelle fasi `prepare`, `active` e `disabled`, in processi separati sulla stessa
installazione (`--no-uninstall`): consenso salvato OFF senza telemetria e senza
richieste all'endpoint Sentry dopo stimoli di reporting, ON con eventi correlati e revoca, di nuovo OFF. Si può
avviare anche su un branch, per verificare una modifica al workflow prima del merge.
Non è un required check e non usa segreti.

Il simulatore esegue solo build Debug: l'esecuzione di una build Release su iOS non
è osservata. È un rischio accettato, finché non c'è un dispositivo Apple disponibile:
la modalità di build entra nella configurazione solo dal parametro `debug`, che il test
di contratto esercita con entrambi i valori (logica non-Debug, non una build Release).

## Test Flutter con servizi locali, fuori dalla prima CI

`test/integration/` è riservata ai test con stack locale e viene esclusa
esplicitamente dalla selezione, senza affidarsi agli skip opt-in:

| Test | Prerequisiti |
| --- | --- |
| `external_event_token_pipeline_test.dart` | Stack Supabase locale con schema/migration applicati, API/Auth/PostgreSQL, CLI Supabase e Deno; avvia `run_external_event_token_e2e_fixture.sh` tramite `ExternalEventTokenBridge`. |
| `all_day_pipeline_test.dart` | Stesso stack locale e Deno; avvia `run_all_day_e2e_fixture.sh`; richiede anche il runtime ObjectBox. |

Gli script ricavano endpoint e credenziali dello stack **locale** tramite
`supabase status --output env`. Le fixture creano/modificano dati e utenti: usare
solo un ambiente locale di verifica predisposto, mai credenziali di produzione.
Solo dopo aver predisposto e verificato lo stack si possono eseguire, separatamente:

```bash
MOLISE_EXTERNAL_TOKEN_LOCAL_E2E=1 flutter test test/integration/external_event_token_pipeline_test.dart
MOLISE_ALL_DAY_LOCAL_E2E=1 flutter test test/integration/all_day_pipeline_test.dart
```

Prima di aggiungere test che richiedono servizi, collocarli in `test/integration/`
e aggiornare questa lista; i test autonomi vanno nelle altre directory di `test/`.
Un futuro job per lo stack locale dovrà predisporre esplicitamente servizi,
migration e fixture e lasciare propagare i fallimenti.

Restano fuori i test su device o emulatori, build iOS (vedere la
verifica manuale sopra), build Android Debug (solo con il filtro sopra) e release, signing, verifica dei generatori, coverage e deploy. Nessuno di questi
controlli è dichiarato coperto dalla CI delle PR.

## Verifica iniziale (storico)

Questa sezione descrive l'introduzione della CI e non lo stato attuale; per i
required checks vedere sopra. Questa è stata la prima fase dell'introduzione della CI automatica, non la configurazione
definitiva. La baseline verificata contiene **0 error, 4 warning e 287 info**:
`Flutter analyze` resta inizialmente rosso con il comportamento nativo e non sarà
un required status check per il merge su `main`. Le diagnostiche saranno affrontate
in successive PR dedicate, senza un gate incrementale o tolleranze dell'analyzer.

I tre fallimenti Sentry preesistenti in `test/utils/logging/app_logger_test.dart`
sono affrontati nella [PR #2](https://github.com/xmattjus/moliseis/pull/2).
Il primo check destinato a diventare obbligatorio è `Autonomous Flutter tests`,
soltanto dopo l'integrazione della PR #2 e la verifica su `main`. Questa operazione
non configura branch protection o required status checks.

La base verificata è `origin/main` al commit
`05b0f9e3432462a2fbf86c84dc4b6f80e0ed4ab9`. La PR documenta gli esiti delle
verifiche locali e del primo run GitHub Actions. Un fallimento preesistente resta
un fallimento: questa modifica introduce la CI, senza correggere codice,
dipendenze o migration e senza rendere artificialmente verdi i controlli.

Riferimenti: [sintassi GitHub Actions](https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax),
[Flutter action](https://github.com/subosito/flutter-action),
[runtime ufficiale ObjectBox C 5.3.2](https://github.com/objectbox/objectbox-c/releases/tag/v5.3.2).
