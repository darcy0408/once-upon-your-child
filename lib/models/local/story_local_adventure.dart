import 'story_local.dart';

/// How the library treats a saved Pick a Path story.
extension StoryLocalAdventure on StoryLocal {
  /// A Pick a Path story the reader stopped part-way through.
  ///
  /// Records saved before the library kept Pick a Path text have no text and,
  /// on the web, no finished flag either; the server knows the truth, so they
  /// are treated as unfinished and sorted out when opened.
  bool get isUnfinishedAdventure =>
      isInteractive &&
      !isCompleted &&
      (currentSegmentNumber != null || storyText.trim().isEmpty);

  /// Opens in Pick a Path instead of the reader: an unfinished story carries
  /// on from where it stopped, and a finished one saved without its text has
  /// the text fetched again.
  bool get opensInPickAPath =>
      isUnfinishedAdventure || (isInteractive && storyText.trim().isEmpty);
}
