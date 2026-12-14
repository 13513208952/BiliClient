import 'dart:io';

import 'package:PiliPlus/utils/storage.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

abstract final class ArchiveDirectory {
  static const _key = 'recommendHistoryFolder';
  static const _channel = MethodChannel(
    'com.bilibilitakemeback/recommend-archive',
  );

  static String? get current => GStorage.setting.get(_key) as String?;

  static Future<String?> choose() async {
    final chosen = Platform.isAndroid
        ? await _channel.invokeMethod<String>('choose')
        : await FilePicker.getDirectoryPath();
    if (chosen != null) await GStorage.setting.put(_key, chosen);
    return chosen;
  }

  static Future<void> write(String directory, String name, File file) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('write', {
        'directory': directory,
        'name': name,
        'source': file.path,
      });
    } else {
      final target = await file.copy('$directory/.$name.part');
      await target.rename('$directory/$name');
    }
  }
}
