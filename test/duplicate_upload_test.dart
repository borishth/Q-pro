// Phase 4 (no backend changes): an upload whose reply was lost is found
// on the server instead of being sent again, and the phone keeps its copy
// of a photo until the server's form points at it.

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
import 'package:q_pro/core/storage/storage_maintenance.dart';
import 'package:q_pro/core/storage/upload_checker.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/submission_detail.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _me = 'ravi@site.com';

/// Frappe with S3 storage: every upload makes a new File row (its own
/// duplicate check never fires), a name already on its disk gets a
/// six-character suffix, and the File list shows a user their own files.
class _Server extends InfriveApi {
  _Server() : super(FrappeClient('http://fake.invalid/'));

  final files = <Map<String, dynamic>>[];
  final saves = <Map<String, dynamic>>[];
  int uploads = 0;
  int listings = 0;

  bool loseUploadReply = false;
  bool uploadUnreachable = false;
  Object? uploadRefusal;
  bool renameOnStore = false;
  Object? listingError;
  bool failSaves = false;

  Future<String> upload(File f, {required String submission}) async {
    if (uploadUnreachable) throw NetworkException('No internet connection');
    if (uploadRefusal != null) throw uploadRefusal!;
    uploads++;
    var name = f.uri.pathSegments.last;
    if (renameOnStore) {
      final dot = name.lastIndexOf('.');
      name = '${name.substring(0, dot)}a1b2c3${name.substring(dot)}';
    }
    final url = '/api/method/infrive_app.api.files.download?file=$uploads';
    files.add({'file_name': name, 'file_url': url, 'owner': _me});
    if (loseUploadReply) {
      loseUploadReply = false;
      throw NetworkException('Upload failed: connection reset');
    }
    return url;
  }

  @override
  Future<List<Map<String, dynamic>>> uploadedFiles(String submission) async {
    listings++;
    if (listingError != null) throw listingError!;
    return files;
  }

  SubmissionDetail _detail(String name) => SubmissionDetail(
    name: name,
    status: 'Draft',
    project: 'P',
    stage: 'S',
    form: const FormPayload(id: 'F', title: '', version: 1, questions: []),
    answers: const {},
    editable: true,
    permissions: Permissions.none,
    transitions: const [],
    history: const [],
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
    if (failSaves) throw ApiException('Bad Gateway', 502);
    saves.add(Map.of(answers ?? const {}));
    return _detail(submission ?? 'SUB-1');
  }

  @override
  Future<SubmissionDetail> getSubmission(String name) async => _detail(name);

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
  late Directory dir;
  final outbox = OutboxDatabase.instance;

  void startSync() {
    OutboxSync.resetForTesting();
    OutboxSync.init(
      server,
      upload: (f, {required String submission, String? clientFileId}) =>
          server.upload(f, submission: submission),
    );
  }

  setUp(() async {
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    outbox.setDatabaseForTesting(db);
    await outbox.setOwner(_me);
    dir = await Directory.systemTemp.createTemp('qpro-upload-');
    isOnline.value = true;
    server = _Server();
    startSync();
  });

  tearDown(() async {
    AttachmentStore.instance.setRootForTesting(null);
    outbox.setDatabaseForTesting(null);
    await db.close();
    dir.deleteSync(recursive: true);
  });

  /// A saved draft (so it has its server name) with one photo queued.
  Future<File> queuePhoto([String name = '1732600000000000_IMG_1.jpg']) async {
    await outbox.insertDraft(
      localId: 'd1',
      serverName: 'SUB-1',
      form: 'F',
      stage: 'S',
      answers: const {},
      state: 'syncing',
    );
    final f = File('${dir.path}/$name')..writeAsBytesSync([1, 2, 3]);
    await outbox.enqueuePhotoUpload('d1', 'photos', f.path);
    return f;
  }

  Future<List> photoAnswer() async {
    final d = (await outbox.getDraft('d1'))!;
    final raw = d['answers_json'] as String;
    return RegExp(r'files\.download\?file=\d+').allMatches(raw).toList();
  }

  group('an upload whose reply was lost', () {
    test('is found on the server instead of being sent again', () async {
      await queuePhoto();
      server.loseUploadReply = true;

      await OutboxSync.instance.drainForTesting(); // stored, reply lost
      await OutboxSync.instance.drainForTesting(); // checks first

      expect(server.uploads, 1, reason: 'no second copy on the server');
      expect(server.files, hasLength(1));
      expect(await photoAnswer(), hasLength(1));
      expect(server.saves.last['photos'], hasLength(1));
    });

    test('is found after the app was killed in between', () async {
      await queuePhoto();
      server.loseUploadReply = true;
      await OutboxSync.instance.drainForTesting();

      startSync(); // a fresh start of the app
      await OutboxSync.instance.drainForTesting();

      expect(server.uploads, 1);
      expect(await photoAnswer(), hasLength(1));
    });

    test('is found when Frappe renamed it on storing', () async {
      server.renameOnStore = true;
      await queuePhoto();
      server.loseUploadReply = true;
      await OutboxSync.instance.drainForTesting();
      await OutboxSync.instance.drainForTesting();
      expect(server.uploads, 1);
    });

    test('that never reached the server is sent again', () async {
      await queuePhoto();
      server.uploadUnreachable = true;
      await OutboxSync.instance.drainForTesting();
      expect(server.uploads, 0);

      server.uploadUnreachable = false;
      await OutboxSync.instance.drainForTesting();
      expect(server.uploads, 1);
      expect(await photoAnswer(), hasLength(1));
    });

    test("isn't confused with someone else's file of the same name", () async {
      final f = await queuePhoto();
      server.files.add({
        'file_name': f.uri.pathSegments.last,
        'file_url': '/elsewhere',
        'owner': 'other@site.com',
      });
      await outbox.markUploadSent(
        (await outbox.jobsForDraft('d1')).single['id'] as int,
      );

      await OutboxSync.instance.drainForTesting();

      expect(server.uploads, 1, reason: 'sent as its own file');
      expect(
        server.saves.last['photos'].toString(),
        isNot(contains('elsewhere')),
      );
    });

    test('is sent again when the File list is not allowed', () async {
      await queuePhoto();
      server.loseUploadReply = true;
      await OutboxSync.instance.drainForTesting();
      server.listingError = AuthException('Not permitted', 403);

      await OutboxSync.instance.drainForTesting();

      expect(
        server.uploads,
        2,
        reason: 'a possible duplicate, rather than a photo left unsent',
      );
      expect(await photoAnswer(), hasLength(1));
    });

    test('waits when the check itself cannot reach the server', () async {
      await queuePhoto();
      server.loseUploadReply = true;
      await OutboxSync.instance.drainForTesting();
      server.listingError = NetworkException('No internet connection');

      await OutboxSync.instance.drainForTesting();
      expect(server.uploads, 1);

      server.listingError = null;
      await OutboxSync.instance.drainForTesting();
      expect(server.uploads, 1);
      expect(await photoAnswer(), hasLength(1));
    });
  });

  test('a refused upload stored nothing, so the retry does no check', () async {
    await queuePhoto();
    server.uploadRefusal = const UploadRejected(413, 'Too large');
    await OutboxSync.instance.drainForTesting();
    expect((await outbox.jobsForDraft('d1')).single['upload_sent_at'], isNull);

    server.uploadRefusal = null;
    await outbox.retryDraft('d1');
    await OutboxSync.instance.drainForTesting();
    expect(server.listings, 0);
    expect(server.uploads, 1);
  });

  group("the phone's copy of a photo", () {
    test('is kept until the save carrying its link goes through', () async {
      final f = await queuePhoto();
      server.failSaves = true;

      await OutboxSync.instance.drainForTesting();

      expect(server.uploads, 1);
      expect(
        f.existsSync(),
        isTrue,
        reason: "the server's form doesn't point at it yet",
      );

      server.failSaves = false;
      await OutboxSync.instance.drainForTesting();
      expect(server.saves.last['photos'], hasLength(1));
      expect(f.existsSync(), isFalse, reason: 'confirmed, so released');
    });

    test('is not swept away by the daily cleanup while kept', () async {
      AttachmentStore.instance.setRootForTesting(dir.path);
      final kept = File('${dir.path}/attachments/d1/1_IMG.jpg')
        ..createSync(recursive: true)
        ..writeAsBytesSync([1]);
      await outbox.insertDraft(
        localId: 'd1',
        serverName: 'SUB-1',
        form: 'F',
        answers: const {},
      );
      await outbox.addUploadedPath('d1', kept.path);

      await StorageMaintenance.run(
        now: DateTime.now().add(const Duration(days: 3)),
      );

      expect(kept.existsSync(), isTrue);
    });

    test('is deleted at once when the photo was removed meanwhile', () async {
      final f = await queuePhoto();
      // The user removes the photo while it's uploading.
      final realUpload = server.upload;
      OutboxSync.resetForTesting();
      OutboxSync.init(
        server,
        upload:
            (file, {required String submission, String? clientFileId}) async {
              final url = await realUpload(file, submission: submission);
              await outbox.cancelUpload('d1', 'photos');
              return url;
            },
      );

      await OutboxSync.instance.drainForTesting();

      expect(f.existsSync(), isFalse);
      expect(await photoAnswer(), isEmpty);
    });
  });

  group('UploadChecker', () {
    test('a name with Frappe\'s six-character suffix is the same file', () {
      expect(UploadChecker.sameName('17_IMG.jpg', '17_IMG.jpg'), isTrue);
      expect(UploadChecker.sameName('17_IMGa1b2c3.jpg', '17_IMG.jpg'), isTrue);
      expect(UploadChecker.sameName('17_IMG2.jpg', '17_IMG.jpg'), isFalse);
      expect(UploadChecker.sameName('17_IMGa1b2c3.png', '17_IMG.jpg'), isFalse);
    });

    test('takes the oldest of this user\'s matching files', () {
      final url = UploadChecker.match(
        [
          {'file_name': 'x.jpg', 'file_url': '/a', 'owner': 'other@site.com'},
          {'file_name': 'x.jpg', 'file_url': '/b', 'owner': _me},
          {'file_name': 'x.jpg', 'file_url': '/c', 'owner': _me},
        ],
        fileName: 'x.jpg',
        me: _me,
      );
      expect(url, '/b');
    });
  });
}
