// Phase 2 (no backend changes): a create whose reply was lost must not
// become a second submission, and the phone must never adopt a draft that
// isn't its own.

import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/models/permissions.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/answer_normalizer.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/core/storage/submission_creator.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/submission_detail.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _me = 'ravi@site.com';

/// The form's questions, as `get_form` sends them (and the phone caches).
const _form = {
  'id': 'F',
  'version': 1,
  'questions': [
    {'id': 'site', 'type': 'text', 'label': 'Site'},
    {'id': 'depth', 'type': 'number', 'label': 'Depth'},
    {'id': 'ok', 'type': 'yes_no', 'label': 'OK?'},
    {'id': 'photos', 'type': 'image', 'label': 'Photos'},
    {'id': 'project_site', 'type': 'text', 'label': 'Project site'},
  ],
};

class _Doc {
  _Doc(this.stage, this.by, this.answers);
  final String stage;
  final String by;
  Map<String, dynamic> answers;
}

/// Behaves like the backend: stores answers in its own format, fills in a
/// project-linked question itself, lists every user's drafts it may show,
/// and can do the work but lose the reply.
class _Server extends InfriveApi {
  _Server() : super(FrappeClient('http://fake.invalid/'));

  final docs = <String, _Doc>{};
  int creates = 0;
  int detailReads = 0;
  final updates = <String, Map<String, dynamic>>{};

  /// Do the create, then lose the reply.
  bool loseReply = false;

  /// Fail before reaching the server: nothing is created.
  bool unreachable = false;

  Object? refusal;

  String add(String stage, String by, Map<String, dynamic> answers) {
    final name = 'SUB-${docs.length + 1}';
    docs[name] = _Doc(stage, by, _store(answers));
    return name;
  }

  /// What `_coerce` + `_fill_from_project` would leave in the database.
  static Map<String, dynamic> _store(Map<String, dynamic> a) => {
    for (final e in a.entries)
      if (e.value != null && e.value != '')
        e.key: switch (e.key) {
          'depth' => double.parse('${e.value}'),
          'ok' => e.value == true || '${e.value}' == 'yes',
          'photos' => [
            for (final u in e.value as List) {'url': u, 'comment': ''},
          ],
          _ => '${e.value}',
        },
    'project_site': 'Imphal Ring Road',
  };

  SubmissionDetail _detail(String name) => SubmissionDetail(
    name: name,
    status: 'Draft',
    project: 'P',
    stage: docs[name]!.stage,
    form: const FormPayload(id: 'F', title: '', version: 1, questions: []),
    answers: docs[name]!.answers,
    editable: true,
    permissions: Permissions.none,
    transitions: const [],
    history: const [],
  );

  @override
  Future<Map<String, dynamic>?> cachedFormJson(String form) async => _form;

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
    if (unreachable) throw NetworkException('No internet connection');
    if (refusal != null) throw refusal!;
    if (submission != null) {
      updates[submission] = Map.of(answers ?? const {});
      docs[submission]!.answers = _store(answers ?? const {});
      return _detail(submission);
    }
    creates++;
    final name = add(stage!, _me, answers ?? const {});
    if (loseReply) {
      loseReply = false;
      throw NetworkException('The server took too long to respond');
    }
    return _detail(name);
  }

  @override
  Future<List<SubmissionRow>> getSubmissions({
    String? project,
    String? form,
    String? stage,
    String? status,
    int limit = 25,
    int start = 0,
  }) async {
    if (unreachable) throw NetworkException('No internet connection');
    // Newest first, everyone's, and the stage below too — like the server.
    return [
      for (final e in docs.entries.toList().reversed)
        if (stage == null || e.value.stage.startsWith(stage))
          SubmissionRow(
            name: e.key,
            form: 'F',
            project: 'P',
            stage: e.value.stage,
            status: 'Draft',
            submittedBy: e.value.by,
          ),
    ];
  }

  @override
  Future<SubmissionDetail> getSubmission(String name) async {
    detailReads++;
    return _detail(name);
  }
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

  const answers = {
    'site': 'Block A',
    'depth': '5',
    'ok': 'yes',
    'photos': ['/files/a.jpg'],
  };

  Future<void> queueCreate([Map<String, dynamic> a = answers]) async {
    await outbox.insertDraft(localId: 'd1', form: 'F', stage: 'S1', answers: a);
    await outbox.enqueueIfAbsent('save', 'd1');
  }

  Future<String?> serverNameOf(String localId) async =>
      (await outbox.getDraft(localId))!['server_name'] as String?;

  group('a create whose reply was lost', () {
    test('is found on the server instead of being sent again', () async {
      await queueCreate();
      server.loseReply = true;

      await OutboxSync.instance.drainForTesting(); // created, reply lost
      expect(await serverNameOf('d1'), isNull);
      await OutboxSync.instance.drainForTesting(); // retry checks first

      expect(server.creates, 1, reason: 'no second submission');
      expect(await serverNameOf('d1'), 'SUB-1');
      expect((await outbox.getDraft('d1'))!['create_sent_at'], isNull);
    });

    test('is found after the app was killed in between', () async {
      await queueCreate();
      server.loseReply = true;
      await OutboxSync.instance.drainForTesting();

      OutboxSync.resetForTesting(); // a fresh start of the app
      OutboxSync.init(server);
      await OutboxSync.instance.drainForTesting();

      expect(server.creates, 1);
      expect(await serverNameOf('d1'), 'SUB-1');
    });

    test('is found even though the server reformatted the answers', () async {
      // depth "5" is stored 5.0, ok "yes" true, photos as {url, comment}
      // objects, and the server added project_site on its own.
      await queueCreate();
      server.loseReply = true;
      await OutboxSync.instance.drainForTesting();
      await OutboxSync.instance.drainForTesting();
      expect(await serverNameOf('d1'), 'SUB-1');
    });

    test('changes made since are sent to the one found', () async {
      await queueCreate();
      server.loseReply = true;
      await OutboxSync.instance.drainForTesting();

      final edited = {...answers, 'site': 'Block B'};
      await outbox.updateDraftAnswers('d1', edited);
      await OutboxSync.instance.drainForTesting();

      expect(server.creates, 1);
      expect(server.updates['SUB-1']!['site'], 'Block B');
    });

    test('that never reached the server is simply sent again', () async {
      await queueCreate();
      server.unreachable = true;
      await OutboxSync.instance.drainForTesting();
      expect(server.creates, 0);

      server.unreachable = false;
      await OutboxSync.instance.drainForTesting();
      expect(server.creates, 1);
      expect(await serverNameOf('d1'), 'SUB-1');
    });
  });

  group('never adopts a draft that is not this one', () {
    test('an older draft with the same answers', () async {
      final old = server.add('S1', _me, answers); // made yesterday on the web
      await queueCreate();
      server.loseReply = true;
      await OutboxSync.instance.drainForTesting();
      await OutboxSync.instance.drainForTesting();

      expect(await serverNameOf('d1'), isNot(old));
      expect(server.creates, 1, reason: 'the new one was found');
    });

    test('an older identical draft when this create never arrived', () async {
      final old = server.add('S1', _me, answers);
      await queueCreate();
      // The baseline is recorded, then the create fails before the server.
      server.loseReply = false;
      final draft = (await outbox.getDraft('d1'))!;
      await outbox.markCreateSent('d1', answers: answers, baseline: [old]);
      expect(draft['server_name'], isNull);

      await OutboxSync.instance.drainForTesting();

      expect(await serverNameOf('d1'), isNot(old));
      expect(server.creates, 1, reason: 'created anew, the old one untouched');
    });

    test("someone else's draft with the same answers", () async {
      await queueCreate();
      await outbox.markCreateSent('d1', answers: answers, baseline: const []);
      server.add('S1', 'other@site.com', answers);

      await OutboxSync.instance.drainForTesting();

      expect(await serverNameOf('d1'), 'SUB-2', reason: 'created its own');
      expect(server.creates, 1);
    });

    test('a draft on a stage below this one', () async {
      await queueCreate();
      await outbox.markCreateSent('d1', answers: answers, baseline: const []);
      server.add('S1/child', _me, answers);

      await OutboxSync.instance.drainForTesting();

      expect(await serverNameOf('d1'), 'SUB-2');
    });

    test('one another draft on this phone already stands for', () async {
      await queueCreate();
      await outbox.markCreateSent('d1', answers: answers, baseline: const []);
      final taken = server.add('S1', _me, answers);
      await outbox.insertDraft(
        localId: 'd2',
        serverName: taken,
        form: 'F',
        stage: 'S1',
        answers: answers,
      );

      await OutboxSync.instance.drainForTesting();

      expect(await serverNameOf('d1'), isNot(taken));
    });

    test('two new drafts that both match — too close to call', () async {
      await queueCreate();
      await outbox.markCreateSent('d1', answers: answers, baseline: const []);
      server.add('S1', _me, answers);
      server.add('S1', _me, answers);

      await OutboxSync.instance.drainForTesting();

      expect(await serverNameOf('d1'), 'SUB-3', reason: 'neither is adopted');
    });

    test('a draft sent with no answers is never matched', () async {
      await queueCreate(const {});
      server.loseReply = true;
      await OutboxSync.instance.drainForTesting();
      await OutboxSync.instance.drainForTesting();

      expect(
        server.creates,
        2,
        reason: 'option (a): created again; a stray empty draft is accepted',
      );
      expect(server.detailReads, 0, reason: 'nothing to compare, so no check');
    });
  });

  test(
    'a refused create made nothing, so the next try does no check',
    () async {
      await queueCreate();
      server.refusal = ValidationException('Depth must be at most 3');
      await OutboxSync.instance.drainForTesting();

      final draft = (await outbox.getDraft('d1'))!;
      expect(draft['state'], OutboxDatabase.attentionState);
      expect(draft['create_sent_at'], isNull);
      expect(
        draft['create_baseline_json'],
        isNotNull,
        reason: 'kept for the next attempt',
      );

      server.refusal = null;
      await outbox.retryDraft('d1');
      await OutboxSync.instance.drainForTesting();
      expect(server.detailReads, 0);
      expect(server.creates, 1);
    },
  );

  test('the check itself failing leaves everything for the next try', () async {
    await queueCreate();
    server.loseReply = true;
    await OutboxSync.instance.drainForTesting();

    server.unreachable = true;
    await OutboxSync.instance.drainForTesting();
    expect(server.creates, 1);
    expect((await outbox.getDraft('d1'))!['create_sent_at'], isNotNull);

    server.unreachable = false;
    await OutboxSync.instance.drainForTesting();
    expect(server.creates, 1);
    expect(await serverNameOf('d1'), 'SUB-1');
  });

  test('the form screen uses the same check', () async {
    // What FormFillPage._saveToServer does for a draft's first save.
    await outbox.insertDraft(
      localId: 'd1',
      form: 'F',
      stage: 'S1',
      answers: answers,
    );
    server.loseReply = true;
    final creator = SubmissionCreator(server);
    await expectLater(
      creator.create((await outbox.getDraft('d1'))!, answers),
      throwsA(isA<NetworkException>()),
    );

    final again = await creator.create((await outbox.getDraft('d1'))!, answers);
    expect(again.reused, isTrue);
    expect(again.name, 'SUB-1');
    expect(server.creates, 1);
  });

  group('AnswerNormalizer', () {
    final n = AnswerNormalizer.fromFormJson(_form);

    test('brings both sides to the server format', () {
      expect(n.normalize('depth', '5'), 5.0);
      expect(n.normalize('depth', 5), 5.0);
      expect(n.normalize('ok', 'yes'), isTrue);
      expect(n.normalize('ok', 0), isFalse);
      expect(n.normalize('photos', '/files/a.jpg'), ['/files/a.jpg']);
      expect(
        n.normalize('photos', [
          {'url': '/files/a.jpg', 'comment': 'x'},
        ]),
        ['/files/a.jpg'],
      );
      expect(n.normalize('site', ''), isNull);
      expect(n.normalize('photos', <String>[]), isNull);
    });

    test('ignores what only the server has, but not a missing answer', () {
      final stored = {
        'site': 'Block A',
        'depth': 5.0,
        'ok': true,
        'photos': [
          {'url': '/files/a.jpg', 'comment': ''},
        ],
        'project_site': 'Imphal',
      };
      expect(n.serverHas(answers, stored), isTrue);
      expect(n.serverHas({...answers, 'site': 'Block B'}, stored), isFalse);
      expect(n.serverHas(answers, {...stored}..remove('ok')), isFalse);
    });

    test('a date is compared by day', () {
      final d = AnswerNormalizer.fromFormJson({
        'questions': [
          {'id': 'on', 'type': 'date'},
        ],
      });
      expect(d.normalize('on', '2026-11-26T00:00:00.000'), '2026-11-26');
      expect(d.normalize('on', '2026-11-26'), '2026-11-26');
    });
  });
}
