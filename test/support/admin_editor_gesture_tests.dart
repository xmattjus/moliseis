import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_dashboard_screen.dart';
import 'package:moliseis/ui/admin/submissions/widgets/admin_submission_editor_route.dart';
import 'package:moliseis/ui/core/themes/base_theme_data.dart';
import 'package:moliseis/utils/result.dart';

import 'admin_editor_reopen_fixture.dart';
import 'command_test_support.dart';
import 'fake_repositories.dart';
import 'predictive_back.dart';

/// Native Back gestures that overlap a first detail request.
///
/// Call from one test file per platform: page transitions keep the platform of
/// the first test that runs in a process.
void firstLoadGestureTests(TargetPlatform platform) {
  late AdminEditorReopenFixture fixture;
  setUp(() => fixture = AdminEditorReopenFixture());

  for (final response in ['none', 'published', 'settled', 'failed']) {
    for (final commit in [true, false]) {
      testOwnerUI('${platform.name} gesture during a first load '
          '(response: $response, commit: $commit)', (tester) async {
        debugDefaultTargetPlatformOverride = platform;
        try {
          await fixture.start(tester, theme: BaseThemeData.get());
          final read = fixture.holdRead();
          await fixture.open(tester, 1);
          final route = fixture.route(tester);
          final navigator = route.navigator!;
          final origin = tester.element(
            find.byType(AdminSubmissionEditorRoute),
          );
          expect(route.popGestureEnabled, isTrue);

          TestGesture? touch;
          if (platform == TargetPlatform.android) {
            await startPredictiveBack(tester);
            await updatePredictiveBack(tester, 0.4);
          } else {
            touch = await tester.startGesture(const Offset(5, 300));
            await touch.moveBy(const Offset(40, 0));
            await tester.pump();
            await touch.moveBy(Offset(commit ? 500 : 60, 0));
            await tester.pump();
          }
          expect(navigator.userGestureInProgress, isTrue);

          final eligible = <bool>[];
          void observe() => eligible.add(fixture.owner.canRequestExit);
          fixture.owner.addListener(observe);
          if (response != 'none') {
            read.complete(
              response == 'failed'
                  ? Result.error(TestException('offline'))
                  : Result.success(fixture.detail(1)),
            );
            await tester.pump();
            if (response == 'published') {
              expect(fixture.owner.hasLoadedDetail, isTrue);
              expect(fixture.owner.operations.load.isRunning, isTrue);
            } else {
              await pumpCommandTurns(tester);
              expect(fixture.owner.operations.load.isRunning, isFalse);
            }
          }
          fixture.owner.removeListener(observe);
          expect(eligible, response == 'none' ? isEmpty : isNotEmpty);
          expect(eligible, everyElement(isTrue));
          expect(fixture.owner.canRequestExit, isTrue);
          expect(route.popDisposition, isNot(RoutePopDisposition.doNotPop));

          if (platform == TargetPlatform.iOS) {
            // Hold still so that release carries no fling velocity.
            await tester.pump(const Duration(seconds: 1));
            await touch!.moveBy(Offset.zero);
            await touch.up();
          } else if (commit) {
            await commitPredictiveBack(tester, settle: false);
          } else {
            // The helper settles, which a held loading spinner prevents.
            unawaited(
              tester.binding.defaultBinaryMessenger.handlePlatformMessage(
                'flutter/backgesture',
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('cancelBackGesture'),
                ),
                (_) {},
              ),
            );
          }
          await fixture.frames(tester);
          expect(navigator.userGestureInProgress, isFalse);
          expect(origin.mounted, !commit);
          expect(
            find.byType(AdminDashboardScreen),
            commit ? findsOneWidget : findsNothing,
          );

          if (!commit) {
            expect(route.isCurrent, isTrue);
            if (response == 'none') {
              expect(fixture.owner.operations.load.isRunning, isTrue);
              read.complete(Result.success(fixture.detail(1)));
              await fixture.frames(tester);
            }
            if (response != 'failed') fixture.expectShown(1);
            expect(fixture.reads, [1]);
            await fixture.leave(tester);
          }
          fixture.harness.repository.onGetById = null;
          await fixture.open(tester, 2);
          if (response == 'none' && commit) {
            fixture.expectWaiting(tester);
            read.complete(Result.success(fixture.detail(1)));
            await fixture.frames(tester);
          }
          expect(fixture.reads, [1, 2]);
          fixture.expectShown(2);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      }, disposeOwners: () => fixture.dispose());
    }
  }
}
