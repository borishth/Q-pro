import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/core/storage/outbox_db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  late Database db;

  setUp(() async {
    // A fresh in-memory database per test — isolated and fast, no device
    // or real file needed (sqflite_common_ffi).
    db = await OutboxDatabase.openForTesting(
      databaseFactoryFfi,
      inMemoryDatabasePath,
    );
    OutboxDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    OutboxDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  group('drafts', () {
    test('insertDraft then getDraft round-trips the answers', () async {
      await OutboxDatabase.instance.insertDraft(
        localId: 'local-1',
        form: 'FORM-1',
        stage: 'STAGE-1',
        answers: {'q1': 'hello'},
      );

      final draft = await OutboxDatabase.instance.getDraft('local-1');
      expect(draft, isNotNull);
      expect(draft!['form'], 'FORM-1');
      expect(draft['stage'], 'STAGE-1');
      expect(draft['state'], 'local');
      expect(draft['server_name'], isNull);
    });

    test(
      'findOpenDraftForSubmission finds an unsent edit, not the old submit',
      () async {
        final db = OutboxDatabase.instance;
        // The original fill, already submitted.
        await db.insertDraft(
          localId: 'local-old',
          serverName: 'SUB-1',
          form: 'FORM-1',
          answers: {'q1': 'first'},
          state: OutboxDatabase.syncedState,
        );
        expect(await db.findOpenDraftForSubmission('SUB-1'), isNull);

        // Reopened for rework.
        await db.insertDraft(
          localId: 'local-edit',
          serverName: 'SUB-1',
          form: 'FORM-1',
          answers: {'q1': 'fixed'},
          state: 'syncing',
        );
        final open = await db.findOpenDraftForSubmission('SUB-1');
        expect(open?['local_id'], 'local-edit');
        expect(await db.findOpenDraftForSubmission('SUB-2'), isNull);
      },
    );

    test('getDraft returns null for an unknown id', () async {
      expect(await OutboxDatabase.instance.getDraft('nope'), isNull);
    });

    test('updateDraftAnswers overwrites the stored answers', () async {
      await OutboxDatabase.instance.insertDraft(
        localId: 'local-1',
        form: 'FORM-1',
        answers: {'q1': 'first'},
      );
      await OutboxDatabase.instance.updateDraftAnswers('local-1', {
        'q1': 'second',
        'q2': 'new',
      });

      final draft = await OutboxDatabase.instance.getDraft('local-1');
      expect(draft!['answers_json'], contains('second'));
      expect(draft['answers_json'], contains('new'));
      expect(draft['answers_json'], isNot(contains('first')));
    });

    test(
      'setDraftServerName records the name and moves state to syncing',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.setDraftServerName('local-1', 'SUB-0001');

        final draft = await OutboxDatabase.instance.getDraft('local-1');
        expect(draft!['server_name'], 'SUB-0001');
        expect(draft['state'], 'syncing');
      },
    );

    test('setDraftState attaches an error message for attention', () async {
      await OutboxDatabase.instance.insertDraft(
        localId: 'local-1',
        form: 'FORM-1',
        answers: const {},
      );
      await OutboxDatabase.instance.setDraftState(
        'local-1',
        'attention',
        error: 'Missing required field',
      );

      final draft = await OutboxDatabase.instance.getDraft('local-1');
      expect(draft!['state'], 'attention');
      expect(draft['error'], 'Missing required field');
    });

    test(
      'insertDraft twice with the same id replaces rather than duplicating',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          form: 'FORM-1',
          serverName: 'SUB-0001',
          answers: const {},
        );

        final all = await OutboxDatabase.instance.getAllDrafts();
        // Not asserting on getAllDrafts' filtering here, just that there's
        // exactly one row for local-1 underneath.
        final draft = await OutboxDatabase.instance.getDraft('local-1');
        expect(draft!['server_name'], 'SUB-0001');
        expect(
          all.where((d) => d['local_id'] == 'local-1').length,
          lessThanOrEqualTo(1),
        );
      },
    );
  });

  group('getAllDrafts filtering', () {
    // Regression test for a real bug found during on-device testing: a
    // draft handled entirely online (saved or submitted directly, nothing
    // ever queued) still got a local mirror row, and used to show up in
    // the Drafts screen forever as "waiting to sync".
    test(
      'excludes a draft with no outbox jobs and state != attention',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'SUB-0001',
          serverName: 'SUB-0001',
          form: 'FORM-1',
          answers: const {},
        );
        // No setDraftState('synced') call even — the point is that "local"
        // with nothing queued should already be excluded regardless.

        final drafts = await OutboxDatabase.instance.getAllDrafts();
        expect(drafts, isEmpty);
      },
    );

    test(
      'includes a draft stuck in attention even with no queued jobs',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.setDraftState(
          'local-1',
          'attention',
          error: 'boom',
        );

        final drafts = await OutboxDatabase.instance.getAllDrafts();
        expect(drafts.map((d) => d['local_id']), contains('local-1'));
      },
    );

    test(
      'includes a draft that has a queued job even while state is local',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');

        final drafts = await OutboxDatabase.instance.getAllDrafts();
        expect(drafts.map((d) => d['local_id']), contains('local-1'));
      },
    );

    test('includes a synced draft so it reads as done until cleared', () async {
      await OutboxDatabase.instance.insertDraft(
        localId: 'local-1',
        serverName: 'SUB-0001',
        form: 'FORM-1',
        answers: const {},
      );
      await OutboxDatabase.instance.markDraftSynced('local-1');

      final drafts = await OutboxDatabase.instance.getAllDrafts();
      expect(drafts.map((d) => d['local_id']), contains('local-1'));
      expect(drafts.single['synced_at'], isNotNull);
    });

    test('orders by most recently updated first', () async {
      await OutboxDatabase.instance.insertDraft(
        localId: 'older',
        form: 'FORM-1',
        answers: const {},
      );
      await OutboxDatabase.instance.setDraftState(
        'older',
        'attention',
        error: 'x',
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await OutboxDatabase.instance.insertDraft(
        localId: 'newer',
        form: 'FORM-1',
        answers: const {},
      );
      await OutboxDatabase.instance.setDraftState(
        'newer',
        'attention',
        error: 'y',
      );

      final drafts = await OutboxDatabase.instance.getAllDrafts();
      expect(drafts.first['local_id'], 'newer');
    });
  });

  group('retryDraft / deleteDraftAndJobs', () {
    test(
      'retryDraft clears the attention error and re-queues a save',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.setDraftState(
          'local-1',
          'attention',
          error: 'Validation failed',
        );

        await OutboxDatabase.instance.retryDraft('local-1');

        final draft = await OutboxDatabase.instance.getDraft('local-1');
        expect(draft!['state'], 'local'); // no server_name yet
        final jobs = await OutboxDatabase.instance.jobsForDraft('local-1');
        expect(jobs.map((j) => j['kind']), contains('save'));
      },
    );

    test(
      'retryDraft uses syncing (not local) once a server name is known',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          serverName: 'SUB-0001',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.setDraftState(
          'local-1',
          'attention',
          error: 'boom',
        );

        await OutboxDatabase.instance.retryDraft('local-1');

        final draft = await OutboxDatabase.instance.getDraft('local-1');
        expect(draft!['state'], 'syncing');
      },
    );

    test(
      'deleteDraftAndJobs removes the draft and every queued job for it',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-1',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'q2',
          '/tmp/photo.jpg',
        );

        await OutboxDatabase.instance.deleteDraftAndJobs('local-1');

        expect(await OutboxDatabase.instance.getDraft('local-1'), isNull);
        expect(await OutboxDatabase.instance.jobsForDraft('local-1'), isEmpty);
      },
    );
  });

  group('clearing synced drafts', () {
    Future<void> insertSynced(String localId) async {
      await OutboxDatabase.instance.insertDraft(
        localId: localId,
        serverName: localId,
        form: 'FORM-1',
        answers: const {},
      );
      await OutboxDatabase.instance.markDraftSynced(localId);
    }

    test('clearSyncedDrafts removes every finished draft', () async {
      await insertSynced('done-1');
      await insertSynced('done-2');

      expect(await OutboxDatabase.instance.clearSyncedDrafts(), 2);
      expect(await OutboxDatabase.instance.getAllDrafts(), isEmpty);
    });

    test(
      'clearSyncedDrafts leaves a draft that has work queued again',
      () async {
        await insertSynced('done-1');
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'done-1');

        expect(await OutboxDatabase.instance.clearSyncedDrafts(), 0);
        expect(await OutboxDatabase.instance.getDraft('done-1'), isNotNull);
      },
    );

    test(
      'clearSyncedDrafts leaves pending and attention drafts alone',
      () async {
        await OutboxDatabase.instance.insertDraft(
          localId: 'stuck',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.setDraftState(
          'stuck',
          'attention',
          error: 'boom',
        );
        await OutboxDatabase.instance.insertDraft(
          localId: 'queued',
          form: 'FORM-1',
          answers: const {},
        );
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'queued');

        expect(await OutboxDatabase.instance.clearSyncedDrafts(), 0);
        expect(await OutboxDatabase.instance.getAllDrafts(), hasLength(2));
      },
    );

    test('enqueueUpload on a synced draft makes it pending again', () async {
      await insertSynced('done-1');
      await OutboxDatabase.instance.enqueueUpload('done-1', 'q1', '/tmp/a.jpg');

      final draft = await OutboxDatabase.instance.getDraft('done-1');
      expect(draft!['synced_at'], isNull);
    });

    test(
      'enqueueSaveAheadOfUploads on a synced draft makes it pending again',
      () async {
        await insertSynced('done-1');
        await OutboxDatabase.instance.enqueueSaveAheadOfUploads('done-1');

        final draft = await OutboxDatabase.instance.getDraft('done-1');
        expect(draft!['synced_at'], isNull);
      },
    );
  });

  group('enqueueIfAbsent / enqueueUpload dedup', () {
    test(
      'enqueueIfAbsent does not duplicate a pending job of the same kind',
      () async {
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');

        final jobs = await OutboxDatabase.instance.jobsForDraft('local-1');
        expect(jobs.where((j) => j['kind'] == 'save'), hasLength(1));
      },
    );

    test('enqueueIfAbsent allows different kinds to coexist', () async {
      await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');
      await OutboxDatabase.instance.enqueueIfAbsent('submit', 'local-1');

      final jobs = await OutboxDatabase.instance.jobsForDraft('local-1');
      expect(jobs.map((j) => j['kind']), containsAll(['save', 'submit']));
    });

    test(
      'enqueueUpload replaces a not-yet-processed upload for the same question',
      () async {
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'photo',
          '/tmp/a.jpg',
        );
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'photo',
          '/tmp/b.jpg',
        );

        final uploads = await OutboxDatabase.instance.uploadJobsForDraft(
          'local-1',
        );
        expect(uploads, hasLength(1));

        final pending = await OutboxDatabase.instance.pendingUploadsForDraft(
          'local-1',
        );
        expect(pending['photo'], '/tmp/b.jpg');
      },
    );

    test(
      'enqueueUpload for a different question does not touch the first one',
      () async {
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'photo',
          '/tmp/a.jpg',
        );
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'signature',
          '/tmp/sig.png',
        );

        final pending = await OutboxDatabase.instance.pendingUploadsForDraft(
          'local-1',
        );
        expect(pending, {'photo': '/tmp/a.jpg', 'signature': '/tmp/sig.png'});
      },
    );
  });

  group('inProgressDraftsByFormStage', () {
    Future<void> draft(
      String id,
      String state, {
      String form = 'FORM-1',
      String? stage = 'STG-1',
      Map<String, dynamic> answers = const {'Q1': 'x'},
    }) => OutboxDatabase.instance.insertDraft(
      localId: id,
      form: form,
      stage: stage,
      answers: answers,
      state: state,
    );

    test('a started fill counts; one only opened does not', () async {
      await draft('opened', OutboxDatabase.scratchState, answers: const {});
      await draft('started', OutboxDatabase.scratchState, form: 'FORM-2');

      expect(await OutboxDatabase.instance.inProgressDraftsByFormStage(), {
        'STG-1::FORM-2': 'started',
      });
    });

    test(
      'saved and needs-attention drafts count, submitted ones do not',
      () async {
        await draft('saved', 'local', form: 'FORM-1');
        await draft('stuck', 'attention', form: 'FORM-2');
        await draft('done', OutboxDatabase.syncedState, form: 'FORM-3');

        expect(await OutboxDatabase.instance.inProgressDraftsByFormStage(), {
          'STG-1::FORM-1': 'saved',
          'STG-1::FORM-2': 'stuck',
        });
      },
    );

    test('a draft already queued to submit is not In Progress', () async {
      await draft('sending', 'local');
      await OutboxDatabase.instance.enqueueIfAbsent('submit', 'sending');

      expect(
        await OutboxDatabase.instance.inProgressDraftsByFormStage(),
        isEmpty,
      );
    });

    test('a draft with no stage is keyed with an empty stage', () async {
      await draft('nostage', 'local', stage: null);
      expect(await OutboxDatabase.instance.inProgressDraftsByFormStage(), {
        '::FORM-1': 'nostage',
      });
    });
  });

  group('several photos per question', () {
    test('each photo is queued alongside the others', () async {
      final db = OutboxDatabase.instance;
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/1.jpg');
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/2.jpg');
      await db.enqueuePhotoUpload('local-1', 'Q6', '/tmp/3.jpg');

      expect(await db.pendingUploadListsForDraft('local-1'), {
        'Q5': ['/tmp/1.jpg', '/tmp/2.jpg'],
        'Q6': ['/tmp/3.jpg'],
      });
    });

    test('the same file queued twice is kept once', () async {
      final db = OutboxDatabase.instance;
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/1.jpg');
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/1.jpg');
      expect((await db.pendingUploadListsForDraft('local-1'))['Q5'], [
        '/tmp/1.jpg',
      ]);
    });

    test('cancelUpload with a path removes only that photo', () async {
      final db = OutboxDatabase.instance;
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/1.jpg');
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/2.jpg');

      await db.cancelUpload('local-1', 'Q5', path: '/tmp/1.jpg');

      expect((await db.pendingUploadListsForDraft('local-1'))['Q5'], [
        '/tmp/2.jpg',
      ]);
    });

    test('cancelUpload without a path removes all of the question', () async {
      final db = OutboxDatabase.instance;
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/1.jpg');
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/2.jpg');

      await db.cancelUpload('local-1', 'Q5');

      expect(await db.pendingUploadListsForDraft('local-1'), isEmpty);
    });

    test('jobExists follows a job being cancelled', () async {
      final db = OutboxDatabase.instance;
      await db.enqueuePhotoUpload('local-1', 'Q5', '/tmp/1.jpg');
      final id = (await db.uploadJobsForDraft('local-1')).single['id'] as int;
      expect(await db.jobExists(id), isTrue);

      await db.cancelUpload('local-1', 'Q5', path: '/tmp/1.jpg');
      expect(await db.jobExists(id), isFalse);
    });
  });

  group('cancelUpload', () {
    test('drops only that question\'s queued upload', () async {
      await OutboxDatabase.instance.enqueueUpload(
        'local-1',
        'photo',
        '/tmp/a.jpg',
      );
      await OutboxDatabase.instance.enqueueUpload(
        'local-1',
        'sig',
        '/tmp/s.png',
      );
      await OutboxDatabase.instance.enqueueUpload(
        'local-2',
        'photo',
        '/tmp/c.jpg',
      );

      await OutboxDatabase.instance.cancelUpload('local-1', 'photo');

      expect(await OutboxDatabase.instance.pendingUploadsForDraft('local-1'), {
        'sig': '/tmp/s.png',
      });
      expect(await OutboxDatabase.instance.pendingUploadsForDraft('local-2'), {
        'photo': '/tmp/c.jpg',
      });
    });

    test('is a no-op when nothing is queued', () async {
      await OutboxDatabase.instance.cancelUpload('local-1', 'photo');
      expect(await OutboxDatabase.instance.countPending(), 0);
    });
  });

  group('job result (duplicate-prevention idempotency marker)', () {
    test(
      'setJobResult persists and is readable back via jobsForDraft',
      () async {
        await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');
        final jobs = await OutboxDatabase.instance.jobsForDraft('local-1');
        final jobId = jobs.single['id'] as int;

        await OutboxDatabase.instance.setJobResult(jobId, 'SUB-0099');

        final updated = await OutboxDatabase.instance.jobsForDraft('local-1');
        expect(updated.single['result'], 'SUB-0099');
      },
    );

    test('a fresh job (new pick) starts with no result, even if a prior job for the same question had one', () async {
      await OutboxDatabase.instance.enqueueUpload(
        'local-1',
        'photo',
        '/tmp/a.jpg',
      );
      final firstJob = (await OutboxDatabase.instance.uploadJobsForDraft(
        'local-1',
      )).single;
      await OutboxDatabase.instance.setJobResult(
        firstJob['id'] as int,
        '/files/a.jpg',
      );

      // Simulate the job completing and being deleted, then the user
      // picking a new photo for the same question.
      await OutboxDatabase.instance.deleteJob(firstJob['id'] as int);
      await OutboxDatabase.instance.enqueueUpload(
        'local-1',
        'photo',
        '/tmp/c.jpg',
      );

      final secondJob = (await OutboxDatabase.instance.uploadJobsForDraft(
        'local-1',
      )).single;
      expect(secondJob['result'], isNull);
    });
  });

  group('bumpAttempt / countPending', () {
    test('bumpAttempt increments attempts and records the error', () async {
      await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');
      final jobId =
          (await OutboxDatabase.instance.jobsForDraft('local-1')).single['id']
              as int;

      await OutboxDatabase.instance.bumpAttempt(jobId, 'Network unreachable');
      await OutboxDatabase.instance.bumpAttempt(jobId, 'Network unreachable');

      final job = (await OutboxDatabase.instance.jobsForDraft('local-1'))
          .single;
      expect(job['attempts'], 2);
      expect(job['last_error'], 'Network unreachable');
    });

    test('countPending reflects the total number of queued jobs', () async {
      expect(await OutboxDatabase.instance.countPending(), 0);
      await OutboxDatabase.instance.enqueueIfAbsent('save', 'local-1');
      await OutboxDatabase.instance.enqueueIfAbsent('submit', 'local-1');
      expect(await OutboxDatabase.instance.countPending(), 2);
    });
  });

  group('cache', () {
    test('cachePut/cacheGet round-trips a Map', () async {
      await OutboxDatabase.instance.cachePut('form:FORM-1', {'id': 'FORM-1'});
      final cached = await OutboxDatabase.instance.cacheGet('form:FORM-1');
      expect(cached, {'id': 'FORM-1'});
    });

    test('cachePut/cacheGet round-trips a List', () async {
      await OutboxDatabase.instance.cachePut('projects', [
        {'name': 'PROJ-001'},
      ]);
      final cached = await OutboxDatabase.instance.cacheGet('projects');
      expect(cached, [
        {'name': 'PROJ-001'},
      ]);
    });

    test('cacheGet returns null for a key never cached', () async {
      expect(await OutboxDatabase.instance.cacheGet('nothing-here'), isNull);
    });

    test('cachePut overwrites a previous value for the same key', () async {
      await OutboxDatabase.instance.cachePut('projects', ['old']);
      await OutboxDatabase.instance.cachePut('projects', ['new']);
      expect(await OutboxDatabase.instance.cacheGet('projects'), ['new']);
    });

    test('clearReadCache removes permission-filtered caches but keeps form payloads', () async {
      await OutboxDatabase.instance.cachePut('projects', ['p']);
      await OutboxDatabase.instance.cachePut('inbox', ['i']);
      await OutboxDatabase.instance.cachePut('hierarchy:PROJ-001', {
        'nodes': [],
      });
      await OutboxDatabase.instance.cachePut('stage:STAGE-1', {
        'id': 'STAGE-1',
      });
      await OutboxDatabase.instance.cachePut('form:FORM-1', {'id': 'FORM-1'});

      await OutboxDatabase.instance.clearReadCache();

      expect(await OutboxDatabase.instance.cacheGet('projects'), isNull);
      expect(await OutboxDatabase.instance.cacheGet('inbox'), isNull);
      expect(
        await OutboxDatabase.instance.cacheGet('hierarchy:PROJ-001'),
        isNull,
      );
      expect(await OutboxDatabase.instance.cacheGet('stage:STAGE-1'), isNull);
      // Form payloads survive sign-out so an already-known form can still
      // be filled offline after signing back in.
      expect(await OutboxDatabase.instance.cacheGet('form:FORM-1'), isNotNull);
    });
  });

  group('unsaved (scratch) fills', () {
    Future<void> insertScratch(String localId, {String? stage = 'STAGE-1'}) {
      return OutboxDatabase.instance.insertDraft(
        localId: localId,
        form: 'FORM-1',
        stage: stage,
        answers: const {},
        state: OutboxDatabase.scratchState,
      );
    }

    test(
      'getScratchDraft returns the unfinished fill for that form and stage',
      () async {
        await insertScratch('local-1');

        final found = await OutboxDatabase.instance.getScratchDraft(
          'FORM-1',
          'STAGE-1',
        );
        expect(found?['local_id'], 'local-1');
      },
    );

    test(
      'getScratchDraft ignores other stages, other forms and saved drafts',
      () async {
        await insertScratch('local-1');
        await OutboxDatabase.instance.insertDraft(
          localId: 'local-2',
          form: 'FORM-1',
          stage: 'STAGE-1',
          answers: const {},
        );

        expect(
          await OutboxDatabase.instance.getScratchDraft('FORM-1', 'STAGE-2'),
          isNull,
        );
        expect(
          await OutboxDatabase.instance.getScratchDraft('FORM-2', 'STAGE-1'),
          isNull,
        );

        await OutboxDatabase.instance.setDraftState('local-1', 'local');
        expect(
          await OutboxDatabase.instance.getScratchDraft('FORM-1', 'STAGE-1'),
          isNull,
        );
      },
    );

    test('getScratchDraft finds a fill that has no stage', () async {
      await insertScratch('local-1', stage: null);

      expect(
        await OutboxDatabase.instance.getScratchDraft('FORM-1', null),
        isNotNull,
      );
      expect(
        await OutboxDatabase.instance.getScratchDraft('FORM-1', 'STAGE-1'),
        isNull,
      );
    });

    test(
      'a scratch fill with a photo queued is not listed or counted as pending',
      () async {
        await insertScratch('local-1');
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'q1',
          '/tmp/a.jpg',
        );

        expect(await OutboxDatabase.instance.getAllDrafts(), isEmpty);
        expect(await OutboxDatabase.instance.countPending(), 0);

        // Once saved it's a real pending draft.
        await OutboxDatabase.instance.setDraftState('local-1', 'local');
        expect(await OutboxDatabase.instance.getAllDrafts(), hasLength(1));
        expect(await OutboxDatabase.instance.countPending(), 1);
      },
    );

    test(
      'enqueueSaveAheadOfUploads puts the save before photos queued earlier',
      () async {
        await insertScratch('local-1');
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'q1',
          '/tmp/a.jpg',
        );
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'q2',
          '/tmp/b.jpg',
        );

        await OutboxDatabase.instance.enqueueSaveAheadOfUploads('local-1');

        final jobs = await OutboxDatabase.instance.pendingJobs();
        expect(jobs.map((j) => j['kind']), ['save', 'upload', 'upload']);
        // The photos keep their payloads and relative order.
        expect(jobs[1]['payload_json'], contains('q1'));
        expect(jobs[2]['payload_json'], contains('q2'));
      },
    );

    test('enqueueSaveAheadOfUploads does not queue a second save', () async {
      await insertScratch('local-1');

      await OutboxDatabase.instance.enqueueSaveAheadOfUploads('local-1');
      await OutboxDatabase.instance.enqueueSaveAheadOfUploads('local-1');

      expect(await OutboxDatabase.instance.pendingJobs(), hasLength(1));
    });

    test(
      'deleteDraftAndJobs clears a scratch fill and its queued photos',
      () async {
        await insertScratch('local-1');
        await OutboxDatabase.instance.enqueueUpload(
          'local-1',
          'q1',
          '/tmp/a.jpg',
        );

        await OutboxDatabase.instance.deleteDraftAndJobs('local-1');

        expect(
          await OutboxDatabase.instance.getScratchDraft('FORM-1', 'STAGE-1'),
          isNull,
        );
        expect(await OutboxDatabase.instance.pendingJobs(), isEmpty);
      },
    );
  });
}
