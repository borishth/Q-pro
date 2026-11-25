import 'dart:io';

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

// An image question holding several photos still waiting to upload: the
// fill screen shows each one, counts them against the limit of five, and
// can take one back out of the upload queue.
final form = {
  'id': 'FRM-P',
  'title': 'Site Photos',
  'version': 1,
  'questions': [
    {'id': 'Q5', 'type': 'image', 'label': 'Site photos', 'required': true},
  ],
};

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;
  late List<File> files;

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          (_) async => null,
        );
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> openWithPhotos(WidgetTester tester, int photos) async {
    db = (await tester.runAsync(
      () => OutboxDatabase.openForTesting(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      ),
    ))!;
    OutboxDatabase.instance.setDatabaseForTesting(db);
    isOnline.value = false; // nothing tries to upload during the test
    OutboxSync.resetForTesting();
    OutboxSync.init(InfriveApi(FrappeClient('http://fake.invalid/')));

    files = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('photos-test');
      return [
        for (var i = 1; i <= photos; i++)
          await File('${dir.path}/p$i.jpg').writeAsBytes(const [1, 2, 3]),
      ];
    }))!;

    await tester.runAsync(() async {
      await OutboxDatabase.instance.cachePut('form:FRM-P', form);
      await OutboxDatabase.instance.insertDraft(
        localId: 'local-1',
        form: 'FRM-P',
        stage: 'STG-1',
        answers: const {},
        state: 'local',
      );
      for (final f in files) {
        await OutboxDatabase.instance.enqueuePhotoUpload(
          'local-1',
          'Q5',
          f.path,
        );
      }
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: const FormFillPage.resume(resumeLocalId: 'local-1'),
      ),
    );
    await settle(tester);
    await tester.tap(find.textContaining('Site photos', findRichText: true));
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

  testWidgets('waiting photos are listed, counted, and can be removed', (
    tester,
  ) async {
    await openWithPhotos(tester, 2);

    expect(find.text('2 / 5 photos'), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsNWidgets(2));
    expect(find.text('Camera'), findsOneWidget);
    expect(find.text('Gallery'), findsOneWidget);
    // Waiting photos count as an answer for progress.
    expect(find.text('1 of 1 answered'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_rounded).first);
    await settle(tester);
    await tester.tap(find.text('Remove'));
    await settle(tester);

    expect(find.text('1 / 5 photos'), findsOneWidget);
    final queued = await tester.runAsync(
      () => OutboxDatabase.instance.pendingUploadListsForDraft('local-1'),
    );
    expect(queued!['Q5'], [files[1].path]);
    expect(
      await tester.runAsync(() => files[0].exists()),
      isFalse,
      reason: 'the removed photo is deleted from the phone',
    );

    await close(tester);
  });

  testWidgets('Keep leaves the photo where it was', (tester) async {
    await openWithPhotos(tester, 1);

    await tester.tap(find.byIcon(Icons.close_rounded));
    await settle(tester);
    await tester.tap(find.text('Keep'));
    await settle(tester);

    expect(find.text('1 / 5 photos'), findsOneWidget);
    await close(tester);
  });

  testWidgets('at five photos the add buttons give way to the limit note', (
    tester,
  ) async {
    await openWithPhotos(tester, 5);

    expect(find.text('5 / 5 photos'), findsOneWidget);
    expect(find.text('Camera'), findsNothing);
    expect(find.text('Gallery'), findsNothing);
    expect(
      find.text('Photo limit reached. Remove one to add another.'),
      findsOneWidget,
    );

    await close(tester);
  });
}
