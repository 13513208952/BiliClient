import 'package:PiliPlus/common/widgets/video_card/exposure_card.dart';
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
    return ExposureCard(
      key: ValueKey((account, aid, identityHashCode(item))),
      onExposure: () => controller.recordExposure(account, aid),
      child: card,
    );
  }
}
