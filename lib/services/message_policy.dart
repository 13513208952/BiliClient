import 'package:PiliPlus/grpc/bilibili/app/im/v1.pb.dart' show IMSettingType;
import 'package:PiliPlus/grpc/im.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

abstract final class MessagePolicy {
  static String get reminderKey => 'msgReminder:${Accounts.main.mid}';
  static bool? get savedReminder => GStorage.setting.get(reminderKey) as bool?;
  static bool get enabled => savedReminder ?? true;
  static Future<void>? _reading;
  static String? _readingKey;
  static Future<bool> allowsBadges() async {
    final saved = savedReminder;
    if (saved != null || !Accounts.main.isLogin) return saved ?? true;
    final key = reminderKey;
    if (_readingKey != key) {
      _readingKey = key;
      _reading = _loadReminder(key);
    }
    await _reading;
    return key == reminderKey && enabled;
  }

  static Future<void> _loadReminder(String key) async {
    final reply = await ImGrpc.getImSettings(
      type: IMSettingType.SETTING_TYPE_NEED_ALL,
    );
    if (key != reminderKey || savedReminder != null) return;
    final reminder =
        reply.dataOrNull?.settings[IMSettingType.SETTING_TYPE_MSG_REMIND.value];
    if (reminder != null &&
        reminder.hasSwitch_1() &&
        !reminder.switch_1.switchOn) {
      await GStorage.setting.put(key, false);
    }
    if (!reply.isSuccess && _readingKey == key) _readingKey = null;
  }

  static bool get muteLikes =>
      Pref.disableLikeMsg ||
      GStorage.setting.get(SettingBoxKey.muteLikeNotifications) == true;
}
