import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/tokens.dart';
import 'package:peel/core/design/whatsapp_colors.dart';

/// WCAG 2.x contrast ratio between two opaque colours.
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('pack colour assignments stay stable across app starts', () {
    expect(PeelPairs.forKey('peel_still_1'), PeelPairs.butter);
    expect(PeelPairs.forKey('peel_moving_b12'), PeelPairs.mint);
    expect(PeelPairs.forKey('peel_still_p1797601688000000'), PeelPairs.sky);
    expect(
      PeelPairs.forKey('peel_moving_p1797601688000010'),
      PeelPairs.bubblegum,
    );
  });

  group('Text contrast meets WCAG AA', () {
    for (final pair in PeelPairs.all) {
      test('${pair.name} ink on ${pair.name} fill', () {
        expect(contrast(pair.ink, pair.fill), greaterThanOrEqualTo(4.5));
      });
    }

    test('NEW tag and WhatsApp action labels', () {
      expect(
        contrast(PeelColors.white, PeelColors.tagRed),
        greaterThanOrEqualTo(4.5),
      );
      expect(
        contrast(WhatsAppColors.onGreen, WhatsAppColors.green),
        greaterThanOrEqualTo(4.5),
      );
    });

    for (final dark in [false, true]) {
      group(dark ? 'dark' : 'light', () {
        setUp(() {
          final original = PeelColors.dark;
          addTearDown(() => PeelColors.dark = original);
          PeelColors.dark = dark;
        });

        test('muted labels and destructive actions on paper and sheets', () {
          for (final background in [PeelColors.paper, PeelColors.surface]) {
            expect(
              contrast(PeelColors.muted, background),
              greaterThanOrEqualTo(4.5),
            );
            expect(
              contrast(PeelColors.danger, background),
              greaterThanOrEqualTo(4.5),
            );
          }
          final theme = buildPeelTheme();
          expect(
            contrast(PeelColors.danger, PeelColors.closeFill),
            greaterThanOrEqualTo(4.5),
          );
          expect(theme.colorScheme.error, PeelColors.danger);
          expect(
            contrast(theme.colorScheme.onError, theme.colorScheme.error),
            greaterThanOrEqualTo(4.5),
          );
        });

        test('segment labels and primary buttons', () {
          expect(
            contrast(PeelColors.muted, PeelColors.track),
            greaterThanOrEqualTo(3),
          );
          expect(
            contrast(PeelColors.mutedStrong, PeelColors.track),
            greaterThanOrEqualTo(4.5),
          );
          expect(
            contrast(PeelColors.surface, PeelColors.ink),
            greaterThanOrEqualTo(4.5),
          );
        });

        test('large WhatsApp heading meets the 3:1 threshold', () {
          final heading = dark ? WhatsAppColors.green : WhatsAppColors.teal;
          expect(contrast(heading, PeelColors.paper), greaterThanOrEqualTo(3));
        });
      });
    }
  });
}
