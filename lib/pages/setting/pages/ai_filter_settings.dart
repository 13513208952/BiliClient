import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/pages/setting/pages/title_filter_tile.dart';
import 'package:PiliPlus/services/ai_filter.dart';
import 'package:PiliPlus/services/title_filter.dart';
import 'package:PiliPlus/pages/setting/widgets/normal_item.dart';
import 'package:PiliPlus/pages/setting/widgets/switch_item.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

void _update() {
  if (Get.isRegistered<RcmdController>()) {
    Get.find<RcmdController>().filterExisting();
  }
}

class AiFilterSettings extends StatelessWidget {
  const AiFilterSettings({super.key});

  @override
  Widget build(BuildContext context) => Column(
    children: [
      NormalItem(
        title: 'AI反制策略',
        leading: const Icon(Icons.tune),
        onTap: (context, _) => Navigator.of(
          context,
        ).push<void>(MaterialPageRoute(builder: (_) => const _AiStrategy())),
      ),
      SetSwitchItem(
        title: 'AI使我疲惫不堪',
        setKey: SettingBoxKey.aiFatigue,
        leading: const Icon(Icons.bedtime_outlined),
        onChanged: (_) => _update(),
      ),
    ],
  );
}

class _AiStrategy extends StatefulWidget {
  const _AiStrategy();

  @override
  State<_AiStrategy> createState() => _AiStrategyState();
}

class _AiStrategyState extends State<_AiStrategy> {
  Widget _switch(
    String title,
    String key,
    IconData icon, {
    bool locked = false,
  }) {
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
      onChanged: (_) => _update(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final forced = AiFilter.fatigue;
    return Scaffold(
      appBar: AppBar(title: const Text('AI反制策略')),
      body: ListView(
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
          TitleFilterTile(
            filter: TitleFilter.ai,
            title: 'AI特征屏蔽词',
            onSaved: _update,
            toggle: Transform.scale(
              scale: .8,
              alignment: Alignment.centerRight,
              child: Switch(
                value: AiFilter.titleWords,
                onChanged: forced
                    ? null
                    : (value) async {
                        await GStorage.setting.put(
                          SettingBoxKey.aiTitleWords,
                          value,
                        );
                        if (mounted) setState(() {});
                        _update();
                      },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
