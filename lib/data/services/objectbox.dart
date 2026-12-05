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

    // Keep the native check and acquisition synchronous after plugin setup.
    final store = Store.isOpen(directory)
        ? Store.attach(getObjectBoxModel(), directory)
        : Store(
            getObjectBoxModel(),
            directory: directory,
            macosApplicationGroup: macOSAppGroup,
          );
    return _instance = ObjectBox._create(store);
  }
}
