import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/domain/models/content_submission_form_data.dart';
import 'package:moliseis/ui/content_submission/view_models/content_submission_view_model.dart';
import 'package:moliseis/utils/result.dart';

import 'fake_image_picker.dart';
import 'fake_repositories.dart';
import 'mock_logger.dart';

/// Admits immediately and waits through upstream deferred action turns.
///
/// The returned bool describes admission only. Domain/runtime results remain on
/// the owner's frozen public snapshots; this helper never executes a Command.
Future<bool> requestAndWait(
  bool Function() request,
  bool Function() isRunning,
) async {
  final admitted = request();
  if (!admitted) return false;
  while (isRunning()) {
    await Future<void>.delayed(Duration.zero);
  }
  return true;
}

/// Drains deferred private continuations after public owner revocation.
Future<void> settleContentSubmissionTurns() async {
  for (var turn = 0; turn < 4; turn++) {
    await Future<void>.delayed(Duration.zero);
  }
}

/// Admits immediately and drives only virtual event turns for a fixture action.
Future<bool> requestAndPump(
  WidgetTester tester,
  bool Function() request,
  bool Function() isRunning,
) async {
  final admitted = request();
  if (!admitted) return false;
  for (var turn = 0; isRunning() && turn < 1000; turn++) {
    await tester.pump(Duration.zero);
  }
  if (isRunning()) {
    throw StateError('Fixture action did not settle in 1000 turns');
  }
  return true;
}

/// Releases owners registered by the existing feature test builders.
void disposeContentSubmissionOwners(List<VoidCallback> disposers) {
  for (final dispose in disposers.reversed) {
    dispose();
  }
  disposers.clear();
}

/// Reusable ordered selection and a form already bound to the fixture account.
final class ContentSubmissionCommandFixture {
  ContentSubmissionCommandFixture._(
    this.vm,
    this.repository,
    this.remoteFailure,
    this.guestIdentity,
  );

  static const identity = '2a1b0c3d-4e5f-4a6b-8c9d-0e1f2a3b4c5d';
  static const guest = 'fixture-guest';
  static const firstDigest = '1111111111111111111111111111111111111111';
  static const secondDigest = '2222222222222222222222222222222222222222';
  final ContentSubmissionViewModel vm;
  final FakeContentSubmissionRepository repository;
  final Exception remoteFailure;
  final FakeGuestIdentityRepository guestIdentity;

  static Future<ContentSubmissionCommandFixture> ready({
    List<XFile>? candidates,
    FakeImagePicker? imagePicker,
    Result<void>? remoteResult,
  }) async {
    final failure = Exception('remote rejected');
    final repository = FakeContentSubmissionRepository(
      submitResult: remoteResult ?? Result.error(failure),
    );
    final guestIdentity = FakeGuestIdentityRepository(currentIdentity: guest);
    final vm = ContentSubmissionViewModel(
      logger: MockLogger(),
      contentSubmissionRepository: repository,
      guestIdentityRepository: guestIdentity,
      restoredFields: ContentSubmissionFormData(
        clientSubmissionId: identity,
        city: 'Rome',
        name: 'D0',
        userEmail: 'anna@example.test',
        userName: 'Anna',
        boundIdentity: guest,
      ),
      restoredAssets: [
        (file: XFile('/picker/first.jpg'), digest: firstDigest),
        (file: XFile('/picker/second.jpg'), digest: secondDigest),
      ],
      imagePicker:
          imagePicker ??
          FakeImagePicker(
            onPickMultipleMedia: () async =>
                candidates ??
                [
                  XFile.fromData(
                    Uint8List.fromList([3]),
                    path: '/picker/third.jpg',
                  ),
                ],
          ),
    );
    return ContentSubmissionCommandFixture._(
      vm,
      repository,
      failure,
      guestIdentity,
    );
  }
}
