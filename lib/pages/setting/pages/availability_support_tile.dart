import 'package:PiliPlus/services/recommend_history.dart';

import 'package:PiliPlus/pages/setting/pages/availability_hang_page.dart';
import 'package:PiliPlus/services/availability_support_service.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

class AvailabilitySupportTile extends StatelessWidget {
  const AvailabilitySupportTile({super.key});

  @override
  Widget build(BuildContext context) =>
      kIsWeb || defaultTargetPlatform != TargetPlatform.android
      ? const SizedBox.shrink()
      : const _AndroidAvailabilitySupportTile();
}

class _AndroidAvailabilitySupportTile extends StatefulWidget {
  const _AndroidAvailabilitySupportTile({this.config = false});
  final bool config;

  @override
  State<_AndroidAvailabilitySupportTile> createState() =>
      _AndroidAvailabilitySupportTileState();
}

class _AndroidAvailabilitySupportTileState
    extends State<_AndroidAvailabilitySupportTile> {
  late final AppLifecycleListener _lifecycle;
  AvailabilitySupportStatus? _status;
  bool _loading = true;
  bool _busy = false;
  bool _archiving = false;
  int _hideGeneration = 0;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: _refresh,
      onHide: () => _hideGeneration++,
    );
    _loadStatus();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!_busy) _loadStatus();
  }

  Future<void> _loadStatus() async {
    AvailabilitySupportStatus? status;
    try {
      status = await AvailabilitySupportService.status();
    } catch (_) {
      // Keep edits disabled when the persistent setting cannot be read.
    }
    if (!mounted) return;
    setState(() {
      _status = status;
      _loading = false;
    });
  }

  Future<void> _perform(
    Future<String?> Function() action,
    String failureMessage,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final notice = await action();
      if (mounted && notice != null) SmartDialog.showToast(notice);
    } catch (error) {
      final details = error is PlatformException ? error.message : null;
      if (mounted) {
        SmartDialog.showToast(
          details == null ? failureMessage : '$failureMessage：$details',
        );
      }
    } finally {
      if (mounted) {
        await _loadStatus();
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _openHangPage() => _perform(() async {
    final generation = _hideGeneration;
    await AvailabilitySupportService.setHangMode(true);
    try {
      if (mounted && generation == _hideGeneration) {
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const AvailabilityHangPage()),
        );
      }
    } finally {
      await AvailabilitySupportService.setHangMode(false);
    }
    return null;
  }, '无法开启挂机验证');

  Future<void> _confirmClear() async {
    final folder = RecommendHistory.folder;
    if (folder == null) {
      await RecommendHistory.chooseFolder();
      if (!mounted || RecommendHistory.folder == null) return;
    }
    final destination = RecommendHistory.folder!;
    final status = _status!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('清除全部采集任务'),
        content: Text(
          '${status.pending} 条待补全 · ${status.results} 条已处理\n\n自动归档目录\n${Uri.decodeFull(destination)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(
              '清除全部采集任务',
              style: TextStyle(color: Theme.of(dialog).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _archiving = true);
    try {
      await AvailabilitySupportService.archiveAndClear(destination);
    } finally {
      if (mounted) setState(() => _archiving = false);
    }
  }

  Widget _configuration(BuildContext context) {
    final status = _status;
    final colors = Theme.of(context).colorScheme;
    final ready = !_busy && status != null;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('辅助元数据补全')),
        body: ListView(
          children: [
            ColoredBox(
              color: colors.surfaceContainerLow,
              child: const SizedBox(height: 16),
            ),
            ListTile(
              title: const Text('补全队列与结果'),
              subtitle: Text(
                status == null
                    ? (_loading ? '正在读取' : '无法读取验证队列')
                    : '${status.pending} 条待补全 · ${status.results} 条已处理${status.enabled && status.coolingDown ? ' · 风控等待中' : ''}',
              ),
            ),
            ColoredBox(
              color: colors.surfaceContainerLow,
              child: const SizedBox(height: 16),
            ),
            ListTile(
              title: const Text('进入挂机补全'),
              subtitle: Text(
                status?.enabled == true
                    ? 'Wi-Fi 下四路补全，黑屏常亮；用系统返回键退出'
                    : '请先开启辅助元数据补全',
              ),
              onTap: ready && status.enabled && status.pending > 0
                  ? _openHangPage
                  : null,
            ),
            ListTile(
              title: const Text('导入待补全任务'),
              subtitle: const Text('导入电脑分配的 JSONL，追加并去重；不修改怀旧列表'),
              onTap: !ready
                  ? null
                  : () => _perform(() async {
                      final count =
                          await AvailabilitySupportService.importCandidates();
                      return count == null ? null : '新增 $count 条待补全 AV';
                    }, '导入失败'),
            ),
            ListTile(
              title: const Text('导出补全结果'),
              subtitle: const Text('保存已记录的采集阶段为 JSONL'),
              onTap: !ready || status.results == 0
                  ? null
                  : () => _perform(() async {
                      final count =
                          await AvailabilitySupportService.exportResults();
                      return count == null ? null : '已导出 $count 条采集阶段结果';
                    }, '导出失败'),
            ),
            ListTile(
              title: Text('清除全部采集任务', style: TextStyle(color: colors.error)),
              onTap: !ready || status.pending + status.results == 0
                  ? null
                  : () => _perform(() async {
                      await _confirmClear();
                      return null;
                    }, '归档或数据库操作未完成'),
            ),
            if (_archiving) const LinearProgressIndicator(),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.config) return _configuration(context);
    final status = _status;
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: ListTile(
            leading: const Icon(Icons.fact_check_outlined),
            title: const Text('辅助元数据补全'),
            subtitle: Text(
              '点击配置',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.outline,
              ),
            ),
            onTap: _busy
                ? null
                : () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) =>
                            const _AndroidAvailabilitySupportTile(config: true),
                      ),
                    );
                    if (mounted) _refresh();
                  },
          ),
        ),
        SizedBox(
          height: 25,
          child: VerticalDivider(
            width: 1,
            color: theme.colorScheme.outline.withValues(alpha: .3),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 4, right: 24),
          child: Transform.scale(
            scale: .8,
            alignment: Alignment.centerRight,
            child: Switch(
              value: status?.enabled ?? false,
              onChanged: status == null || _busy
                  ? null
                  : (v) => _perform(() async {
                      await AvailabilitySupportService.setEnabled(v);
                      return null;
                    }, '无法更改后台验证开关'),
            ),
          ),
        ),
      ],
    );
  }
}
