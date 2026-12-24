// My Stories shows a half-read Pick a Path story as one to keep going with,
// and opens it back in Pick a Path instead of the reader.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/models.dart';
import 'package:story_weaver_app/models/local/story_local.dart';
import 'package:story_weaver_app/pick_a_path_adventure_screen.dart';
import 'package:story_weaver_app/providers/story_provider.dart';
import 'package:story_weaver_app/saved_stories_screen.dart';
import 'package:story_weaver_app/services/api_service_manager.dart';
import 'package:story_weaver_app/services/interactive_story_service.dart';
import 'package:story_weaver_app/theme/age_band_theme.dart';

class _Stories extends StoryList {
  _Stories(this.stories);
  final List<StoryLocal> stories;
  int refreshes = 0;

  @override
  Future<List<StoryLocal>> build() async => stories;

  @override
  Future<void> refresh() async => refreshes++;
}

StoryLocal _adventure({required bool finished}) => StoryLocal()
  ..storyId = 'story_001'
  ..title = 'The Enchanted Adventure'
  ..theme = 'Magic'
  ..storyText = 'Opening scene in the golden forest.'
  ..isInteractive = true
  ..isCompleted = finished
  ..currentSegmentNumber = 2
  ..length = 'short'
  ..createdAt = DateTime(2026, 11, 2)
  ..charactersJson = jsonEncode([
    Character(id: 'c1', name: 'Mira', age: 7, role: 'Hero').toJson(),
  ]);

Future<_Stories> _pump(WidgetTester tester, StoryLocal story) async {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final stories = _Stories([story]);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [storyListProvider.overrideWith(() => stories)],
      child: MaterialApp(
        theme: ThemeData(extensions: [explorerTheme]),
        home: const SavedStoriesScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return stories;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // The story server is down: enough to see which screen opened.
    final client = MockClient((request) async {
      if (request.url.path.contains('/auth/anonymous')) {
        return http.Response(
            jsonEncode({'token': 'mock', 'user_id': 'u1'}), 200);
      }
      return http.Response('{}', 500);
    });
    InteractiveStoryService.setTestClient(client);
    ApiServiceManager.setTestClient(client);
  });

  tearDown(() {
    InteractiveStoryService.setTestClient(null);
    ApiServiceManager.setTestClient(null);
  });

  testWidgets('a half-read adventure is marked to keep going', (tester) async {
    await _pump(tester, _adventure(finished: false));

    expect(find.text('The Enchanted Adventure'), findsOneWidget);
    expect(find.text('Keep going'), findsOneWidget);
  });

  testWidgets('a finished adventure is not', (tester) async {
    await _pump(tester, _adventure(finished: true));

    expect(find.text('Keep going'), findsNothing);
  });

  testWidgets('tapping a half-read adventure opens it in Pick a Path',
      (tester) async {
    final stories = await _pump(tester, _adventure(finished: false));

    await tester.tap(find.text('The Enchanted Adventure'));
    await tester.pumpAndSettle();

    final screen = tester.widget<PickAPathAdventureScreen>(
      find.byType(PickAPathAdventureScreen),
    );
    expect(screen.existingStoryId, 'story_001');
    expect(screen.character.name, 'Mira');
    expect(screen.character.age, 7);
    expect(screen.length, 'short');

    // Coming back shows the story as it is now.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(stories.refreshes, 1);
  });
}
