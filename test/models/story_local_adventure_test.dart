import 'package:flutter_test/flutter_test.dart';
import 'package:story_weaver_app/models/local/story_local.dart';
import 'package:story_weaver_app/models/local/story_local_adventure.dart';

StoryLocal _story({
  bool interactive = true,
  bool completed = false,
  int? segment,
  String text = '',
}) =>
    StoryLocal()
      ..storyId = 's1'
      ..title = 'A story'
      ..theme = 'Magic'
      ..createdAt = DateTime(2026, 11, 2)
      ..isInteractive = interactive
      ..isCompleted = completed
      ..currentSegmentNumber = segment
      ..storyText = text;

void main() {
  test('a Pick a Path story stopped part-way is unfinished', () {
    final story = _story(segment: 2, text: 'Page one.\n\nPage two.');
    expect(story.isUnfinishedAdventure, isTrue);
    expect(story.opensInPickAPath, isTrue);
  });

  test('a finished Pick a Path story opens in the reader', () {
    final story = _story(completed: true, segment: 3, text: 'The whole thing.');
    expect(story.isUnfinishedAdventure, isFalse);
    expect(story.opensInPickAPath, isFalse);
  });

  test('an ordinary story is never treated as an adventure', () {
    final story = _story(interactive: false, text: 'Once upon a time.');
    expect(story.isUnfinishedAdventure, isFalse);
    expect(story.opensInPickAPath, isFalse);
  });

  test('an older record saved with no text is sorted out by Pick a Path', () {
    // Saved before the library kept Pick a Path text: empty either way.
    expect(_story().opensInPickAPath, isTrue);
    expect(_story(completed: true).opensInPickAPath, isTrue);
    expect(_story(completed: true).isUnfinishedAdventure, isFalse);
  });

  test('an interactive story saved whole by the reader stays in the reader',
      () {
    // No page number: it was never a Pick a Path progress record.
    final story = _story(text: 'A complete story.');
    expect(story.opensInPickAPath, isFalse);
  });
}
