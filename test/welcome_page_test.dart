import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/features/welcome/presentation/welcome_page.dart';

Future<void> pumpWelcome(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light,
      home: const WelcomePage(username: 'Rahul Sharma'),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> next(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('Next'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('four cards, each on its own topic, stepped through with Next', (
    tester,
  ) async {
    await pumpWelcome(tester);

    expect(find.text('Rahul Sharma'), findsOneWidget);
    expect(find.text('About Q-Pro'), findsOneWidget);
    expect(find.text('01 / 04', findRichText: true), findsOneWidget);

    await next(tester);
    expect(find.text('Inspect, document, approve'), findsOneWidget);

    await next(tester);
    expect(find.text('No signal? No problem'), findsOneWidget);

    await next(tester);
    expect(find.text('From site to sign-off'), findsOneWidget);
  });

  testWidgets('the last card swaps Next for Get started and hides Skip', (
    tester,
  ) async {
    await pumpWelcome(tester);
    expect(find.text('Skip'), findsOneWidget);
    expect(find.bySemanticsLabel('Get started'), findsNothing);

    for (var i = 0; i < 3; i++) {
      await next(tester);
    }

    expect(find.bySemanticsLabel('Get started'), findsOneWidget);
    expect(find.bySemanticsLabel('Next'), findsNothing);
    expect(find.text('Skip'), findsNothing);
  });

  testWidgets('the cards use the #CCD0CF container colour', (tester) async {
    await pumpWelcome(tester);
    final card = tester
        .widgetList<Container>(find.byType(Container))
        .map((c) => c.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.color == const Color(0xFFCCD0CF));
    expect(card, isNotEmpty);
  });

  testWidgets('tapping a dot jumps to that card', (tester) async {
    await pumpWelcome(tester);
    await tester.tap(find.bySemanticsLabel('Card 3 of 4'));
    await tester.pumpAndSettle();
    expect(find.text('No signal? No problem'), findsOneWidget);
  });
}
