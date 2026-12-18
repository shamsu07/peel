import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:peel/core/design/typography.dart';
import 'package:peel/core/updates.dart';
import 'package:peel/features/home/home_header.dart';

void main() {
  setUpAll(() => PeelType.useBrandFonts = false);

  Future<void> pump(
    WidgetTester tester, {
    AvailableUpdate? update,
    double width = 393,
    double text = 1,
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = Size(width, 400);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [updateProvider.overrideWith((_) async => update)],
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(text)),
            child: child!,
          ),
          home: const Scaffold(
            body: Padding(padding: EdgeInsets.all(16), child: HomeHeader()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final update = AvailableUpdate(
    version: '1.2.1',
    url: Uri.parse('https://www.peelsticker.fun/download/peel.apk'),
  );

  testWidgets('a newer version shows Update beside Settings', (tester) async {
    await pump(tester, update: update);
    expect(find.text('Update'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Peel 1.2.1 is ready. Update'),
      findsOneWidget,
    );
    expect(
      tester.getRect(find.text('Update')).right,
      lessThan(tester.getRect(find.byTooltip('Settings')).left),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text on a small phone keeps it as an icon', (
    tester,
  ) async {
    await pump(tester, update: update, width: 320, text: 2);
    expect(find.byTooltip('Update Peel'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Peel 1.2.1 is ready. Update'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('up to date shows nothing', (tester) async {
    await pump(tester);
    expect(find.text('Update'), findsNothing);
    expect(find.byTooltip('Update Peel'), findsNothing);
  });
}
