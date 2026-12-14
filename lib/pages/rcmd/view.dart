import 'dart:async';

import 'package:PiliPlus/common/widgets/video_card/feed_grid.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/common/widgets/video_popup_menu.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/services/ai_filter.dart';
import 'package:PiliPlus/services/recommend_history.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:visibility_detector/visibility_detector.dart';

class RcmdPage extends StatelessWidget {
  const RcmdPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = Get.putOrFind(RcmdController.new);
    return VideoFeedGrid<dynamic>(
      controller: controller,
      buildGrid: (delegate, items) {
        final boundary = controller.lastRefreshAt;
        final length = items.length + (boundary == null ? 0 : 1);
        return SliverGrid.builder(
          gridDelegate: delegate,
          itemCount: length,
          itemBuilder: (context, index) {
            if (index == items.length - 1) controller.onLoadMore();
            if (index == boundary) {
              return GestureDetector(
                onTap: () => controller
                  ..animateToTop()
                  ..onRefresh(),
                child: Card(
                  child: Container(
                    alignment: Alignment.center,
                    padding: const .symmetric(horizontal: 10),
                    child: Text(
                      '上次看到这里\n点击刷新',
                      textAlign: .center,
                      style: TextStyle(
                        color: ColorScheme.of(context).onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              );
            }
            final i = boundary != null && index > boundary ? index - 1 : index;
            return _card(controller, items[i]);
          },
        );
      },
    );
  }

  Widget _card(RcmdController controller, BaseRcmdVideoItemModel item) {
    final card = VideoCardV(
      videoItem: item,
      onRemove: controller.removeCallback(item),
      menuActions: AiFilter.titleWords
          ? () => [
              VideoMenuAction(
                'AI特征屏蔽词',
                const Icon(Icons.filter_alt_outlined, size: 16),
                () async {
                  try {
                    await AiFilter.titles.prependTitle(item.title);
                    controller.filterExisting();
                    SmartDialog.showToast('已保存');
                  } catch (error) {
                    SmartDialog.showToast('保存标题屏蔽词失败：$error');
                  }
                },
              ),
            ]
          : null,
    );
    final account = controller.displayedAccount;
    if (!RecommendHistory.enabled || account == null) return card;
    final aid = RecommendHistory.aidOf(item);
    if (aid == null) return card;
    return _ExposureCard(
      key: ValueKey((account, aid, identityHashCode(item))),
      onExposure: () => controller.recordExposure(account, aid),
      child: card,
    );
  }
}

class _ExposureCard extends StatefulWidget {
  const _ExposureCard({
    required super.key,
    required this.onExposure,
    required this.child,
  });

  final Future<void> Function() onExposure;
  final Widget child;

  @override
  State<_ExposureCard> createState() => _ExposureCardState();
}

class _ExposureCardState extends State<_ExposureCard> {
  Timer? _timer;
  bool _recorded = false;
  bool _visible = false;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => VisibilityDetector(
    key: widget.key!,
    onVisibilityChanged: (info) {
      if (!mounted || _recorded) return;
      _visible = info.visibleFraction >= 0.5;
      if (!_visible) {
        _timer?.cancel();
        _timer = null;
        return;
      }
      _timer ??= Timer(const Duration(milliseconds: 300), () async {
        VisibilityDetectorController.instance.notifyNow();
        _timer = null;
        if (!mounted ||
            !_visible ||
            ModalRoute.of(context)?.isCurrent != true ||
            WidgetsBinding.instance.lifecycleState !=
                AppLifecycleState.resumed) {
          return;
        }
        try {
          _recorded = true;
          await widget.onExposure();
        } catch (error, stack) {
          _recorded = false;
          FlutterError.reportError(
            FlutterErrorDetails(exception: error, stack: stack),
          );
        }
      });
    },
    child: widget.child,
  );
}
