import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/features/forms/models/transition.dart';
import 'package:q_pro/features/forms/presentation/submission_detail_page.dart';

void main() {
  testWidgets('approve needs a star; shows its meaning; returns both', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const approve = Transition(
      action: 'Approve',
      permissionAction: 'approve',
      requiresComment: false,
    );
    TransitionInput? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  result = await askTransitionInput(context, approve),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.text('COMPLIANCE RATING'), findsOneWidget);
    expect(find.text('Tap a star to rate this submission.'), findsOneWidget);
    // No star yet: the Approve button does nothing.
    await tester.tap(find.bySemanticsLabel('Approve').last);
    await tester.pumpAndSettle();
    expect(find.text('COMPLIANCE RATING'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('4 stars'));
    await tester.pumpAndSettle();
    expect(find.text('High Quality Standards Verified'), findsOneWidget);
    expect(find.text('4/5'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '  Good pour  ');
    await tester.tap(find.bySemanticsLabel('Approve').last);
    await tester.pumpAndSettle();
    expect(result?.rating, 4);
    expect(result?.comment, 'Good pour');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a required comment holds the button until typed', (
    tester,
  ) async {
    const reject = Transition(
      action: 'Reject',
      permissionAction: 'reject',
      requiresComment: true,
    );
    TransitionInput? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async =>
                  result = await askTransitionInput(context, reject),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('COMPLIANCE RATING'), findsNothing);
    expect(find.text('Required'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Reject').last);
    await tester.pumpAndSettle();
    expect(find.text('COMMENT'), findsOneWidget); // still open

    await tester.enterText(find.byType(TextField), 'Cover is short');
    await tester.pump();
    await tester.tap(find.bySemanticsLabel('Reject').last);
    await tester.pumpAndSettle();
    expect(result?.comment, 'Cover is short');
    expect(result?.rating, isNull);
  });

  testWidgets('cancel and close return nothing', (tester) async {
    const approve = Transition(
      action: 'Approve',
      permissionAction: 'approve',
      requiresComment: false,
    );
    var calls = 0;
    TransitionInput? result = const TransitionInput();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await askTransitionInput(context, approve);
                calls++;
              },
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    for (final close in ['Cancel', 'Close']) {
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.bySemanticsLabel(close));
      await tester.pumpAndSettle();
    }
    expect(calls, 2);
    expect(result, isNull);
  });
}
