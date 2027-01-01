import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:story_weaver_app/theme/age_band_theme.dart';
import 'package:story_weaver_app/theme/app_theme.dart';

/// WCAG 2.1 relative luminance.
double _luminance(Color c) {
  double channel(double s) =>
      s <= 0.03928 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4) as double;
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

double _contrast(Color a, Color b) {
  final l1 = _luminance(a);
  final l2 = _luminance(b);
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

void main() {
  const aaBodyText = 4.5;

  // SnackBars take their text colour from the theme, which is each band's
  // on-dark ink. The deep status fills exist so that ink stays readable.
  const deepFills = <String, Color>{
    'errorDeep': AppColors.errorDeep,
    'warningDeep': AppColors.warningDeep,
    'successDeep': AppColors.successDeep,
  };

  group('deep status fills carry light text', () {
    for (final band in AgeBand.values) {
      final ink = themeForBand(band).textOnDark;
      for (final fill in deepFills.entries) {
        test('${fill.key} under the ${band.name} ink clears WCAG AA', () {
          expect(_contrast(ink, fill.value), greaterThanOrEqualTo(aaBodyText));
        });
      }
    }

    test('the bright warning and success fills it replaced did fail', () {
      expect(_contrast(Colors.white, AppColors.warning), lessThan(aaBodyText));
      expect(_contrast(Colors.white, AppColors.success), lessThan(aaBodyText));
    });
  });

  test('the secondary button ink is readable on the darkest band surface', () {
    for (final band in AgeBand.values) {
      final surface = themeForBand(band).gradientStart;
      expect(
        _contrast(AppColors.gold, surface),
        greaterThanOrEqualTo(aaBodyText),
        reason: '${band.name} gradientStart',
      );
    }
  });
}
