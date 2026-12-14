import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/pages/setting/pages/title_filter_tile.dart';
import 'package:PiliPlus/services/ai_filter.dart';
import 'package:PiliPlus/services/title_filter.dart';
import 'package:PiliPlus/pages/setting/widgets/switch_item.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class AiFilterSettings extends StatefulWidget {
  const AiFilterSettings({super.key});
  @override
  State<AiFilterSettings> createState() => _AiFilterSettingsState();
}

class _AiFilterSettingsState extends State<AiFilterSettings> {
  void _update() {
    if (Get.isRegistered<RcmdController>())
      Get.find<RcmdController>().filterExisting();
  }

  Widget _switch(String title, String key, IconData icon, {bool locked = false}) {
    if (locked) {
      return ListTile(
        enabled: false,
        leading: Icon(icon),
        title: Text(title),
        trailing: Transform.scale(
          scale: .8,
          alignment: Alignment.centerRight,
          child: const Switch(value: true, onChanged: null),
        ),
      );
    }
    return SetSwitchItem(
      title: title,
      setKey: key,
      leading: Icon(icon),
      onChanged: (_) {
        if (mounted) setState(() {});
        _update();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final forced = AiFilter.fatigue;
    return Column(
      children: [
        _switch(
          '屏蔽AI账户',
          SettingBoxKey.blockAiAccounts,
          Icons.person_off_outlined,
          locked: forced,
        ),
        _switch(
          '屏蔽AI内容',
          SettingBoxKey.blockAiContent,
          Icons.smart_display_outlined,
          locked: forced,
        ),
        _switch('AI使我疲惫不堪', SettingBoxKey.aiFatigue, Icons.bedtime_outlined),
        TitleFilterTile(
          filter: TitleFilter.ai,
          title: '标题屏蔽词',
          onSaved: _update,
        ),
      ],
    );
  }
}
