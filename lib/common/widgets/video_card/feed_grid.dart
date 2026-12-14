import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

class VideoFeedGrid<T> extends StatefulWidget {
  const VideoFeedGrid({
    super.key,
    required this.controller,
    required this.buildGrid,
  });

  final CommonListController<dynamic, T> controller;
  final Widget Function(SliverGridDelegate, List<T>) buildGrid;

  @override
  State<VideoFeedGrid<T>> createState() => _VideoFeedGridState<T>();
}

class _VideoFeedGridState<T> extends State<VideoFeedGrid<T>>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final controller = widget.controller;
    final gridDelegate = SliverGridDelegateWithExtentAndRatio(
      mainAxisSpacing: Style.cardSpace,
      crossAxisSpacing: Style.cardSpace,
      maxCrossAxisExtent: Pref.recommendCardWidth,
      childAspectRatio: Style.aspectRatio,
      mainAxisExtent: MediaQuery.textScalerOf(context).scale(90),
    );
    return Container(
      clipBehavior: .hardEdge,
      margin: const .symmetric(horizontal: Style.safeSpace),
      decoration: const BoxDecoration(borderRadius: Style.mdRadius),
      child: refreshIndicator(
        onRefresh: controller.onRefresh,
        child: CustomScrollView(
          controller: controller.scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const .only(top: Style.cardSpace, bottom: 100),
              sliver: Obx(
                () => switch (controller.loadingState.value) {
                  Loading() => SliverGrid.builder(
                    gridDelegate: gridDelegate,
                    itemBuilder: (_, _) => const VideoCardVSkeleton(),
                    itemCount: 10,
                  ),
                  Success(:final response) =>
                    response != null && response.isNotEmpty
                        ? widget.buildGrid(gridDelegate, response)
                        : HttpError(onReload: controller.onReload),
                  Error(:final errMsg) => HttpError(
                    errMsg: errMsg,
                    onReload: controller.onReload,
                  ),
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
