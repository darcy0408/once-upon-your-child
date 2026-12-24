// The web library store (the browser build has no database, so stories live in
// SharedPreferences). Imported directly because the test VM would otherwise
// pick the native store.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/services/offline_story_service_stub.dart';

Future<void> _savePage(
  OfflineStoryService service, {
  required int page,
  required String text,
  bool completed = false,
}) =>
    service.saveInteractiveProgressFields(
      storyId: 'story_001',
      title: 'The Enchanted Adventure',
      theme: 'Magic',
      tone: 'whimsical',
      length: 'short',
      currentSegmentNumber: page,
      isCompleted: completed,
      createdAt: DateTime(2026, 11, 2),
      storyText: text,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a half-read Pick a Path story keeps its text and its place', () async {
    final service = OfflineStoryService(null);
    await _savePage(service, page: 1, text: 'Page one.');
    await _savePage(service, page: 2, text: 'Page one.\n\nPage two.');

    final stories = await service.getAllStories();
    expect(stories, hasLength(1), reason: 'one story, saved twice');
    final story = stories.single;
    expect(story.storyText, 'Page one.\n\nPage two.');
    expect(story.currentSegmentNumber, 2);
    expect(story.length, 'short');
    expect(story.isCompleted, isFalse);
  });

  test('finishing it marks it finished', () async {
    final service = OfflineStoryService(null);
    await _savePage(service, page: 1, text: 'Page one.');
    await _savePage(service,
        page: 2, text: 'Page one.\n\nThe end.', completed: true);

    final story = (await service.getAllStories()).single;
    expect(story.isCompleted, isTrue);
    expect(story.storyText, contains('The end.'));
  });

  test('a later page does not undo a favorite', () async {
    final service = OfflineStoryService(null);
    await _savePage(service, page: 1, text: 'Page one.');
    await service.toggleFavorite('story_001');

    await _savePage(service, page: 2, text: 'Page one.\n\nPage two.');

    expect((await service.getAllStories()).single.isFavorite, isTrue);
  });

  test('a save with no text does not blank what was already there', () async {
    final service = OfflineStoryService(null);
    await _savePage(service, page: 1, text: 'Page one.');

    await _savePage(service, page: 1, text: '');

    expect((await service.getAllStories()).single.storyText, 'Page one.');
  });
}
