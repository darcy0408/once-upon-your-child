import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/models/local/story_local.dart';
import 'package:story_weaver_app/services/offline_story_service.dart';
import 'package:story_weaver_app/story_result_screen.dart';
import 'package:story_weaver_app/widgets/golden_ticket_animation.dart';

class _RecordingStoryService extends Fake implements OfflineStoryService {
  final List<StoryLocal> saved = [];

  @override
  Future<void> saveStory(StoryLocal story) async {
    if (story.storyId.isEmpty) story.storyId = 'local-${saved.length + 1}';
    saved.add(story);
  }

  @override
  Future<StoryLocal?> getStory(String storyId) async {
    for (final s in saved) {
      if (s.storyId == storyId) return s;
    }
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<_RecordingStoryService> pumpStory(
    WidgetTester tester, {
    required int age,
    String? storyId,
  }) async {
    final service = _RecordingStoryService();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: StoryResultScreen(
            title: 'The Lantern Hill',
            storyText: 'Mira climbed the hill. The lantern was still lit.',
            characterName: 'Mira',
            characterAge: age,
            storyId: storyId,
            trackStoryCreation: false,
            trackAnalytics: false,
            offlineService: service,
          ),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return service;
  }

  testWidgets('a new story for an 8-year-old is saved without a pop-up',
      (tester) async {
    final service = await pumpStory(tester, age: 8);

    expect(service.saved, hasLength(1));
    expect(service.saved.single.title, 'The Lantern Hill');
    expect(find.byType(GoldenTicketAnimation), findsNothing);
  });

  testWidgets('a new story for a teen is saved without a pop-up',
      (tester) async {
    final service = await pumpStory(tester, age: 15);

    expect(service.saved, hasLength(1));
    expect(find.byType(GoldenTicketAnimation), findsNothing);
  });

  testWidgets('re-opening a saved story does not save it a second time',
      (tester) async {
    final service = await pumpStory(tester, age: 8, storyId: 'already-saved');

    expect(service.saved, isEmpty);
  });
}
