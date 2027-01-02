import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

import '../../../../support/admin_editor_block_probe.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/submission_image_fixtures.dart';

// What the editor says about the remote submission.
const _unread =
    'Impossibile caricare il contributo. '
    'I campi restano disponibili nell’editor. '
    'Puoi riprovare o tornare alla lista.';
const _unreadAfterSave =
    'Salvataggio parziale. Il lavoro incompleto resta nell’editor. '
    'Ricarica lo stato remoto prima di proseguire.';
const _compare =
    'Il contributo remoto è cambiato. Le modifiche locali sono conservate. '
    'Confronta le versioni prima di proseguire.';
const _changed =
    'Il contributo remoto è cambiato. Le modifiche locali sono conservate. '
    'Ricarica lo stato remoto prima di proseguire.';
const _final =
    'Il contributo non è più in attesa. '
    'Puoi consultarlo o tornare alla lista.';
const _missing =
    'Il contributo remoto non è disponibile. '
    'I campi restano disponibili nell’editor. '
    'Puoi verificarne di nuovo lo stato o tornare alla lista.';
const _denied =
    'Accesso al contributo non autorizzato. Il salvataggio remoto è sospeso. '
    'Verifica l’accesso prima di riprovare; '
    'i campi restano disponibili nell’editor.';
const _unusable =
    'La versione remota non è utilizzabile. '
    'Nessun campo locale è stato sostituito. '
    'Puoi riprovare o tornare alla lista.';
const _unknown =
    'L’esito del salvataggio precedente è ancora da verificare. '
    'Le modifiche locali sono conservate: verifica l’esito remoto '
    'prima di un nuovo salvataggio.';
const _photosUnknown =
    'Una modifica alle foto potrebbe essere stata applicata. '
    'Ricarica lo stato remoto e controlla le foto prima di proseguire.';
const _uncounted =
    'Il numero di foto non è verificato. '
    'Salva di nuovo per aggiungerne altre.';
const _messages = <String>[
  // The decision area must not ask for a reload that the page does not.
  'Ricarica lo stato remoto prima di proseguire.',
  _uncounted, _unread, _unreadAfterSave, _compare, _changed, _final, //
  _missing, _denied, _unusable, _unknown, _photosUnknown,
];

// What the Save Progress page says.
const _running = 'Salvataggio del contributo...';
const _done = 'Contributo salvato. Puoi continuare a modificarlo.';
const _doneDirty = 'Contributo salvato. Restano modifiche da salvare.';
const _partial =
    'Salvataggio parziale. Il lavoro incompleto resta nell’editor.';
const _partialCrash =
    'Errore imprevisto. Salvataggio parziale: '
    'il lavoro incompleto resta nell’editor.';
const _verify = 'Esito remoto da verificare. Le modifiche restano nell’editor.';
const _conflict =
    'Il contributo remoto è cambiato. Le modifiche restano nell’editor.';
const _failed = 'Salvataggio non completato. Le modifiche restano nell’editor.';
const _crashed = 'Errore imprevisto. Le modifiche restano nell’editor.';
const _progressMessages = <String>[
  _running, _done, _partial, _verify, _conflict, _failed, _crashed, //
  _doneDirty, _partialCrash,
  'Conferma dell’identità del contributo...',
  'Caricamento delle foto...', 'Associazione delle foto...',
  'Nessun salvataggio in corso. Torna all’editor per continuare.',
];

const _reload = 'Ricarica stato remoto';
const _again = 'Riprova';
const String _readBack = AdminEditorBlockProbe.readBackLabel;
const _resume = 'Riprendi salvataggio';
const _leave = 'Torna alla lista';
const _accept = 'Usa i campi remoti';
const _keep = 'Mantieni i miei campi';
const _steps = <String>[
  _reload,
  _again,
  _readBack,
  _resume,
  _leave,
  _accept,
  _keep,
];

const String _update = AdminEditorBlockProbe.updateLabel;
const String _create = AdminEditorBlockProbe.createLabel;

/// One state of the remote submission and of the last Save.
typedef _Row = ({
  /// Starts from a closed editor.
  Future<void> Function(AdminEditorBlockProbe probe) reach,

  /// Text and steps of Save Progress, when the state is reached there.
  (String, Set<String>)? progress,

  /// The explanation in the editor, or null when nothing is blocked.
  String? message,
  Set<String> steps,
  bool save,
  bool photos,
  bool reject,
});

final Map<String, _Row> _rows = {
  'nothing is blocked': (
    reach: (probe) => probe.openExisting(),
    progress: null,
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: true,
  ),
  'a read is running': (
    reach: (probe) async {
      await probe.openExisting();
      final read = Completer<Result<AdminSubmission>>();
      addTearDown(() => read.complete(Result.error(Exception('unused'))));
      probe.remote.onGetById = (_) => read.future;
      await probe.reload();
    },
    progress: null,
    message: _unread,
    steps: const {_leave},
    save: false,
    photos: false,
    reject: false,
  ),
  for (final (name, answer, message) in [
    ('a read failed', Result<AdminSubmission>.error(Exception('off')), _unread),
    (
      'a read found nothing',
      refusedRequest<AdminSubmission>(404, 'NOT_FOUND'),
      _missing,
    ),
    ('a read was denied', refusedRequest<AdminSubmission>(403), _denied),
  ])
    name: (
      reach: (probe) async {
        await probe.openExisting();
        probe.answerRead(answer);
        await probe.reload();
      },
      progress: null,
      message: message,
      steps: const {_reload, _leave},
      save: false,
      photos: false,
      reject: false,
    ),
  'a rejection is denied': (
    reach: (probe) async {
      await probe.openExisting();
      probe.remote.rejectResult = refusedRequest(403);
      expect(await probe.rejects(), isTrue);
      await probe.settle();
    },
    progress: null,
    message: _denied,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'a read has no version': (
    reach: (probe) async {
      await probe.openExisting();
      probe.answerRead(Result.success(probe.submission(token: null)));
      await probe.reload();
    },
    progress: null,
    message: _unusable,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'a read has too many photos': (
    reach: (probe) async {
      await probe.openExisting();
      probe.answerRead(Result.success(probe.submission(photos: 6)));
      await probe.reload();
    },
    progress: null,
    message: _unread,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the submission is final': (
    reach: (probe) async {
      await probe.openExisting();
      probe.answerRead(
        Result.success(
          probe.submission(status: AdminSubmissionStatus.accepted),
        ),
      );
      await probe.reload();
    },
    progress: null,
    message: _final,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the submission is final and fields are unsaved': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      probe.answerRead(
        Result.success(
          probe.submission(
            name: 'Altro',
            status: AdminSubmissionStatus.rejected,
          ),
        ),
      );
      await probe.reload();
    },
    progress: null,
    message: _final,
    steps: const {_reload, _leave, _accept},
    save: false,
    photos: false,
    reject: false,
  ),
  'a comparison is open': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      probe.answerRead(Result.success(probe.submission(name: 'Altro')));
      await probe.reload();
    },
    progress: null,
    message: _compare,
    steps: const {_reload, _leave, _accept, _keep},
    save: false,
    photos: false,
    reject: false,
  ),
  'an edit ends the comparison': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      probe.answerRead(Result.success(probe.submission(name: 'Altro')));
      await probe.reload();
      await probe.type('Dopo');
    },
    progress: null,
    message: _changed,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the due choice survives a failed read': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      final other = probe.submission(name: 'Altro');
      probe.answerRead(Result.success(other));
      await probe.reload();
      probe.answerRead(Result.error(Exception('offline')));
      await probe.reload();
      probe.answerRead(Result.success(other));
      await probe.reload();
    },
    progress: null,
    message: _compare,
    steps: const {_reload, _leave, _accept, _keep},
    save: false,
    photos: false,
    reject: false,
  ),
  for (final keep in [true, false])
    'a choice ends the comparison (keep: $keep)': (
      reach: (probe) async {
        await probe.openExisting(dirty: true);
        probe.answerRead(Result.success(probe.submission(name: 'Altro')));
        await probe.reload();
        await probe.tap(keep ? _keep : _accept);
      },
      progress: null,
      message: null,
      steps: const {},
      save: true,
      photos: true,
      reject: !keep,
    ),
  'an Update is saved': (
    reach: (probe) {
      final saved = Result.success(
        probe.submission(name: AdminEditorBlockProbe.typed),
      );
      return probe.saveUpdate(saved, read: saved);
    },
    progress: (_done, const {}),
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: true,
  ),
  for (final (name, refusal) in [
    (
      'the version changed',
      refusedRequest<AdminSubmission>(409, 'SUBMISSION_CHANGED'),
    ),
    (
      'the status changed',
      refusedRequest<AdminSubmission>(409, 'INVALID_STATUS_TRANSITION'),
    ),
    (
      'the fields are invalid',
      refusedRequest<AdminSubmission>(400, 'VALIDATION_ERROR'),
    ),
  ])
    'an Update is refused: $name': (
      reach: (probe) => probe.saveUpdate(refusal),
      progress: (_conflict, const {}),
      message: _changed,
      steps: const {_reload, _leave},
      save: false,
      photos: false,
      reject: false,
    ),
  'an Update is refused: missing': (
    reach: (probe) => probe.saveUpdate(refusedRequest(404, 'NOT_FOUND')),
    progress: (_conflict, const {}),
    message: _missing,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an Update is not sent': (
    reach: (probe) => probe.saveUpdate(
      Result.error(AdminChangeNotDispatched(Exception('credential'))),
    ),
    progress: (_failed, const {}),
    message: _unread,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an Update is denied': (
    reach: (probe) => probe.saveUpdate(refusedRequest(403)),
    progress: (_verify, const {_readBack}),
    message: _denied,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an Update has an unknown outcome': (
    reach: (probe) => probe.saveUnknown(),
    progress: (_verify, const {_readBack}),
    message: _unknown,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an Update ends with an unexpected error': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      await probe.crashUpdate();
    },
    progress: (_crashed, const {_readBack}),
    message: _unknown,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  // What a later read finds replaces the error, which is over.
  for (final edited in [false, true])
    'an unexpected error is followed by a read: applied (edited: $edited)': (
      reach: (probe) async {
        await probe.openExisting(dirty: true);
        await probe.crashUpdate();
        if (edited) await probe.type('Dopo');
        await probe.readBack(
          Result.success(probe.submission(name: AdminEditorBlockProbe.typed)),
        );
      },
      progress: (edited ? _doneDirty : _done, const {}),
      message: null,
      steps: const {},
      save: true,
      photos: true,
      reject: !edited,
    ),
  'an unexpected error is followed by a read: a photo is left': (
    reach: (probe) async {
      await probe.createWithPhoto(
        arrange: () => probe.remote.addAssetResult = refusedAssociation(
          503,
          'ASSET_COPY_UNAVAILABLE',
        ),
      );
      await probe.tap('Torna all’editor');
      await probe.type(AdminEditorBlockProbe.typed);
      await probe.crashUpdate();
      await probe.readBack(
        Result.success(
          probe.submission(
            name: AdminEditorBlockProbe.typed,
            token: '2026-08-22T00:00:00.000000Z',
          ),
        ),
      );
    },
    progress: (_partial, const {_again}),
    message: null,
    steps: const {_resume},
    save: true,
    photos: true,
    reject: false,
  ),
  'an unexpected error is followed by a read: not applied': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      await probe.crashUpdate();
      await probe.readBack(
        Result.success(probe.submission(token: '2026-08-20T00:00:00.123456Z')),
      );
    },
    progress: (_verify, const {_readBack, _again}),
    message: _unknown,
    steps: const {_resume, _readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an unexpected error is followed by a read: another change': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      await probe.crashUpdate();
      await probe.readBack(Result.success(probe.submission(name: 'Altro')));
    },
    progress: (_conflict, const {}),
    message: _compare,
    steps: const {_reload, _leave, _accept, _keep},
    save: false,
    photos: false,
    reject: false,
  ),
  'an unexpected error is followed by a read: offline': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      await probe.crashUpdate();
      await probe.readBack(Result.error(Exception('offline')));
    },
    progress: (_verify, const {_readBack}),
    message: _unread,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an unexpected error is followed by a read: another error': (
    reach: (probe) async {
      await probe.openExisting(dirty: true);
      await probe.crashUpdate();
      probe.remote.onGetById = (_) async => throw StateError('second');
      await probe.tap(_readBack);
    },
    progress: (_crashed, const {_readBack}),
    message: _unknown,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an Update is saved with other fields': (
    reach: (probe) =>
        probe.saveUpdate(Result.success(probe.submission(name: 'Altro'))),
    progress: (_conflict, const {}),
    message: _changed,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an Update is saved on a final submission': (
    reach: (probe) => probe.saveUpdate(
      Result.success(
        probe.submission(
          name: AdminEditorBlockProbe.typed,
          status: AdminSubmissionStatus.accepted,
        ),
      ),
    ),
    progress: (_conflict, const {}),
    message: _final,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the unknown Update was not applied': (
    reach: (probe) => probe.saveUnknown(
      read: Result.success(
        probe.submission(token: '2026-08-20T00:00:00.123456Z'),
      ),
    ),
    progress: (_verify, const {_readBack, _again}),
    message: _unknown,
    steps: const {_resume, _readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the unknown Update was not applied, and is sent again': (
    reach: (probe) async {
      await probe.saveUnknown(
        read: Result.success(
          probe.submission(token: '2026-08-20T00:00:00.123456Z'),
        ),
      );
      final saved = Result.success(
        probe.submission(name: AdminEditorBlockProbe.typed),
      );
      probe.remote.updateResult = saved;
      probe.answerRead(saved);
      await probe.tap(_again);
    },
    progress: (_done, const {}),
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: true,
  ),
  'the unknown Update was applied': (
    reach: (probe) => probe.saveUnknown(
      read: Result.success(probe.submission(name: AdminEditorBlockProbe.typed)),
    ),
    progress: (_done, const {}),
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: true,
  ),
  'the unknown Update lost to another change': (
    reach: (probe) => probe.saveUnknown(
      read: Result.success(probe.submission(name: 'Altro')),
    ),
    progress: (_conflict, const {}),
    message: _compare,
    steps: const {_reload, _leave, _accept, _keep},
    save: false,
    photos: false,
    reject: false,
  ),
  for (final (name, answer, progress, message) in [
    (
      'the read failed',
      Result<AdminSubmission>.error(Exception('offline')),
      _verify,
      _unread,
    ),
    (
      'nothing was found',
      refusedRequest<AdminSubmission>(404, 'NOT_FOUND'),
      _conflict,
      _missing,
    ),
    (
      'the read was denied',
      refusedRequest<AdminSubmission>(403),
      _verify,
      _denied,
    ),
  ])
    'the unknown Update stays unknown: $name': (
      reach: (probe) => probe.saveUnknown(read: answer),
      progress: (progress, const {_readBack}),
      message: message,
      steps: const {_readBack, _again, _leave},
      save: false,
      photos: false,
      reject: false,
    ),
  'the unknown Update stays unknown: no version': (
    reach: (probe) =>
        probe.saveUnknown(read: Result.success(probe.submission(token: null))),
    progress: (_verify, const {_readBack}),
    message: _unusable,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the unknown Update stays unknown: final': (
    reach: (probe) => probe.saveUnknown(
      read: Result.success(
        probe.submission(status: AdminSubmissionStatus.rejected),
      ),
    ),
    progress: (_conflict, const {_readBack}),
    message: _final,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'an ordinary read cannot settle the unknown Update': (
    reach: (probe) async {
      await probe.saveUnknown();
      await probe.tap('Torna all’editor');
      await probe.tap(_again);
    },
    progress: null,
    message: _unknown,
    steps: const {_readBack, _again, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'a Create is saved': (
    reach: (probe) => probe.createWithPhoto(),
    progress: (_done, const {}),
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: true,
  ),
  'a Create is refused before it is sent': (
    reach: (probe) async {
      await probe.openNew();
      probe.remote.createResult = refusedRequest(400, 'VALIDATION_ERROR');
      await probe.tap(_create);
    },
    progress: (_failed, const {_again}),
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: false,
  ),
  // A new submission has nothing to read: only the Save can go on.
  for (final corrected in [false, true])
    'a Create has an unknown outcome (then refused: $corrected)': (
      reach: (probe) async {
        await probe.openNew();
        probe.remote.createResult = Result.error(TimeoutException('lost'));
        await probe.tap(_create);
        if (!corrected) return;
        probe.remote.createResult = refusedRequest(400, 'VALIDATION_ERROR');
        await probe.tap(_again);
      },
      progress: (_verify, const {_again}),
      message: _unknown,
      steps: const {_resume, _leave},
      save: true,
      photos: true,
      reject: false,
    ),
  'a Create is denied': (
    reach: (probe) async {
      await probe.openNew();
      probe.remote.createResult = refusedRequest(403);
      await probe.tap(_create);
    },
    progress: (_verify, const {}),
    message: _denied,
    steps: const {_leave},
    save: false,
    photos: false,
    reject: false,
  ),
  for (final code in [
    'NOT_FOUND',
    'INVALID_STATUS_TRANSITION',
    'ASSET_LIMIT_REACHED',
    'ASSET_METADATA_CONFLICT',
  ])
    'a photo is refused for good: $code': (
      reach: (probe) => probe.createWithPhoto(
        arrange: () =>
            probe.remote.addAssetResult = refusedAssociation(409, code),
      ),
      progress: (_conflict, const {}),
      message: _changed,
      steps: const {_reload, _leave},
      save: false,
      photos: false,
      reject: false,
    ),
  'a photo is denied': (
    reach: (probe) => probe.createWithPhoto(
      arrange: () => probe.remote.addAssetResult = refusedAssociation(403, 'X'),
    ),
    progress: (_partial, const {}),
    message: _denied,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'a photo is refused for now': (
    reach: (probe) => probe.createWithPhoto(
      arrange: () => probe.remote.addAssetResult = refusedAssociation(
        503,
        'ASSET_COPY_UNAVAILABLE',
      ),
    ),
    progress: (_partial, const {_again}),
    message: null,
    steps: const {_resume},
    save: true,
    photos: true,
    reject: false,
  ),
  // While the photo is selected, sending it again settles the outcome.
  'a photo is sent without an answer': (
    reach: (probe) => probe.createWithPhoto(
      arrange: () =>
          probe.remote.addAssetResult = Result.error(TimeoutException('lost')),
    ),
    progress: (_partial, const {_again}),
    message: null,
    steps: const {_resume},
    save: true,
    photos: true,
    reject: false,
  ),
  'a photo is sent without an answer, and is removed': (
    reach: (probe) async {
      await probe.createWithPhoto(
        arrange: () => probe.remote.addAssetResult = Result.error(
          TimeoutException('lost'),
        ),
      );
      await probe.tap('Torna all’editor');
      await probe.removeSelected();
    },
    progress: null,
    message: _photosUnknown,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  for (final read in [false, true])
    'a photo is deleted without an answer (then read: $read)': (
      reach: (probe) async {
        probe.answerRead(Result.success(probe.submission(photos: 1)));
        await probe.openExisting();
        probe.remote.deleteAssetResult = Result.error(TimeoutException('lost'));
        await probe.deletePhoto(1);
        if (!read) return;
        probe.answerRead(Result.success(probe.submission()));
        await probe.tap(_reload);
      },
      progress: null,
      message: read ? null : _photosUnknown,
      steps: read ? const {} : const {_reload, _leave},
      save: read,
      photos: read,
      reject: read,
    ),
  'a confirmed photo is not in the submission': (
    reach: (probe) async {
      await probe.createWithPhoto(
        arrange: () => probe.remote.addAssetResult = refusedAssociation(
          503,
          'ASSET_COPY_UNAVAILABLE',
        ),
      );
      probe.associateSelected();
      await probe.tap(_again);
    },
    progress: (_conflict, const {}),
    message: _changed,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  for (final (name, answer) in [
    ('offline', Result<AdminSubmission>.error(Exception('offline'))),
    ('missing', refusedRequest<AdminSubmission>(404, 'NOT_FOUND')),
  ])
    'the final read fails: $name': (
      reach: (probe) => probe.createWithPhoto(read: answer),
      progress: (_partial, const {}),
      message: _unreadAfterSave,
      steps: const {_reload, _leave},
      save: false,
      photos: false,
      reject: false,
    ),
  'the final read ends with an unexpected error': (
    reach: (probe) => probe.createWithPhoto(
      arrange: () =>
          probe.remote.onGetById = (_) async => throw StateError('controlled'),
    ),
    progress: (_partialCrash, const {}),
    message: _unreadAfterSave,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the final read fails: denied': (
    reach: (probe) => probe.createWithPhoto(read: refusedRequest(403)),
    progress: (_partial, const {}),
    message: _denied,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the final read has no version': (
    reach: (probe) => probe.createWithPhoto(
      read: Result.success(
        probe.submission(name: AdminEditorBlockProbe.saved, token: null),
      ),
    ),
    progress: (_conflict, const {}),
    message: _unusable,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the final read has other fields': (
    reach: (probe) => probe.createWithPhoto(
      read: Result.success(probe.submission(name: 'Altro', photos: 1)),
    ),
    progress: (_conflict, const {}),
    message: _changed,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the final read is final': (
    reach: (probe) => probe.createWithPhoto(
      read: Result.success(
        probe.submission(
          name: AdminEditorBlockProbe.saved,
          photos: 1,
          status: AdminSubmissionStatus.accepted,
        ),
      ),
    ),
    progress: (_conflict, const {}),
    message: _final,
    steps: const {_reload, _leave},
    save: false,
    photos: false,
    reject: false,
  ),
  'the reload after a failed final read': (
    reach: (probe) async {
      await probe.createWithPhoto(read: Result.error(Exception('offline')));
      await probe.tap('Torna all’editor');
      probe.answerRead(
        Result.success(
          probe.submission(name: AdminEditorBlockProbe.saved, photos: 1),
        ),
      );
      await probe.reload();
    },
    progress: null,
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: true,
  ),
  // The reply to an Update does not prove which photos the submission has.
  'new fields are saved and a photo is refused for now': (
    reach: (probe) => probe.updateWithRefusedPhoto(),
    progress: (_partial, const {_again}),
    message: _uncounted,
    steps: const {_resume},
    save: true,
    photos: false,
    reject: false,
  ),
  'a retry after new fields and a photo refused for now': (
    reach: (probe) async {
      await probe.updateWithRefusedPhoto();
      probe.answerRead(
        Result.success(
          probe.submission(name: AdminEditorBlockProbe.typed, photos: 1),
        ),
      );
      probe.remote.addAssetResult = Result.success(submissionCopy(1));
      await probe.tap(_again);
    },
    progress: (_done, const {}),
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: true,
  ),
  // A resumed Save does not send the fields that the operator kept.
  'a resumed Save after the local fields are kept': (
    reach: (probe) async {
      await probe.createWithPhoto(
        arrange: () => probe.remote.addAssetResult = refusedAssociation(
          503,
          'ASSET_COPY_UNAVAILABLE',
        ),
      );
      await probe.tap('Torna all’editor');
      await probe.type(AdminEditorBlockProbe.typed);
      probe.answerRead(Result.success(probe.submission(name: 'Altro')));
      await probe.reload();
      await probe.tap(_keep);
      probe.answerRead(
        Result.success(probe.submission(name: 'Altro', photos: 1)),
      );
      probe.remote.addAssetResult = Result.success(submissionCopy(1));
      await probe.tap(_resume);
      expect(probe.remote.updateInputs, isEmpty);
    },
    progress: (_doneDirty, const {}),
    message: null,
    steps: const {},
    save: true,
    photos: true,
    reject: false,
  ),
};

/// Every reachable pair of block and Save progress, seen from the screen.
void main() {
  for (final MapEntry(key: name, value: row) in _rows.entries) {
    late AdminEditorBlockProbe probe;
    testOwnerUI(name, (tester) async {
      probe = AdminEditorBlockProbe(tester);
      await row.reach(probe);
      expect(probe.onProgress, row.progress != null);
      if (row.progress case (final message, final steps)) {
        expect(probe.shown(_progressMessages), {message});
        expect(probe.enabled(_steps), steps);
        await probe.tap('Torna all’editor');
      }

      expect(probe.shown(_messages), {?row.message});
      expect(probe.enabled(_steps), row.steps);
      expect(probe.enabled([_create, _update]).isNotEmpty, row.save);
      const decisions = {'Pubblica come luogo', 'Rifiuta'};
      expect(probe.enabled(decisions), row.reject ? decisions : isEmpty);

      // The refusal behind the buttons agrees with what they show.
      expect(probe.canAddPhoto, row.photos);
      expect(await probe.picks(), row.photos);
      await probe.settle();
      expect(await probe.rejects(), row.reject);
      await probe.settle();
    }, disposeOwners: () => probe.dispose());
  }

  late AdminEditorBlockProbe probe;
  testOwnerUI('a read does not erase the error of the Save', (tester) async {
    probe = AdminEditorBlockProbe(tester);
    await probe.openExisting(dirty: true);
    await probe.crashUpdate();
    final error = probe.harness.owner.operations.save.snapshot.unexpectedError;
    expect(error, isStateError);
    await probe.readBack(
      Result.success(probe.submission(name: AdminEditorBlockProbe.typed)),
    );
    expect(probe.shown(_progressMessages), {_done});
    expect(
      probe.harness.owner.operations.save.snapshot.unexpectedError,
      same(error),
    );
    expect(probe.logger.calls.single.error, same(error));
  }, disposeOwners: () => probe.dispose());
}
