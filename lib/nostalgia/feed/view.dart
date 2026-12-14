import 'package:PiliPlus/common/widgets/video_card/exposure_card.dart';
import 'package:PiliPlus/common/widgets/video_card/feed_grid.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/common/widgets/video_popup_menu.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/nostalgia/feed/controller.dart';
import 'package:PiliPlus/nostalgia/filters/filters.dart';
import 'package:PiliPlus/nostalgia/filters/uploader_filter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';

class NostalgiaPage extends StatefulWidget {
  const NostalgiaPage({super.key});

  @override
  State<NostalgiaPage> createState() => _NostalgiaPageState();
}

class _NostalgiaPageState extends State<NostalgiaPage> {
  final controller = Get.put(NostalgiaController());

  @override
  void dispose() {
    Get.delete<NostalgiaController>();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return VideoFeedGrid<RcmdVideoItemModel>(
      controller: controller,
      buildGrid: (delegate, items) => SliverGrid.builder(
        gridDelegate: delegate,
        itemCount: items.length,
        itemBuilder: (context, index) {
          if (index == items.length - 1) controller.onLoadMore();
          final item = items[index];
          return ExposureCard(
            key: ObjectKey(item),
            onVisible: () => controller.loadPresentation(item),
            onExposure: () => controller.expose(item),
            child: VideoCardV(
              onVisit: (bvid) => controller.open(item, bvid),
              videoItem: item,
              showAccountActions: false,
              menuActions: () => _actions(item),
            ),
          );
        },
      ),
    );
  }

  List<VideoMenuAction> _actions(RcmdVideoItemModel item) {
    final uid = item.owner.mid;
    final name = item.owner.name?.trim();
    return [
      VideoMenuAction(
        '不感兴趣',
        const Icon(MdiIcons.thumbDownOutline, size: 16),
        () async {
          try {
            await NostalgiaFilters.titles.prependTitle(item.title);
            controller.reject(item);
            SmartDialog.showToast('已加入怀旧推荐标题屏蔽词');
          } catch (error) {
            SmartDialog.showToast('保存标题屏蔽词失败：$error');
          }
        },
      ),
      if (uid != null && uid > 0 && name != null && name.isNotEmpty)
        VideoMenuAction(
          '怀旧拉黑：${item.owner.name}',
          const Icon(Icons.person_off_outlined, size: 16),
          () async {
            try {
              await NostalgiaUploaderFilter.add(uid, name);
              controller.reject(item);
              SmartDialog.showToast('已加入怀旧模式 UP 主拦截列表');
            } catch (error) {
              SmartDialog.showToast('怀旧拉黑失败：$error');
            }
          },
        ),
    ];
  }
}
