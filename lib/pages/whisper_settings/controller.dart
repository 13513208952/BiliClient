import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/pages/whisper/controller.dart';
import 'package:PiliPlus/services/message_policy.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/grpc/bilibili/app/im/v1.pb.dart'
    show GetImSettingsReply, IMSettingType, Setting;
import 'package:PiliPlus/grpc/im.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/common/common_data_controller.dart';
import 'package:get/get.dart';
import 'package:protobuf/protobuf.dart' show PbMap;

class WhisperSettingsController
    extends CommonDataController<GetImSettingsReply, PbMap<int, Setting>> {
  WhisperSettingsController({required this.imSettingType});

  final IMSettingType imSettingType;
  final _reminderKey = MessagePolicy.reminderKey;

  final RxString title = ''.obs;

  @override
  void onInit() {
    super.onInit();
    queryData();
  }

  @override
  bool customHandleResponse(
    bool isRefresh,
    Success<GetImSettingsReply> response,
  ) {
    title.value = response.response.pageTitle;
    final items = response.response.settings;
    final reminder = items[IMSettingType.SETTING_TYPE_MSG_REMIND.value];
    if (_reminderKey == MessagePolicy.reminderKey &&
        reminder != null &&
        reminder.hasSwitch_1()) {
      final saved = MessagePolicy.savedReminder;
      if (saved != null) {
        reminder.switch_1.switchOn = saved;
      } else if (!reminder.switch_1.switchOn) {
        GStorage.setting.put(MessagePolicy.reminderKey, false);
        refreshMessageBadges();
      }
    }
    loadingState.value = Success(items);
    return true;
  }

  @override
  Future<LoadingState<GetImSettingsReply>> customGetData() =>
      ImGrpc.getImSettings(type: imSettingType);

  Future<bool> onSet(Map<int, Setting> settings) async {
    final reminderKey = _reminderKey;
    if (reminderKey != MessagePolicy.reminderKey) return false;
    final res = await ImGrpc.setImSettings(settings: settings);
    if (!res.isSuccess) {
      res.toast();
      return false;
    }
    final reminder = settings[IMSettingType.SETTING_TYPE_MSG_REMIND.value];
    if (reminder != null && reminder.hasSwitch_1()) {
      await GStorage.setting.put(reminderKey, reminder.switch_1.switchOn);
      if (reminderKey == MessagePolicy.reminderKey) refreshMessageBadges();
    }
    return true;
  }
}

void refreshMessageBadges() {
  if (Get.isRegistered<MainController>()) {
    final main = Get.find<MainController>();
    main.clearUnread();
    main.queryUnreadMsg();
  }
  if (Get.isRegistered<WhisperController>())
    Get.find<WhisperController>().queryMsgFeedUnread();
}
