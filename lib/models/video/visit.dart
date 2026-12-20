enum VisitAction { like, coin, favorite, dislike }

abstract interface class VideoVisit {
  String get bvid;
  void action(VisitAction action, bool enabled);
  void tags(List<String> names);
  void watched(int seconds);
}
