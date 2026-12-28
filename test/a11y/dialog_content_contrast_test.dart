// Dialogs and bottom sheets open on a dark surface with light ink, in every
// band. These pump real ones and measure what they resolve to.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:story_weaver_app/story_result_screen.dart';
import 'package:story_weaver_app/theme/age_band_theme.dart';
import 'package:story_weaver_app/theme/app_theme.dart';
import 'package:story_weaver_app/utils/paywall_gate.dart';
import 'package:story_weaver_app/widgets/bedtime_launch_sheet.dart';
import 'package:story_weaver_app/widgets/gift_code_redeem_dialog.dart';
import 'package:story_weaver_app/widgets/parental_gate_dialog.dart';

double _contrast(Color foreground, Color background) {
  final a = Color.alphaBlend(foreground, background).computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + 0.05) / (math.min(a, b) + 0.05);
}

Color _dialogBackground(WidgetTester tester) => tester
    .widget<Material>(find
        .descendant(of: find.byType(Dialog), matching: find.byType(Material))
        .first)
    .color!;

/// Every `Text` under [scope] must reach AA on [background].
void _expectReadable(WidgetTester tester, Finder scope, Color background) {
  final texts = find.descendant(
      of: scope, matching: find.byType(Text), matchRoot: true);
  expect(texts, findsWidgets);
  for (var i = 0; i < texts.evaluate().length; i++) {
    final text = texts.at(i);
    expect(
      _contrast(_effectiveColor(tester, text), background),
      greaterThanOrEqualTo(4.5),
      reason: '"${tester.widget<Text>(text).data}" on $background',
    );
  }
}

Color _effectiveColor(WidgetTester tester, Finder text) {
  final widget = tester.widget<Text>(text);
  final inherited = DefaultTextStyle.of(tester.element(text)).style;
  // Text with no colour anywhere up the tree is painted white by the engine.
  return inherited.merge(widget.style).color ?? const Color(0xFFFFFFFF);
}

Future<void> _open(
  WidgetTester tester,
  AgeBandThemeData band,
  void Function(BuildContext) open,
) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light(ageBand: band),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => open(context),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  final darkDialogs = <String, void Function(BuildContext)>{
    'gift code': showGiftCodeRedeemDialog,
    'bedtime settings': (context) =>
        showBedtimeLaunchSheet(context, childName: 'Sam', childAge: 7),
    'grown-up paywall gate': (context) => showPaywallGated<void>(
        context: context, showActualPaywall: () async {}),
    'parental gate': (context) => ParentalGateDialog.show(context),
  };

  for (final band
      in {'explorer': explorerTheme, 'creator': creatorTheme}.entries) {
    for (final dialog in darkDialogs.entries) {
      testWidgets('${dialog.key} content is readable (${band.key})',
          (tester) async {
        await _open(tester, band.value, dialog.value);

        final content =
            tester.widget<AlertDialog>(find.byType(AlertDialog)).content!;
        final texts = find.descendant(
            of: find.byWidget(content),
            matching: find.byType(Text),
            matchRoot: true);
        expect(texts, findsWidgets);

        final background = _dialogBackground(tester);
        for (var i = 0; i < texts.evaluate().length; i++) {
          final text = texts.at(i);
          expect(
            _contrast(_effectiveColor(tester, text), background),
            greaterThanOrEqualTo(4.5),
            reason: '"${tester.widget<Text>(text).data}" on $background',
          );
        }
      });
    }

    testWidgets('default dialog inks uncoloured content (${band.key})',
        (tester) async {
      await _open(
        tester,
        band.value,
        (context) => showDialog<void>(
          context: context,
          builder: (_) => const ColoringSettingsDialog(initialPageCount: 2),
        ),
      );

      final text = find.text('How many pages?');
      expect(tester.widget<Text>(text).style?.color, isNull);

      final background = _dialogBackground(tester);
      expect(background.computeLuminance(), lessThan(0.1));
      expect(
        _contrast(_effectiveColor(tester, text), background),
        greaterThanOrEqualTo(4.5),
      );
    });
  }

  final allBands = <AgeBandThemeData>[
    for (final band in AgeBand.values)
      for (final flavor in PaletteFlavor.values)
        themeForBand(band, flavor: flavor),
  ];

  testWidgets('dialog title, text and buttons are readable in every palette',
      (tester) async {
    for (final band in allBands) {
      await tester.pumpWidget(const SizedBox());
      await _open(
        tester,
        band,
        (context) => showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Title'),
            content: const Text('Body'),
            actions: [
              TextButton(onPressed: () {}, child: const Text('Cancel')),
              OutlinedButton(onPressed: () {}, child: const Text('Other')),
            ],
          ),
        ),
      );

      final background = _dialogBackground(tester);
      expect(background.computeLuminance(), lessThan(0.1));
      _expectReadable(tester, find.byType(AlertDialog), background);
    }
  });

  testWidgets('bottom sheets are dark and readable in every palette',
      (tester) async {
    for (final band in allBands) {
      await tester.pumpWidget(const SizedBox());
      await _open(
        tester,
        band,
        (context) => showModalBottomSheet<void>(
          context: context,
          builder: (context) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Plain text'),
              const ListTile(title: Text('Row'), subtitle: Text('Detail')),
              TextButton(onPressed: () {}, child: const Text('Close')),
            ],
          ),
        ),
      );

      final background = tester
          .widget<Material>(find
              .descendant(
                  of: find.byType(BottomSheet),
                  matching: find.byType(Material))
              .first)
          .color!;
      expect(background.computeLuminance(), lessThan(0.1));
      _expectReadable(tester, find.byType(BottomSheet), background);
    }
  });
}
