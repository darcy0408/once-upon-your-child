import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/models/local/story_local.dart';
import 'package:story_weaver_app/models/wizard_data.dart';
import 'package:story_weaver_app/services/offline_story_service.dart';
import 'package:story_weaver_app/services/story_sequel_store.dart';
import 'package:story_weaver_app/story_result_screen.dart';

class _RecordingStoryService extends Fake implements OfflineStoryService {
  final List<StoryLocal> saved = [];

  @override
  Future<void> saveStory(StoryLocal story) async {
    if (story.storyId.isEmpty) story.storyId = 'local-${saved.length + 1}';
    saved.add(story);
  }

  @override
  Future<StoryLocal?> getStory(String storyId) async => null;
}

WizardData _wizard({String? scenario}) => WizardData()
  ..characterName = 'Mira'
  ..characterAge = 8
  ..selectedArchetypeId = 'explorer'
  ..selectedScenario = scenario;

final _nextButton = find.byWidgetPredicate(
  (w) => w is Text && (w.data == 'What happens next?' || w.data == 'What next?'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // "What happens next?" is earned by an 8-year-old's fourth finished story.
  Map<String, Object> finishedBefore(int count) => {
        'finished_stories_family': [
          for (var i = 0; i < count; i++) 'earlier-story-$i',
        ],
        'finished_stories_seeded_family': true,
      };

  setUp(() => SharedPreferences.setMockInitialValues(finishedBefore(3)));

  Future<_RecordingStoryService> pumpStory(
    WidgetTester tester, {
    WizardData? wizardData,
    String? backendStoryId,
    String? storyId,
  }) async {
    final service = _RecordingStoryService();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: StoryResultScreen(
            title: 'The Brass Key',
            storyText: 'First page words.\n\nSecond page words.',
            pages: const ['First page words.', 'Second page words.'],
            characterName: 'Mira',
            characterAge: 8,
            storyId: storyId,
            wizardData: wizardData,
            backendStoryId: backendStoryId,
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

  Future<void> readToTheEnd(WidgetTester tester) async {
    for (var turn = 0; turn < 5; turn++) {
      if (find.textContaining('Tell Me Another').evaluate().isNotEmpty) return;
      await tester.tap(find.byTooltip('Next page').last, warnIfMissed: false);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }
  }

  testWidgets('a story just written offers "What happens next?" at the end',
      (tester) async {
    await pumpStory(
      tester,
      wizardData: _wizard(scenario: 'enchanted_forest'),
      backendStoryId: 'server-story-1',
    );
    expect(_nextButton, findsNothing, reason: 'not while still reading');

    await readToTheEnd(tester);

    expect(_nextButton, findsOneWidget);
  });

  testWidgets('the story that earns the button shows it marked new',
      (tester) async {
    await pumpStory(
      tester,
      wizardData: _wizard(scenario: 'enchanted_forest'),
      backendStoryId: 'server-story-1',
    );
    await readToTheEnd(tester);

    expect(_nextButton, findsOneWidget);
    expect(find.byKey(const ValueKey('new_reveal_tag')), findsOneWidget);
  });

  testWidgets('no button until enough stories have been finished',
      (tester) async {
    SharedPreferences.setMockInitialValues(finishedBefore(2));
    await pumpStory(
      tester,
      wizardData: _wizard(scenario: 'enchanted_forest'),
      backendStoryId: 'server-story-1',
    );
    await readToTheEnd(tester);

    expect(_nextButton, findsNothing);
  });

  testWidgets('with the parent switch on the button is there from the start',
      (tester) async {
    SharedPreferences.setMockInitialValues({'reveal_show_everything': true});
    await pumpStory(
      tester,
      wizardData: _wizard(scenario: 'enchanted_forest'),
      backendStoryId: 'server-story-1',
    );
    await readToTheEnd(tester);

    expect(_nextButton, findsOneWidget);
    expect(find.byKey(const ValueKey('new_reveal_tag')), findsNothing);
  });

  testWidgets('no button when the server did not keep the story',
      (tester) async {
    await pumpStory(tester, wizardData: _wizard());
    await readToTheEnd(tester);

    expect(_nextButton, findsNothing);
  });

  testWidgets('superhero stories carry on through their saga instead',
      (tester) async {
    await pumpStory(
      tester,
      wizardData: _wizard(scenario: 'superhero'),
      backendStoryId: 'server-story-1',
    );
    await readToTheEnd(tester);

    expect(_nextButton, findsNothing);
  });

  testWidgets('saving a new story keeps what a later sequel needs',
      (tester) async {
    final service = await pumpStory(
      tester,
      wizardData: _wizard(scenario: 'enchanted_forest'),
      backendStoryId: 'server-story-1',
    );

    final localId = service.saved.single.identifier;
    final kept = await const StorySequelStore().load(localId);

    expect(kept, isNotNull);
    expect(kept!.backendStoryId, 'server-story-1');
    expect(kept.wizardData.characterName, 'Mira');
    expect(kept.wizardData.selectedScenario, 'enchanted_forest');
  });

  testWidgets('a saved story re-opened later still offers the button',
      (tester) async {
    await const StorySequelStore().save(
      localStoryId: 'saved-7',
      backendStoryId: 'server-story-7',
      wizardData: _wizard(scenario: 'enchanted_forest'),
    );

    await pumpStory(tester, storyId: 'saved-7');
    await readToTheEnd(tester);

    expect(_nextButton, findsOneWidget);
  });

  testWidgets('an older saved story with nothing kept has no button',
      (tester) async {
    await pumpStory(tester, storyId: 'saved-old');
    await readToTheEnd(tester);

    expect(_nextButton, findsNothing);
  });
}
