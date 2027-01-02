import 'dart:async';

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter/foundation.dart' show VoidCallback;
import 'package:moliseis/data/repositories/admin_content_submission_api_exception.dart';
import 'package:moliseis/domain/models/admin_editor_block.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_promotion.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/domain/use_cases/admin_editor_session.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

typedef _Action<T> = Future<Result<T>> Function();
typedef _Command = commands.Command<dynamic, dynamic>;

/// The answer of work that lost its editor.
Result<T> editorUnavailable<T>() =>
    Result.error(Exception('Editor non disponibile.'));

/// What a refused request or read says about the remote submission.
AdminEditorBlock editorBlockFor(Exception error) => switch (error) {
  AdminContentSubmissionApiException(statusCode: 401 || 403) =>
    const AdminEditorAccessDenied(),
  AdminContentSubmissionApiException(statusCode: 404, code: 'NOT_FOUND') =>
    const AdminEditorRemoteMissing(),
  FormatException() => const AdminEditorDetailUnusable(),
  _ => const AdminEditorUnread(),
};

/// Waits for a photo [change], and calls [onUnknown] unless the server
/// accepted or refused it. An unexpected error is reported as it is.
Future<Result<T>> settlePhotoChange<T>(
  Future<Result<T>> change, {
  required VoidCallback onUnknown,
}) async {
  var known = false;
  try {
    final result = await change;
    known = switch (result) {
      Success<T>() => true,
      Error<T>(:final error) => _leavesPhotosUnchanged(error),
    };
    return result;
  } finally {
    if (!known) onUnknown();
  }
}

/// The endpoint gives a code to every request that it refuses, and it refuses
/// before it writes. Any other failure can follow the write.
bool _leavesPhotosUnchanged(Exception error) => switch (error) {
  AdminChangeNotDispatched() ||
  AdminContentSubmissionApiException(code: 'ASSET_COPY_UNAVAILABLE') => true,
  AdminContentSubmissionApiException(:final statusCode, code: _?) =>
    statusCode >= 400 && statusCode < 500,
  _ => false,
};

/// Reads submission [id], and refuses a detail that cannot be a baseline.
Future<Result<AdminSubmission>> readEditorDetail(
  AdminContentSubmissionRepository repository,
  int id,
) async => (await repository.getById(id)).flatMap(
  (detail) => detail.id == id && _isVersion(detail.modifiedAtToken)
      ? Result.success(detail)
      : const Result.error(
          FormatException('Remote recovery context unavailable.'),
        ),
);

bool _isVersion(String? token) =>
    token != null &&
    RegExp(
      r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$',
    ).hasMatch(token);

/// One operation with its last admitted execution and result.
final class AdminEditorOperation<T> {
  AdminEditorOperation._(this._operations, this._command);

  final AdminEditorOperations _operations;
  final ResultCommand<_Action<T>, T> _command;
  int? _opening;
  int? _executionId;
  bool _closable = false;
  bool Function()? _ownerValid;
  commands.CommandResult<void, Result<T>?> _snapshot =
      const commands.CommandResult(null, null, null, false);

  /// Identity of the last execution admitted in this opening.
  int? get executionId => _executionId;

  /// Last state and result of [executionId].
  commands.CommandResult<void, Result<T>?> get snapshot => _snapshot;

  /// Physical reservation, from admission until the result is published.
  bool get isRunning => _operations._reserved.contains(_command);

  /// Whether the running execution belongs to the editor that is open now.
  ///
  /// Work of an earlier opening still excludes new work, but it cannot keep
  /// this editor from closing.
  bool get isOwned => isRunning && _opening == _operations._opening;

  /// Fixed at admission: a result is shown before its reservation ends.
  bool get isClosable => _closable;

  void _reset() {
    _executionId = null;
    _ownerValid = null;
    _snapshot = const commands.CommandResult(null, null, null, false);
  }
}

/// Admits the seven operations of the editor, one at a time.
///
/// Nothing else uses a command or a reservation.
final class AdminEditorOperations {
  /// Work is admitted only while [admissionOpen], and published by [notify].
  /// It starts and shows its result only while [ownsAuthority].
  AdminEditorOperations({
    required AdminEditorSession session,
    required bool Function() admissionOpen,
    required bool Function() ownsAuthority,
    required VoidCallback notify,
  }) : _session = session,
       _admissionOpen = admissionOpen,
       _ownsAuthority = ownsAuthority,
       _notify = notify {
    // Creation order is also the release order at disposal.
    load = _createLane('load');
    save = _createLane('save');
    reconcile = _createLane('reconcile');
    reject = _createLane('reject');
    promote = _createLane('promote');
    addAsset = _createLane('add_asset');
    deleteAsset = _createLane('delete_asset');
  }

  final AdminEditorSession _session;
  final bool Function() _admissionOpen;
  final bool Function() _ownsAuthority;
  final VoidCallback _notify;

  late final AdminEditorOperation<void> load;
  late final AdminEditorOperation<void> save;
  late final AdminEditorOperation<void> reconcile;
  late final AdminEditorOperation<void> reject;
  late final AdminEditorOperation<AdminSubmissionPromotion> promote;
  late final AdminEditorOperation<void> addAsset;
  late final AdminEditorOperation<void> deleteAsset;

  final _all = <AdminEditorOperation<dynamic>>[];
  final _reserved = Set<_Command>.identity();
  final _released = Set<_Command>.identity();
  final _completionObservers = Map<_Command, VoidCallback>.identity();
  int _opening = 0;
  int _nextExecutionId = 0;
  bool _stopped = false;
  bool _disposed = false;

  /// Whether an assertion ended all admission until the app restarts.
  bool get stopped => _stopped;

  /// Every operation is exclusive with all the others.
  bool get canAdmit =>
      !_disposed && !_stopped && _reserved.isEmpty && _admissionOpen();

  /// Whether nothing is reserved, by this opening or an earlier one.
  bool get isIdle => _reserved.isEmpty;

  /// The operations that can change the editor or its submission.
  Iterable<AdminEditorOperation<dynamic>> get mutations => _all.skip(1);

  /// Whether one of the [mutations] is running.
  bool get mutationRunning => mutations.any((item) => item.isRunning);

  /// Like [mutationRunning], but only for work of the editor open now.
  bool get mutationOwned => mutations.any((item) => item.isOwned);

  /// Typing may go on during a Save and a choice, which keep what they use.
  bool get fieldsLocked =>
      [reject, promote, addAsset, deleteAsset].any((item) => item.isOwned);

  /// The session can be lost before its event retires the opening.
  bool _isLive(int? opening) => opening == _opening && _ownsAuthority();

  /// Separates earlier work, which still settles, from the next opening.
  void retire() {
    _opening++;
    for (final operation in _all) {
      operation._reset();
    }
  }

  /// Reserves [operation] and starts [action] when nothing else is admitted.
  ///
  /// [ownerValid] narrows publication to the presentation that asked for it.
  /// [closable] work has nothing to lose if the editor closes meanwhile.
  bool admit<T>(
    AdminEditorOperation<T> operation,
    Future<Result<T>> Function() action, {
    bool Function()? ownerValid,
    bool closable = false,
  }) {
    if (!canAdmit) return false;
    final opening = _opening;
    final command = operation._command;
    operation
      .._opening = opening
      .._executionId = ++_nextExecutionId
      .._ownerValid = ownerValid
      .._closable = closable
      .._snapshot = const commands.CommandResult.isLoading();
    _reserved.add(command);
    _notify();
    if (_disposed) {
      // Disposal from admission notification happens before run(), so no
      // physical completion notification will arrive for this reservation.
      _reserved.remove(command);
      _afterCommandTurn(() => _release(command));
    } else {
      command.run(
        () => _isLive(opening)
            ? _run(action, opening)
            : Future.value(editorUnavailable<T>()),
      );
    }
    return true;
  }

  Future<Result<T>> _run<T>(_Action<T> action, int opening) async {
    final result = await action();
    if (!_isLive(opening)) return result;
    if (result case Error<T>(:final error)) {
      final block = editorBlockFor(error);
      if (block is AdminEditorAccessDenied) _session.blockChanges(block);
    }
    // Shows what the action changed. The reservation ends one turn later.
    _notify();
    return result;
  }

  AdminEditorOperation<T> _createLane<T>(String name) {
    final command = createResultCommand<_Action<T>, T>((action) async {
      if (_disposed) return editorUnavailable<T>();
      return await action();
    }, debugName: 'admin_submission_editor_$name');
    final operation = AdminEditorOperation<T>._(this, command);
    void observeCompletion() {
      if (_released.contains(command) ||
          command.isRunningSync.value ||
          !_reserved.contains(command)) {
        return;
      }
      _afterCommandTurn(() {
        if (_released.contains(command) || command.isRunningSync.value) return;
        if (!_reserved.remove(command)) return;
        if (_disposed) {
          _release(command);
          return;
        }
        if (_isLive(operation._opening)) _settle(operation);
        _notify();
      });
    }

    command.isRunningSync.addListener(observeCompletion);
    _completionObservers[command] = observeCompletion;
    _all.add(operation);
    return operation;
  }

  void _settle<T>(AdminEditorOperation<T> operation) {
    final terminal = operation._command.results.value;
    if (terminal.isRunning) {
      // An assertion bypasses normal terminal routing. Keep it fail-loud
      // and require a new owner without reporting synthetic success.
      _stopped = true;
      return;
    }
    if (operation._ownerValid?.call() != false) {
      operation._snapshot = commands.CommandResult(
        null,
        terminal.data,
        terminal.error,
        false,
        stackTrace: terminal.stackTrace,
        errorReaction: terminal.errorReaction,
        isUndoValue: terminal.isUndoValue,
      );
    }
    operation._ownerValid = null;
  }

  /// Leaves upstream result dispatch, error reporting and finally together.
  void _afterCommandTurn(VoidCallback callback) {
    scheduleMicrotask(() => unawaited(Future<void>(callback)));
  }

  /// Permanently claims release before touching a private observer or Command.
  void _release(_Command command) {
    if (_released.contains(command) ||
        !_disposed ||
        command.isRunningSync.value) {
      return;
    }
    _released.add(command);
    _reserved.remove(command);
    final observer = _completionObservers.remove(command);
    if (observer != null) command.isRunningSync.removeListener(observer);
    command.dispose();
  }

  /// Releases idle commands now and each running one after it settles.
  void dispose() {
    _disposed = true;
    _afterCommandTurn(() {
      for (final operation in _all) {
        _release(operation._command);
      }
    });
  }
}
