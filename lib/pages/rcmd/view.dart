import 'dart:async';

import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/nostalgia/controller.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/services/nostalgia_uploader_filter.dart';
import 'package:PiliPlus/services/title_filter.dart';
import 'package:PiliPlus/services/recommend_history.dart';
import 'package:PiliPlus/services/ai_filter.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:visibility_detector/visibility_detector.dart';

class RcmdPage extends StatefulWidget {
  const RcmdPage({super.key, this.controllerBuilder});

  final RcmdController Function()? controllerBuilder;

  @override
  State<RcmdPage> createState() => _RcmdPageState();
}

class _RcmdPageState extends State<RcmdPage>
    with AutomaticKeepAliveClientMixin {
  late final RcmdController controller =
      widget.controllerBuilder?.call() ?? Get.put(RcmdController());

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colorScheme = ColorScheme.of(context);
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
                () => _buildBody(colorScheme, controller.loadingState.value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  late final gridDelegate = SliverGridDelegateWithExtentAndRatio(
    mainAxisSpacing: Style.cardSpace,
    crossAxisSpacing: Style.cardSpace,
    maxCrossAxisExtent: Pref.recommendCardWidth,
    childAspectRatio: Style.aspectRatio,
    mainAxisExtent: MediaQuery.textScalerOf(context).scale(90),
  );

  Widget _buildBody(
    ColorScheme colorScheme,
    LoadingState<List<dynamic>?> loadingState,
  ) {
    return switch (loadingState) {
      Loading() => _buildSkeleton,
      Success(:final response) =>
        response != null && response.isNotEmpty
            ? SliverGrid.builder(
                gridDelegate: gridDelegate,
                itemBuilder: (context, index) {
                  if (index == response.length - 1) {
                    controller.onLoadMore();
                  }
                  if (controller.lastRefreshAt != null) {
                    if (controller.lastRefreshAt == index) {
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
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ),
                      );
                    }
                    final actualIndex = index > controller.lastRefreshAt!
                        ? index - 1
                        : index;
                    return _card(
                      response[actualIndex],
                      onRemove: controller.removeCallback(
                        response[actualIndex],
                      ),
                    );
                  } else {
                    return _card(
                      response[index],
                      onRemove: controller.removeCallback(response[index]),
                    );
                  }
                },
                itemCount: controller.lastRefreshAt != null
                    ? response.length + 1
                    : response.length,
              )
            : HttpError(onReload: controller.onReload),
      Error(:final errMsg) => HttpError(
        errMsg: errMsg,
        onReload: controller.onReload,
      ),
    };
  }

  Widget _card(BaseRcmdVideoItemModel item, {required VoidCallback onRemove}) {
    final uid = item.owner.mid;
    final name = item.owner.name?.trim();
    final feed = controller;
    final card = VideoCardV(
      videoItem: item,
      onRemove: onRemove,
      onAiTitleBlock: feed.supportsRecommendHistory && AiFilter.titleWords
          ? () async {
              try {
                await TitleFilter.ai.prependTitle(item.title);
                feed.filterExisting();
                SmartDialog.showToast('已保存');
              } catch (error) {
                SmartDialog.showToast('保存标题屏蔽词失败：$error');
              }
            }
          : null,
      onNostalgiaDislike: feed is NostalgiaController
          ? () async {
              try {
                await TitleFilter.nostalgia.prependTitle(item.title);
                feed.hideBlockedVideos();
                SmartDialog.showToast('已加入怀旧推荐标题屏蔽词');
              } catch (error) {
                SmartDialog.showToast('保存标题屏蔽词失败：$error');
              }
            }
          : null,
      onNostalgiaBlock:
          feed is NostalgiaController &&
              uid != null &&
              uid > 0 &&
              name != null &&
              name.isNotEmpty
          ? () async {
              try {
                await NostalgiaUploaderFilter.add(uid, name);
                feed.hideBlockedVideos();
                SmartDialog.showToast('已加入怀旧模式 UP 主拦截列表');
              } catch (error) {
                SmartDialog.showToast('怀旧拉黑失败：$error');
              }
            }
          : null,
    );
    final account = controller.displayedAccount;
    if (!controller.supportsRecommendHistory ||
        !RecommendHistory.enabled ||
        account == null) {
      return card;
    }
    final aid = RecommendHistory.aidOf(item);
    if (aid == null) return card;
    return _ExposureCard(
      key: ValueKey((account, aid, identityHashCode(item))),
      onExposure: () => controller.recordExposure(account, aid),
      child: card,
    );
  }

  Widget get _buildSkeleton => SliverGrid.builder(
    gridDelegate: gridDelegate,
    itemBuilder: (context, index) => const VideoCardVSkeleton(),
    itemCount: 10,
  );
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
