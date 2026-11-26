// The queue's order for one draft: create, then every photo, then the
// submit last and alone — never a save after it. Run against a server
// that, like the real one (submission_service.assert_editable), refuses
// to change a submission once it's submitted.

import 'dart:io';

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
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _StrictServer extends InfriveApi {
  _StrictServer() : super(FrappeClient('http://fake.invalid/'));

  final status = <String, String>{};
  final history = <String, List<HistoryRow>>{};
  final answersAtSubmit = <String, Map<String, dynamic>>{};
  final log = <String>[];
  int creates = 0;
  bool unreachable = false;

  SubmissionDetail _detail(String name) => SubmissionDetail(
    name: name,
    status: status[name]!,
    project: 'P',
    stage: 'S',
    form: const FormPayload(id: 'F', title: '', version: 1, questions: []),
    answers: const {},
    editable: status[name] == 'Draft',
    permissions: Permissions.none,
    transitions: const [],
    history: history[name] ?? const [],
  );

  ValidationException _notEditable(String name) => ValidationException(
    'Submission $name is ${status[name]} and can no longer be edited',
  );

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
    if (submission == null) {
      final name = 'SUB-${++creates}';
      status[name] = 'Draft';
      log.add('create');
      return _detail(name);
    }
    if (status[submission] != 'Draft') {
      log.add('save REFUSED');
      throw _notEditable(submission);
    }
    log.add('save');
    return _detail(submission);
  }

  @override
  Future<SubmissionDetail> submit(
    String submission, {
    Map<String, dynamic>? answers,
    String? comment,
  }) async {
    if (status[submission] != 'Draft') {
      log.add('submit REFUSED');
      throw _notEditable(submission);
    }
    status[submission] = 'Submitted';
    answersAtSubmit[submission] = Map.of(answers ?? const {});
    log.add('submit');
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
  }) async => [
    for (final e in this.status.entries)
      if (status == null || e.value == status)
        SubmissionRow(
          name: e.key,
          form: 'F',
          project: 'P',
          stage: 'S',
          status: e.value,
          submittedBy: 'ravi@site.com',
        ),
  ];

  /// Files it stored, as Frappe's File list shows them.
  final files = <Map<String, dynamic>>[];

  @override
  Future<List<Map<String, dynamic>>> uploadedFiles(String submission) async =>
      files;

  @override
  Future<SubmissionDetail> getSubmission(String name) async {
    if (unreachable) throw NetworkException('No internet connection');
    return _detail(name);
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;
  late _StrictServer server;
  late Directory dir;
  late Map<String, List<Object>> uploadFailures; // file name -> errors to throw
  final outbox = OutboxDatabase.instance;

  setUp(() async {
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    outbox.setDatabaseForTesting(db);
    await outbox.setOwner('ravi@site.com');
    dir = await Directory.systemTemp.createTemp('qpro-order-');
    isOnline.value = true;
    server = _StrictServer();
    uploadFailures = {};
    OutboxSync.resetForTesting();
    OutboxSync.init(
      server,
      upload: (f, {required String submission, String? clientFileId}) async {
        final name = f.uri.pathSegments.last;
        final failures = uploadFailures[name];
        if (failures != null && failures.isNotEmpty) {
          throw failures.removeAt(0);
        }
        server.log.add('upload $name');
        server.files.add({
          'file_name': name,
          'file_url': '/files/$name',
          'owner': 'ravi@site.com',
        });
        return '/files/$name';
      },
    );
  });

  tearDown(() async {
    outbox.setDatabaseForTesting(null);
    await db.close();
    dir.deleteSync(recursive: true);
  });

  /// What the form screen queues when Submit is tapped offline.
  Future<void> offlineSubmitWithPhotos(List<String> names) async {
    await outbox.insertDraft(
      localId: 'd1',
      form: 'F',
      stage: 'S',
      answers: const {'q': 'x'},
    );
    for (final n in names) {
      final f = File('${dir.path}/$n')..writeAsBytesSync([1]);
      await outbox.enqueuePhotoUpload('d1', 'photos', f.path);
    }
    await outbox.enqueueSaveAheadOfUploads('d1');
    await outbox.enqueueIfAbsent('submit', 'd1');
  }

  test(
    'a submit with photos ends as submitted, with no save after it',
    () async {
      await offlineSubmitWithPhotos(['p1.jpg', 'p2.jpg']);

      await OutboxSync.instance.drainForTesting();

      expect(server.log, [
        'create',
        'upload p1.jpg',
        'upload p2.jpg',
        'submit',
      ]);
      expect(server.answersAtSubmit['SUB-1']!['photos'], [
        '/files/p1.jpg',
        '/files/p2.jpg',
      ]);
      final draft = await outbox.getDraft('d1');
      expect(draft!['state'], OutboxDatabase.syncedState);
      expect(draft['error'], isNull);
      expect(await outbox.jobsForDraft('d1'), isEmpty);
    },
  );

  test('the submit waits while a photo is retrying, then carries it', () async {
    await offlineSubmitWithPhotos(['p1.jpg', 'p2.jpg']);
    uploadFailures['p1.jpg'] = [const UploadRejected(503, 'Unavailable')];

    await OutboxSync.instance.drainForTesting();
    expect(
      server.log,
      isNot(contains('submit')),
      reason: 'the form must not go without photo 1',
    );
    expect(server.status['SUB-1'], 'Draft');

    await OutboxSync.instance.drainForTesting(); // photo 1's retry
    expect(server.log.last, 'submit');
    expect(server.answersAtSubmit['SUB-1']!['photos'], hasLength(2));
    expect((await outbox.getDraft('d1'))!['state'], OutboxDatabase.syncedState);
  });

  test('a photo backing off is not retried again in the same pass', () async {
    await offlineSubmitWithPhotos(['p1.jpg', 'p2.jpg', 'p3.jpg']);
    uploadFailures['p1.jpg'] = [
      const UploadRejected(503, 'Unavailable'),
      const UploadRejected(503, 'Unavailable'),
      const UploadRejected(503, 'Unavailable'),
    ];

    await OutboxSync.instance.drainForTesting();

    final p1 = (await outbox.jobsForDraft('d1'))
        .firstWhere((j) => (j['payload_json'] as String).contains('p1.jpg'));
    expect(
      p1['attempts'],
      1,
      reason: 'photos 2 and 3 going through must not spend its retries',
    );
  });

  test(
    'a photo the server refuses stops the draft before the submit',
    () async {
      await offlineSubmitWithPhotos(['p1.jpg', 'big.jpg']);
      uploadFailures['big.jpg'] = [const UploadRejected(413, 'Too large')];

      await OutboxSync.instance.drainForTesting();

      expect(server.log, isNot(contains('submit')));
      final draft = await outbox.getDraft('d1');
      expect(draft!['state'], OutboxDatabase.attentionState);
      expect(
        [for (final j in await outbox.jobsForDraft('d1')) j['kind']],
        containsAll(['upload', 'submit']),
        reason: 'kept for a retry once the photo is dealt with',
      );
    },
  );

  test(
    'a save still queued for a submitted draft is dropped, not sent',
    () async {
      await outbox.insertDraft(
        localId: 'd1',
        serverName: 'SUB-7',
        form: 'F',
        answers: const {},
        state: OutboxDatabase.syncedState,
      );
      server.status['SUB-7'] = 'Submitted';
      await outbox.enqueueIfAbsent('save', 'd1');

      await OutboxSync.instance.drainForTesting();

      expect(server.log, isEmpty);
      expect(await outbox.jobsForDraft('d1'), isEmpty);
      expect((await outbox.getDraft('d1'))!['synced_at'], isNotNull);
    },
  );

  group('drafts an earlier version left in attention after submitting', () {
    Future<void> leftover({
      String? by = 'ravi@site.com',
      String st = 'Submitted',
    }) async {
      await outbox.insertDraft(
        localId: 'old',
        serverName: 'SUB-3',
        form: 'F',
        answers: const {'q': 'x'},
      );
      await outbox.setDraftState(
        'old',
        OutboxDatabase.attentionState,
        error: 'Submission SUB-3 is Submitted and can no longer be edited',
      );
      await outbox.enqueueIfAbsent('save', 'old');
      final job = (await outbox.jobsForDraft('old')).single;
      await outbox.markJobFailed(job['id'] as int, 'refused');
      server.status['SUB-3'] = st;
      server.history['SUB-3'] = [
        if (by != null)
          HistoryRow(action: 'Submit', by: by, time: '2026-11-20 10:00'),
      ];
    }

    test('are shown as submitted once the server confirms it', () async {
      await leftover();
      await OutboxSync.instance.drainForTesting();

      final draft = await outbox.getDraft('old');
      expect(draft!['state'], OutboxDatabase.syncedState);
      expect(draft['error'], isNull);
      expect(await outbox.jobsForDraft('old'), isEmpty);
      expect(server.log, isEmpty, reason: 'nothing is resent');
    });

    test('are left alone when someone else submitted it', () async {
      await leftover(by: 'someone@site.com');
      await OutboxSync.instance.drainForTesting();
      expect(
        (await outbox.getDraft('old'))!['state'],
        OutboxDatabase.attentionState,
      );
    });

    test('are left alone when the server says it is editable again', () async {
      await leftover(st: 'Rework Required');
      await OutboxSync.instance.drainForTesting();
      expect(
        (await outbox.getDraft('old'))!['state'],
        OutboxDatabase.attentionState,
      );
    });

    test('are checked again later when the server cannot be reached', () async {
      await leftover();
      server.unreachable = true;
      await OutboxSync.instance.drainForTesting();
      expect(
        (await outbox.getDraft('old'))!['state'],
        OutboxDatabase.attentionState,
      );

      server.unreachable = false;
      await OutboxSync.instance.drainForTesting();
      expect(
        (await outbox.getDraft('old'))!['state'],
        OutboxDatabase.syncedState,
      );
    });
  });
}
