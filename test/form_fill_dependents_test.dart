import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/features/forms/presentation/form_fill_page.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The fill screen with the backend's real shape: a Section Break row, a
// Select, and Remarks / Attachment rows whose `rule` says
// `depends_on:<code>~<allowed values>`.
Map<String, dynamic> q(
  String id,
  String label,
  String type, {
  String rule = '',
  List<String> options = const [],
}) => {
  'id': id,
  'type': type,
  'label': label,
  'required': false,
  'options': options,
  'rule': rule,
};

final form = {
  'id': 'FRM-00298',
  'title': 'Coarse Aggregate',
  'version': 1,
  'questions': [
    q('Q001', 'A. CHECK LIST OF COARSE AGGREGATE', 'section'),
    q(
      'Q010',
      'Is the coarse aggregate of hard variety?',
      'select',
      options: ['Compliance', 'Non-Compliance', 'Not Applicable'],
    ),
    q(
      'Q011',
      'Remarks',
      'textarea',
      rule: 'depends_on:Q010~Non-Compliance,Not Applicable',
    ),
    q('Q012', 'Size of aggregate (mm)', 'number'),
  ],
};

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  setUp(() async {
    // Voice dictation's recorder has no platform side in tests.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          (_) async => null,
        );
  });

  Future<void> openForm(WidgetTester tester) async {
    db = (await tester.runAsync(
      () => OutboxDatabase.openForTesting(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      ),
    ))!;
    OutboxDatabase.instance.setDatabaseForTesting(db);
    isOnline.value = false;
    OutboxSync.resetForTesting();
    OutboxSync.init(InfriveApi(FrappeClient('http://fake.invalid/')));
    await tester.runAsync(
      () => OutboxDatabase.instance.cachePut('form:FRM-00298', form),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const FormFillPage(
          formId: 'FRM-00298',
          stageId: 'STG-1',
          formTitle: 'Coarse Aggregate',
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await OutboxSync.instance.settled;
      OutboxDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });
    isOnline.value = true;
  }

  Finder label(String text) => find.textContaining(text, findRichText: true);

  testWidgets('Remarks shows inside the Select only for an allowed answer, '
      'and its answer is cleared when it hides', (tester) async {
    await openForm(tester);

    // Unanswered Select: Remarks hidden. The next real question is 02,
    // so Remarks never takes a number of its own.
    expect(label('Is the coarse aggregate'), findsOneWidget);
    expect(label('Remarks'), findsNothing);
    expect(find.text('02'), findsOneWidget);
    expect(label('Size of aggregate'), findsOneWidget);

    // Open the Select and pick an allowed value: Remarks appears in its card.
    await tester.tap(label('Is the coarse aggregate'));
    await settle(tester);
    await tester.tap(find.text('Non-Compliance'));
    await settle(tester);
    expect(label('Remarks'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('dependent-Q011')),
      findsOneWidget,
      reason: 'drawn as a dependent inside the Select card',
    );
    expect(find.text('03'), findsNothing, reason: 'Remarks is not numbered');

    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('dependent-Q011')),
        matching: find.byType(TextField),
      ),
      'Flaky particles found',
    );
    await settle(tester);

    // A value Remarks doesn't allow hides it again.
    await tester.tap(find.text('Compliance'));
    await settle(tester);
    expect(label('Remarks'), findsNothing);

    // Back to an allowed value: the old text was cleared, not kept.
    await tester.tap(find.text('Not Applicable'));
    await settle(tester);
    expect(label('Remarks'), findsOneWidget);
    expect(find.text('Flaky particles found'), findsNothing);

    // And the draft row on the device no longer holds it either. Read the
    // table itself: an unsaved fill is a scratch row, which the Drafts list
    // deliberately leaves out.
    final rows = await tester.runAsync(() => db.query('drafts'));
    expect(rows!.single['answers_json'], isNot(contains('Flaky')));

    await close(tester);
  });
}
