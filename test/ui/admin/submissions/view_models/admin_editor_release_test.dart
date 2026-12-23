import 'package:command_it/command_it.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../../support/admin_editor_command_harness.dart';
import '../../../../support/command_test_support.dart';
import '../../../../support/mock_logger.dart';

/// Outlasts the fixed delay before command_it disposes its notifiers.
const _teardown = Duration(milliseconds: 100);

/// Release of an operation that outlives the Editor that started it.
void main() {
  for (
    var lane = 0;
    lane < AdminEditorCommandHarness.laneNames.length;
    lane++
  ) {
    final name = AdminEditorCommandHarness.laneNames[lane];
    for (final raw in [false, true]) {
      test('$name is released once, after it settles (raw: $raw)', () async {
        // Runs last, so the harness releases nothing during the next test.
        addTearDown(() => Future<void>.delayed(_teardown));
        addTearDown(installCommandTestReporting(MockLogger()));
        final harness = AdminEditorCommandHarness();
        await harness.initialize();
        harness.hold();
        expect(harness.requests[lane](), isTrue);
        await pumpEventQueue();
        expect(harness.calls[lane], 1);

        // Every command owns one running-state notifier of this type.
        final released = <Object>[];
        void observe(ObjectEvent event) {
          if (event is ObjectDisposed &&
              event.object is CustomValueNotifier<bool>) {
            released.add(event.object);
          }
        }

        FlutterMemoryAllocations.instance.addListener(observe);
        addTearDown(
          () => FlutterMemoryAllocations.instance.removeListener(observe),
        );
        harness.owner.dispose();
        await Future<void>.delayed(_teardown);
        // Disposal abandons a native picker, so that operation settles at once.
        expect(released, hasLength(name == 'Aa' ? 12 : 11));

        harness.releaseLane(lane, error: raw ? StateError('late') : null);
        await Future<void>.delayed(_teardown);
        expect(released, hasLength(12));
        expect(released.toSet(), hasLength(12));
      });
    }
  }
}
