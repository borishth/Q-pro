// Phase 7: the offline scenarios end to end, against one fake server that
// follows the backend's real rules (as read in infrive_app
// submission_service.py / workflow_service.py and Frappe 16's File):
//
// - a create makes a Draft owned by the session user (`submitted_by`);
//   answers are stored in the server's own format; a project question is
//   filled in by the server; a refusal stores nothing;
// - `get_submissions` lists everyone's drafts it may show;
// - a submitted form can't be saved or submitted again (417), and every
//   workflow action adds a history row naming who did it;
// - each upload makes a new File record (S3: Frappe's duplicate check
//   never fires), and the File list shows a user their own files;
// - any request can fail before reaching the server, or reach it and
//   lose its reply.
//
// The database is a real file, so "the app was killed" is the database
// being closed and opened again — nothing survives in memory.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/models/permissions.dart';
import 'package:q_pro/core/network/file_upload.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/history_row.dart';
import 'package:q_pro/features/forms/models/submission_detail.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:q_pro/features/forms/models/transition.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _ravi = 'ravi@site.com';
const _asha = 'asha@site.com';

const _form = {
  'id': 'F',
  'version': 1,
  'questions': [
    {'id': 'site', 'type': 'text'},
    {'id': 'depth', 'type': 'number'},
    {'id': 'notes', 'type': 'textarea'},
    {'id': 'photos', 'type': 'image'},
  ],
};

class _Doc {
  _Doc(this.stage, this.by);
  final String stage;
  final String by;
  String status = 'Draft';
  final answers = <String, dynamic>{};
  final history = <HistoryRow>[];
}

/// What can happen to one request.
enum _Fate { ok, failBefore, loseReply }

class _Frappe extends InfriveApi {
  _Frappe() : super(FrappeClient('http://fake.invalid/'));

  final docs = <String, _Doc>{};
  final files = <Map<String, dynamic>>[];
  String sessionUser = _ravi;

  /// Every request fails before reaching the server.
  bool down = false;

  /// Scripted fates for the next requests of each kind.
  final scripted = <String, List<_Fate>>{};

  /// For the stress test: each request's fate drawn at random.
  Random? chaos;
  double failBefore = 0, loseReply = 0;

  /// Requests left before the connection drops (null: never).
  int? dropAfter;

  int submits = 0, uploads = 0;

  _Fate _fate(String kind) {
    if (dropAfter != null) {
      if (dropAfter == 0) {
        down = true;
        isOnline.value = false;
        dropAfter = null;
      } else {
        dropAfter = dropAfter! - 1;
      }
    }
    if (down) return _Fate.failBefore;
    final s = scripted[kind];
    if (s != null && s.isNotEmpty) return s.removeAt(0);
    final r = chaos;
    if (r == null) return _Fate.ok;
    final x = r.nextDouble();
    if (x < failBefore) return _Fate.failBefore;
    if (x < failBefore + loseReply) return _Fate.loseReply;
    return _Fate.ok;
  }

  Never _noConnection() => throw NetworkException('No internet connection');
  Never _lost() => throw NetworkException('The server took too long');

  /// `_coerce` + `_fill_from_project`.
  void _store(_Doc doc, Map<String, dynamic> answers) {
    for (final e in answers.entries) {
      final v = e.value;
      if (v == null || v == '' || (v is List && v.isEmpty)) {
        doc.answers.remove(e.key);
        continue;
      }
      doc.answers[e.key] = switch (e.key) {
        'depth' => double.parse('$v'),
        'photos' => [
          for (final u in v as List)
            u is Map
                ? {'url': u['url'], 'comment': ''}
                : {'url': u, 'comment': ''},
        ],
        _ => '$v',
      };
    }
    doc.answers['project_site'] = 'Imphal Ring Road';
  }

  bool _editable(_Doc d) =>
      d.status == 'Draft' || d.status == 'Rework Required';

  SubmissionDetail _detail(String name) {
    final d = docs[name];
    if (d == null) throw ApiException('Not found', 404);
    return SubmissionDetail(
      name: name,
      status: d.status,
      project: 'P',
      stage: d.stage,
      form: const FormPayload(id: 'F', title: '', version: 1, questions: []),
      answers: jsonDecode(jsonEncode(d.answers)) as Map<String, dynamic>,
      editable: _editable(d),
      permissions: Permissions.none,
      transitions: [
        if (_editable(d))
          const Transition(
            action: 'Submit',
            permissionAction: 'submit',
            requiresComment: false,
          ),
      ],
      history: List.of(d.history),
    );
  }

  /// Someone else editing the same submission on the web.
  void webEdit(String name, Map<String, dynamic> changes) =>
      _store(docs[name]!, changes);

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
    final fate = _fate(submission == null ? 'create' : 'save');
    if (fate == _Fate.failBefore) _noConnection();
    final String name;
    if (submission == null) {
      name = 'SUB-${docs.length + 1}';
      docs[name] = _Doc(stage!, sessionUser);
    } else {
      name = submission;
      final d = docs[name]!;
      if (!_editable(d)) {
        throw ValidationException(
          'Submission $name is ${d.status} and can no longer be edited',
        );
      }
    }
    _store(docs[name]!, answers ?? const {});
    if (fate == _Fate.loseReply) _lost();
    return _detail(name);
  }

  @override
  Future<SubmissionDetail> submit(
    String submission, {
    Map<String, dynamic>? answers,
    String? comment,
  }) async {
    final fate = _fate('submit');
    if (fate == _Fate.failBefore) _noConnection();
    final d = docs[submission]!;
    if (!_editable(d)) {
      throw ValidationException(
        'Submission $submission is ${d.status} and can no longer be edited',
      );
    }
    _store(d, answers ?? const {});
    d.status = 'Submitted';
    d.history.add(HistoryRow(action: 'Submit', by: sessionUser, time: 't'));
    submits++;
    if (fate == _Fate.loseReply) _lost();
    return _detail(submission);
  }

  @override
  Future<SubmissionDetail> getSubmission(String name) async {
    if (_fate('read') == _Fate.failBefore) _noConnection();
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
    if (_fate('read') == _Fate.failBefore) _noConnection();
    return [
      for (final e in docs.entries.toList().reversed)
        if ((status == null || e.value.status == status) &&
            (stage == null || e.value.stage.startsWith(stage)))
          SubmissionRow(
            name: e.key,
            form: 'F',
            project: 'P',
            stage: e.value.stage,
            status: e.value.status,
            submittedBy: e.value.by,
          ),
    ].take(limit).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> uploadedFiles(String submission) async {
    if (_fate('read') == _Fate.failBefore) _noConnection();
    return [
      for (final f in files)
        if (f['attached_to_name'] == submission && f['owner'] == sessionUser) f,
    ];
  }

  Future<String> upload(File file, {required String submission}) async {
    final fate = _fate('upload');
    if (fate == _Fate.failBefore) _noConnection();
    uploads++;
    final url = '/api/method/infrive_app.api.files.download?file=$uploads';
    files.add({
      'file_name': file.uri.pathSegments.last,
      'file_url': url,
      'owner': sessionUser,
      'attached_to_name': submission,
    });
    if (fate == _Fate.loseReply) _lost();
    return url;
  }

  int photosOn(String name) =>
      (docs[name]!.answers['photos'] as List? ?? const []).length;
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory dir;
  late String dbPath;
  late Database db;
  late _Frappe server;
  final outbox = OutboxDatabase.instance;

  void startSync() {
    OutboxSync.resetForTesting();
    OutboxSync.init(
      server,
      upload: (f, {required String submission, String? clientFileId}) =>
          server.upload(f, submission: submission),
    );
  }

  Future<void> openApp(String user) async {
    db = await OutboxDatabase.openForTesting(databaseFactoryFfi, dbPath);
    outbox.setDatabaseForTesting(db);
    await outbox.setOwner(user);
    server.sessionUser = user;
    startSync();
  }

  /// The app is killed: nothing in memory survives, only the file.
  Future<void> restartApp(String user) async {
    OutboxSync.resetForTesting();
    outbox.setDatabaseForTesting(null);
    await db.close();
    await openApp(user);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('qpro-e2e-');
    dbPath = '${dir.path}/outbox.db';
    server = _Frappe();
    isOnline.value = true;
    await openApp(_ravi);
  });

  tearDown(() async {
    OutboxSync.resetForTesting();
    outbox.setDatabaseForTesting(null);
    await db.close();
    dir.deleteSync(recursive: true);
    isOnline.value = true;
  });

  Future<void> drain([int passes = 1]) async {
    for (var i = 0; i < passes; i++) {
      await OutboxSync.instance.drainForTesting();
    }
  }

  /// What the form screen leaves behind: a fill, photos taken during it,
  /// then Submit (or Save Draft) tapped — offline or not.
  Future<void> fill(
    String id, {
    Map<String, Object?> answers = const {'site': 'Block A', 'depth': '5'},
    int photos = 0,
    bool submit = true,
    String stage = 'S1',
  }) async {
    await outbox.insertDraft(
      localId: id,
      form: 'F',
      stage: stage,
      answers: const {},
      state: OutboxDatabase.scratchState,
    );
    for (var i = 1; i <= photos; i++) {
      final f = File(
        '${dir.path}/${id}_${i}_${DateTime.now().microsecondsSinceEpoch}.jpg',
      )..writeAsBytesSync([i]);
      await outbox.enqueuePhotoUpload(id, 'photos', f.path);
    }
    await outbox.queueDraft(id, patch: answers, submit: submit);
  }

  Future<Map<String, dynamic>> local(String id) async =>
      (await outbox.getDraft(id))!;

  test('1. forms filled offline sync later, each exactly once', () async {
    isOnline.value = false;
    await fill('d1', photos: 2);
    await fill('d2', answers: {'site': 'Block B'}, photos: 1);
    await drain();
    expect(server.docs, isEmpty, reason: 'nothing leaves the phone offline');
    expect(await outbox.countPending(), greaterThan(0));

    isOnline.value = true;
    await drain();

    expect(server.docs, hasLength(2));
    expect(server.docs.values.every((d) => d.status == 'Submitted'), isTrue);
    final d1 = await local('d1');
    expect(d1['state'], OutboxDatabase.syncedState);
    expect(server.photosOn(d1['server_name'] as String), 2);
    expect(server.uploads, 3);
    expect(await outbox.countPending(), 0);
    expect(
      dir.listSync().whereType<File>().where((f) => f.path.endsWith('.jpg')),
      isEmpty,
      reason: "the phone's copies go once the server's form points at them",
    );
  });

  test('2. the server creates the draft but the reply is lost '
      '(and the app is killed)', () async {
    await fill('d1', submit: false);
    server.scripted['create'] = [_Fate.loseReply];
    await drain();
    expect(server.docs, hasLength(1));
    expect((await local('d1'))['server_name'], isNull);

    await restartApp(_ravi);
    await drain();

    expect(server.docs, hasLength(1), reason: 'found, not made again');
    expect((await local('d1'))['server_name'], 'SUB-1');
  });

  test('3. two identical drafts are never merged into one', () async {
    // Empty: nothing to recognise them by, so a lost reply is created
    // again (a stray empty draft is the accepted cost) — but never
    // mistaken for the other draft's submission.
    await fill('e1', answers: const {}, submit: false);
    await drain();
    await fill('e2', answers: const {}, submit: false);
    server.scripted['create'] = [_Fate.loseReply];
    await drain(2);
    final e1 = (await local('e1'))['server_name'];
    final e2 = (await local('e2'))['server_name'];
    expect(e1, isNotNull);
    expect(e2, isNotNull);
    expect(e2, isNot(e1));

    // Identical answers: each lost reply is matched to its own draft only.
    await fill('s1', answers: const {'site': 'Same'}, submit: false);
    await drain();
    await fill('s2', answers: const {'site': 'Same'}, submit: false);
    server.scripted['create'] = [_Fate.loseReply];
    await drain(2);
    final s1 = (await local('s1'))['server_name'];
    final s2 = (await local('s2'))['server_name'];
    expect(s2, isNot(s1));
    expect(server.docs[s2]!.answers['site'], 'Same');
  });

  test('4. the submit goes through but the reply is lost '
      '(and the app is killed)', () async {
    await fill('d1');
    server.scripted['submit'] = [_Fate.loseReply];
    await drain();
    expect(server.submits, 1);
    expect((await local('d1'))['state'], isNot(OutboxDatabase.syncedState));

    await restartApp(_ravi);
    await drain();

    expect(server.submits, 1, reason: 'recognised from the history');
    expect((await local('d1'))['state'], OutboxDatabase.syncedState);
    expect((await local('d1'))['error'], isNull);
  });

  test('5. a photo upload goes through but the reply is lost', () async {
    await fill('d1', photos: 2);
    server.scripted['upload'] = [_Fate.loseReply];
    await drain(2);

    expect(server.uploads, 2, reason: 'one per photo, no copies');
    expect(server.files, hasLength(2));
    expect(server.photosOn('SUB-1'), 2);
    expect(server.docs['SUB-1']!.status, 'Submitted');
  });

  test('6. the connection drops in the middle of a sync', () async {
    await fill('d1', photos: 3);
    // Baseline read and create get through; the connection then goes.
    server.dropAfter = 3;
    await drain();
    expect(server.docs['SUB-1']!.status, 'Draft');
    expect(isOnline.value, isFalse);

    server.down = false;
    isOnline.value = true;
    await drain(2);

    expect(server.docs, hasLength(1));
    expect(server.uploads, 3);
    expect(server.photosOn('SUB-1'), 3);
    expect(server.submits, 1);
    expect((await local('d1'))['state'], OutboxDatabase.syncedState);
  });

  group('7. someone else edits the same submission', () {
    Future<void> savedDraft() async {
      await fill(
        'd1',
        answers: const {'site': 'Block A', 'depth': '5', 'notes': 'ok'},
        submit: false,
      );
      await drain();
    }

    test('a different question: theirs is kept, mine goes', () async {
      await savedDraft();
      server.webEdit('SUB-1', {'notes': 'Rebar exposed (Asha)'});
      await outbox.queueDraft('d1', patch: {'site': 'Block B'}, submit: true);

      await drain();

      final doc = server.docs['SUB-1']!;
      expect(doc.answers['site'], 'Block B');
      expect(doc.answers['notes'], 'Rebar exposed (Asha)');
      expect(doc.status, 'Submitted');
    });

    test('the same question: stopped until the user chooses', () async {
      await savedDraft();
      server.webEdit('SUB-1', {'depth': '7'});
      await outbox.queueDraft('d1', patch: {'depth': '6'}, submit: true);

      await drain();
      expect(server.submits, 0);
      expect((await local('d1'))['state'], OutboxDatabase.conflictState);
      expect(server.docs['SUB-1']!.answers['depth'], 7.0);

      await outbox.resolveConflictWithTheirs('d1');
      await drain();
      expect(server.docs['SUB-1']!.status, 'Submitted');
      expect(server.docs['SUB-1']!.answers['depth'], 7.0);
    });
  });

  test('8. log out, another user logs in, then the first comes back', () async {
    isOnline.value = false;
    await fill('ravi-1', answers: const {'site': "Ravi's"});
    await outbox.setOwner(null); // Ravi logs out (still offline)

    isOnline.value = true;
    await restartApp(_asha);
    await fill('asha-1', answers: const {'site': "Asha's"});
    await drain();

    expect(server.docs, hasLength(1), reason: "Ravi's form not sent by Asha");
    expect(server.docs.values.single.by, _asha);
    expect(
      [for (final d in await outbox.getAllDrafts()) d['local_id']],
      ['asha-1'],
      reason: 'Asha sees only her own drafts',
    );

    await restartApp(_ravi);
    await drain();
    expect(server.docs, hasLength(2));
    final raviDoc = server.docs[(await local('ravi-1'))['server_name']]!;
    expect(raviDoc.by, _ravi);
    expect(raviDoc.status, 'Submitted');
  });

  test(
    '9. a failed job is kept safely across a restart, then retried',
    () async {
      final big = File('${dir.path}/big.jpg')..writeAsBytesSync([9]);
      await outbox.insertDraft(
        localId: 'd1',
        form: 'F',
        stage: 'S1',
        answers: const {},
        state: OutboxDatabase.scratchState,
      );
      await outbox.enqueuePhotoUpload('d1', 'photos', big.path);
      await outbox.queueDraft('d1', patch: {'site': 'A'}, submit: true);
      // The server refuses the photo once (too large).
      OutboxSync.resetForTesting();
      var refuse = true;
      OutboxSync.init(
        server,
        upload: (f, {required String submission, String? clientFileId}) async {
          if (refuse) throw const UploadRejected(413, 'Too large');
          return server.upload(f, submission: submission);
        },
      );
      await drain();
      expect((await local('d1'))['state'], OutboxDatabase.attentionState);

      await restartApp(_ravi);
      final jobs = await outbox.jobsForDraft('d1');
      expect([for (final j in jobs) j['kind']], ['upload', 'submit']);
      final failed = jobs.firstWhere((j) => j['kind'] == 'upload');
      expect(failed['status'], OutboxDatabase.failedStatus);
      expect(failed['last_error'], contains('too large'));
      expect(
        big.existsSync(),
        isTrue,
        reason: 'the photo is still on the phone',
      );
      expect(server.submits, 0, reason: 'never submitted without the photo');

      refuse = false;
      await outbox.retryDraft('d1');
      await drain();
      expect(server.docs['SUB-1']!.status, 'Submitted');
      expect(server.photosOn('SUB-1'), 1);
    },
  );

  group('stress: an unreliable connection', () {
    for (final seed in List.generate(40, (i) => i + 1)) {
      test('seed $seed: every form arrives once, complete', () async {
        server.chaos = Random(seed);
        server.failBefore = 0.15;
        server.loseReply = 0.15;
        const forms = 4;
        for (var i = 0; i < forms; i++) {
          await fill(
            'd$i',
            answers: {'site': 'Block $i', 'depth': '${i + 1}'},
            photos: 2,
          );
        }

        for (var pass = 0; pass < 60; pass++) {
          if (pass % 7 == 6) await restartApp(_ravi); // killed now and then
          await drain();
          // A job that hit the retry cap waits for the user: tap Retry.
          for (final d in await outbox.getAllDrafts()) {
            if (d['state'] == OutboxDatabase.attentionState) {
              await outbox.retryDraft(d['local_id'] as String);
            }
          }
          final all = await outbox.getAllDrafts();
          if (all.length == forms &&
              all.every((d) => d['state'] == OutboxDatabase.syncedState)) {
            break;
          }
        }

        for (var i = 0; i < forms; i++) {
          final d = await local('d$i');
          expect(
            d['state'],
            OutboxDatabase.syncedState,
            reason: 'd$i finished (error: ${d['error']})',
          );
          final doc = server.docs[d['server_name']]!;
          expect(doc.status, 'Submitted');
          expect(doc.answers['site'], 'Block $i');
          expect(
            server.photosOn(d['server_name'] as String),
            2,
            reason: 'both photos on d$i, once each',
          );
        }
        expect(server.docs, hasLength(forms), reason: 'no duplicate drafts');
        expect(server.submits, forms, reason: 'each submitted once');
        expect(
          server.files,
          hasLength(forms * 2),
          reason: 'no duplicate files',
        );
      });
    }
  });
}
