import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/models/local/story_local.dart';
import 'package:story_weaver_app/services/offline_story_service.dart';
import 'package:story_weaver_app/services/reading_progress_service.dart';
import 'package:story_weaver_app/story_result_screen.dart';

class _StoryService extends Fake implements OfflineStoryService {
  @override
  Future<void> saveStory(StoryLocal story) async {}

  @override
  Future<StoryLocal?> getStory(String storyId) async => null;
}

/// Reaching the end of a story counts it, once, for the child reading.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> pumpStory(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: StoryResultScreen(
            title: 'The Brass Key',
            storyText: 'First page words.\n\nSecond page words.',
            pages: const ['First page words.', 'Second page words.'],
            characterName: 'Mira',
            characterAge: 8,
            storyId: 'saved-1',
            trackStoryCreation: false,
            trackAnalytics: false,
            offlineService: _StoryService(),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> readToTheEnd(WidgetTester tester) async {
    for (var turn = 0; turn < 5; turn++) {
      if (find.textContaining('Tell Me Another').evaluate().isNotEmpty) return;
      await tester.tap(find.byTooltip('Next page').last, warnIfMissed: false);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
  }

  Future<int> finished(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    final prefs = await SharedPreferences.getInstance();
    final kept =
        prefs.getStringList('${ReadingProgressService.keyPrefix}family');
    return kept?.length ?? 0;
  }

  testWidgets('opening a story does not count it', (tester) async {
    await pumpStory(tester);

    expect(await finished(tester), 0);
  });

  testWidgets('reading to the last page counts it', (tester) async {
    await pumpStory(tester);
    await readToTheEnd(tester);

    expect(await finished(tester), 1);
  });

  testWidgets('reading the same story again does not count twice',
      (tester) async {
    await pumpStory(tester);
    await readToTheEnd(tester);
    await tester.pumpWidget(const SizedBox());
    await pumpStory(tester);
    await readToTheEnd(tester);

    expect(await finished(tester), 1);
  });
}
