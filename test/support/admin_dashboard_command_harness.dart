import 'dart:async';

import 'package:command_it/command_it.dart';
import 'package:flutter/foundation.dart';
import 'package:moliseis/domain/models/admin_submission.dart';
import 'package:moliseis/ui/admin/submissions/view_models/admin_submissions_view_model.dart';
import 'package:moliseis/utils/result.dart';

import 'fake_repositories.dart';
import 'ordinary_view_model_lifecycle_support.dart';

/// Keeps physical work distinct from the accepted public refresh Future.
final class AdminDashboardCommandHarness {
  AdminDashboardCommandHarness({required DisposalEventProbe probe}) {
    repository = FakeAdminContentSubmissionRepository()
      ..pendingList = submissions;
    final start = probe.creations.length;
    owner = AdminSubmissionsViewModel(repository: repository);
    owner.addListener(() => notifications++);
    resultNotifiers = probe.creations
        .skip(start)
        .where(
          (event) =>
              event.library == 'package:functionlistener/functionlistener.dart',
        )
        .map((event) => event.object)
        .whereType<ValueListenable<dynamic>>()
        .where((notifier) => notifier.value is CommandResult<dynamic, dynamic>)
        .toList();
  }

  final submissions = Completer<Result<List<AdminSubmission>>>();
  late final FakeAdminContentSubmissionRepository repository;
  late final AdminSubmissionsViewModel owner;
  late final List<ValueListenable<dynamic>> resultNotifiers;
  Future<void>? original;
  int completions = 0;
  int notifications = 0;

  void request() {
    original = owner.refreshSubmissions();
    unawaited(original!.then((_) => completions++));
  }

  void succeed() =>
      submissions.complete(Result.success([sampleAdminSubmission(id: 8)]));

  void failDomain() => submissions.complete(
    Result.error(TestException('expected dashboard failure')),
  );

  void failRuntime(Object error, StackTrace stack) =>
      submissions.completeError(error, stack);

  int get calls => repository.listCallCount;

  CommandResult<dynamic, Result<dynamic>?> get snapshot => owner.loadSnapshot;

  List<Object?> state() => [owner.items.toList(), owner.loadSnapshot];
}
