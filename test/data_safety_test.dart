// Phase 1 of the offline plan: nothing queued is lost or sent twice, and
// nothing of one user's reaches another's session.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:q_pro/core/models/permissions.dart';
import 'package:q_pro/core/network/file_upload.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/attachment_store.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/submission_detail.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

SubmissionDetail _detail(String name) => SubmissionDetail(
  name: name,
  status: 'Draft',
  project: '',
  stage: '',
  form: const FormPayload(id: '', title: '', version: 1, questions: []),
  answers: const {},
  editable: true,
  permissions: Permissions.none,
  transitions: const [],
  history: const [],
);

/// Records every call; each call takes the next scripted outcome, or
/// succeeds when none is scripted.
class _Api extends InfriveApi {
  _Api() : super(FrappeClient('http://fake.invalid/'));

  /// Each submit first re-reads the submission: an ordinary editable draft.
  @override
  Future<SubmissionDetail> getSubmission(String name) async => _detail(name);

  final saves = <({String? submission, String? clientUuid})>[];
  final submits = <String>[];
  final List<Object> submitFailures = [];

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
    saves.add((submission: submission, clientUuid: clientUuid));
    return _detail(submission ?? 'SUB-1');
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

  @override
  Future<SubmissionDetail> submit(
    String submission, {
    Map<String, dynamic>? answers,
    String? comment,
  }) async {
    if (submitFailures.isNotEmpty) throw submitFailures.removeAt(0);
    submits.add(submission);
    return _detail(submission);
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;
  late _Api api;
  late Directory sandbox;
  late List<String> uploaded;
  late Map<String, Object> uploadFailures; // file name -> error to throw

  final outbox = OutboxDatabase.instance;

  setUp(() async {
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    outbox.setDatabaseForTesting(db);
    sandbox = await Directory.systemTemp.createTemp('qpro-safety-');
    isOnline.value = true;
    api = _Api();
    uploaded = [];
    uploadFailures = {};
    OutboxSync.resetForTesting();
    OutboxSync.init(
      api,
      upload: (f, {required String submission, String? clientFileId}) async {
        final name = f.uri.pathSegments.last;
        final failure = uploadFailures[name];
        if (failure != null) throw failure;
        uploaded.add(name);
        return '/files/$name';
      },
    );
  });

  tearDown(() async {
    AttachmentStore.instance.setRootForTesting(null);
    outbox.setDatabaseForTesting(null);
    await db.close();
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });

  Future<File> photo(String name) async {
    final f = File('${sandbox.path}/$name');
    await f.writeAsBytes(const [1, 2, 3]);
    return f;
  }

  /// A draft queued offline with three photos and a submit, the way the
  /// form screen leaves it.
  Future<void> queueSubmitWithPhotos() async {
    await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
    for (final n in ['p1.jpg', 'p2.jpg', 'p3.jpg']) {
      await outbox.enqueuePhotoUpload('d1', 'Q1', (await photo(n)).path);
    }
    await outbox.enqueueSaveAheadOfUploads('d1');
    await outbox.enqueueIfAbsent('submit', 'd1');
  }

  group('one refused job', () {
    test('keeps the draft\'s other photos and its submit', () async {
      await queueSubmitWithPhotos();
      uploadFailures['p2.jpg'] = const UploadRejected(413, 'Too large');

      await OutboxSync.instance.drainForTesting();

      expect(uploaded, ['p1.jpg']);
      final draft = await outbox.getDraft('d1');
      expect(draft!['state'], OutboxDatabase.attentionState);
      final left = await outbox.jobsForDraft('d1');
      expect(
        left.map((j) => j['kind']).toList(),
        containsAll(['upload', 'upload', 'submit']),
        reason: 'photo 3 and the submit must survive photo 2 failing',
      );
      expect(
        left.where((j) => j['status'] == OutboxDatabase.failedStatus),
        hasLength(1),
      );
      expect(api.submits, isEmpty, reason: 'never submitted without photo 2');
    });

    test('Retry sends the rest, in order, and submits', () async {
      await queueSubmitWithPhotos();
      uploadFailures['p2.jpg'] = const UploadRejected(413, 'Too large');
      await OutboxSync.instance.drainForTesting();

      uploadFailures.clear(); // e.g. the server's limit was raised
      await outbox.retryDraft('d1');
      await OutboxSync.instance.drainForTesting();

      expect(uploaded, ['p1.jpg', 'p2.jpg', 'p3.jpg']);
      expect(api.submits, ['SUB-1']);
      final draft = await outbox.getDraft('d1');
      expect(draft!['state'], OutboxDatabase.syncedState);
      expect(await outbox.jobsForDraft('d1'), isEmpty);
    });
  });

  group('retryDraft', () {
    test('re-runs the submit that failed, not just a save', () async {
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueueIfAbsent('save', 'd1');
      await outbox.enqueueIfAbsent('submit', 'd1');
      api.submitFailures.add(ValidationException('Answer Q4'));

      await OutboxSync.instance.drainForTesting();
      expect((await outbox.getDraft('d1'))!['state'], 'attention');

      await outbox.retryDraft('d1');
      await OutboxSync.instance.drainForTesting();

      expect(api.submits, ['SUB-1'], reason: 'the submit intent survived');
      expect(
        (await outbox.getDraft('d1'))!['state'],
        OutboxDatabase.syncedState,
      );
    });

    test(
      'submitting again revives a failed submit instead of skipping it',
      () async {
        await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
        await outbox.enqueueIfAbsent('save', 'd1');
        await outbox.enqueueIfAbsent('submit', 'd1');
        api.submitFailures.add(ValidationException('Answer Q4'));
        await OutboxSync.instance.drainForTesting();

        // What the form screen does on Submit.
        await outbox.enqueueSaveAheadOfUploads('d1');
        await outbox.enqueueIfAbsent('submit', 'd1', payload: {'comment': 'x'});
        await OutboxSync.instance.drainForTesting();

        expect(api.submits, ['SUB-1']);
      },
    );
  });

  group('a missing photo file', () {
    test('stops the draft instead of submitting without it', () async {
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      final gone = await photo('gone.jpg');
      await outbox.enqueuePhotoUpload('d1', 'Q1', gone.path);
      await outbox.enqueueSaveAheadOfUploads('d1');
      await outbox.enqueueIfAbsent('submit', 'd1');
      await gone.delete(); // the OS cleared it

      await OutboxSync.instance.drainForTesting();

      final draft = await outbox.getDraft('d1');
      expect(draft!['state'], OutboxDatabase.attentionState);
      expect(draft['synced_at'], isNull);
      expect(api.submits, isEmpty);
    });
  });

  group('the attachment store', () {
    test(
      'adopts a temp photo, stores it relative, and resolves it back',
      () async {
        final docs = Directory('${sandbox.path}/docs')..createSync();
        final temp = Directory('${sandbox.path}/cache')..createSync();
        AttachmentStore.instance.setRootForTesting(
          docs.path,
          tempRoots: [temp.path],
        );
        final picked = File('${temp.path}/IMG_1.jpg')
          ..writeAsBytesSync(const [9]);

        final kept = await AttachmentStore.instance.adopt(
          picked,
          draftLocalId: 'local-1',
        );

        expect(kept.path, startsWith('${docs.path}/attachments/local-1/'));
        expect(kept.existsSync(), isTrue);
        expect(
          picked.existsSync(),
          isFalse,
          reason: 'the scratch copy in the cache folder is removed',
        );

        await outbox.insertDraft(
          localId: 'local-1',
          form: 'F',
          answers: const {},
        );
        await outbox.enqueuePhotoUpload('local-1', 'Q1', kept.path);
        final raw = (await outbox.jobsForDraft('local-1'))
            .single['payload_json'];
        expect(
          jsonDecode(raw as String)['path'],
          startsWith('attachments/'),
          reason: 'stored relative, so a moved app folder still finds it',
        );
        expect((await outbox.pendingUploadListsForDraft('local-1'))['Q1'], [
          kept.path,
        ]);

        await outbox.deleteDraftAndJobs('local-1');
        expect(kept.existsSync(), isFalse);
      },
    );

    test(
      'a file picked from outside the temp folders is left in place',
      () async {
        final docs = Directory('${sandbox.path}/docs')..createSync();
        AttachmentStore.instance.setRootForTesting(docs.path);
        final original = await photo('report.pdf');

        final kept = await AttachmentStore.instance.adopt(
          original,
          draftLocalId: 'd',
        );

        expect(kept.path, isNot(original.path));
        expect(original.existsSync(), isTrue);
      },
    );

    test('files queued by an older version are moved out of temp', () async {
      final docs = Directory('${sandbox.path}/docs')..createSync();
      final temp = Directory('${sandbox.path}/cache')..createSync();
      final old = File('${temp.path}/old.jpg')..writeAsBytesSync(const [1]);
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueuePhotoUpload('d1', 'Q1', old.path);

      AttachmentStore.instance.setRootForTesting(
        docs.path,
        tempRoots: [temp.path],
      );
      await outbox.adoptTempUploadFiles();

      final path = (await outbox.pendingUploadListsForDraft(
        'd1',
      ))['Q1']!.single;
      expect(path, startsWith('${docs.path}/attachments/d1/'));
      expect(File(path).existsSync(), isTrue);
      expect(old.existsSync(), isFalse);
    });
  });

  group('drafts belong to whoever is signed in', () {
    test(
      "one user's queued work is neither shown to nor sent for another",
      () async {
        await outbox.setOwner('alice@site.com');
        await outbox.insertDraft(localId: 'a1', form: 'F', answers: const {});
        await outbox.enqueueIfAbsent('save', 'a1');

        await outbox.setOwner(null); // Alice logs out
        expect(await outbox.pendingJobs(), isEmpty);
        await outbox.setOwner('bob@site.com');

        expect(await outbox.pendingJobs(), isEmpty);
        expect(await outbox.countPending(), 0);
        expect(await outbox.getAllDrafts(), isEmpty);
        await OutboxSync.instance.drainForTesting();
        expect(api.saves, isEmpty, reason: "Bob's session never sends Alice's");

        await outbox.setOwner('Alice@Site.com '); // back, with stray case
        expect(await outbox.countPending(), 1);
        await OutboxSync.instance.drainForTesting();
        expect(api.saves, hasLength(1));
      },
    );

    test('drafts from before owners existed go to the first sign-in, '
        'and every draft gets a request id', () async {
      await outbox.insertDraft(localId: 'old', form: 'F', answers: const {});
      await db.update('drafts', {'owner': null, 'client_uuid': null});

      await outbox.setOwner('alice@site.com');

      final draft = await outbox.getDraft('old');
      expect(draft!['owner'], 'alice@site.com');
      expect(draft['client_uuid'], isNotNull);
    });
  });

  group('request ids', () {
    test('creating a submission carries the draft\'s client id', () async {
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueueIfAbsent('save', 'd1');
      final uuid = (await outbox.getDraft('d1'))!['client_uuid'] as String;

      await OutboxSync.instance.drainForTesting();

      expect(api.saves.single.clientUuid, uuid);
      expect(uuid, hasLength(32));
    });

    test('each queued photo has its own file id', () async {
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueuePhotoUpload('d1', 'Q1', (await photo('a.jpg')).path);
      await outbox.enqueuePhotoUpload('d1', 'Q1', (await photo('b.jpg')).path);

      final ids = [
        for (final j in await outbox.jobsForDraft('d1'))
          jsonDecode(j['payload_json'] as String)['fileId'],
      ];
      expect(ids.toSet(), hasLength(2));
    });
  });

  test('a v5 database upgrades in place, keeping its drafts and jobs', () async {
    final path = '${sandbox.path}/v5.db';
    final v5 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 5,
        onCreate: (d, _) async {
          await d.execute(
            'CREATE TABLE drafts (local_id TEXT PRIMARY KEY, server_name TEXT, '
            'form TEXT NOT NULL, stage TEXT, answers_json TEXT NOT NULL, '
            'state TEXT NOT NULL, error TEXT, updated_at INTEGER NOT NULL, '
            'synced_at INTEGER, skipped_json TEXT)',
          );
          await d.execute(
            'CREATE TABLE outbox (id INTEGER PRIMARY KEY AUTOINCREMENT, '
            'kind TEXT NOT NULL, draft_local_id TEXT NOT NULL, '
            'payload_json TEXT, result TEXT, created_at INTEGER NOT NULL, '
            'attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT)',
          );
          await d.execute(
            'CREATE TABLE cache (key TEXT PRIMARY KEY, json TEXT NOT NULL, '
            'fetched_at INTEGER NOT NULL)',
          );
          await d.insert('drafts', {
            'local_id': 'd1',
            'form': 'F',
            'answers_json': '{"q":"kept"}',
            'state': 'local',
            'updated_at': 1,
          });
          await d.insert('outbox', {
            'kind': 'save',
            'draft_local_id': 'd1',
            'created_at': 1,
          });
        },
      ),
    );
    await v5.close();

    final upgraded = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      path,
    );
    final draft = (await upgraded.query('drafts')).single;
    final job = (await upgraded.query('outbox')).single;
    await upgraded.close();

    expect(draft['answers_json'], contains('kept'));
    expect(draft.containsKey('owner'), isTrue);
    expect(
      job['status'],
      OutboxDatabase.pendingStatus,
      reason: 'jobs queued before the upgrade are still to be sent',
    );
  });
}
