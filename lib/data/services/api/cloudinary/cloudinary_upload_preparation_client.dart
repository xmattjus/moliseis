import 'package:moliseis/data/services/api/cloudinary/cloudinary_upload_options.dart';
import 'package:moliseis/data/services/api/cloudinary/cloudinary_upload_preparation.dart';
import 'package:moliseis/utils/result.dart';

// Interface isolates the Supabase transport from direct-upload lifecycle code.
abstract interface class CloudinaryUploadPreparationClient {
  /// With [identity], the request carries that account's session or fails
  /// before sending; without it, the current session is used.
  Future<Result<CloudinaryUploadPreparation>> prepare({
    required String publicId,
    required CloudinaryUploadOptions options,
    required String? identity,
  });
}
