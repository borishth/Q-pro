// Phase 6 (no backend changes): someone else's change on the server is
// never silently overwritten. Answers are compared question by question
// against the server's answers when the draft was last in step with it.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/models/permissions.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/submission_detail.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:q_pro/features/forms/models/transition.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _me = 'ravi@site.com';

const _form = {
  'id': 'F',
  'questions': [
    {'id': 'site', 'type': 'text'},
    {'id': 'depth', 'type': 'number'},
    {'id': 'notes', 'type': 'textarea'},
  ],
};

/// One submission on the server. Answers are stored per question, the
/// way `_write_answers` does: numbers as decimals, a blank deletes.
class _Server extends InfriveApi {
  _Server() : super(FrappeClient('http://fake.invalid/'));

  Map<String, dynamic> answers = {};
  String status = 'Draft';

  /// The next saves: 'lose' (stored, reply lost) or 'fail' (never
  /// arrives).
  final saveFates = <String>[];
  final sent = <Map<String, dynamic>>[];
  int submits = 0;

  /// Someone editing the same submission on the web.
  void webEdit(Map<String, dynamic> changes) => _store(changes);

  void _store(Map<String, dynamic> changes) {
    for (final e in changes.entries) {
      if (e.value == null || e.value == '') {
        answers.remove(e.key);
      } else {
        answers[e.key] = e.key == 'depth'
            ? double.parse('${e.value}')
            : '${e.value}';
      }
    }
  }

  SubmissionDetail _detail(String name) => SubmissionDetail(
    name: name,
    status: status,
    project: 'P',
    stage: 'S',
    form: const FormPayload(id: 'F', title: '', version: 1, questions: []),
    answers: Map.of(answers),
    editable: status == 'Draft',
    permissions: Permissions.none,
    transitions: [
      if (status == 'Draft')
        const Transition(
          action: 'Submit',
          permissionAction: 'submit',
          requiresComment: false,
        ),
    ],
    history: const [],
  );

  @override
  Future<Map<String, dynamic>?> cachedFormJson(String form) async => _form;

  @override
  Future<SubmissionDetail> getSubmission(String name) async => _detail(name);

  @override
  Future<SubmissionDetail> saveSubmission({
    required String form,
    String? stage,
    String? submission,
    Map<String, dynamic>? answers,
    String? remarks,
    String? parentSubmission,
    String? clientUuid,
    String? expectedModified,
    bool force = false,
  }) async {
    final fate = saveFates.isEmpty ? 'ok' : saveFates.removeAt(0);
    if (fate == 'fail') throw NetworkException('No internet connection');
    sent.add(Map.of(answers ?? const {}));
    _store(answers ?? const {});
    if (fate == 'lose') throw NetworkException('The server took too long');
    return _detail(submission ?? 'SUB-1');
  }

  @override
  Future<SubmissionDetail> submit(
    String submission, {
    Map<String, dynamic>? answers,
    String? comment,
  }) async {
    sent.add(Map.of(answers ?? const {}));
    _store(answers ?? const {});
    status = 'Submitted';
    submits++;
    return _detail(submission);
  }

  @override
  Future<List<SubmissionRow>> getSubmissions({
    String? project,
    String? form,
    String? stage,
    String? status,
    int limit = 25,
    int start = 0,
  }) async => const [];
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;
  late _Server server;
  final outbox = OutboxDatabase.instance;

  setUp(() async {
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    outbox.setDatabaseForTesting(db);
    await outbox.setOwner(_me);
    isOnline.value = true;
    server = _Server();
    OutboxSync.resetForTesting();
    OutboxSync.init(server);
  });

  tearDown(() async {
    outbox.setDatabaseForTesting(null);
    await db.close();
  });

  /// A draft in step with the server at [base], then edited here to
  /// [mine], with a save (and optionally a submit) queued.
  Future<void> draft({
    required Map<String, dynamic> base,
    required Map<String, dynamic> mine,
    bool submit = false,
  }) async {
    server.answers = Map.of(base);
    await outbox.insertDraft(
      localId: 'd1',
      serverName: 'SUB-1',
      form: 'F',
      stage: 'S',
      answers: base,
      state: 'syncing',
    );
    await outbox.setServerSnapshot('d1', base);
    await outbox.queueDraft('d1', patch: mine, submit: submit);
  }

  Future<Map<String, dynamic>> local() async => Map<String, dynamic>.from(
    jsonDecode((await outbox.getDraft('d1'))!['answers_json'] as String) as Map,
  );

  const base = {'site': 'Block A', 'depth': 5.0, 'notes': 'ok'};

  test('with nothing changed on the server the save just goes', () async {
    await draft(base: base, mine: {'site': 'Block B'});
    await OutboxSync.instance.drainForTesting();

    expect(server.answers['site'], 'Block B');
    final d = (await outbox.getDraft('d1'))!;
    expect(d['state'], isNot(OutboxDatabase.conflictState));
    expect(
      jsonDecode(d['server_answers_json'] as String)['site'],
      'Block B',
      reason: 'the snapshot moves on with each save',
    );
  });

  test(
    "someone else's change to another question is kept, not overwritten",
    () async {
      await draft(base: base, mine: {'site': 'Block B'});
      server.webEdit({'notes': 'Rebar exposed at grid 4'});

      await OutboxSync.instance.drainForTesting();

      expect(server.answers['site'], 'Block B', reason: 'mine went through');
      expect(
        server.answers['notes'],
        'Rebar exposed at grid 4',
        reason: 'theirs was not put back to the old answer',
      );
      expect(
        (await local())['notes'],
        'Rebar exposed at grid 4',
        reason: 'and the draft on the phone now shows it',
      );
    },
  );

  test(
    'the same question changed differently on both sides stops the save',
    () async {
      await draft(base: base, mine: {'depth': '6'});
      server.webEdit({'depth': '7'});

      await OutboxSync.instance.drainForTesting();

      expect(server.answers['depth'], 7.0, reason: 'theirs untouched');
      expect(server.sent, isEmpty, reason: 'nothing was sent');
      final d = (await outbox.getDraft('d1'))!;
      expect(d['state'], OutboxDatabase.conflictState);
      expect(d['error'], contains('depth'));
      expect(jsonDecode(d['conflict_json'] as String), {'depth': 7.0});
      expect(await outbox.pendingJobs(), isEmpty);
      expect(await outbox.countNeedsAttention(), 1);
    },
  );

  test('the same change on both sides is no conflict', () async {
    await draft(base: base, mine: {'depth': '6'});
    server.webEdit({'depth': 6});

    await OutboxSync.instance.drainForTesting();

    expect(
      (await outbox.getDraft('d1'))!['state'],
      isNot(OutboxDatabase.conflictState),
    );
  });

  test('"5" here and 5.0 on the server are the same answer', () async {
    await draft(base: base, mine: {'depth': '5', 'site': 'Block B'});
    server.webEdit({'depth': 5});

    await OutboxSync.instance.drainForTesting();

    expect(
      (await outbox.getDraft('d1'))!['state'],
      isNot(OutboxDatabase.conflictState),
    );
  });

  test(
    'Keep mine sends mine for the conflict and still keeps their others',
    () async {
      await draft(base: base, mine: {'depth': '6'});
      server.webEdit({'depth': '7', 'notes': 'theirs'});
      await OutboxSync.instance.drainForTesting();

      await outbox.keepMineAfterConflict('d1');
      await OutboxSync.instance.drainForTesting();

      expect(server.answers['depth'], 6.0);
      expect(server.answers['notes'], 'theirs');
      final d = (await outbox.getDraft('d1'))!;
      expect(d['state'], isNot(OutboxDatabase.conflictState));
      expect(d['conflict_json'], isNull);
    },
  );

  test(
    'Use theirs takes theirs for the conflict and sends the rest of mine',
    () async {
      await draft(base: base, mine: {'depth': '6', 'site': 'Block B'});
      server.webEdit({'depth': '7'});
      await OutboxSync.instance.drainForTesting();

      await outbox.resolveConflictWithTheirs('d1');
      await OutboxSync.instance.drainForTesting();

      expect(server.answers['depth'], 7.0);
      expect(server.answers['site'], 'Block B', reason: 'my other change kept');
      expect((await local())['depth'], 7.0);
    },
  );

  test('a queued submit waits through the conflict, then goes', () async {
    await draft(base: base, mine: {'depth': '6'}, submit: true);
    server.webEdit({'depth': '7'});
    await OutboxSync.instance.drainForTesting();
    expect(server.submits, 0);

    await outbox.resolveConflictWithTheirs('d1');
    await OutboxSync.instance.drainForTesting();

    expect(server.submits, 1);
    expect(server.answers['depth'], 7.0);
    expect((await outbox.getDraft('d1'))!['state'], OutboxDatabase.syncedState);
  });

  test('a submit with no save before it is checked too', () async {
    server.answers = Map.of(base);
    await outbox.insertDraft(
      localId: 'd1',
      serverName: 'SUB-1',
      form: 'F',
      answers: {...base, 'depth': '6'},
      state: 'syncing',
    );
    await outbox.setServerSnapshot('d1', base);
    await outbox.enqueueIfAbsent('submit', 'd1');
    server.webEdit({'depth': '7'});

    await OutboxSync.instance.drainForTesting();

    expect(server.submits, 0);
    expect(
      (await outbox.getDraft('d1'))!['state'],
      OutboxDatabase.conflictState,
    );
  });

  test("this phone's own unanswered saves are never taken for someone "
      "else's change", () async {
    // Found by the stress test: save 1 reaches the server but its reply is
    // lost; save 2 (with more added) never arrives. The server now holds
    // save 1's answer, which differs from both the snapshot and the phone.
    await draft(base: base, mine: {'notes': 'first'});
    server.saveFates.addAll(['lose', 'fail']);
    await OutboxSync.instance.drainForTesting(); // save 1: stored, lost
    await outbox.queueDraft('d1', patch: {'notes': 'first, then more'});
    await OutboxSync.instance.drainForTesting(); // save 2: never arrives
    expect(server.answers['notes'], 'first');

    await OutboxSync.instance.drainForTesting(); // save 3

    final d = (await outbox.getDraft('d1'))!;
    expect(
      d['state'],
      isNot(OutboxDatabase.conflictState),
      reason: 'no one else changed anything',
    );
    expect(server.answers['notes'], 'first, then more');
    expect(d['save_sent_json'], isNull, reason: 'cleared once a reply came');
  });

  test('a cleared answer is sent as cleared', () async {
    await draft(base: base, mine: {'notes': null});
    await OutboxSync.instance.drainForTesting();
    expect(server.answers.containsKey('notes'), isFalse);
  });

  test(
    'a draft from before snapshots is saved as it is, then tracked',
    () async {
      server.answers = Map.of(base);
      await outbox.insertDraft(
        localId: 'd1',
        serverName: 'SUB-1',
        form: 'F',
        answers: {...base, 'site': 'Block B'},
        state: 'syncing',
      );
      await outbox.enqueueIfAbsent('save', 'd1');
      server.webEdit({'site': 'Block C'});

      await OutboxSync.instance.drainForTesting();

      expect(server.answers['site'], 'Block B', reason: 'no check possible');
      expect((await outbox.getDraft('d1'))!['server_answers_json'], isNotNull);
    },
  );

  test(
    'a new draft starts tracking from the answers it was created with',
    () async {
      await outbox.insertDraft(
        localId: 'd1',
        form: 'F',
        stage: 'S',
        answers: const {'site': 'Block A'},
      );
      await outbox.enqueueIfAbsent('save', 'd1');

      await OutboxSync.instance.drainForTesting();

      final snapshot = jsonDecode(
        (await outbox.getDraft('d1'))!['server_answers_json'] as String,
      );
      expect(snapshot['site'], 'Block A');
    },
  );

  test('patching answers leaves the others as the database has them', () async {
    await outbox.insertDraft(
      localId: 'd1',
      form: 'F',
      answers: const {'site': 'A', 'notes': 'from the server'},
    );
    await outbox.patchDraftAnswers('d1', {'site': 'B', 'depth': null});

    expect(await local(), {
      'site': 'B',
      'notes': 'from the server',
      'depth': null,
    });
  });
}
