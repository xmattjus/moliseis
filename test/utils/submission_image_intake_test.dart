import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha1;
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:moliseis/utils/constants.dart';
import 'package:moliseis/utils/result.dart';
import 'package:moliseis/utils/submission_image_intake.dart';

void main() {
  group('intakeSubmissionImages', () {
    test('skips duplicates before applying capacity in picker order', () async {
      final duplicate = _image(1);
      final firstAvailable = _image(2);
      final laterAvailable = _image(3);

      final result = await intakeSubmissionImages(
        candidates: [duplicate, firstAvailable, laterAvailable],
        existingDigests: [
          sha1.convert([1]).toString(),
        ],
        availableCapacity: 1,
      );

      final accepted = (result! as Success<SubmissionImageIntakeResult>).value;
      expect(accepted.accepted.single.file, same(firstAvailable));
      expect(accepted.accepted.single.digest, sha1.convert([2]).toString());
      expect(accepted.rejectedForCapacityCount, 1);
    });

    test(
      'rejects oversized candidates and keeps later eligible images',
      () async {
        final oversized = XFile.fromData(
          Uint8List.fromList([0]),
          path: '/tmp/oversized.jpg',
          length: kCloudinaryMaxUploadBytes + 1,
        );
        final eligible = _image(4);

        final result = await intakeSubmissionImages(
          candidates: [oversized, eligible],
          existingDigests: const [],
          availableCapacity: 1,
        );

        final accepted =
            (result! as Success<SubmissionImageIntakeResult>).value;
        expect(accepted.accepted.single.file, same(eligible));
        expect(accepted.oversizedNames, ['oversized.jpg']);
        expect(accepted.rejectedForCapacityCount, 0);
      },
    );

    test('stops file processing as soon as the owner is revoked', () async {
      var checks = 0;

      final result = await intakeSubmissionImages(
        candidates: [_image(5), _image(6)],
        existingDigests: const [],
        availableCapacity: 2,
        isCurrent: () => ++checks == 1,
      );

      expect(result, isNull);
      expect(checks, 2);
    });

    test('keeps eligible images around an unreadable candidate', () async {
      final first = _image(7);
      final last = _image(8);
      final failures = <Exception>[];
      final result = await intakeSubmissionImages(
        candidates: [first, XFile('/tmp/no-such-submission-image.jpg'), last],
        existingDigests: const [],
        availableCapacity: 2,
        onFailure: (error, _) => failures.add(error),
      );

      final selection = (result! as Success<SubmissionImageIntakeResult>).value;
      expect(selection.accepted.map((item) => item.file), [first, last]);
      expect(selection.fileError, isA<FileSystemException>());
      expect(failures, [same(selection.fileError)]);
    });

    test('returns file access failures through Result.error', () async {
      final result = await intakeSubmissionImages(
        candidates: [XFile('/tmp/no-such-submission-image.jpg')],
        existingDigests: const [],
        availableCapacity: 1,
      );

      expect(result, isA<Error<SubmissionImageIntakeResult>>());
      expect(
        (result! as Error<SubmissionImageIntakeResult>).error,
        isA<FileSystemException>(),
      );
    });
  });
}

XFile _image(int value) =>
    XFile.fromData(Uint8List.fromList([value]), name: 'image-$value.jpg');
