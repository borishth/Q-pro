import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

/// Local SQLite outbox for offline writes (Flutter API Guide section 10).
/// The Frappe mobile SDK's own sync targets doctypes; Infrive's API is
/// custom RPCs, so the app keeps this small outbox instead of using
/// `sdk.sync`/`sdk.repository`.
///
/// `drafts` holds the latest known answers for a submission the user is
/// filling, keyed by a locally-generated id until the server assigns a
/// real name. `outbox` holds pending `save`/`upload`/`submit` jobs against
/// a draft, oldest first — `upload` jobs carry a `payload_json` with the
/// question id and the local file path to send. `cache` holds each form's
/// question payload and the last successful list/detail responses the
/// user has seen, so the app has something to show offline.
class OutboxDatabase {
  OutboxDatabase._();
  static final OutboxDatabase instance = OutboxDatabase._();

  /// `drafts.state` of a form that's been started but never saved or
  /// submitted — kept off the Drafts screen and out of the pending count.
  static const scratchState = 'scratch';

  /// `drafts.state` of a draft that's been submitted — not merely saved.
  /// Reopening one can't submit again; the form screen says so.
  static const syncedState = 'synced';

  Database? _db;

  Future<Database> get _database async => _db ??= await _open();

  Future<Database> _open() async {
    final path = await getDatabasesPath();
    return openDatabase(
      '$path/q_pro_outbox.db',
      version: 5,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE drafts (
        local_id TEXT PRIMARY KEY,
        server_name TEXT,
        form TEXT NOT NULL,
        stage TEXT,
        answers_json TEXT NOT NULL,
        state TEXT NOT NULL,
        error TEXT,
        updated_at INTEGER NOT NULL,
        synced_at INTEGER,
        skipped_json TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL,
        draft_local_id TEXT NOT NULL,
        payload_json TEXT,
        result TEXT,
        created_at INTEGER NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        last_error TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE cache (
        key TEXT PRIMARY KEY,
        json TEXT NOT NULL,
        fetched_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE outbox ADD COLUMN payload_json TEXT');
    }
    if (oldVersion < 3) {
      await db.execute('ALTER TABLE outbox ADD COLUMN result TEXT');
    }
    if (oldVersion < 4) {
      await db.execute('ALTER TABLE drafts ADD COLUMN synced_at INTEGER');
    }
    if (oldVersion < 5) {
      await db.execute('ALTER TABLE drafts ADD COLUMN skipped_json TEXT');
    }
  }

  /// Opens a database with this class's exact schema via [factory] at
  /// [path] — for tests to get an isolated (typically in-memory) instance
  /// with `sqflite_common_ffi` instead of the real on-device one. Not used
  /// by production code.
  @visibleForTesting
  static Future<Database> openForTesting(
    DatabaseFactory factory,
    String path,
  ) {
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 5,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
  }

  /// Points this singleton at [db] instead of the real device database —
  /// for tests. Pass null to release it (e.g. in `tearDown`).
  @visibleForTesting
  void setDatabaseForTesting(Database? db) {
    _db = db;
  }

  // ---- drafts

  /// [state] is `local` for a draft that's headed to the server, or
  /// [scratchState] for a form the user has opened and started filling but
  /// not yet saved or submitted — it lives only on the device, and is
  /// handed back by [getScratchDraft] the next time that form is opened.
  Future<void> insertDraft({
    required String localId,
    String? serverName,
    required String form,
    String? stage,
    required Map<String, dynamic> answers,
    String state = 'local',
  }) async {
    final db = await _database;
    await db.insert('drafts', {
      'local_id': localId,
      'server_name': serverName,
      'form': form,
      'stage': stage,
      'answers_json': jsonEncode(answers),
      'state': state,
      'error': null,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'synced_at': null,
      'skipped_json': null,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// The unsaved in-progress fill for [form] on [stage], if the user left
  /// one behind — null when nothing is waiting.
  Future<Map<String, dynamic>?> getScratchDraft(String form, String? stage) async {
    final db = await _database;
    final rows = await db.query(
      'drafts',
      where: stage == null
          ? 'state = ? AND form = ? AND stage IS NULL'
          : 'state = ? AND form = ? AND stage = ?',
      whereArgs: [scratchState, form, ?stage],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  /// The local draft already editing server submission [serverName] and
  /// not yet submitted, if there is one. Reopening a returned (rework)
  /// submission continues it instead of starting a second copy. A row
  /// left in [syncedState] by the original submit is not a match.
  Future<Map<String, dynamic>?> findOpenDraftForSubmission(
    String serverName,
  ) async {
    final db = await _database;
    final rows = await db.query(
      'drafts',
      where: 'server_name = ? AND state != ? AND state != ?',
      whereArgs: [serverName, syncedState, scratchState],
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<Map<String, dynamic>?> getDraft(String localId) async {
    final db = await _database;
    final rows =
        await db.query('drafts', where: 'local_id = ?', whereArgs: [localId]);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> updateDraftAnswers(
    String localId,
    Map<String, dynamic> answers,
  ) async {
    final db = await _database;
    await db.update(
      'drafts',
      {
        'answers_json': jsonEncode(answers),
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Which questions the user stepped past on this draft, and the last
  /// "skip section" batch per section so its Undo survives too. Kept beside
  /// the answers rather than inside them: a skip is a note to the user and
  /// must never be sent to the server as if it were an answer.
  Future<void> updateDraftSkips(
    String localId, {
    required Set<String> questionIds,
    required Map<String, List<String>> sectionBatches,
  }) async {
    final db = await _database;
    final empty = questionIds.isEmpty && sectionBatches.isEmpty;
    await db.update(
      'drafts',
      {
        'skipped_json': empty
            ? null
            : jsonEncode({
                'questions': questionIds.toList(),
                'sections': sectionBatches,
              }),
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  Future<void> setDraftServerName(String localId, String serverName) async {
    final db = await _database;
    await db.update(
      'drafts',
      {'server_name': serverName, 'state': 'syncing'},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  Future<void> setDraftState(
    String localId,
    String state, {
    String? error,
  }) async {
    final db = await _database;
    await db.update(
      'drafts',
      {'state': state, 'error': error},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Drafts the Drafts screen shows: stuck (`attention`), still carrying
  /// a queued job, or already pushed by the outbox and kept as a done
  /// receipt until the user clears it ([markDraftSynced]).
  ///
  /// Every draft keeps a local row — even one saved or submitted straight
  /// to the server without ever touching the outbox — so filtering on
  /// `state` alone would wrongly list already-synced online drafts as
  /// "waiting to sync" forever. A draft the server already has carries a
  /// `server_name` ([setDraftServerName]) and, if it went through the
  /// queue, a `synced_at` stamp; one saved straight to the server has the
  /// name without the stamp, and stays off the screen. A draft kept only
  /// on this device has neither, and belongs on the screen: it is work
  /// the server has not heard of, which is the whole point of the list.
  /// A `scratch` fill was abandoned before anything was entered, so it's
  /// never listed.
  Future<List<Map<String, dynamic>>> getAllDrafts() async {
    final db = await _database;
    return db.rawQuery('''
      SELECT DISTINCT d.* FROM drafts d
      WHERE d.state != '$scratchState'
        AND (d.state = 'attention'
         OR d.server_name IS NULL
         OR d.synced_at IS NOT NULL
         OR EXISTS (SELECT 1 FROM outbox o WHERE o.draft_local_id = d.local_id))
      ORDER BY d.updated_at DESC
    ''');
  }

  /// Stamps a draft as finished syncing: the outbox has drained its last
  /// job without an error. The row deliberately stays behind so the
  /// Drafts screen can show it as done — rather than silently dropping it
  /// off the list the moment the queue empties, which gave no
  /// confirmation that anything had actually gone through. Queueing
  /// anything new for the draft clears the stamp again.
  ///
  /// Deliberately leaves `state` alone: a drained queue means "the device
  /// has nothing left to push", which is not the same as [syncedState]
  /// ("submitted") — an offline Save Draft drains with nothing submitted.
  Future<void> markDraftSynced(String localId) async {
    final db = await _database;
    await db.update(
      'drafts',
      {'error': null, 'synced_at': DateTime.now().millisecondsSinceEpoch},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Drops the "done" stamp so a draft that's been given fresh work to do
  /// reads as pending again instead of still showing as synced.
  Future<void> _clearSyncedMark(DatabaseExecutor db, String localId) async {
    await db.update(
      'drafts',
      {'synced_at': null},
      where: 'local_id = ? AND synced_at IS NOT NULL',
      whereArgs: [localId],
    );
  }

  /// Forgets every already-synced draft in one go — the Drafts screen's
  /// "Clear synced" action. Only touches rows with nothing left queued,
  /// so a draft that's been edited again since is left alone.
  Future<int> clearSyncedDrafts() async {
    final db = await _database;
    return db.rawDelete('''
      DELETE FROM drafts
      WHERE synced_at IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM outbox o WHERE o.draft_local_id = local_id)
    ''');
  }

  /// Clears a draft's `attention` error and re-queues a `save` so it's
  /// tried again (e.g. after a transient validation problem was fixed
  /// server-side, or the user just wants another attempt).
  Future<void> retryDraft(String localId) async {
    final draft = await getDraft(localId);
    if (draft == null) return;
    await setDraftState(
      localId,
      draft['server_name'] == null ? 'local' : 'syncing',
    );
    await enqueueIfAbsent('save', localId);
  }

  /// Permanently discards a draft and any jobs still queued against it —
  /// does not delete anything already synced to the server.
  Future<void> deleteDraftAndJobs(String localId) async {
    final db = await _database;
    await db.delete('outbox', where: 'draft_local_id = ?', whereArgs: [localId]);
    await db.delete('drafts', where: 'local_id = ?', whereArgs: [localId]);
  }

  // ---- outbox

  /// Queues [kind] (`save` or `submit`) for [draftLocalId] unless a job of
  /// that kind is already pending for it, so repeated edits don't pile up
  /// duplicate jobs. [payload] rides along for the few jobs that need more
  /// than the draft itself — a `submit`'s comment, say — and is read back
  /// when the queue runs the job, long after the screen that queued it.
  Future<void> enqueueIfAbsent(
    String kind,
    String draftLocalId, {
    Map<String, dynamic>? payload,
  }) async {
    final db = await _database;
    final existing = await db.query(
      'outbox',
      where: 'kind = ? AND draft_local_id = ?',
      whereArgs: [kind, draftLocalId],
    );
    if (existing.isNotEmpty) return;
    await db.insert('outbox', {
      'kind': kind,
      'draft_local_id': draftLocalId,
      'payload_json': payload == null || payload.isEmpty
          ? null
          : jsonEncode(payload),
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'attempts': 0,
      'last_error': null,
    });
    await _clearSyncedMark(db, draftLocalId);
  }

  /// Queues a `save` for [draftLocalId] and moves any `upload` jobs already
  /// waiting on it to the back of the queue, so the draft's `save` always
  /// runs first. A photo picked while the form was still unsaved was queued
  /// before any `save` existed; left in place it would run (and defer) ahead
  /// of the `save` it depends on, and a later `submit` could overtake it.
  Future<void> enqueueSaveAheadOfUploads(String draftLocalId) async {
    final db = await _database;
    await db.transaction((txn) async {
      final hasSave = (await txn.query(
        'outbox',
        where: "kind = 'save' AND draft_local_id = ?",
        whereArgs: [draftLocalId],
      ))
          .isNotEmpty;
      if (!hasSave) {
        await txn.insert('outbox', {
          'kind': 'save',
          'draft_local_id': draftLocalId,
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'attempts': 0,
          'last_error': null,
        });
      }

      final uploads = await txn.query(
        'outbox',
        where: "kind = 'upload' AND draft_local_id = ?",
        whereArgs: [draftLocalId],
        orderBy: 'id ASC',
      );
      for (final upload in uploads) {
        await txn.delete('outbox', where: 'id = ?', whereArgs: [upload['id']]);
        await txn.insert('outbox', {
          for (final e in upload.entries)
            if (e.key != 'id') e.key: e.value,
        });
      }

      await _clearSyncedMark(txn, draftLocalId);
    });
  }

  /// Queues an `upload` job for [questionId] on [draftLocalId], replacing
  /// any not-yet-processed upload already queued for that question (e.g.
  /// the user picked a different photo before the first one synced).
  Future<void> enqueueUpload(
    String draftLocalId,
    String questionId,
    String path,
  ) async {
    final db = await _database;
    await db.delete(
      'outbox',
      where: "kind = 'upload' AND draft_local_id = ? AND payload_json LIKE ?",
      whereArgs: [draftLocalId, '%"questionId":"$questionId"%'],
    );
    await db.insert('outbox', {
      'kind': 'upload',
      'draft_local_id': draftLocalId,
      'payload_json': jsonEncode({'questionId': questionId, 'path': path}),
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'attempts': 0,
      'last_error': null,
    });
    await _clearSyncedMark(db, draftLocalId);
  }

  /// Unsent drafts someone has actually worked on, keyed `stage::form` (stage
  /// empty when null) to the newest one's local id — what the project forms
  /// list shows as In Progress. Includes a fill that was started and left
  /// (a scratch row with at least one answer), a saved or queued draft, and
  /// one needing attention. Leaves out a scratch row that was only opened
  /// (no answers), a submitted draft, and one already queued to submit.
  Future<Map<String, String>> inProgressDraftsByFormStage() async {
    final db = await _database;
    final rows = await db.rawQuery('''
      SELECT d.local_id, d.form, d.stage, d.state, d.answers_json
      FROM drafts d
      WHERE d.state != '$syncedState'
        AND NOT EXISTS (SELECT 1 FROM outbox o
                        WHERE o.draft_local_id = d.local_id AND o.kind = 'submit')
      ORDER BY d.updated_at DESC
    ''');
    final result = <String, String>{};
    for (final row in rows) {
      final answers = (row['answers_json'] as String?)?.trim() ?? '';
      if (row['state'] == scratchState && (answers.isEmpty || answers == '{}')) {
        continue;
      }
      result.putIfAbsent(
        '${row['stage'] ?? ''}::${row['form']}',
        () => row['local_id'] as String,
      );
    }
    return result;
  }

  /// Queues one more photo for [questionId] on [draftLocalId], alongside any
  /// already waiting, for questions that take several photos. Uploading it
  /// adds its link to the answer's list instead of replacing the answer
  /// (`append` in the payload). The same file queued twice is kept once.
  Future<void> enqueuePhotoUpload(
    String draftLocalId,
    String questionId,
    String path,
  ) async {
    final db = await _database;
    for (final row in await _uploadRows(db, draftLocalId)) {
      final payload = _uploadPayload(row);
      if (payload['questionId'] == questionId && payload['path'] == path) {
        await db.delete('outbox', where: 'id = ?', whereArgs: [row['id']]);
      }
    }
    await db.insert('outbox', {
      'kind': 'upload',
      'draft_local_id': draftLocalId,
      'payload_json': jsonEncode({
        'questionId': questionId,
        'path': path,
        'append': true,
      }),
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'attempts': 0,
      'last_error': null,
    });
    await _clearSyncedMark(db, draftLocalId);
  }

  /// Drops queued uploads for [questionId] on [draftLocalId]: every one, or
  /// only the one for [path]. For a photo the user removed, or a question
  /// hidden by a `depends_on` rule, so the stale file never reaches the
  /// server.
  Future<void> cancelUpload(
    String draftLocalId,
    String questionId, {
    String? path,
  }) async {
    final db = await _database;
    for (final row in await _uploadRows(db, draftLocalId)) {
      final payload = _uploadPayload(row);
      if (payload['questionId'] != questionId) continue;
      if (path != null && payload['path'] != path) continue;
      await db.delete('outbox', where: 'id = ?', whereArgs: [row['id']]);
    }
  }

  /// questionId -> every local file still waiting to upload for it, oldest
  /// first. The multi-photo counterpart of [pendingUploadsForDraft].
  Future<Map<String, List<String>>> pendingUploadListsForDraft(
    String draftLocalId,
  ) async {
    final db = await _database;
    final result = <String, List<String>>{};
    for (final row in await _uploadRows(db, draftLocalId)) {
      final payload = _uploadPayload(row);
      final questionId = payload['questionId'];
      final path = payload['path'];
      if (questionId is String && path is String) {
        result.putIfAbsent(questionId, () => []).add(path);
      }
    }
    return result;
  }

  /// Whether outbox job [id] is still queued: false once it was cancelled.
  Future<bool> jobExists(int id) async {
    final db = await _database;
    final rows = await db.query(
      'outbox',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isNotEmpty;
  }

  Future<List<Map<String, dynamic>>> _uploadRows(
    Database db,
    String draftLocalId,
  ) =>
      db.query(
        'outbox',
        where: "kind = 'upload' AND draft_local_id = ?",
        whereArgs: [draftLocalId],
        orderBy: 'id ASC',
      );

  static Map<String, dynamic> _uploadPayload(Map<String, dynamic> row) {
    final raw = row['payload_json'] as String?;
    if (raw == null) return const {};
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : const {};
  }

  Future<List<Map<String, dynamic>>> pendingJobs() async {
    final db = await _database;
    return db.query('outbox', orderBy: 'id ASC');
  }

  /// questionId -> local file path for every not-yet-processed `upload`
  /// job on [draftLocalId] — used to restore the "picked but not yet
  /// uploaded" preview when a draft is reopened for editing.
  Future<Map<String, String>> pendingUploadsForDraft(String draftLocalId) async {
    final db = await _database;
    final rows = await db.query(
      'outbox',
      where: "kind = 'upload' AND draft_local_id = ?",
      whereArgs: [draftLocalId],
    );
    final result = <String, String>{};
    for (final row in rows) {
      final payloadJson = row['payload_json'] as String?;
      if (payloadJson == null) continue;
      final payload = jsonDecode(payloadJson) as Map<String, dynamic>;
      result[payload['questionId'] as String] = payload['path'] as String;
    }
    return result;
  }

  /// Jobs currently queued against [draftLocalId], oldest first — for the
  /// Drafts screen's per-file waiting/uploading/retrying breakdown.
  Future<List<Map<String, dynamic>>> jobsForDraft(String draftLocalId) async {
    final db = await _database;
    return db.query(
      'outbox',
      where: 'draft_local_id = ?',
      whereArgs: [draftLocalId],
      orderBy: 'id ASC',
    );
  }

  /// `upload` jobs currently queued against [draftLocalId] — the
  /// Drafts screen's per-file waiting/uploading/retrying breakdown.
  Future<List<Map<String, dynamic>>> uploadJobsForDraft(
    String draftLocalId,
  ) async {
    final db = await _database;
    return db.query(
      'outbox',
      where: "kind = 'upload' AND draft_local_id = ?",
      whereArgs: [draftLocalId],
      orderBy: 'id ASC',
    );
  }

  /// Whether anything is still queued against [draftLocalId] — the
  /// outbox asks after finishing a job to decide if the draft is done.
  Future<bool> hasPendingJobs(String draftLocalId) async {
    final db = await _database;
    final rows = await db.query(
      'outbox',
      columns: ['id'],
      where: 'draft_local_id = ?',
      whereArgs: [draftLocalId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> deleteJob(int id) async {
    final db = await _database;
    await db.delete('outbox', where: 'id = ?', whereArgs: [id]);
  }

  /// Records what a job actually produced (a new submission name for
  /// `save`, a file URL for `upload`) *before* the caller touches the
  /// `drafts` row or deletes the job. If the app is killed between the
  /// server confirming success and that bookkeeping finishing, the next
  /// launch sees this already set and skips repeating the network call
  /// — the fix for retries creating duplicate files or submissions.
  Future<void> setJobResult(int id, String result) async {
    final db = await _database;
    await db.update(
      'outbox',
      {'result': result},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> bumpAttempt(int id, String error) async {
    final db = await _database;
    await db.rawUpdate(
      'UPDATE outbox SET attempts = attempts + 1, last_error = ? WHERE id = ?',
      [error, id],
    );
  }

  Future<int> countPending() async {
    final db = await _database;
    final result = await db.rawQuery('''
      SELECT COUNT(*) AS c FROM outbox o
      LEFT JOIN drafts d ON d.local_id = o.draft_local_id
      WHERE d.state IS NULL OR d.state != '$scratchState'
    ''');
    return (result.first['c'] as int?) ?? 0;
  }

  // ---- generic JSON cache (form payloads, and last-seen list/detail
  // responses so a read has something to fall back to while offline)

  Future<void> cachePut(String key, Object json) async {
    final db = await _database;
    await db.insert(
      'cache',
      {
        'key': key,
        'json': jsonEncode(json),
        'fetched_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Returns the decoded JSON for [key] — a `Map` or a `List` depending on
  /// what was cached — or null if nothing has been cached yet.
  Future<dynamic> cacheGet(String key) async {
    final db = await _database;
    final rows = await db.query('cache', where: 'key = ?', whereArgs: [key]);
    if (rows.isEmpty) return null;
    return jsonDecode(rows.first['json'] as String);
  }

  /// Clears the permission-filtered read caches on sign-out or user
  /// change (guide section 12.6): projects, hierarchy, stage, submission
  /// and inbox entries. Form-payload caches (`form:<id>`) are left alone
  /// — they're just question schemas, not permission-filtered, and
  /// keeping them lets the device still fill known forms offline after
  /// signing back in.
  Future<void> clearReadCache() async {
    final db = await _database;
    await db.delete(
      'cache',
      where: "key = 'projects' OR key = 'inbox' OR key = 'notifications' "
          "OR key LIKE 'hierarchy:%' "
          "OR key LIKE 'stage:%' OR key LIKE 'submission:%' OR key LIKE 'submissions:%'",
    );
  }
}
