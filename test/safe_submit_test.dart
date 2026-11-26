// Phase 3 (no backend changes): a submit whose reply was lost is never
// sent twice, a 417 is checked before it's believed, and the server is
// re-read before every send.

import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/models/permissions.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/core/storage/submission_submitter.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/history_row.dart';
import 'package:q_pro/features/forms/models/submission_detail.dart';
import 'package:q_pro/features/forms/models/transition.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _me = 'ravi@site.com';

/// One submission and its workflow, as the backend runs it: Submit is
/// offered while it can be done, every action adds a history row naming
/// who did it, and a refused submit changes nothing.
class _Workflow extends InfriveApi {
  _Workflow() : super(FrappeClient('http://fake.invalid/'));

  String status = 'Draft';
  final history = <HistoryRow>[];
  int submits = 0;

  /// The state a submit leads to still allows edits and offers Submit
  /// again — where a repeat would move the form on a second time.
  bool editableAfterSubmit = false;

  /// A draft whose workflow hasn't started yet lists no actions.
  bool workflowStarted = true;

  bool loseReply = false;
  bool badGatewayAfterApplying = false;
  bool unreachable = false;
  Object? refusal;

  /// The next read returns how things were before the last submit (a
  /// stale read), so only the check after a refusal can see the truth.
  SubmissionDetail? staleNextRead;

  bool get _editable =>
      status == 'Draft' ||
      status == 'Rework Required' ||
      (editableAfterSubmit && status == 'Submitted');

  SubmissionDetail _detail() => SubmissionDetail(
    name: 'SUB-1',
    status: status,
    project: 'P',
    stage: 'S',
    form: const FormPayload(id: 'F', title: '', version: 1, questions: []),
    answers: const {},
    editable: _editable,
    permissions: Permissions.none,
    transitions: [
      if (_editable && workflowStarted)
        const Transition(
          action: 'Submit',
          permissionAction: 'submit',
          requiresComment: false,
        ),
    ],
    history: List.of(history),
  );

  @override
  Future<SubmissionDetail> getSubmission(String name) async {
    if (unreachable) throw NetworkException('No internet connection');
    final stale = staleNextRead;
    staleNextRead = null;
    return stale ?? _detail();
  }

  @override
  Future<SubmissionDetail> submit(
    String submission, {
    Map<String, dynamic>? answers,
    String? comment,
  }) async {
    if (unreachable) throw NetworkException('No internet connection');
    if (refusal != null) throw refusal!;
    if (!_editable) {
      throw ValidationException(
        'Submission SUB-1 is $status and can no longer be edited',
      );
    }
    submits++;
    status = status == 'Submitted' ? 'In Review' : 'Submitted';
    history.add(HistoryRow(action: 'Submit', by: _me, time: 'now'));
    if (loseReply) {
      loseReply = false;
      throw NetworkException('The server took too long to respond');
    }
    if (badGatewayAfterApplying) {
      badGatewayAfterApplying = false;
      throw ApiException('Bad Gateway', 502);
    }
    return _detail();
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;
  late _Workflow server;
  final outbox = OutboxDatabase.instance;

  setUp(() async {
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    outbox.setDatabaseForTesting(db);
    await outbox.setOwner(_me);
    isOnline.value = true;
    server = _Workflow();
    OutboxSync.resetForTesting();
    OutboxSync.init(server);
  });

  tearDown(() async {
    outbox.setDatabaseForTesting(null);
    await db.close();
  });

  Future<void> queueSubmit() async {
    await outbox.insertDraft(
      localId: 'd1',
      serverName: 'SUB-1',
      form: 'F',
      answers: const {'q': 'x'},
      state: 'syncing',
    );
    await outbox.enqueueIfAbsent('submit', 'd1');
  }

  Future<Map<String, dynamic>> draft() async => (await outbox.getDraft('d1'))!;

  group('a submit whose reply was lost', () {
    test('is recognised and never sent again', () async {
      await queueSubmit();
      server.loseReply = true;

      await OutboxSync.instance.drainForTesting(); // submitted, reply lost
      expect((await draft())['state'], isNot(OutboxDatabase.syncedState));
      await OutboxSync.instance.drainForTesting(); // checks before resending

      expect(server.submits, 1);
      final d = await draft();
      expect(d['state'], OutboxDatabase.syncedState);
      expect(d['error'], isNull);
      expect(d['submit_sent_at'], isNull);
      expect(await outbox.jobsForDraft('d1'), isEmpty);
    });

    test('is recognised after the app was killed in between', () async {
      await queueSubmit();
      server.loseReply = true;
      await OutboxSync.instance.drainForTesting();

      OutboxSync.resetForTesting();
      OutboxSync.init(server);
      await OutboxSync.instance.drainForTesting();

      expect(server.submits, 1);
      expect((await draft())['state'], OutboxDatabase.syncedState);
    });

    test('is not repeated where the workflow still allows edits', () async {
      // The dangerous case: the server would accept a second submit and
      // move the form on again. Only the history shows it already went.
      server.editableAfterSubmit = true;
      await queueSubmit();
      server.loseReply = true;

      await OutboxSync.instance.drainForTesting();
      await OutboxSync.instance.drainForTesting();

      expect(server.submits, 1);
      expect(server.status, 'Submitted', reason: 'moved on exactly once');
      expect((await draft())['state'], OutboxDatabase.syncedState);
    });

    test('behind a 502 after the server did it is recognised too', () async {
      await queueSubmit();
      server.badGatewayAfterApplying = true;

      await OutboxSync.instance.drainForTesting();
      await OutboxSync.instance.drainForTesting();

      expect(server.submits, 1);
      expect((await draft())['state'], OutboxDatabase.syncedState);
    });
  });

  group('a 417', () {
    test('is checked against the server before being believed', () async {
      // The read before the send is stale (shows Draft), so the submit is
      // sent and refused as a repeat — the check after shows it happened.
      await queueSubmit();
      server.loseReply = true;
      await OutboxSync.instance.drainForTesting();
      server.staleNextRead = SubmissionDetail(
        name: 'SUB-1',
        status: 'Draft',
        project: 'P',
        stage: 'S',
        form: const FormPayload(id: 'F', title: '', version: 1, questions: []),
        answers: const {},
        editable: true,
        permissions: Permissions.none,
        transitions: const [
          Transition(
            action: 'Submit',
            permissionAction: 'submit',
            requiresComment: false,
          ),
        ],
        history: const [],
      );

      await OutboxSync.instance.drainForTesting();

      expect(server.submits, 1);
      expect(
        (await draft())['state'],
        OutboxDatabase.syncedState,
        reason: 'not "Needs attention"',
      );
    });

    test('that is a real refusal needs attention, with the reason', () async {
      await queueSubmit();
      server.refusal = ValidationException(
        'Required questions not answered: Q4',
      );

      await OutboxSync.instance.drainForTesting();

      final d = await draft();
      expect(d['state'], OutboxDatabase.attentionState);
      expect(d['error'], contains('Q4'));
      expect(d['submit_sent_at'], isNull);
      expect(server.history, isEmpty);

      server.refusal = null;
      await outbox.retryDraft('d1');
      await OutboxSync.instance.drainForTesting();
      expect(server.submits, 1);
      expect((await draft())['state'], OutboxDatabase.syncedState);
    });
  });

  group('the server is re-read before every send', () {
    test('a form already moved on elsewhere is not sent', () async {
      server.status = 'Approved';
      server.history.add(
        const HistoryRow(action: 'Approve', by: 'boss@site.com', time: 't'),
      );
      await queueSubmit();

      await OutboxSync.instance.drainForTesting();

      expect(server.submits, 0);
      final d = await draft();
      expect(d['state'], OutboxDatabase.attentionState);
      expect(d['error'], contains('Approved'));
    });

    test("someone else's action since is not taken for this submit", () async {
      await queueSubmit();
      // A send went out but never arrived; meanwhile someone else acted.
      await outbox.markSubmitSent('d1', baseHistory: 0);
      server.status = 'Rework Required';
      server.history.add(
        const HistoryRow(action: 'Send back', by: 'boss@site.com', time: 't'),
      );

      await OutboxSync.instance.drainForTesting();

      expect(server.submits, 1, reason: 'still eligible, so sent for real');
      expect((await draft())['state'], OutboxDatabase.syncedState);
    });

    test('no connection for the check means nothing is sent', () async {
      await queueSubmit();
      server.unreachable = true;

      await OutboxSync.instance.drainForTesting();

      expect(server.submits, 0);
      expect((await draft())['state'], isNot(OutboxDatabase.attentionState));
      expect((await outbox.jobsForDraft('d1')).single['attempts'], 1);
    });

    test('a returned (Rework Required) form is submitted normally', () async {
      server.status = 'Rework Required';
      await queueSubmit();
      await OutboxSync.instance.drainForTesting();
      expect(server.submits, 1);
      expect((await draft())['state'], OutboxDatabase.syncedState);
    });

    test('a draft whose workflow has not started yet still submits', () async {
      server.workflowStarted = false;
      await queueSubmit();
      await OutboxSync.instance.drainForTesting();
      expect(server.submits, 1);
    });
  });

  test('the form screen uses the same checks', () async {
    // What FormFillPage.submit() does on its direct path.
    await outbox.insertDraft(
      localId: 'd1',
      serverName: 'SUB-1',
      form: 'F',
      answers: const {'q': 'x'},
      state: 'syncing',
    );
    final submitter = SubmissionSubmitter(server);
    server.loseReply = true;
    await expectLater(
      submitter.submit(await draft(), answers: const {'q': 'x'}),
      throwsA(isA<NetworkException>()),
    );

    final again = await submitter.submit(
      await draft(),
      answers: const {'q': 'x'},
    );
    expect(again.alreadyDone, isTrue);
    expect(server.submits, 1);
  });
}
