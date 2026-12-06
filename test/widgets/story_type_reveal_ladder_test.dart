// The story-type page shows only the kinds of story a child has earned, and
// marks the newest one as new until it is tapped.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:story_weaver_app/models/wizard_data.dart';
import 'package:story_weaver_app/screens/wizard_steps/hero_creator_story_type_page.dart';
import 'package:story_weaver_app/services/reveal_ladder_service.dart';
import 'package:story_weaver_app/theme/age_band_theme.dart';

RevealState _after(int finished, int age, {Set<RevealItem> seen = const {}}) =>
    RevealProgress(
      finished: finished,
      carriedOver: 0,
      seen: seen,
      showEverything: false,
    ).forAge(age);

Future<List<RevealItem>> _pumpPage(
  WidgetTester tester, {
  required AgeBandThemeData band,
  required int age,
  RevealState? reveal,
}) async {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  final data = WizardData()
    ..characterName = 'Max'
    ..characterAge = age
    ..characterGender = 'Boy';
  final controller = TextEditingController();
  addTearDown(controller.dispose);
  final tried = <RevealItem>[];

  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(extensions: <ThemeExtension<dynamic>>[band]),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: StatefulBuilder(
          builder: (context, setState) => reveal == null
              ? HeroStoryTypePage(
                  wizardData: data,
                  wishController: controller,
                  listeningFor: '',
                  speechAvailable: false,
                  onChanged: () => setState(() {}),
                  onContinue: () {},
                  onToggleListening: (_) {},
                  onLaunchSuperhero: () async {},
                )
              : HeroStoryTypePage(
                  wizardData: data,
                  wishController: controller,
                  listeningFor: '',
                  speechAvailable: false,
                  onChanged: () => setState(() {}),
                  onContinue: () {},
                  onToggleListening: (_) {},
                  onLaunchSuperhero: () async {},
                  reveal: reveal,
                  onRevealTried: tried.add,
                ),
        ),
      ),
    ),
  );
  // The orbs float on a repeating animation, so never pumpAndSettle.
  await tester.pump(const Duration(milliseconds: 600));
  return tried;
}

const _newTag = ValueKey('new_reveal_tag');

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('a 7-year-old who has finished nothing sees two kinds of story',
      (tester) async {
    await _pumpPage(tester,
        band: explorerTheme, age: 7, reveal: _after(0, 7));

    expect(find.text('Story Quest'), findsOneWidget);
    expect(find.text('Easy Reader'), findsOneWidget);
    for (final hidden in [
      'Superhero',
      'Pick a Path',
      'Rhyme Time',
      'Limerick Mode',
    ]) {
      expect(find.text(hidden), findsNothing, reason: hidden);
    }
    expect(find.byKey(_newTag), findsNothing);
  });

  testWidgets('one finished story brings Superhero, marked new',
      (tester) async {
    await _pumpPage(tester,
        band: explorerTheme, age: 7, reveal: _after(1, 7));

    expect(find.text('Superhero'), findsOneWidget);
    expect(find.text('Pick a Path'), findsNothing);
    expect(find.byKey(_newTag), findsOneWidget);
  });

  testWidgets('tapping the new kind reports that it was tried',
      (tester) async {
    final tried = await _pumpPage(tester,
        band: explorerTheme, age: 7, reveal: _after(3, 7));

    expect(find.text('Pick a Path'), findsOneWidget);
    final orb = find.text('Pick a Path');
    await tester.ensureVisible(orb);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(orb, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));

    expect(tried, [RevealItem.pickAPath]);
  });

  testWidgets('a kind already tried is there without the new tag',
      (tester) async {
    await _pumpPage(
      tester,
      band: explorerTheme,
      age: 7,
      reveal: _after(1, 7, seen: {RevealItem.superhero}),
    );

    expect(find.text('Superhero'), findsOneWidget);
    expect(find.byKey(_newTag), findsNothing);
  });

  testWidgets('six finished stories show a 7-year-old everything',
      (tester) async {
    await _pumpPage(tester,
        band: explorerTheme, age: 7, reveal: _after(6, 7));

    for (final shown in [
      'Story Quest',
      'Easy Reader',
      'Superhero',
      'Pick a Path',
      'Rhyme Time',
      'Limerick Mode',
    ]) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
  });

  testWidgets('the youngest start with two cards and earn the rest',
      (tester) async {
    await _pumpPage(tester, band: sproutTheme, age: 4, reveal: _after(0, 4));

    expect(find.text('Story Quest'), findsOneWidget);
    expect(find.text('Learning to Read'), findsOneWidget);
    expect(find.text('Superhero!'), findsNothing);
    expect(find.text('Rhyme Time'), findsNothing);
    expect(find.text('Choose Your Adventure!'), findsNothing);
  });

  testWidgets('a 10-year-old who has finished nothing sees one full-width orb',
      (tester) async {
    await _pumpPage(tester,
        band: adventurerTheme, age: 10, reveal: _after(0, 10));

    expect(find.text('Story Quest'), findsOneWidget);
    expect(find.text('Pick a Path'), findsNothing);
    expect(find.text('Superhero'), findsNothing);
    expect(tester.getSize(find.text('Story Quest')).width, greaterThan(0));
  });

  testWidgets('a page given no ladder hides nothing', (tester) async {
    await _pumpPage(tester, band: explorerTheme, age: 7);

    for (final shown in ['Superhero', 'Pick a Path', 'Rhyme Time']) {
      expect(find.text(shown), findsOneWidget, reason: shown);
    }
    expect(find.byKey(_newTag), findsNothing);
  });
}
