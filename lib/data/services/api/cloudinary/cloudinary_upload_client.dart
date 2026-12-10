import 'dart:io' show File;

import 'package:moliseis/data/services/api/cloudinary/cloudinary_upload_options.dart';
import 'package:moliseis/domain/models/image_upload_task.dart';

/// Uploads images to Cloudinary.
abstract interface class CloudinaryUploadClient {
  /// Uploads [image] and returns a task handle.
  ///
  /// With [identity], upload preparation carries that account's session or
  /// fails before sending; with null, the current session is used.
  ImageUploadTask uploadImageTask(
    File image, {
    required String? identity,
    CloudinaryUploadOptions options = const CloudinaryUploadOptions(),
  });

  /// Releases resources owned by this client.
  void dispose();
}
