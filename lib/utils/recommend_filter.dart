import 'package:PiliPlus/models/model_video.dart';
import 'package:PiliPlus/services/ai_filter.dart';
import 'package:PiliPlus/services/title_filter.dart';
import 'package:PiliPlus/utils/storage_pref.dart';

abstract final class RecommendFilter {
  static int minDurationForRcmd = Pref.minDurationForRcmd;
  static int minPlayForRcmd = Pref.minPlayForRcmd;
  static int minLikeRatioForRecommend = Pref.minLikeRatioForRecommend;
  static bool exemptFilterForFollowed = Pref.exemptFilterForFollowed;
  static bool applyFilterToRelatedVideos = Pref.applyFilterToRelatedVideos;
  static RegExp rcmdRegExp = RegExp(
    Pref.banWordForRecommend,
    caseSensitive: false,
  );
  static bool enableFilter = rcmdRegExp.pattern.isNotEmpty;

  static RegExp? _regular;
  static RegExp? _ai;
  static RegExp? _combined;

  // Only the home feed adds AI words. A trailing capture identifies the
  // matching branch without scanning the title again for the SQLite log.
  static String? homeTitle(BaseVideoItemModel item) {
    if (item.isFollowed && exemptFilterForFollowed) return null;
    final ai = AiFilter.titleWords ? TitleFilter.ai.pattern : null;
    if (ai == null) return filterTitle(item.title) ? 'regular' : null;
    if (!enableFilter) return ai.hasMatch(item.title) ? 'title' : null;
    if (_regular != rcmdRegExp || _ai != ai) {
      _combined = RegExp(
        '(?:${rcmdRegExp.pattern})|(?:${ai.pattern})()',
        caseSensitive: false,
      );
      _regular = rcmdRegExp;
      _ai = ai;
    }
    final match = _combined!.firstMatch(item.title);
    if (match == null) return null;
    return match[match.groupCount] == null ? 'regular' : 'title';
  }

  static bool filterHomeMetrics(BaseVideoItemModel item) =>
      !(item.isFollowed && exemptFilterForFollowed) && _metrics(item);

  static bool filterLikeRatio(int? like, int? view) {
    if (view != null) {
      return (view > -1 && view < minPlayForRcmd) ||
          (like != null &&
              like > -1 &&
              like * 100 < minLikeRatioForRecommend * view);
    }
    return false;
  }

  static bool filterTitle(String title) {
    return (enableFilter && rcmdRegExp.hasMatch(title));
  }

  static bool filterAll(BaseVideoItemModel item) =>
      _metrics(item) || filterTitle(item.title);

  static bool _metrics(BaseVideoItemModel videoItem) {
    return (videoItem.duration > 0 &&
            videoItem.duration < minDurationForRcmd) ||
        filterLikeRatio(videoItem.stat.like, videoItem.stat.view);
  }
}
