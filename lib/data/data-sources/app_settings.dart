import 'package:moliseis/domain/models/content_sort.dart';
import 'package:moliseis/domain/models/theme_brightness.dart';
import 'package:moliseis/domain/models/theme_type.dart';
import 'package:objectbox/objectbox.dart';

const _settingsId = 1;

@Entity()
class AppSettings {
  AppSettings({
    this.type = ThemeType.system,
    this.brightness = ThemeBrightness.system,
    this.contentSort = ContentSort.byName,
    this.lastSyncedAt,
    this.contentSyncCursorAt,
    bool? crashReporting,
    bool diagnosticsConsent = false,
  }) : diagnosticsConsent = crashReporting ?? diagnosticsConsent,
       id = _settingsId;

  /// Stable singleton id for the only settings entity.
  static const int singletonId = _settingsId;

  @Id(assignable: true)
  int id;

  @Transient()
  ThemeType type;

  @Transient()
  ThemeBrightness brightness;

  @Transient()
  ContentSort contentSort;

  int? get dbMode {
    _assertThemeTypeEnumValues();

    return type.index;
  }

  set dbMode(int? value) {
    _assertThemeTypeEnumValues();

    if (value == null) {
      type = ThemeType.system;
    } else {
      type = value >= 0 && value < ThemeType.values.length
          ? ThemeType.values[value]
          : ThemeType.system;
    }
  }

  int? get dbBrightness {
    _assertThemeBrightnessEnumValues();

    return brightness.index;
  }

  set dbBrightness(int? value) {
    _assertThemeBrightnessEnumValues();

    if (value == null) {
      brightness = ThemeBrightness.system;
    } else {
      brightness = value >= 0 && value < ThemeBrightness.values.length
          ? ThemeBrightness.values[value]
          : ThemeBrightness.system;
    }
  }

  int? get dbContentSort {
    _assertContentSortEnumValues();

    return contentSort.index;
  }

  set dbContentSort(int? value) {
    _assertContentSortEnumValues();

    if (value == null) {
      contentSort = ContentSort.byName;
    } else {
      contentSort = value >= 0 && value < ContentSort.values.length
          ? ContentSort.values[value]
          : ContentSort.byName;
    }
  }

  @Property(type: PropertyType.dateNano)
  final DateTime? lastSyncedAt;

  /// Server high-water timestamp covered by the last committed content sync.
  ///
  /// Null requires a full bootstrap, including when an older cache exists.
  @Property(type: PropertyType.dateNano)
  final DateTime? contentSyncCursorAt;

  final bool diagnosticsConsent;

  @Transient()
  bool get crashReporting => diagnosticsConsent;

  AppSettings copyWith({
    ThemeType? type,
    ThemeBrightness? brightness,
    ContentSort? contentSort,
    DateTime? lastSyncedAt,
    DateTime? contentSyncCursorAt,
    bool? crashReporting,
  }) {
    return AppSettings(
      type: type ?? this.type,
      brightness: brightness ?? this.brightness,
      contentSort: contentSort ?? this.contentSort,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      contentSyncCursorAt: contentSyncCursorAt ?? this.contentSyncCursorAt,
      crashReporting: crashReporting ?? this.crashReporting,
    );
  }

  void _assertThemeTypeEnumValues() {
    assert(ThemeType.system.index == 0, 'ThemeType.system must have index 0');
    assert(ThemeType.app.index == 1, 'ThemeType.app must have index 1');
  }

  void _assertThemeBrightnessEnumValues() {
    assert(
      ThemeBrightness.system.index == 0,
      'ThemeBrightness.system must have index 0',
    );
    assert(
      ThemeBrightness.light.index == 1,
      'ThemeBrightness.light must have index 1',
    );
    assert(
      ThemeBrightness.dark.index == 2,
      'ThemeBrightness.dark must have index 2',
    );
  }

  void _assertContentSortEnumValues() {
    assert(
      ContentSort.byName.index == 0,
      'ContentSort.byName must have index 0',
    );
    assert(
      ContentSort.byDate.index == 1,
      'ContentSort.byDate must have index 1',
    );
  }
}
