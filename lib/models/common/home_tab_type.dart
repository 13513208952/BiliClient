import 'package:PiliPlus/models/common/enum_with_label.dart';
import 'package:PiliPlus/nostalgia/feed/controller.dart';
import 'package:PiliPlus/nostalgia/feed/view.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/pages/rcmd/view.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

enum HomeTabType implements EnumWithLabel {
  rcmd('推荐'),
  nostalgia('怀旧推荐');

  @override
  final String label;
  const HomeTabType(this.label);

  ScrollOrRefreshMixin Function() get ctr => switch (this) {
    HomeTabType.rcmd => Get.find<RcmdController>,
    HomeTabType.nostalgia => Get.find<NostalgiaController>,
  };

  Widget get page => switch (this) {
    HomeTabType.rcmd => const RcmdPage(key: ValueKey('homeTab-rcmd')),
    HomeTabType.nostalgia => const NostalgiaPage(
      key: ValueKey('homeTab-nostalgia'),
    ),
  };
}
