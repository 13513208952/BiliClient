import 'package:PiliPlus/models/model_video.dart';
import 'package:PiliPlus/nostalgia/filters/uploader_filter.dart';
import 'package:PiliPlus/services/title_filter.dart';

abstract final class NostalgiaFilters {
  static final titles = TitleFilter('nostalgiaTitleFilter');

  static bool blocks(BaseVideoItemModel video) =>
      titles.pattern?.hasMatch(video.title) == true ||
      NostalgiaUploaderFilter.blocks(video.owner);
}
