# Guida operativa: backup Supabase

Come preparare una possibilità concreta di recupero prima di un'operazione
rischiosa sulla produzione. Scrivere o leggere la guida non certifica il backup.
La parte sul cut-over degli eventi EventiMolise, concluso il 3 ottobre 2026, è
stata rimossa con i suoi strumenti.

## 1. Cosa significa “backup completo”

Supabase è più di un database. Un dump SQL, da solo, non è una copia completa
del progetto. Anche il ripristino managed del database non ricrea
automaticamente tutti gli altri servizi. La documentazione ufficiale distingue
il database dagli oggetti Storage:
[Database backups](https://supabase.com/docs/guides/platform/backups).

Preparare questo inventario prima di cambiare produzione:

| Componente              | Cosa conservare                                                                       | Cosa verificare                                                                                   |
| ----------------------- | ------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| Database applicativo    | Schema, dati, sequenze, constraint, RLS, policy, trigger, funzioni, grant, estensioni | Dump riuscito, contenuto atteso, prova di ripristino isolata                                      |
| Auth                    | Dati dello schema `auth`, utenti, identità e personalizzazioni SQL                    | Gli utenti sono presenti; redirect, provider OAuth, SMTP e impostazioni si ricreano separatamente |
| Ruoli                   | Ruoli custom e grant necessari                                                        | Non presumere che i ruoli managed si ripristinino come quelli di un PostgreSQL autonomo           |
| Storia migration        | `supabase_migrations.schema_migrations` e checkout esatto                             | Versioni remote e locali riconciliate; non usare `db pull` come backup                            |
| Storage                 | Metadata SQL, bucket e file binari                                                    | I file richiedono una copia distinta; i metadata non contengono i byte                            |
| Vault                   | Dati cifrati e possibilità di recuperare i valori originali                           | Il dump cifrato, senza la chiave corretta, non garantisce il recupero su un altro progetto        |
| Cron/webhook            | Definizioni dei job, trigger e riferimenti ai segreti                                 | Un restore può riattivare chiamate esterne e l'importazione giornaliera                          |
| Edge Functions          | Bundle realmente distribuiti, versioni, configurazione JWT, dipendenze                | Il checkout non è il backup della versione online                                                 |
| Segreti Edge            | Valori originali custoditi privatamente                                               | L'elenco dei nomi/digest non permette di recuperare i valori originali                            |
| Configurazione progetto | Auth, API, URL, rete, integrazioni e impostazioni dashboard                           | Un dump SQL non ricrea la configurazione della piattaforma                                        |
| Cloudinary              | Media e configurazione nel servizio Cloudinary                                        | È fuori da Supabase: serve un piano separato                                                      |

Riferimenti:
[ripristino tramite CLI](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore),
[Vault](https://supabase.com/docs/guides/database/vault),
[ripristino su un nuovo progetto](https://supabase.com/docs/guides/platform/clone-project).

### Stato rilevato, non garanzia di recupero

L'ispezione read-only del 3 ottobre 2026 ha rilevato PostgreSQL **17.6**, **300
utenti Auth**, **240 content submissions**, **4 segreti Vault** e **1 job
cron**. Storage risultava vuoto: **0 bucket e 0 oggetti**. Questi conteggi sono
un punto di confronto, non una fotografia immutabile: ricontrollarli al momento
del backup.

L'API backup osservata riportava `pitr_enabled = false`, elenco `backups` vuoto,
`walg_enabled = true` e `physical_backup_data = {}`. Questo **non prova** che ci
sia un punto di ripristino utilizzabile. Prima di contarci, verificare nella
dashboard il punto effettivamente disponibile o ottenere conferma da Supabase.
Non attivare servizi a pagamento o cambiare piano incidentalmente.

Al momento di scrittura, un ripristino completo della produzione **non è stato
provato**. Non iniziare un rollout basandosi soltanto sull'idea che “Supabase
avrà un backup”.

**Stato operativo: backup NON ESEGUITO; restore NON ESEGUITO.** La revisione
automatica delle autorizzazioni ha rifiutato l'esportazione proposta perché
comprende dati e credenziali production e richiede un'approvazione esplicita del
contenuto e della destinazione. I comandi seguenti sono istruzioni, non
operazioni già eseguite.

## 2. Preparare il backup prima del rollout

### 2.1 Scegliere una cartella privata e una copia indipendente

Usare una destinazione **fuori dal repository**, protetta e accessibile solo
all'operatore. I dump possono contenere dati personali, password hash, sessioni,
token e segreti. Non allegarli a issue, PR o chat. Non usare `set -x`,
`--debug`, log di DSN o header di autorizzazione.

Esempio di struttura, da creare nella destinazione privata scelta:

```text
backup-<data-e-ora>/
  database/
  storage/
  deployed-functions/
  configuration/
  secrets/                 # custoditi cifrati; non un file pubblico
  checksums.sha256
  backup-inventory.md
  restore-rehearsal.md
```

Conservare una seconda copia cifrata su un supporto indipendente. Un hash prova
che il file non è cambiato; non prova che sia ripristinabile.

La proposta concreta da approvare per questa macchina è:

- progetto **Molise Is Production**, ref `tnxiujpgzrdeyaoqxwcy`;
- destinazione `/Users/benitomatteobercini/Backups/MoliseIs/Supabase/`,
  sottocartella con timestamp;
- database completo, inclusi utenti Auth e password hash, ruoli e migration
  history; funzioni distribuite e configurazioni recuperabili;
- chiave root Vault e API key del progetto, custodite esclusivamente nel backup
  privato; nomi/digest dei segreti Edge;
- archivio finale `.dmg` cifrato AES-256, con password nuova conservata nel
  Portachiavi macOS, verifica checksum dopo riapertura e rimozione della copia
  temporanea in chiaro solo dopo quella verifica;
- nessuna copia automatica di `.env` locali di provenienza non verificata;
  nessun restore, deploy, freeze o acquisto di PITR.

La preparazione temporanea contiene dati in chiaro: permessi stretti e cifratura
finale non eliminano questa esposizione durante l'export. I segreti Edge
originali e Cloudinary restano componenti da completare separatamente. Finché
manca una copertura verificata, chiamare il risultato **backup dei componenti
esportati**, non “copia completa e ripristinabile dell'istanza”.

### 2.2 Controllare gli strumenti e la connessione

La CLI verificata per questa guida è **2.119.0**. Prima di usare un'altra
versione, ricontrollare i flag:

```bash
supabase --version
supabase db dump --help
supabase functions download --help
pg_dump --version
psql --version
```

Usare un client PostgreSQL compatibile con il server 17. Usare il progetto/ref e
la connessione autorizzati, caricando le credenziali dal gestore di segreti o da
un meccanismo privato; non incollarle nei comandi salvati o nella guida.

### 2.3 Salvare database, Auth, ruoli e storia

La CLI offre dump di schema, dati e ruoli. Gli esempi seguenti sono operazioni
di lettura e scrivono solo nella destinazione privata, **dopo aver verificato il
progetto corretto**:

```bash
# Variabili di percorso/ref, senza password o DSN nei log.
supabase db dump --linked --project-ref "$backup_project_ref" --role-only \
  --file "$backup_dir/database/roles.sql"
supabase db dump --linked --project-ref "$backup_project_ref" \
  --file "$backup_dir/database/schema.sql"
supabase db dump --linked --project-ref "$backup_project_ref" --data-only --use-copy \
  --file "$backup_dir/database/data.sql"
```

**Non considerare questi tre file automaticamente completi.** La CLI tratta
schemi managed come Auth e Storage in modo particolare. Seguire il percorso
ufficiale di restore e verificare la copertura reale dei file prodotti. Per una
copia portabile del database serve anche un export PostgreSQL coerente,
comprensivo degli schemi necessari, più la storia migration e le
personalizzazioni Auth/Storage. Eseguirlo attraverso la connessione privata
approvata, senza stampare il DSN. Preferire un dump unico consistente per schema
e dati; tre dump separati mentre la produzione scrive non condividono
necessariamente lo stesso snapshot.

Per il dump aggiuntivo completo, configurare privatamente `PGHOST`, `PGPORT`,
`PGUSER`, `PGDATABASE` e l'autenticazione PostgreSQL. Non usare un DSN con
password come argomento. Poi, nella destinazione già approvata:

```bash
pg_dump --format=custom --file "$backup_dir/database/full-database.dump"
pg_restore --list "$backup_dir/database/full-database.dump" \
  > "$backup_dir/database/full-database.contents.txt"
supabase db dump --linked --project-ref "$backup_project_ref" \
  --schema supabase_migrations \
  --file "$backup_dir/database/migration-history-schema.sql"
supabase db dump --linked --project-ref "$backup_project_ref" \
  --schema supabase_migrations --data-only --use-copy \
  --file "$backup_dir/database/migration-history-data.sql"
```

Il dump unico PostgreSQL usa uno snapshot consistente dei dati visibili alla
connessione. Verificare accesso a tutti gli schemi richiesti e successo del
comando: non ignorare errori di permessi. Non include ruoli globali o servizi
esterni e non rende atomici gli export separati di configurazione e funzioni.
`pg_restore --list` verifica la leggibilità dell'indice; **non è una prova di
restore**. Conservare una versione di `pg_restore` compatibile con quella di
`pg_dump` che ha creato l'archivio.

Durante la raccolta non applicare migration o deploy concorrenti. Riconciliare
la history separata con quella inclusa nel dump completo e registrare eventuali
scritture avvenute tra i vari export. Per inizializzare i soli percorsi, dopo
l'approvazione della destinazione:

```bash
umask 077
backup_project_ref='tnxiujpgzrdeyaoqxwcy'
backup_dir="$HOME/Backups/MoliseIs/Supabase/$(date -u +%Y%m%dT%H%M%SZ)/private-staging"
private_functions_backup="$backup_dir/deployed-functions"
mkdir -p "$backup_dir/database" "$private_functions_backup"
```

Questa cartella è staging **in chiaro**, non l'archivio cifrato finale. Non
considerare il backup pronto finché non sono concluse cifratura, verifica e
custodia indipendente. Non cancellare un export valido se la cifratura fallisce;
proteggere lo staging e risolvere prima il problema.

Il dump completo PostgreSQL è una copia dei contenuti del database, **non** un
installer autonomo di Supabase: sul progetto di destinazione i servizi e gli
schemi managed vanno preparati secondo le istruzioni ufficiali. Il restore non
consiste nel caricare indiscriminatamente tutto sopra gli schemi managed già
esistenti.

Registrare privatamente: inizio/fine export, versioni client/server, exit code,
dimensioni, checksum, conteggi e oggetti inclusi/esclusi. Verificare almeno
Auth, `content_submissions`, `events`, `submissions_assets`, sequenze, funzioni
e trigger applicativi, RLS/grant e `supabase_migrations.schema_migrations`.

Il backup iniziale può essere fatto mentre il servizio è attivo; resta uno
snapshot di quel momento. Prima dei passaggi irreversibili occorre sapere quali
scritture successive si perderebbero ripristinandolo. Fermare l'importazione
giornaliera non ferma le scritture umane dell'applicazione.

### 2.4 Salvare Storage, Edge, Vault e configurazione

1. Ricontrollare bucket e oggetti. Se continuano a essere entrambi zero, salvare
   la prova del conteggio; non serve inventare un archivio di file inesistenti.
   Se non sono zero, copiare separatamente i byte di tutti gli oggetti e la
   configurazione bucket, verificando numero e checksum delle copie.
2. Scaricare le **funzioni effettivamente distribuite**, fuori dal checkout:

   ```bash
   supabase functions download --project-ref "$backup_project_ref" \
     --workdir "$private_functions_backup"
   ```

   Conservare le dipendenze condivise, import map/lock/config disponibili,
   versioni e flag JWT. Ogni bundle deve poter essere riprodotto senza usare la
   nuova implementazione locale. Se il download non recupera tutto il
   necessario, completare il recupero prima di cambiare produzione.
3. Inventariare i nomi dei segreti Edge e recuperare i **valori originali**
   dalla fonte privata che li custodisce. I digest pubblicabili non
   sostituiscono i valori. Non mettere i segreti nei report.
4. Per Vault, conservare i dati cifrati ma verificare anche il piano di recupero
   della chiave/valori originali. Un trasferimento a un nuovo progetto può
   richiedere la ricreazione dei segreti; non presumere che il ciphertext basti.
   Il root key è gestito fuori dal database: un restore nello stesso progetto lo
   conserva, mentre il trasferimento manuale a un nuovo progetto richiede il
   trattamento della chiave descritto dalla documentazione
   [Vault](https://supabase.com/docs/guides/database/vault).
5. Conservare privatamente cron, webhook e configurazione piattaforma. Il
   comando di un job può contenere riferimenti o valori sensibili: non
   riversarlo nel log pubblico. Salvare anche chi può invocare manualmente
   l'importazione.
6. Trattare Cloudinary separatamente: un restore DB può ripristinare riferimenti
   a immagini che nel frattempo sono state eliminate dal servizio.

La configurazione recuperata tramite API può contenere hash/HMAC dei segreti,
non i valori utilizzabili nel restore. Annotare il limite e conservare gli
originali nel gestore privato:
[Project config API](https://supabase.com/docs/reference/api/v2-get-project-config),
[Edge Function secrets](https://supabase.com/docs/guides/functions/secrets).

### 2.5 Provare il recupero in isolamento

La prova deve usare un ambiente separato, non la produzione. Stabilire **prima
del restore** come impedire invocazioni Edge, cron, webhook, email e chiamate
Cloudinary. I cloni managed possono avviare componenti di rete e cron: un nuovo
nome progetto non è isolamento sufficiente.

Seguire il metodo ufficiale compatibile con l'ambiente scelto e verificare:

- restore terminato senza errori;
- conteggi e record campione corrispondenti allo snapshot;
- Auth e personalizzazioni SQL presenti;
- constraint, RLS, funzioni, trigger e sequenze coerenti;
- file Storage recuperabili, se esistenti;
- segreti e configurazioni ricreabili senza esporli;
- nessuna email, chiamata esterna o importazione partita dalla copia.

Registrare cosa è stato realmente provato e cosa resta da recuperare
manualmente. Un restore SQL riuscito non certifica da solo l'intera istanza. Se
non è possibile provare il recupero, riportare quel limite esplicitamente e
decidere il rollout con quel rischio concreto, senza chiamare il backup
“completo e verificato”.

## 3. Se qualcosa va male

Il backup iniziale non è un bottone che annulla una sola modifica: un restore può
cancellare submission, moderazioni e utenti creati dopo lo snapshot. Prima di un
restore, scegliere esplicitamente il punto, la perdita di dati accettabile, la
gestione delle scritture successive e la copia degli altri servizi.

Un backup può contenere cron e trigger che chiamano le funzioni online: il
recupero deve neutralizzarli prima di esporre il sistema. Per l'importazione
giornaliera vedere [come fermarla](README.md#daily-import-of-eventimolise). Un
backup precedente alla sostituzione delle immagini storiche riporta URL di
immagini distrutte: seguire
[il recupero del database ripristinato](historical_image_replacement_runbook.md#database-restored-from-an-old-backup).

Un disaster recovery più ampio richiede una procedura dedicata e autorizzata,
con servizi isolati, verifica di email/webhook/Cloudinary e riconciliazione
delle scritture successive. Questa guida non definisce un rollback distruttivo
del DB.

## Riferimenti operativi

- [Supabase: database backups](https://supabase.com/docs/guides/platform/backups).
- [Supabase: backup/restore CLI](https://supabase.com/docs/guides/platform/migrating-within-supabase/backup-restore).
- [Supabase: Vault](https://supabase.com/docs/guides/database/vault).
- [Supabase: restore to a new project](https://supabase.com/docs/guides/platform/clone-project).
