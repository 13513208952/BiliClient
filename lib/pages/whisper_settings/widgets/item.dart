import 'dart:math';

import 'package:PiliPlus/grpc/bilibili/app/im/v1.pb.dart'
    show SelectItem, Setting, SettingSwitch;
import 'package:flutter/material.dart';

class ImSwitchTile extends StatelessWidget {
  const ImSwitchTile({
    super.key,
    required this.title,
    required this.value,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final bool value;
  final VoidCallback? onTap;
  final Widget? subtitle;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    onTap: onTap,
    title: Text(title, style: const TextStyle(fontSize: 14)),
    subtitle: subtitle,
    trailing: Transform.scale(
      alignment: Alignment.centerRight,
      scale: 0.8,
      child: Switch(
        value: value,
        onChanged: onTap == null ? null : (_) => onTap!(),
      ),
    ),
  );
}

class ImSettingsItem extends StatefulWidget {
  const ImSettingsItem({
    super.key,
    required this.item,
    required this.onSet,
    required this.onRedirect,
  });

  final Setting item;
  final Future<bool> Function() onSet;
  final VoidCallback onRedirect;

  @override
  State<ImSettingsItem> createState() => _ImSettingsItemState();
}

class _ImSettingsItemState extends State<ImSettingsItem> {
  bool _saving = false;
  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final onSet = widget.onSet;
    final onRedirect = widget.onRedirect;
    void rebuild() {
      if (context.mounted) {
        (context as Element).markNeedsBuild();
      }
    }

    const titleStyle = TextStyle(fontSize: 14);
    final colorScheme = ColorScheme.of(context);
    final outline = colorScheme.outline;
    final subtitleStyle = TextStyle(fontSize: 13, color: outline);

    if (item.hasSwitch_1()) {
      Future<void> onChanged() async {
        if (_saving) return;
        _saving = true;
        final previous = item.switch_1.switchOn;
        item.switch_1.switchOn = !previous;
        rebuild();
        var saved = false;
        try {
          saved = await onSet();
        } finally {
          if (!saved) item.switch_1.switchOn = previous;
          _saving = false;
          rebuild();
        }
      }

      return ImSwitchTile(
        onTap: _saving ? null : onChanged,
        title: item.switch_1.title,
        value: item.switch_1.switchOn,
        subtitle: item.switch_1.hasSubtitle()
            ? Text(item.switch_1.subtitle, style: subtitleStyle)
            : null,
      );
    }

    if (item.hasRedirect()) {
      SelectItem? selected;
      SettingSwitch? sw1tch;
      if (item.redirect.settingPage.subSettings.isNotEmpty) {
        for (final subItem in item.redirect.settingPage.subSettings.values) {
          if (subItem.hasSelect()) {
            for (final i in subItem.select.item) {
              if (i.selected) {
                selected = i;
                break;
              }
            }
          } else if (subItem.hasSwitch_1()) {
            if (subItem.switch_1.switchOn) {
              sw1tch = subItem.switch_1;
              break;
            }
          }
        }
      }
      return ListTile(
        dense: true,
        onTap: onRedirect,
        title: Text(item.redirect.title, style: titleStyle),
        subtitle: item.redirect.hasSubtitle()
            ? Text(item.redirect.subtitle, style: subtitleStyle)
            : null,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected != null)
              Text(
                selected.text,
                style: TextStyle(fontSize: 13, color: outline),
              )
            else if (sw1tch != null)
              Text(sw1tch.title, style: TextStyle(fontSize: 13, color: outline))
            else if (item.redirect.hasSelectedSummary())
              Text(
                item.redirect.selectedSummary,
                style: TextStyle(fontSize: 13, color: outline),
              ),
            Icon(color: outline, Icons.keyboard_arrow_right),
          ],
        ),
      );
    }

    if (item.hasSelect()) {
      String? selected;
      late final divider = Divider(
        height: 1,
        indent: 16,
        color: outline.withValues(alpha: 0.1),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: List.generate(max(0, item.select.item.length * 2 - 1), (
          index,
        ) {
          if (index.isOdd) {
            return divider;
          }
          final e = item.select.item[index ~/ 2];
          if (e.selected) {
            selected ??= e.text;
          }
          return ListTile(
            dense: true,
            onTap: () async {
              if (!e.selected) {
                for (final i in item.select.item) {
                  i.selected = false;
                }
                e.selected = true;
                rebuild();

                if (await onSet()) {
                  selected = e.text;
                } else {
                  for (final i in item.select.item) {
                    i.selected = i.text == selected;
                  }
                  rebuild();
                }
              }
            },
            title: Text(e.text, style: titleStyle),
            trailing: e.selected
                ? Icon(size: 20, Icons.check, color: colorScheme.primary)
                : null,
          );
        }),
      );
    }

    return const SizedBox.shrink();
  }
}
