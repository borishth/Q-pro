// Phase 4 of the offline plan: knowing when the server is really there,
// one drainer at a time, giving up loudly, conflicts, and housekeeping.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:q_pro/core/models/permissions.dart';
import 'package:q_pro/core/network/infrive_api.dart';
import 'package:q_pro/core/services/connectivity_service.dart';
import 'package:q_pro/core/storage/attachment_store.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:q_pro/core/storage/outbox_sync.dart';
import 'package:q_pro/core/storage/storage_maintenance.dart';
import 'package:q_pro/core/sync/sync_refresh.dart';
import 'package:q_pro/features/forms/models/form_payload.dart';
import 'package:q_pro/features/forms/models/submission_detail.dart';
import 'package:q_pro/features/forms/models/submission_row.dart';
import 'package:q_pro/features/stages/models/stage_dashboard.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

SubmissionDetail _detail(String name, {String? modified, String? project}) =>
    SubmissionDetail(
      name: name,
      status: 'Draft',
      project: project ?? '',
      stage: '',
      form: const FormPayload(id: '', title: '', version: 1, questions: []),
      answers: const {},
      editable: true,
      permissions: Permissions.none,
      transitions: const [],
      history: const [],
      modified: modified,
    );

class _Api extends InfriveApi {
  _Api() : super(FrappeClient('http://fake.invalid/'));

  final saves = <({String? submission, String? expected, bool force})>[];
  final List<Object> saveFailures = [];
  final refreshed = <String>[];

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
    saves.add((
      submission: submission,
      expected: expectedModified,
      force: force,
    ));
    if (saveFailures.isNotEmpty) throw saveFailures.removeAt(0);
    return _detail(
      submission ?? 'SUB-1',
      modified: '2026-11-26 10:0${saves.length}',
      project: 'P1',
    );
  }

  @override
  Future<SubmissionDetail> getSubmission(String name) async {
    refreshed.add('submission:$name');
    return _detail(name);
  }

  @override
  Future<StageDashboard> getStage(String stage) async {
    refreshed.add('stage:$stage');
    return StageDashboard.fromJson({'id': stage});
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
    refreshed.add('latest:$project:$form:$stage:$limit');
    return const [];
  }
}

void main() {
  setUpAll(sqfliteFfiInit);

  late Database db;
  late _Api api;
  final outbox = OutboxDatabase.instance;

  setUp(() async {
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    outbox.setDatabaseForTesting(db);
    isOnline.value = true;
    api = _Api();
    OutboxSync.resetForTesting();
    OutboxSync.onWorkLeftOver = null;
    OutboxSync.init(api);
  });

  tearDown(() async {
    OutboxSync.onWorkLeftOver = null;
    AttachmentStore.instance.setRootForTesting(null);
    outbox.setDatabaseForTesting(null);
    await db.close();
    isOnline.value = true;
  });

  group('reachability', () {
    late StreamController<bool> iface;
    late List<bool> answers;
    late int pings;
    ConnectivityMonitor? monitor;

    setUp(() {
      iface = StreamController<bool>();
      answers = [];
      pings = 0;
    });

    tearDown(() async {
      await monitor?.dispose();
      monitor = null;
      // Not awaited: a stream no one listened to never finishes closing.
      unawaited(iface.close());
    });

    ConnectivityMonitor start({required bool up}) =>
        monitor = ConnectivityMonitor(
          interfaceUp: iface.stream,
          initiallyUp: up,
          recheckEvery: const Duration(milliseconds: 20),
          probe: () async {
            pings++;
            return answers.isEmpty ? true : answers.removeAt(0);
          },
        );

    test('Wi-Fi without internet behind it reads as offline', () async {
      answers = [false];
      await start(up: true).check();
      expect(isOnline.value, isFalse);
    });

    test('keeps checking until the server answers', () async {
      answers = [false, false, true];
      start(up: true);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(isOnline.value, isTrue);
      expect(pings, greaterThanOrEqualTo(3));
    });

    test('no interface is offline at once, without a ping', () async {
      start(up: true);
      await Future<void>.delayed(Duration.zero);
      pings = 0;
      iface.add(false);
      await Future<void>.delayed(Duration.zero);
      expect(isOnline.value, isFalse);
      expect(pings, 0);
    });

    test('a failed call makes it check again straight away', () async {
      final m = start(up: true);
      await m.check();
      expect(isOnline.value, isTrue);
      answers = [false];
      m.reportFailure();
      await m.check();
      expect(isOnline.value, isFalse);
    });

    test('only a real pong counts as the server', () async {
      Future<bool> answer(http.Response r) =>
          pingProbe('https://site/', client: MockClient((_) async => r))();
      expect(await answer(http.Response('{"message":"pong"}', 200)), isTrue);
      expect(
        await answer(http.Response('<html>Log in to Wi-Fi</html>', 200)),
        isFalse,
        reason: 'a captive portal answers 200 with its own page',
      );
      expect(await answer(http.Response('', 502)), isFalse);
    });
  });

  group('one drainer at a time', () {
    test('a pass waits while another isolate holds the lease', () async {
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueueIfAbsent('save', 'd1');
      await outbox.acquireSyncLease('background', const Duration(minutes: 5));

      await OutboxSync.instance.drainForTesting();
      expect(api.saves, isEmpty);

      await outbox.releaseSyncLease('background');
      await OutboxSync.instance.drainForTesting();
      expect(api.saves, hasLength(1));
    });

    test('an expired lease (its process died) is taken over', () async {
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueueIfAbsent('save', 'd1');
      await db.rawUpdate(
        "UPDATE sync_lease SET holder = 'dead', expires_at = 1 WHERE id = 1",
      );

      await OutboxSync.instance.drainForTesting();
      expect(api.saves, hasLength(1));
    });

    test('the lease is released when the pass ends', () async {
      await OutboxSync.instance.drainForTesting();
      expect(
        await outbox.acquireSyncLease('other', const Duration(minutes: 1)),
        isTrue,
      );
    });
  });

  group('giving up', () {
    test(
      'after the last allowed try the draft is set aside, not retried',
      () async {
        await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
        await outbox.enqueueIfAbsent('save', 'd1');
        await db.update('outbox', {'attempts': OutboxSync.maxAttempts - 1});
        api.saveFailures.add(ApiException('Bad gateway', 502));

        await OutboxSync.instance.drainForTesting();

        final draft = await outbox.getDraft('d1');
        expect(draft!['state'], OutboxDatabase.attentionState);
        expect(draft['error'], contains('${OutboxSync.maxAttempts} tries'));
        expect(await outbox.pendingJobs(), isEmpty);
        expect(OutboxSync.instance.status.value, SyncStatus.idle);

        await outbox.retryDraft('d1');
        await OutboxSync.instance.drainForTesting();
        expect((await outbox.getDraft('d1'))!['server_name'], 'SUB-1');
      },
    );
  });

  group('conflicts', () {
    Future<void> savedDraft() async {
      await outbox.insertDraft(
        localId: 'd1',
        serverName: 'SUB-1',
        form: 'F',
        answers: const {'q': 'mine'},
        state: 'syncing',
      );
      await outbox.setDraftBaseModified('d1', '2026-11-26 09:00');
      await outbox.enqueueIfAbsent('save', 'd1');
    }

    test('an update sends the version it was based on', () async {
      await savedDraft();
      await OutboxSync.instance.drainForTesting();

      expect(api.saves.single.expected, '2026-11-26 09:00');
      expect(
        (await outbox.getDraft('d1'))!['base_modified'],
        '2026-11-26 10:01',
        reason: 'the new server stamp is what the next save compares',
      );
    });

    test(
      "the server's conflict stops the draft for the user to choose",
      () async {
        await savedDraft();
        api.saveFailures.add(
          ValidationException('Changed by someone else', {
            'exc_type': InfriveApi.conflictExcType,
          }),
        );

        await OutboxSync.instance.drainForTesting();

        final draft = await outbox.getDraft('d1');
        expect(draft!['state'], OutboxDatabase.conflictState);
        expect(await outbox.pendingJobs(), isEmpty);
        expect(await outbox.countNeedsAttention(), 1);
        expect((await outbox.getAllDrafts()).single['local_id'], 'd1');
      },
    );

    test('Keep mine resends with force and goes through', () async {
      await savedDraft();
      api.saveFailures.add(
        ValidationException('Changed', {
          'exc_type': InfriveApi.conflictExcType,
        }),
      );
      await OutboxSync.instance.drainForTesting();

      await outbox.keepMineAfterConflict('d1');
      await OutboxSync.instance.drainForTesting();

      expect(api.saves.last.force, isTrue);
      final draft = await outbox.getDraft('d1');
      expect(draft!['state'], isNot(OutboxDatabase.conflictState));
      expect(draft['synced_at'], isNotNull);
    });

    test(
      'an ordinary validation error is not mistaken for a conflict',
      () async {
        await savedDraft();
        api.saveFailures.add(ValidationException('Q4 is required'));
        await OutboxSync.instance.drainForTesting();
        expect(
          (await outbox.getDraft('d1'))!['state'],
          OutboxDatabase.attentionState,
        );
      },
    );
  });

  group('after a sync', () {
    test('screens are told which form and stage changed', () async {
      await outbox.insertDraft(
        localId: 'd1',
        form: 'F',
        stage: 'S1',
        answers: const {},
      );
      await outbox.enqueueIfAbsent('save', 'd1');

      await OutboxSync.instance.drainForTesting();

      final synced = OutboxSync.instance.lastSynced.value!;
      expect(synced.serverName, 'SUB-1');
      expect(synced.stage, 'S1');
      expect(synced.project, 'P1');
    });

    test('the saved copies it touched are refreshed', () async {
      await SyncCacheRefresher(api).refresh(
        const SyncedDraft(
          localId: 'd1',
          serverName: 'SUB-1',
          form: 'F',
          stage: 'S1',
          project: 'P1',
        ),
      );
      expect(
        api.refreshed,
        containsAll(['submission:SUB-1', 'stage:S1', 'latest:P1:F:S1:1']),
      );
    });

    test('work queued offline asks for a background run', () async {
      var asked = 0;
      OutboxSync.onWorkLeftOver = () => asked++;
      isOnline.value = false;
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueueIfAbsent('save', 'd1');

      await OutboxSync.instance.drainForTesting();

      expect(asked, 1);
    });
  });

  group('storage cleanup', () {
    final now = DateTime(2026, 11, 26);
    int daysAgo(int d) =>
        now.subtract(Duration(days: d)).millisecondsSinceEpoch;

    test(
      'removes old receipts and empty fills, keeps anything unsent',
      () async {
        Future<void> draft(String id, Map<String, Object?> extra) async {
          await outbox.insertDraft(localId: id, form: 'F', answers: const {});
          await db.update(
            'drafts',
            extra,
            where: 'local_id = ?',
            whereArgs: [id],
          );
        }

        await draft('old-receipt', {'synced_at': daysAgo(30)});
        await draft('new-receipt', {'synced_at': daysAgo(2)});
        await draft('stuck', {
          'synced_at': daysAgo(30),
          'state': OutboxDatabase.attentionState,
        });
        await draft('old-empty', {
          'state': 'scratch',
          'updated_at': daysAgo(9),
        });
        await draft('old-started', {
          'state': 'scratch',
          'updated_at': daysAgo(9),
          'answers_json': '{"q":"x"}',
        });
        await draft('queued', {'synced_at': daysAgo(30)});
        await outbox.enqueueIfAbsent('save', 'queued');

        final report = await StorageMaintenance.run(now: now);

        final left = {for (final r in await db.query('drafts')) r['local_id']};
        expect(left, {'new-receipt', 'stuck', 'old-started', 'queued'});
        expect(report.receipts, 1);
        expect(report.emptyFills, 1);
      },
    );

    test('drops only form definitions nothing uses any more', () async {
      Future<void> put(String key, Object json, int fetchedAt) async {
        await outbox.cachePut(key, json);
        await db.update(
          'cache',
          {'fetched_at': fetchedAt},
          where: 'key = ?',
          whereArgs: [key],
        );
      }

      await put('form:OLD', {'id': 'OLD'}, daysAgo(60));
      await put('form:LISTED', {'id': 'LISTED'}, daysAgo(60));
      await put('form:DRAFTED', {'id': 'DRAFTED'}, daysAgo(60));
      await put('form:RECENT', {'id': 'RECENT'}, daysAgo(3));
      await put('stage:S1', {
        'forms': [
          {'id': 'LISTED'},
        ],
      }, daysAgo(1));
      await outbox.insertDraft(
        localId: 'd',
        form: 'DRAFTED',
        answers: const {},
      );

      await StorageMaintenance.run(now: now);

      expect(await outbox.cacheGet('form:OLD'), isNull);
      expect(await outbox.cacheGet('form:LISTED'), isNotNull);
      expect(await outbox.cacheGet('form:DRAFTED'), isNotNull);
      expect(await outbox.cacheGet('form:RECENT'), isNotNull);
    });

    test('deletes stray attachment files, never a queued one', () async {
      final root = await Directory.systemTemp.createTemp('qpro-clean-');
      addTearDown(() => root.deleteSync(recursive: true));
      AttachmentStore.instance.setRootForTesting(root.path);
      final dir = Directory('${root.path}/attachments/d1')
        ..createSync(recursive: true);
      final queued = File('${dir.path}/queued.jpg')..writeAsBytesSync([1]);
      final stray = File('${dir.path}/stray.jpg')..writeAsBytesSync([1]);
      await outbox.insertDraft(localId: 'd1', form: 'F', answers: const {});
      await outbox.enqueuePhotoUpload('d1', 'Q1', queued.path);
      final raw = (await outbox.jobsForDraft('d1')).single['payload_json'];
      expect(jsonDecode(raw as String)['path'], startsWith('attachments/'));

      final report = await StorageMaintenance.run(
        now: DateTime.now().add(const Duration(days: 2)),
      );

      expect(queued.existsSync(), isTrue);
      expect(stray.existsSync(), isFalse);
      expect(report.files, 1);
    });
  });
}
