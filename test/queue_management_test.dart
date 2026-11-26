// Phase 5 (no backend changes): what Save Draft and Submit leave for the
// queue is written in one go, a queued submit shows as "Submitting" — not
// as a form to fill again — and the last answer is on the phone before the
// app goes to the background.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:material_ui/material_ui.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/features/forms/models/form_summary.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:q_pro/features/forms/presentation/form_fill_page.dart';
import 'package:q_pro/features/projects/models/project.dart';
import 'package:q_pro/features/projects/project_forms.dart';
import 'package:q_pro/features/stages/models/hierarchy.dart';
import 'package:q_pro/features/stages/models/stage_dashboard.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  final outbox = OutboxDatabase.instance;

  group('the queue', () {
    late Database db;

    setUp(() async {
      db = await OutboxDatabase.openForTesting(
        databaseFactoryFfi,
        inMemoryDatabasePath,
      );
      outbox.setDatabaseForTesting(db);
      await outbox.setOwner('ravi@site.com');
    });

    tearDown(() async {
      outbox.setDatabaseForTesting(null);
      await db.close();
    });

    Future<List<String>> kinds(String id) async => [
      for (final j in await outbox.jobsForDraft(id)) '${j['kind']}',
    ];

    test('Submit leaves answers, save, photos and submit in one go', () async {
      await outbox.insertDraft(
        localId: 'd1',
        form: 'F',
        stage: 'S',
        answers: const {},
        state: OutboxDatabase.scratchState,
      );
      // A photo taken before anything was saved.
      await outbox.enqueuePhotoUpload('d1', 'photos', '/tmp/a.jpg');

      await outbox.queueDraft(
        'd1',
        answers: const {'q': 'x'},
        submit: true,
        submitPayload: const {'comment': 'Skipped: Q4'},
      );

      expect(await kinds('d1'), ['save', 'upload', 'submit']);
      final draft = (await outbox.getDraft('d1'))!;
      expect(draft['answers_json'], contains('"q":"x"'));
      expect(draft['state'], 'local', reason: 'off the scratch shelf');
      final submit = (await outbox.jobsForDraft('d1')).last;
      expect(submit['payload_json'], contains('Skipped: Q4'));
      expect(
        (await outbox.getAllDrafts()).single['local_id'],
        'd1',
        reason: 'listed on the Drafts screen',
      );
    });

    test('a failed write leaves nothing half done', () async {
      await outbox.insertDraft(
        localId: 'd1',
        form: 'F',
        answers: const {'q': 'old'},
        state: OutboxDatabase.scratchState,
      );
      // Something the transaction can't write: a cycle in the answers.
      final bad = <String, dynamic>{};
      bad['self'] = bad;

      await expectLater(
        outbox.queueDraft('d1', answers: bad, submit: true),
        throwsA(anything),
      );

      expect(await kinds('d1'), isEmpty);
      final draft = (await outbox.getDraft('d1'))!;
      expect(draft['answers_json'], contains('old'));
      expect(draft['state'], OutboxDatabase.scratchState);
    });

    test(
      'submitting again revives what failed instead of piling up jobs',
      () async {
        await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
        await outbox.queueDraft('d1', answers: const {}, submit: true);
        final submit = (await outbox.jobsForDraft('d1')).last;
        await outbox.markJobFailed(submit['id'] as int, 'Q4 required');
        await outbox.setDraftState('d1', OutboxDatabase.attentionState);

        await outbox.queueDraft('d1', answers: const {'q4': 'y'}, submit: true);

        expect(await kinds('d1'), ['save', 'submit']);
        expect(
          (await outbox.jobsForDraft('d1'))
              .every((j) => j['status'] == OutboxDatabase.pendingStatus),
          isTrue,
        );
        expect((await outbox.getDraft('d1'))!['state'], isNot('attention'));
      },
    );

    group('a queued submit', () {
      Future<void> draftWithSubmit(String id, {String stage = 'S'}) async {
        await outbox.insertDraft(
          localId: id,
          form: 'F',
          stage: stage,
          answers: const {'q': 'x'},
        );
        await outbox.queueDraft(id, answers: const {'q': 'x'}, submit: true);
      }

      test('is listed as submitting, not as in progress', () async {
        await draftWithSubmit('d1');
        expect(await outbox.submittingDraftsByFormStage(), {'S::F': 'd1'});
        expect(await outbox.inProgressDraftsByFormStage(), isEmpty);
      });

      test(
        'that failed is in progress (it needs the user), not submitting',
        () async {
          await draftWithSubmit('d1');
          final submit = (await outbox.jobsForDraft('d1')).last;
          await outbox.markJobFailed(submit['id'] as int, 'refused');
          await outbox.setDraftState('d1', OutboxDatabase.attentionState);

          expect(await outbox.submittingDraftsByFormStage(), isEmpty);
          expect(await outbox.inProgressDraftsByFormStage(), {'S::F': 'd1'});
        },
      );

      test('that went through is neither', () async {
        await draftWithSubmit('d1');
        await outbox.markDraftSubmitted('d1');
        expect(await outbox.submittingDraftsByFormStage(), isEmpty);
        expect(await outbox.inProgressDraftsByFormStage(), isEmpty);
      });

      test("of another user's draft isn't shown", () async {
        await draftWithSubmit('d1');
        await outbox.setOwner('other@site.com');
        expect(await outbox.submittingDraftsByFormStage(), isEmpty);
      });
    });
  });

  group('the project forms list', () {
    final project = Project.fromJson({
      'name': 'P',
      'project_name': 'Ring Road',
      'project_code': 'RR',
    });
    final node = StageNode.fromJson({
      'id': 'S',
      'name': 'Block A',
      'permissions': <String, dynamic>{'view': true},
    });
    Future<StageDashboard> stage(StageNode _) async => StageDashboard.fromJson({
      'id': 'S',
      'permissions': {
        'Form': {'view': true},
        'Form Submission': {'view': true, 'create': true},
      },
      'forms': [
        {'id': 'F', 'title': 'Pour check', 'status': 'Active'},
      ],
    });

    test(
      'shows a form whose submit is queued as on its way, not available',
      () async {
        final entries = await collectProjectForms(
          project: project,
          nodes: [node],
          loadStage: stage,
          // The server has never seen it: by its own account, available.
          loadLatest: (_, _) async => null,
          submittingDrafts: const {'S::F': 'd1'},
        );

        final e = entries.single;
        expect(e.isSubmitting, isTrue);
        expect(e.listStatus, FormListStatus.approval);
        expect(e.listStatus, isNot(FormListStatus.available));
      },
    );

    test('a draft being edited here still counts as in progress', () {
      final e = ProjectFormEntry(
        projectId: 'P',
        projectCode: 'RR',
        form: FormSummary.fromJson({'id': 'F', 'title': 'x'}),
        stageId: 'S',
        folders: const [],
        latest: const SubmissionRow(
          name: 'SUB-1',
          form: 'F',
          project: 'P',
          stage: 'S',
          status: 'Approved',
        ),
        canFill: true,
        canViewHistory: true,
        localDraftId: 'd2',
        submittingDraftId: 'd1',
      );
      expect(e.listStatus, FormListStatus.inProgress);
      expect(e.isSubmitting, isFalse);
    });
  });

  test('an outdated form is explained, not just "Unknown question(s)"', () {
    final msg = OutboxSync.explainRefusal('Unknown question(s): Q7, Q9');
    expect(msg, contains('changed on the server'));
    expect(msg, contains('Q7, Q9'));
    expect(OutboxSync.explainRefusal('Q4 is required'), 'Q4 is required');
  });

  group('the form screen', () {
    late Database db;

    final form = {
      'id': 'FRM-1',
      'title': 'Pour check',
      'version': 1,
      'questions': [
        {
          'id': 'Q1',
          'type': 'select',
          'label': 'Is the formwork clean?',
          'required': false,
          'options': ['Yes', 'No'],
          'rule': '',
        },
      ],
    };

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    testWidgets('has the last answer on the phone when the app is paused', (
      tester,
    ) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('com.llfbandit.record/messages'),
            (_) async => null,
          );
      db = (await tester.runAsync(
        () => OutboxDatabase.openForTesting(
          databaseFactoryFfi,
          inMemoryDatabasePath,
        ),
      ))!;
      outbox.setDatabaseForTesting(db);
      isOnline.value = false;
      OutboxSync.resetForTesting();
      OutboxSync.init(InfriveApi(FrappeClient('http://fake.invalid/')));
      await tester.runAsync(() => outbox.cachePut('form:FRM-1', form));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const FormFillPage(
            formId: 'FRM-1',
            stageId: 'S',
            formTitle: 'Pour check',
          ),
        ),
      );
      await settle(tester);

      await tester.tap(
        find.textContaining('Is the formwork clean?', findRichText: true),
      );
      await settle(tester);
      await tester.tap(find.text('No'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await settle(tester);

      final rows = await tester.runAsync(() => db.query('drafts'));
      expect(rows!.single['answers_json'], contains('"Q1":"No"'));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() async {
        await OutboxSync.instance.settled;
        outbox.setDatabaseForTesting(null);
        await db.close();
      });
      isOnline.value = true;
    });
  });
}
