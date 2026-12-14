import 'package:PiliPlus/utils/storage.dart';

abstract final class NostalgiaPreferences {
  static const _enabled = 'nostalgiaEnabled';

  static bool get enabled => GStorage.setting.get(_enabled, defaultValue: true);
  static Future<void> setEnabled(bool value) =>
      GStorage.setting.put(_enabled, value);
  static Stream<bool> get changes =>
      GStorage.setting.watch(key: _enabled).map((_) => enabled);
}
