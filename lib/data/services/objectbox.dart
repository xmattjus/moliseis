import 'dart:io' show Platform;

import 'package:moliseis/generated/objectbox.g.dart';
import 'package:objectbox_flutter_libs/objectbox_flutter_libs.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class ObjectBox {
  ObjectBox._create(this.store);

  /// The ObjectBox database.
  late final Store store;

  static ObjectBox? _instance;

  /// Initializes the application database once per Dart isolate.
  ///
  /// A replacement Flutter engine can start before the previous engine's
  /// Store finalizer runs. Each isolate holds its own native handle so
  /// finalizing the previous handle leaves the successor usable.
  static Future<ObjectBox> create() async {
    // Declare an app group name to run the app in a sandboxed environment on
    // macOS.
    //
    // See https://pub.dev/documentation/objectbox/latest/objectbox/Store/Store.html#:~:text=Sandboxed%20macOS%20apps
    final macOSAppGroup = Platform.isMacOS ? 'group.XIPB6vBUQJblN' : null;
    final docsDir = await getApplicationDocumentsDirectory();
    final directory = p.join(docsDir.path, 'db_v2-3-0');
    await loadObjectBoxLibraryAndroidCompat();
    // ObjectBox 5.3.2 does not register attached handles in its isolate's
    // duplicate-open check.
    final current = _instance;
    if (current != null && !current.store.isClosed()) return current;

    if (Store.isOpen(directory)) {
      try {
        return _instance = ObjectBox._create(
          Store.attach(getObjectBoxModel(), directory),
        );
      } on ObjectBoxException catch (error) {
        // A retiring engine's worker can release the last handle after the
        // check. ObjectBox 5.3.2 reports that case without a native error code.
        final missingStore =
            error.message ==
            'could not attach to the store at given path - '
                'please ensure it was opened before';
        if (!missingStore || Store.isOpen(directory)) {
          rethrow;
        }
      }
    }

    return _instance = ObjectBox._create(
      Store(
        getObjectBoxModel(),
        directory: directory,
        macosApplicationGroup: macOSAppGroup,
      ),
    );
  }
}
