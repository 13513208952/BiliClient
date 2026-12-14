import 'package:PiliPlus/models/video/play/skip_type.dart';
import 'package:flutter/material.dart';

enum SegmentType {
  intro('过场/开场动画', '开场动画', Color(0xFF00ffff)),
  outro('鸣谢/结束画面', '片尾', Color(0xFF0202ed));

  const SegmentType(this.title, this.shortTitle, this.color);
  final String title;
  final String shortTitle;
  final Color color;
}

class SegmentModel implements Comparable<SegmentModel> {
  SegmentModel.fromPgcJson(Map<String, dynamic> json, this.skipType)
    : segmentType = json['clipType'] == 'CLIP_TYPE_OP'
          ? SegmentType.intro
          : SegmentType.outro,
      segment = (
        ((json['start'] as num) * 1000).round(),
        ((json['end'] as num) * 1000).round(),
      );

  final SegmentType segmentType;
  final (int, int) segment;
  final SkipType skipType;
  bool hasSkipped = false;

  @override
  int compareTo(SegmentModel other) => segment.$1.compareTo(other.segment.$1);
}
