import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/common/widgets/flutter/list_tile.dart';
import 'package:PiliPlus/services/title_filter.dart';
import 'package:PiliPlus/utils/storage_utils.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide ListTile;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

Future<String?> pickTextFile() async {
  final result = await FilePicker.pickFile(
    type: .custom,
    allowedExtensions: const ['txt'],
  );
  return result?.xFile.readAsString();
}

class TitleFilterTile extends StatelessWidget {
  const TitleFilterTile({
    super.key,
    required this.filter,
    required this.title,
    required this.onSaved,
    this.subtitle,
    this.label,
    this.toggle,
  });
  final TitleFilter filter;
  final String title;
  final String? subtitle;
  final String? label;
  final Widget? toggle;
  final VoidCallback onSaved;
  @override
  Widget build(BuildContext context) => ExpansionTile(
    leading: const Icon(Icons.filter_alt_outlined),
    title: Text(label ?? title),
    trailing: toggle,
    shape: toggle == null ? null : const Border(),
    subtitle: subtitle == null ? null : Text(subtitle!),
    children: [
      ListTile(
        title: const Text('编辑屏蔽词'),
        onTap: () => _editTitleRule(context),
      ),
      ListTile(title: const Text('从 TXT 覆盖导入'), onTap: _importTitleRule),
      ListTile(title: const Text('导出 TXT'), onTap: _exportTitleRule),
    ],
  );
  Future<void> _editTitleRule(BuildContext context) async {
    String value = filter.text;
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextFormField(
          initialValue: value,
          decoration: const InputDecoration(helperText: '使用 | 分隔；正则表达式，不区分大小写'),
          onChanged: (text) => value = text,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, value),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (result != null) await _saveTitleRule(result);
  }

  Future<void> _importTitleRule() async {
    try {
      final text = await pickTextFile();
      if (text != null) {
        await _saveTitleRule(TitleFilter.fromTxt(text));
      }
    } catch (error) {
      SmartDialog.showToast('导入失败：$error');
    }
  }

  Future<void> _exportTitleRule() => StorageUtils.saveBytes2File(
    name: '$title.txt',
    bytes: Uint8List.fromList(utf8.encode(filter.text)),
    allowedExtensions: const ['txt'],
  );

  Future<void> _saveTitleRule(String text) async {
    try {
      await filter.save(text);
      onSaved();
      SmartDialog.showToast('已保存');
    } on FormatException {
      SmartDialog.showToast('正则表达式无效，未修改屏蔽词');
    } catch (error) {
      SmartDialog.showToast('保存失败：$error');
    }
  }
}
