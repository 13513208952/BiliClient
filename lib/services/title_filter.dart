import 'package:PiliPlus/utils/storage.dart';
import 'package:synchronized/synchronized.dart';

final class TitleFilter {
  TitleFilter(this._key, [this._defaultText = '']);
  final String _key;
  final String _defaultText;
  static final nostalgia = TitleFilter('nostalgiaTitleFilter');
  static final ai = TitleFilter(
    'aiTitleFilter',
    '大肥鱼|AI|deepseek|claude|gpt|grok|ollama|agent|工作流|qwen|千问|harness|dsh',
  );
  final _writes = Lock();
  String get text => GStorage.setting.get(_key, defaultValue: _defaultText);
  late RegExp? _compiled = compile(text);

  RegExp? get pattern => _compiled;

  static RegExp? compile(String source) =>
      source.isEmpty ? null : RegExp(source, caseSensitive: false);

  Future<void> save(String source) => _writes.synchronized(() => _save(source));

  Future<void> prependTitle(String title) => _writes.synchronized(() async {
    if (title.trim().isEmpty) throw const FormatException('视频标题为空');
    final literal = RegExp.escape(
      title,
    ).replaceAll('\r', r'\r').replaceAll('\n', r'\n');
    final previous = text;
    await _save(previous.isEmpty ? literal : '$literal|$previous');
  });

  Future<void> _save(String source) async {
    final compiled = compile(source);
    await GStorage.setting.put(_key, source);
    _compiled = compiled;
  }

  static String fromTxt(String text) => text
      .replaceFirst('\ufeff', '')
      .split(RegExp(r'\r\n?|\n'))
      .where((line) => line.trim().isNotEmpty)
      .join('|');
}
