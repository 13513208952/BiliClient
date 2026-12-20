import 'dart:async';
import 'package:PiliPlus/models/video/visit.dart';
import 'package:PiliPlus/nostalgia/engine/profile.dart' show dislikeFlag;
import 'package:PiliPlus/nostalgia/storage/av_list.dart';

class NostalgiaVisit implements VideoVisit {
  NostalgiaVisit(this.aid, this.bvid, this.duration, this._hideAv);
  final void Function(int) _hideAv;
  final int aid;
  @override
  final String bvid;
  final int duration;
  @override
  void action(VisitAction action, bool enabled) {
    final flag = switch (action) {
      VisitAction.like => 2,
      VisitAction.coin => 4,
      VisitAction.dislike => dislikeFlag,
      VisitAction.favorite => 8,
    };
    if (action == VisitAction.dislike && enabled) _hideAv(aid);
    unawaited(
      NostalgiaListService.feedback(
        aid,
        set: enabled ? flag : 0,
        clear: enabled ? 0 : flag,
      ),
    );
  }

  @override
  void tags(List<String> names) =>
      unawaited(NostalgiaListService.feedback(aid, tags: names));
  @override
  void watched(int seconds) {
    final score = duration > 0 && seconds >= duration * .8
        ? 16
        : seconds >= 15
        ? 64
        : seconds < 4
        ? 128
        : 0;
    unawaited(
      NostalgiaListService.feedback(
        aid,
        set: score,
        clear: (16 | 64 | 128) ^ score,
      ),
    );
  }
}
