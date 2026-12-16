import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/theme.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/features/sound/sound_sheet.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  testWidgets('a sound can come from a recording, a file or a video', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildPeelTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSoundSheet(context, clipLengthMs: 4000),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Record'), findsOneWidget);
    expect(find.text('Audio file'), findsOneWidget);
    expect(find.text('From a video'), findsOneWidget);
  });
}
