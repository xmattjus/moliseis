import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/admin_submission_asset.dart';
import 'package:moliseis/domain/models/submission_asset.dart';
import 'package:moliseis/utils/result.dart';

import '../../../../support/admin_editor_command_harness.dart';
import '../../../../support/fake_repositories.dart';

void main() {
  for (final phase in ['picker', 'upload', 'association']) {
    test(
      'U3 dispose during $phase respects remote cancellation limits',
      () async {
        final harness = AdminEditorCommandHarness();
        final upload = FakeImageUploadTask.pending();
        final association = Completer<Result<AdminSubmissionAsset>>();
        const asset = SubmissionAsset(
          secureUrl: 'https://example.com/upload.jpg',
          width: 2,
          height: 3,
        );
        try {
          await harness.initialize();
          harness.content.uploadImageTaskResult = upload;
          harness.repository.pendingAddAsset = association;
          expect(
            harness.owner.requestAddAsset(activation: harness.activation),
            isTrue,
          );
          await pumpEventQueue(times: 4);
          if (phase != 'picker') {
            harness.pickerGate.complete(
              XFile.fromData(Uint8List(1), path: '/controlled/image.jpg'),
            );
            await pumpEventQueue(times: 4);
            expect(harness.content.uploadedImages, hasLength(1));
          }
          if (phase == 'association') {
            upload.complete(const Result.success(asset));
            await pumpEventQueue(times: 4);
            expect(harness.repository.addAssetCalls, [(1, asset)]);
          }
          final assets = harness.owner.assets.toList();
          harness.owner.dispose();
          await pumpEventQueue(times: 4);
          expect(upload.cancelCallCount, phase == 'picker' ? 0 : 1);
          if (phase == 'picker') {
            harness.pickerGate.complete(
              XFile.fromData(Uint8List(1), path: '/controlled/image.jpg'),
            );
          } else if (phase == 'upload') {
            // cancel() deliberately did not complete this physical Future.
            upload.complete(const Result.success(asset));
          } else {
            association.complete(
              const Result.success(
                AdminSubmissionAsset(id: 9, url: 'remote', width: 2, height: 3),
              ),
            );
          }
          await pumpEventQueue(times: 4);
          expect(harness.owner.assets, assets);
          expect(
            harness.repository.addAssetCalls,
            phase == 'association' ? [(1, asset)] : isEmpty,
          );
          expect(
            harness.content.uploadedImages,
            phase == 'picker' ? isEmpty : hasLength(1),
          );
          expect(harness.repository.deleteAssetCalls, isEmpty);
          expect(upload.cancelCallCount, phase == 'picker' ? 0 : 1);
        } finally {
          harness.owner.dispose();
          if (!harness.pickerGate.isCompleted) {
            harness.pickerGate.complete(null);
          }
          if (!association.isCompleted) {
            association.complete(Result.error(TestException('unused')));
          }
          await pumpEventQueue(times: 4);
        }
      },
    );
  }

  for (
    var lane = 0;
    lane < AdminEditorCommandHarness.laneNames.length;
    lane++
  ) {
    for (final revoke in ['after request']) {
      test(
        'L1 ${AdminEditorCommandHarness.laneNames[lane]} revoke $revoke',
        () async {
          final harness = AdminEditorCommandHarness();
          try {
            await harness.initialize();
            harness.hold();
            expect(harness.requests[lane](), isTrue);
            harness.owner.dispose();
            await pumpEventQueue(times: 4);
            expect(harness.calls, everyElement(0));
            expect(harness.requests[lane](), isFalse);
          } finally {
            harness.owner.dispose();
            harness.release();
            await pumpEventQueue(times: 4);
          }
        },
      );
    }
  }
}
