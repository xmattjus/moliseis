import 'dart:async';
import 'dart:collection' show UnmodifiableListView;

import 'package:command_it/command_it.dart' as commands;
import 'package:flutter/foundation.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/domain/models/admin_submission_status.dart';
import 'package:moliseis/domain/repositories/admin_content_submission_repository.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/result_command.dart';

/// One admitted read, retained independently of presentation listeners.
final class _AdminRead {
  final completion = Completer<void>();
  commands.CommandResult<void, Result<List<AdminSubmission>>?>? terminal;
  bool actionSettled = false;
  bool settled = false;
  bool queued = false;
  int revision = 0;

  bool normalTerminal = false;
  bool revoked = false;

  AdminDashboardRefreshResult get refreshResult {
    final snapshot = terminal;
    if (revoked) {
      return const AdminDashboardRefreshResult(
        AdminDashboardRefreshOutcome.revoked,
      );
    }
    if (!normalTerminal || snapshot == null) {
      return const AdminDashboardRefreshResult(
        AdminDashboardRefreshOutcome.abnormal,
      );
    }
    if (snapshot.domainError case final error?) {
      return AdminDashboardRefreshResult(
        AdminDashboardRefreshOutcome.expectedFailure,
        error,
      );
    }
    if (snapshot.unexpectedError case final error?) {
      return AdminDashboardRefreshResult(
        AdminDashboardRefreshOutcome.unexpectedFailure,
        error,
      );
    }
    return AdminDashboardRefreshResult(
      snapshot.completed
          ? AdminDashboardRefreshOutcome.success
          : AdminDashboardRefreshOutcome.abnormal,
    );
  }
}

/// Terminal result of one admitted manual dashboard read.
enum AdminDashboardRefreshOutcome {
  /// The accepted read returned a successful Result.
  success,

  /// The accepted read returned an expected Result error.
  expectedFailure,

  /// The accepted read threw and the command reported the original failure.
  unexpectedFailure,

  /// The owner was revoked before this accepted read safely settled.
  revoked,

  /// The command settled without a normal terminal result, such as assertion.
  abnormal,
}

/// Outcome captured from one dashboard read at safe settlement.
final class AdminDashboardRefreshResult {
  const AdminDashboardRefreshResult(this.outcome, [this.error]);

  /// The terminal category for this accepted read.
  final AdminDashboardRefreshOutcome outcome;

  /// The original expected or handled unexpected error, when present.
  final Object? error;

  /// Whether the accepted execution ended with either failure channel.
  bool get hasFailure =>
      outcome == AdminDashboardRefreshOutcome.expectedFailure ||
      outcome == AdminDashboardRefreshOutcome.unexpectedFailure;
}

/// A synchronously admitted dashboard refresh and its safe terminal outcome.
final class AdminDashboardRefresh {
  const AdminDashboardRefresh(this.settled);

  /// Resolves with the result captured from this exact read execution.
  final Future<AdminDashboardRefreshResult> settled;
}

/// The Dashboard has one single-flight read, the list of submissions.
///
/// Accepted refresh Futures acknowledge settlement, including after disposal;
/// they never rethrow failures already reported by the private Command.
class AdminSubmissionsViewModel extends ChangeNotifier {
  /// Creates the submissions dashboard state backed by [repository].
  ///
  /// [authorityValid] binds the Dashboard to the Admin interval it was built
  /// for; once false, nothing is admitted or published again.
  AdminSubmissionsViewModel({
    required AdminContentSubmissionRepository repository,
    bool Function()? authorityValid,
  }) : _repository = repository,
       _authorityValid = authorityValid {
    _load = createResultCommandNoParam(() async {
      final execution = _submissionRead!;
      try {
        if (_retired) {
          return Result.error(Exception('Dashboard non disponibile.'));
        }
        return await _repository.list();
      } finally {
        execution
          ..actionSettled = true
          ..revision += 1;
        _scheduleSettlement(execution);
      }
    }, debugName: 'admin_submissions_load');
    _loadSnapshot = _load.results.value;
    // Private capture runs before a public callback can dispose this owner.
    _load.results.addListener(_observeResult);
    _load.isRunningSync.addListener(_observe);
    _load.results.addListener(_forward);
  }

  final AdminContentSubmissionRepository _repository;
  late final ResultCommand<void, List<AdminSubmission>> _load;
  late commands.CommandResult<void, Result<List<AdminSubmission>>?>
  _loadSnapshot;
  _AdminRead? _submissionRead;
  bool _released = false;
  final _items = <AdminSubmission>[];
  AdminSubmissionStatus? _filter;
  bool _disposed = false;
  final bool Function()? _authorityValid;

  /// Disposed, or its construction-bound Admin authority has ended.
  bool get _retired => _disposed || !(_authorityValid?.call() ?? true);

  /// Last forwarded submissions outcome, frozen after revocation.
  commands.CommandResult<void, Result<List<AdminSubmission>>?>
  get loadSnapshot => _loadSnapshot;

  /// Whether this route owner has revoked publication and admission.
  bool get isDisposed => _retired;

  /// All loaded submission summaries, before filtering.
  UnmodifiableListView<AdminSubmission> get items =>
      UnmodifiableListView(_items);

  /// The active status filter, where null represents all submissions.
  AdminSubmissionStatus? get filter => _filter;

  /// Loaded summaries matching the current local filter.
  List<AdminSubmission> get filteredItems {
    final filter = _filter;
    return filter == null
        ? items
        : _items.where((item) => item.status == filter).toList();
  }

  /// Whether a submissions read remains reserved through safe settlement.
  bool get loading => !_retired && _submissionRead != null;

  /// Whether the last submissions read failed in either error channel.
  bool get error => _loadSnapshot.hasFailure;

  /// Whether at least one submission has been loaded.
  bool get hasData => _items.isNotEmpty;

  /// Updates the local status filter without reloading.
  void setFilter(AdminSubmissionStatus? status) {
    if (_retired) return;
    _filter = status;
    notifyListeners();
  }

  /// Admits one submissions read; rejection completes without changing state.
  Future<void> refreshSubmissions() =>
      _startSubmissions()?.completion.future ?? Future<void>.value();

  /// Whether a manual refresh can be admitted now.
  bool get canRefresh => !_retired && _submissionRead == null;

  /// Admits a manual refresh, or returns null when admission is refused.
  ///
  /// The returned receipt settles only after the exact execution's safe
  /// settlement witness has completed.
  AdminDashboardRefresh? startRefresh() {
    final execution = _startSubmissions();
    if (execution == null) return null;
    return AdminDashboardRefresh(
      execution.completion.future.then((_) => execution.refreshResult),
    );
  }

  _AdminRead? _startSubmissions() {
    if (!canRefresh) return null;
    final execution = _submissionRead = _AdminRead();
    _loadSnapshot = const commands.CommandResult.isLoading();
    notifyListeners();
    if (_retired) {
      execution.actionSettled = true;
      _scheduleSettlement(execution);
    } else {
      _load.run();
    }
    return execution;
  }

  void _observeResult() {
    final snapshot = _load.results.value;
    if (!snapshot.isRunning && !snapshot.idle) {
      _submissionRead
        ?..normalTerminal = true
        ..terminal = snapshot;
    }
    _observe();
  }

  void _observe() {
    final execution = _submissionRead;
    if (execution == null) return;
    execution.revision++;
    _scheduleSettlement(execution);
  }

  void _forward() {
    if (_retired) return;
    _loadSnapshot = _load.results.value;
    if (_loadSnapshot.data case Success<List<AdminSubmission>>(:final value)) {
      _items
        ..clear()
        ..addAll(value);
    }
    notifyListeners();
  }

  /// Leave upstream result/running dispatch AND its queued finally work before
  /// reopening the read. The witness also handles fail-loud assertion aborts,
  /// which command_it does not publish as ordinary terminal results.
  void _scheduleSettlement(_AdminRead execution) {
    if (execution.queued || execution.settled) return;
    execution.queued = true;
    final revision = execution.revision;
    scheduleMicrotask(() {
      unawaited(
        Future<void>(() {
          execution.queued = false;
          if (execution.settled) return;
          if (_load.isRunningSync.value || !execution.actionSettled) return;
          if (revision != execution.revision) {
            _scheduleSettlement(execution);
            return;
          }
          _settle(execution);
        }),
      );
    });
  }

  void _settle(_AdminRead execution) {
    execution
      ..settled = true
      ..revoked = _retired;
    _submissionRead = null;
    execution.completion.complete();
    if (_retired) {
      _release();
    } else {
      notifyListeners();
    }
  }

  void _release() {
    if (_released) return;
    _released = true;
    _load.results.removeListener(_observeResult);
    _load.isRunningSync.removeListener(_observe);
    _load.dispose();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _load.results.removeListener(_forward);
    // Even idle resources release outside synchronous owner/upstream dispatch.
    scheduleMicrotask(() {
      unawaited(
        Future<void>(() {
          if (_submissionRead == null) _release();
        }),
      );
    });
    scheduleMicrotask(super.dispose);
  }
}
