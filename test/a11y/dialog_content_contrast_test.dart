// The app theme gives AlertDialog content a dark ink, for the light default
// dialog. A dialog that paints its own dark background must therefore colour
// its content itself. These pump real dialogs and measure what they resolve to.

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

Color _effectiveColor(WidgetTester tester, Finder text) {
  final widget = tester.widget<Text>(text);
  final inherited = DefaultTextStyle.of(tester.element(text)).style;
  return inherited.merge(widget.style).color!;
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
      expect(background.computeLuminance(), greaterThan(0.5));
      expect(
        _contrast(_effectiveColor(tester, text), background),
        greaterThanOrEqualTo(4.5),
      );
    });
  }
}
