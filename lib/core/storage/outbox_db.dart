import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../utils/ids.dart';
import 'attachment_store.dart';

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

  /// `drafts.state` of a draft the server refused (or whose file is gone).
  /// Its queued jobs wait, untouched, until the user retries or edits it.
  static const attentionState = 'attention';

  /// `outbox.status` of a job still to be tried.
  static const pendingStatus = 'pending';

  /// `outbox.status` of a job the server refused, or that can't run (its
  /// file is missing). Kept — not deleted — so a retry can send exactly
  /// what was asked for in the first place.
  static const failedStatus = 'failed';

  /// `drafts.state` of a draft the server says was changed by someone
  /// else since this phone last saw it. Waits, like [attentionState], for
  /// the user to keep their version or take the server's.
  static const conflictState = 'conflict';

  static const schemaVersion = 12;

  Database? _db;

  /// Who is signed in: drafts are kept per user, and only theirs are shown
  /// or sent. Null while signed out, which hides everyone's. Rows written
  /// before drafts had an owner are null too, and are handed to the first
  /// user to sign in afterwards ([setOwner]).
  String? _owner;
  String? get currentOwner => _owner;

  Future<Database> get _database async => _db ??= await _open();

  /// The database itself, for housekeeping that spans tables
  /// ([StorageMaintenance]). Everything else goes through this class.
  Future<Database> get rawDatabase => _database;

  Future<Database> _open() async {
    final path = await getDatabasesPath();
    return openDatabase(
      '$path/q_pro_outbox.db',
      version: schemaVersion,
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
    await _upgradeTo6(db);
    await _upgradeTo7(db);
    await _upgradeTo8(db);
    await _upgradeTo9(db);
    await _upgradeTo10(db);
    await _upgradeTo11(db);
    await _upgradeTo12(db);
  }

  /// `drafts.save_sent_json`: the answers every update save carried since
  /// the last reply that arrived (a list, oldest first), recorded just
  /// before each goes out and cleared when a reply arrives. If replies are
  /// lost, the server may hold any one of them without the phone knowing —
  /// and without this, the next save would read the phone's own change as
  /// someone else's and report a conflict that isn't one.
  static Future<void> _upgradeTo12(Database db) async {
    await db.execute('ALTER TABLE drafts ADD COLUMN save_sent_json TEXT');
  }

  /// Conflict detection by answers (the server's `modified` stamp doesn't
  /// change when answers are edited, so it can't be used):
  /// - `server_answers_json`: the server's answers as they were the last
  ///   time this draft was in step with it — the common ancestor a change
  ///   on either side is measured from.
  /// - `conflict_json`: when a save found the same questions changed on
  ///   the phone and on the server, differently — those questions and the
  ///   server's answers to them, for the user to choose between.
  static Future<void> _upgradeTo11(Database db) async {
    await db.execute('ALTER TABLE drafts ADD COLUMN server_answers_json TEXT');
    await db.execute('ALTER TABLE drafts ADD COLUMN conflict_json TEXT');
  }

  /// Bookkeeping for photo and file uploads, which the server can't spot
  /// a repeat of either (with S3 storage, Frappe's own duplicate check
  /// never finds the earlier copy):
  /// - `outbox.upload_sent_at`: set just before an upload is sent, cleared
  ///   once its outcome is known. Still set means the file may have reached
  ///   the server without the phone hearing back.
  /// - `drafts.uploaded_paths_json`: files on this phone that have reached
  ///   the server but that the server's copy of the form doesn't point at
  ///   yet. Kept until the draft's save or submit carrying their links goes
  ///   through, then deleted.
  static Future<void> _upgradeTo10(Database db) async {
    await db.execute('ALTER TABLE outbox ADD COLUMN upload_sent_at INTEGER');
    await db.execute('ALTER TABLE drafts ADD COLUMN uploaded_paths_json TEXT');
  }

  /// Bookkeeping for submitting, which isn't safe to repeat either: a
  /// repeat is refused at best, and in a workflow state that still allows
  /// edits it could move the submission on a second time.
  /// - `submit_sent_at`: set just before a submit is sent, cleared once its
  ///   outcome is known.
  /// - `submit_base_history`: how many workflow history rows the
  ///   submission had just before that send. Every workflow action adds
  ///   one, naming who did it, in the same transaction — so a new row by
  ///   this user since then means the submit went through.
  static Future<void> _upgradeTo9(Database db) async {
    await db.execute('ALTER TABLE drafts ADD COLUMN submit_sent_at INTEGER');
    await db.execute(
      'ALTER TABLE drafts ADD COLUMN submit_base_history INTEGER',
    );
  }

  /// Bookkeeping for creating a draft's submission on the server, the one
  /// request that isn't safe to repeat (the backend has no way to spot a
  /// repeat). Recorded on the draft, not on a job, because both the form
  /// screen and the outbox can create:
  /// - `create_sent_at`: set just before a create is sent, cleared once its
  ///   outcome is known. Still set means a create may have reached the
  ///   server without the phone hearing back.
  /// - `create_sent_json`: the answers that create carried, to recognise
  ///   the submission it made.
  /// - `create_baseline_json`: this user's drafts of the form on the stage
  ///   that already existed before the first attempt, so an older draft
  ///   with the same answers is never mistaken for the new one.
  static Future<void> _upgradeTo8(Database db) async {
    await db.execute('ALTER TABLE drafts ADD COLUMN create_sent_at INTEGER');
    await db.execute('ALTER TABLE drafts ADD COLUMN create_sent_json TEXT');
    await db.execute('ALTER TABLE drafts ADD COLUMN create_baseline_json TEXT');
  }

  /// `drafts.base_modified`: the server's `modified` stamp of the version
  /// this draft was last in step with, for conflict checks. `sync_lease`:
  /// one row naming which isolate may drain the outbox right now — the
  /// app and a background task can both be alive, and must never send the
  /// same job twice.
  static Future<void> _upgradeTo7(Database db) async {
    await db.execute('ALTER TABLE drafts ADD COLUMN base_modified TEXT');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_lease (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        holder TEXT,
        expires_at INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'INSERT OR IGNORE INTO sync_lease (id, holder, expires_at) VALUES (1, NULL, 0)',
    );
  }

  /// Owner and client id on drafts, a status on jobs, and the indexes the
  /// per-user queries lean on.
  static Future<void> _upgradeTo6(Database db) async {
    await db.execute('ALTER TABLE drafts ADD COLUMN owner TEXT');
    await db.execute('ALTER TABLE drafts ADD COLUMN client_uuid TEXT');
    await db.execute(
      "ALTER TABLE outbox ADD COLUMN status TEXT NOT NULL DEFAULT '$pendingStatus'",
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_outbox_draft ON outbox(draft_local_id, status)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_drafts_owner_state ON drafts(owner, state)',
    );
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
    if (oldVersion < 6) {
      await _upgradeTo6(db);
    }
    if (oldVersion < 7) {
      await _upgradeTo7(db);
    }
    if (oldVersion < 8) {
      await _upgradeTo8(db);
    }
    if (oldVersion < 9) {
      await _upgradeTo9(db);
    }
    if (oldVersion < 10) {
      await _upgradeTo10(db);
    }
    if (oldVersion < 11) {
      await _upgradeTo11(db);
    }
    if (oldVersion < 12) {
      await _upgradeTo12(db);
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
        version: schemaVersion,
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
    _owner = null;
  }

  // ---- owner

  /// Normalised so the same person signing in by username or by email,
  /// with stray case or spaces, still finds their own drafts.
  static String? _normaliseOwner(String? owner) {
    final o = owner?.trim().toLowerCase();
    return o == null || o.isEmpty ? null : o;
  }

  /// Sets who is signed in ([owner] is the session's user id; null signs
  /// everyone out of the queue). Drafts from before drafts had an owner
  /// are claimed by this user, and any draft still without a client id
  /// gets one.
  Future<void> setOwner(String? owner) async {
    _owner = _normaliseOwner(owner);
    final db = await _database;
    if (_owner != null) {
      await db.update(
        'drafts',
        {'owner': _owner},
        where: 'owner IS NULL',
      );
    }
    final missing = await db.query(
      'drafts',
      columns: ['local_id'],
      where: 'client_uuid IS NULL',
    );
    for (final row in missing) {
      await db.update(
        'drafts',
        {'client_uuid': newClientId()},
        where: 'local_id = ?',
        whereArgs: [row['local_id']],
      );
    }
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
      'owner': _owner,
      'client_uuid': newClientId(),
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// The unsaved in-progress fill for [form] on [stage], if the user left
  /// one behind — null when nothing is waiting.
  Future<Map<String, dynamic>?> getScratchDraft(String form, String? stage) async {
    final db = await _database;
    final rows = await db.query(
      'drafts',
      where: stage == null
          ? 'owner IS ? AND state = ? AND form = ? AND stage IS NULL'
          : 'owner IS ? AND state = ? AND form = ? AND stage = ?',
      whereArgs: [_owner, scratchState, form, ?stage],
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
      where: 'owner IS ? AND server_name = ? AND state != ? AND state != ?',
      whereArgs: [_owner, serverName, syncedState, scratchState],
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

  /// Writes only [changes] into the draft's answers, leaving every other
  /// answer as the database has it. A null value is kept as an explicit
  /// blank — the user cleared it, and the server must hear so.
  Future<void> patchDraftAnswers(
    String localId,
    Map<String, Object?> changes,
  ) async {
    if (changes.isEmpty) return;
    final db = await _database;
    await db.transaction((txn) => _patchAnswersIn(txn, localId, changes));
  }

  static Future<void> _patchAnswersIn(
    DatabaseExecutor db,
    String localId,
    Map<String, Object?> changes,
  ) async {
    final rows = await db.query(
      'drafts',
      columns: ['answers_json'],
      where: 'local_id = ?',
      whereArgs: [localId],
    );
    if (rows.isEmpty) return;
    final raw = rows.first['answers_json'] as String?;
    final answers = raw == null || raw.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(raw) as Map);
    answers.addAll(changes);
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

  /// Records the server's answers as the draft's common ancestor: they are
  /// what the server holds right after a save, a create or an open. Any
  /// save that was in flight has its outcome now, so its record goes.
  Future<void> setServerSnapshot(
    String localId,
    Map<String, dynamic> serverAnswers,
  ) async {
    final db = await _database;
    await db.update(
      'drafts',
      {
        'server_answers_json': jsonEncode(serverAnswers),
        'save_sent_json': null,
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Notes, just before an update save goes out, the answers it carries —
  /// alongside those of earlier saves still unanswered.
  Future<void> markSaveSent(String localId, Map<String, dynamic> sent) async {
    final db = await _database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'drafts',
        columns: ['save_sent_json'],
        where: 'local_id = ?',
        whereArgs: [localId],
      );
      if (rows.isEmpty) return;
      final all = decodeSentSaves(rows.first['save_sent_json'] as String?)
        ..add(sent);
      await txn.update(
        'drafts',
        {'save_sent_json': jsonEncode(all)},
        where: 'local_id = ?',
        whereArgs: [localId],
      );
    });
  }

  /// The answers of each unanswered save recorded by [markSaveSent].
  static List<Map<String, dynamic>> decodeSentSaves(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    final list = decoded is List ? decoded : [decoded];
    return [
      for (final m in list)
        if (m is Map) Map<String, dynamic>.from(m),
    ];
  }

  /// Records the questions in conflict and the server's answers to them.
  Future<void> setConflict(String localId, Map<String, dynamic> theirs) async {
    final db = await _database;
    await db.update(
      'drafts',
      {'conflict_json': jsonEncode(theirs)},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  Future<void> clearConflict(String localId) async {
    final db = await _database;
    await db.update(
      'drafts',
      {'conflict_json': null},
      where: 'local_id = ? AND conflict_json IS NOT NULL',
      whereArgs: [localId],
    );
  }

  /// After a conflict: takes the server's answers to the questions that
  /// changed on both sides, keeps every other change made on the phone,
  /// and puts the draft's jobs back in line.
  Future<void> resolveConflictWithTheirs(String localId) async {
    final db = await _database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'drafts',
        columns: ['conflict_json'],
        where: 'local_id = ?',
        whereArgs: [localId],
      );
      final raw = rows.isEmpty ? null : rows.first['conflict_json'] as String?;
      if (raw != null) {
        await _patchAnswersIn(
          txn,
          localId,
          Map<String, Object?>.from(jsonDecode(raw) as Map),
        );
      }
      await txn.update(
        'drafts',
        {'conflict_json': null},
        where: 'local_id = ?',
        whereArgs: [localId],
      );
      await _reviveIn(txn, localId);
    });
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

  /// Records the server's name for the draft. Its create is settled with
  /// it, in the same write, so a crash can never leave the name recorded
  /// but the create still looking unanswered (or the reverse).
  Future<void> setDraftServerName(String localId, String serverName) async {
    final db = await _database;
    await db.update(
      'drafts',
      {
        'server_name': serverName,
        'state': 'syncing',
        'create_sent_at': null,
        'create_sent_json': null,
        'create_baseline_json': null,
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  // ---- creating on the server (see _upgradeTo8)

  /// Notes, before a create is sent, that it is about to be and what it
  /// carries. [baseline] is kept from the first attempt on: later attempts
  /// pass null and leave it as it was.
  Future<void> markCreateSent(
    String localId, {
    required Map<String, dynamic> answers,
    List<String>? baseline,
  }) async {
    final db = await _database;
    await db.update(
      'drafts',
      {
        'create_sent_at': DateTime.now().millisecondsSinceEpoch,
        'create_sent_json': jsonEncode(answers),
        if (baseline != null) 'create_baseline_json': jsonEncode(baseline),
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// The server refused the create, so it made nothing: nothing to look
  /// for next time. The baseline is kept for the next attempt.
  Future<void> clearCreateSent(String localId) async {
    final db = await _database;
    await db.update(
      'drafts',
      {'create_sent_at': null, 'create_sent_json': null},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  // ---- submitting on the server (see _upgradeTo9)

  /// Notes, just before a submit is sent, how many history rows the
  /// submission had.
  Future<void> markSubmitSent(String localId, {required int baseHistory}) async {
    final db = await _database;
    await db.update(
      'drafts',
      {
        'submit_sent_at': DateTime.now().millisecondsSinceEpoch,
        'submit_base_history': baseHistory,
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// The submit's outcome is known (done, or refused): nothing to look for.
  Future<void> clearSubmitSent(String localId) async {
    final db = await _database;
    await db.update(
      'drafts',
      {'submit_sent_at': null, 'submit_base_history': null},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Every server submission some draft on this phone already stands for,
  /// whoever it belongs to — none of them can be another draft's.
  Future<Set<String>> linkedServerNames() async {
    final db = await _database;
    final rows = await db.query(
      'drafts',
      columns: ['server_name'],
      where: 'server_name IS NOT NULL',
    );
    return {for (final r in rows) r['server_name'] as String};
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
      WHERE d.owner IS ? AND d.state != '$scratchState'
        AND (d.state IN ('$attentionState', '$conflictState')
         OR d.server_name IS NULL
         OR d.synced_at IS NOT NULL
         OR EXISTS (SELECT 1 FROM outbox o WHERE o.draft_local_id = d.local_id))
      ORDER BY d.updated_at DESC
    ''', [_owner]);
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
      WHERE owner IS ? AND synced_at IS NOT NULL
        AND NOT EXISTS (SELECT 1 FROM outbox o WHERE o.draft_local_id = local_id)
    ''', [_owner]);
  }

  /// Clears a draft's `attention` error and re-queues a `save` so it's
  /// tried again (e.g. after a transient validation problem was fixed
  /// server-side, or the user just wants another attempt).
  ///
  /// The jobs the draft already had — its save, each upload, its submit —
  /// are what get tried again, in their original order. A `save` is only
  /// invented when nothing at all is queued (a draft that ended up in
  /// attention before failed jobs were kept).
  Future<void> retryDraft(String localId) async {
    final draft = await getDraft(localId);
    if (draft == null) return;
    await reviveDraft(localId);
    if (!await hasPendingJobs(localId)) {
      await enqueueIfAbsent('save', localId);
    }
  }

  /// Takes a draft out of attention and puts every failed job of its back
  /// in line with a clean slate. What the user tapping Retry, Save Draft
  /// or Submit means: try all of it again.
  Future<void> reviveDraft(String localId) async {
    final db = await _database;
    await db.transaction((txn) => _reviveIn(txn, localId));
  }

  static Future<void> _reviveIn(DatabaseExecutor db, String localId) async {
    await db.update(
      'outbox',
      {'status': pendingStatus, 'attempts': 0, 'last_error': null},
      where: 'draft_local_id = ? AND status = ?',
      whereArgs: [localId, failedStatus],
    );
    final rows = await db.query(
      'drafts',
      columns: ['state', 'server_name'],
      where: 'local_id = ?',
      whereArgs: [localId],
    );
    final state = rows.isEmpty ? null : rows.first['state'];
    if (state != attentionState && state != conflictState) return;
    await db.update(
      'drafts',
      {
        'state': rows.first['server_name'] == null ? 'local' : 'syncing',
        'error': null,
      },
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Permanently discards a draft, any jobs still queued against it and
  /// the files kept for them — does not delete anything already synced to
  /// the server.
  Future<void> deleteDraftAndJobs(String localId) async {
    final db = await _database;
    await db.delete('outbox', where: 'draft_local_id = ?', whereArgs: [localId]);
    await db.delete('drafts', where: 'local_id = ?', whereArgs: [localId]);
    await AttachmentStore.instance.deleteForDraft(localId);
  }

  // ---- outbox

  /// Queues [kind] (`save` or `submit`) for [draftLocalId] unless a job of
  /// that kind is already pending for it, so repeated edits don't pile up
  /// duplicate jobs. One that failed is put back in line instead (with
  /// [payload], when given, replacing what it carried). [payload] rides along for the few jobs that need more
  /// than the draft itself — a `submit`'s comment, say — and is read back
  /// when the queue runs the job, long after the screen that queued it.
  Future<void> enqueueIfAbsent(
    String kind,
    String draftLocalId, {
    Map<String, dynamic>? payload,
  }) async {
    final db = await _database;
    await db.transaction(
      (txn) => _enqueueIfAbsentIn(txn, kind, draftLocalId, payload),
    );
  }

  Future<void> _enqueueIfAbsentIn(
    DatabaseExecutor db,
    String kind,
    String draftLocalId,
    Map<String, dynamic>? payload,
  ) async {
    final existing = await db.query(
      'outbox',
      where: 'kind = ? AND draft_local_id = ?',
      whereArgs: [kind, draftLocalId],
    );
    if (existing.isNotEmpty) {
      for (final job in existing) {
        if (job['status'] != failedStatus) continue;
        await db.update(
          'outbox',
          {
            'status': pendingStatus,
            'attempts': 0,
            'last_error': null,
            if (payload != null)
              'payload_json': payload.isEmpty ? null : jsonEncode(payload),
          },
          where: 'id = ?',
          whereArgs: [job['id']],
        );
      }
      await _clearSyncedMark(db, draftLocalId);
      return;
    }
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
    await db.transaction((txn) => _saveAheadOfUploadsIn(txn, draftLocalId));
  }

  Future<void> _saveAheadOfUploadsIn(
    DatabaseExecutor txn,
    String draftLocalId,
  ) async {
    // Saving again is the user trying again: anything that failed for
    // this draft goes back in line with it.
    await _reviveIn(txn, draftLocalId);
    final hasSave = (await txn.query(
      'outbox',
      where: "kind = 'save' AND draft_local_id = ?",
      whereArgs: [draftLocalId],
    )).isNotEmpty;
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
  }

  /// Everything Save Draft or Submit leaves for the queue, in one
  /// transaction, so a crash part-way can't leave the answers saved with
  /// the save queued but not the submit, or jobs queued under a fill the
  /// Drafts screen never lists:
  /// - [answers] written to the draft (or [patch] applied to what it has:
  ///   only the answers the user changed, so answers taken in from the
  ///   server meanwhile aren't overwritten);
  /// - the draft taken out of attention and its failed jobs back in line;
  /// - a `save` queued, with its photos moved behind it;
  /// - with [submit], a `submit` queued (or a failed one revived) carrying
  ///   [submitPayload];
  /// - a never-saved `scratch` fill made a real local draft.
  Future<void> queueDraft(
    String localId, {
    Map<String, dynamic>? answers,
    Map<String, Object?>? patch,
    bool submit = false,
    Map<String, dynamic>? submitPayload,
  }) async {
    final db = await _database;
    await db.transaction((txn) async {
      if (answers != null) {
        await txn.update(
          'drafts',
          {
            'answers_json': jsonEncode(answers),
            'updated_at': DateTime.now().millisecondsSinceEpoch,
          },
          where: 'local_id = ?',
          whereArgs: [localId],
        );
      }
      if (patch != null) await _patchAnswersIn(txn, localId, patch);
      await _saveAheadOfUploadsIn(txn, localId);
      if (submit) {
        await _enqueueIfAbsentIn(txn, 'submit', localId, submitPayload);
      }
      await txn.update(
        'drafts',
        {'state': 'local'},
        where: 'local_id = ? AND state = ?',
        whereArgs: [localId, scratchState],
      );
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
      'payload_json': jsonEncode({
        'questionId': questionId,
        'path': AttachmentStore.instance.toStored(path),
        'fileId': newClientId(),
      }),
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
      WHERE d.owner IS ? AND d.state != '$syncedState'
        AND NOT EXISTS (SELECT 1 FROM outbox o
                        WHERE o.draft_local_id = d.local_id AND o.kind = 'submit'
                          AND o.status = '$pendingStatus')
      ORDER BY d.updated_at DESC
    ''', [_owner]);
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

  /// Drafts whose submit is queued and still to go, keyed `stage::form`
  /// like [inProgressDraftsByFormStage] — the forms the project list shows
  /// as "Submitting" rather than as whatever the server last said (which,
  /// for a form never submitted, is "available to fill" — and starting a
  /// second fill there is how a real duplicate gets made). A submit that
  /// failed isn't here: its draft needs attention, and is In Progress.
  Future<Map<String, String>> submittingDraftsByFormStage() async {
    final db = await _database;
    final rows = await db.rawQuery(
      '''
      SELECT d.local_id, d.form, d.stage
      FROM drafts d
      WHERE d.owner IS ? AND d.state NOT IN ('$syncedState', '$attentionState', '$conflictState')
        AND EXISTS (SELECT 1 FROM outbox o
                    WHERE o.draft_local_id = d.local_id AND o.kind = 'submit'
                      AND o.status = '$pendingStatus')
      ORDER BY d.updated_at DESC
    ''',
      [_owner],
    );
    final result = <String, String>{};
    for (final row in rows) {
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
    final stored = AttachmentStore.instance.toStored(path);
    for (final row in await _uploadRows(db, draftLocalId)) {
      final payload = _uploadPayload(row);
      if (payload['questionId'] == questionId && payload['path'] == stored) {
        await db.delete('outbox', where: 'id = ?', whereArgs: [row['id']]);
      }
    }
    await db.insert('outbox', {
      'kind': 'upload',
      'draft_local_id': draftLocalId,
      'payload_json': jsonEncode({
        'questionId': questionId,
        'path': stored,
        'fileId': newClientId(),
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
      if (path != null &&
          payload['path'] != path &&
          payload['path'] != AttachmentStore.instance.toStored(path)) {
        continue;
      }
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
        result.putIfAbsent(questionId, () => []).add(AttachmentStore.instance.resolve(path));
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

  /// Jobs the queue should try now, oldest first: the signed-in user's,
  /// still pending, on a draft that isn't waiting on the user. A job whose
  /// draft is gone is included so the queue can clear it away.
  Future<List<Map<String, dynamic>>> pendingJobs() async {
    final db = await _database;
    return db.rawQuery('''
      SELECT o.* FROM outbox o
      LEFT JOIN drafts d ON d.local_id = o.draft_local_id
      WHERE o.status = '$pendingStatus'
        AND (d.local_id IS NULL
             OR (d.owner IS ? AND d.state NOT IN ('$attentionState', '$conflictState')))
      ORDER BY o.id ASC
    ''', [_owner]);
  }

  /// Sets job [id] aside as failed with the reason, leaving it — and every
  /// other job of its draft — in place for a retry.
  Future<void> markJobFailed(int id, String error) async {
    final db = await _database;
    await db.update(
      'outbox',
      {'status': failedStatus, 'last_error': error},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Rewrites the file path an `upload` job carries — for moving a file an
  /// older version of the app left in a temp folder into the store.
  Future<void> updateUploadPath(int id, String path) async {
    final db = await _database;
    final rows = await db.query('outbox', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return;
    final payload = Map<String, dynamic>.from(_uploadPayload(rows.first));
    payload['path'] = AttachmentStore.instance.toStored(path);
    await db.update(
      'outbox',
      {'payload_json': jsonEncode(payload)},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Every `upload` job on the device, whoever it belongs to.
  Future<List<Map<String, dynamic>>> allUploadJobs() async {
    final db = await _database;
    return db.query('outbox', where: "kind = 'upload'", orderBy: 'id ASC');
  }

  /// Moves files that older versions of the app queued straight from a
  /// temp folder into the attachment store, before the OS clears them.
  /// Run once at startup; a file already gone is left for the queue to
  /// report. Never throws: startup must not fail over this.
  Future<void> adoptTempUploadFiles() async {
    final store = AttachmentStore.instance;
    try {
      for (final job in await allUploadJobs()) {
        final path = _uploadPayload(job)['path'];
        if (path is! String || !store.isTemp(path)) continue;
        final file = File(path);
        if (!await file.exists()) continue;
        final adopted = await store.adopt(
          file,
          draftLocalId: job['draft_local_id'] as String,
        );
        await updateUploadPath(job['id'] as int, adopted.path);
      }
    } catch (_) {}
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
      result[payload['questionId'] as String] = AttachmentStore.instance.resolve(
        payload['path'] as String,
      );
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

  /// Whether [draftLocalId] has a job of [kind] queued, pending or failed.
  Future<bool> hasJobOfKind(String draftLocalId, String kind) async {
    final db = await _database;
    final rows = await db.query(
      'outbox',
      columns: ['id'],
      where: 'draft_local_id = ? AND kind = ?',
      whereArgs: [draftLocalId, kind],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// Whether [draftLocalId] has any job besides [exceptId], pending or
  /// failed. A submit waits for this to be false: everything else for the
  /// draft — its photos above all — must be on the server first.
  Future<bool> hasOtherJobs(String draftLocalId, {required int exceptId}) async {
    final db = await _database;
    final rows = await db.query(
      'outbox',
      columns: ['id'],
      where: 'draft_local_id = ? AND id != ?',
      whereArgs: [draftLocalId, exceptId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  /// The server's wording when it refuses to change a submission that has
  /// left its editable state (`submission_service.assert_editable`).
  static const notEditableMarker = 'can no longer be edited';

  /// The signed-in user's drafts left in attention by a save the server
  /// refused as "no longer editable", with nothing else of theirs queued
  /// but such failed saves — what an earlier version left behind after a
  /// successful submit, when it queued a save after the submit by mistake.
  Future<List<Map<String, dynamic>>> draftsRefusedAsNotEditable() async {
    final db = await _database;
    return db.rawQuery(
      '''
      SELECT d.* FROM drafts d
      WHERE d.owner IS ? AND d.state = ? AND d.server_name IS NOT NULL
        AND d.error LIKE ?
        AND NOT EXISTS (SELECT 1 FROM outbox o
                        WHERE o.draft_local_id = d.local_id
                          AND NOT (o.kind = 'save' AND o.status = ?))
      ''',
      [_owner, attentionState, '%$notEditableMarker%', failedStatus],
    );
  }

  /// Records [localId] as submitted: clears its leftover jobs and error and
  /// stamps it done, so the Drafts screen shows it as a receipt.
  Future<void> markDraftSubmitted(String localId) async {
    final db = await _database;
    await db.transaction((txn) async {
      await txn.delete(
        'outbox',
        where: 'draft_local_id = ?',
        whereArgs: [localId],
      );
      await txn.update(
        'drafts',
        {
          'state': syncedState,
          'error': null,
          'synced_at': DateTime.now().millisecondsSinceEpoch,
          'submit_sent_at': null,
          'submit_base_history': null,
        },
        where: 'local_id = ?',
        whereArgs: [localId],
      );
    });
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
      // The outcome is known now: whatever was in flight has landed.
      {'result': result, 'upload_sent_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ---- uploads (see _upgradeTo10)

  /// Notes, just before an upload goes out, that it is about to.
  Future<void> markUploadSent(int id) async {
    final db = await _database;
    await db.update(
      'outbox',
      {'upload_sent_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// The server refused the upload, so it stored nothing.
  Future<void> clearUploadSent(int id) async {
    final db = await _database;
    await db.update(
      'outbox',
      {'upload_sent_at': null},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Keeps [path] — uploaded, but not yet pointed at by the server's copy
  /// of the form — until [takeUploadedPaths] hands it back.
  Future<void> addUploadedPath(String localId, String path) async {
    final db = await _database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        'drafts',
        columns: ['uploaded_paths_json'],
        where: 'local_id = ?',
        whereArgs: [localId],
      );
      if (rows.isEmpty) return;
      final stored = AttachmentStore.instance.toStored(path);
      final paths = _decodePaths(rows.first['uploaded_paths_json']);
      if (!paths.contains(stored)) paths.add(stored);
      await txn.update(
        'drafts',
        {'uploaded_paths_json': jsonEncode(paths)},
        where: 'local_id = ?',
        whereArgs: [localId],
      );
    });
  }

  /// The uploaded files of [localId] whose links have now reached the
  /// server in a save or submit — resolved to real paths, and forgotten.
  Future<List<String>> takeUploadedPaths(String localId) async {
    final db = await _database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        'drafts',
        columns: ['uploaded_paths_json'],
        where: 'local_id = ?',
        whereArgs: [localId],
      );
      if (rows.isEmpty) return const <String>[];
      await txn.update(
        'drafts',
        {'uploaded_paths_json': null},
        where: 'local_id = ?',
        whereArgs: [localId],
      );
      return [
        for (final p in _decodePaths(rows.first['uploaded_paths_json']))
          AttachmentStore.instance.resolve(p),
      ];
    });
  }

  /// Every kept uploaded file on the device, whoever's draft it is — for
  /// the cleanup, which must leave them alone.
  Future<List<String>> allKeptUploadedPaths() async {
    final db = await _database;
    final rows = await db.query(
      'drafts',
      columns: ['uploaded_paths_json'],
      where: 'uploaded_paths_json IS NOT NULL',
    );
    return [for (final r in rows) ..._decodePaths(r['uploaded_paths_json'])];
  }

  static List<String> _decodePaths(Object? raw) {
    if (raw is! String || raw.isEmpty) return <String>[];
    try {
      return [for (final p in jsonDecode(raw) as List) '$p'];
    } catch (_) {
      return <String>[];
    }
  }

  Future<void> bumpAttempt(int id, String error) async {
    final db = await _database;
    await db.rawUpdate(
      'UPDATE outbox SET attempts = attempts + 1, last_error = ? WHERE id = ?',
      [error, id],
    );
  }

  /// Jobs still on their way: the signed-in user's, pending, on a draft
  /// that is neither an unsaved fill nor waiting on the user. Drafts in
  /// attention are counted by [countNeedsAttention] instead, so the banner
  /// never claims to be retrying work that is really stopped.
  Future<int> countPending() async {
    final db = await _database;
    final result = await db.rawQuery('''
      SELECT COUNT(*) AS c FROM outbox o
      LEFT JOIN drafts d ON d.local_id = o.draft_local_id
      WHERE o.status = '$pendingStatus'
        AND (d.local_id IS NULL
             OR (d.owner IS ? AND d.state NOT IN ('$scratchState', '$attentionState', '$conflictState')))
    ''', [_owner]);
    return (result.first['c'] as int?) ?? 0;
  }

  /// The signed-in user's drafts that are stopped and waiting on them.
  Future<int> countNeedsAttention() async {
    final db = await _database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM drafts WHERE owner IS ? AND state IN (?, ?)',
      [_owner, attentionState, conflictState],
    );
    return (result.first['c'] as int?) ?? 0;
  }

  // ---- conflict bookkeeping

  /// Records the server's `modified` stamp the draft is now in step with.
  Future<void> setDraftBaseModified(String localId, String? modified) async {
    if (modified == null || modified.isEmpty) return;
    final db = await _database;
    await db.update(
      'drafts',
      {'base_modified': modified},
      where: 'local_id = ?',
      whereArgs: [localId],
    );
  }

  /// Marks the draft's queued `save` as "overwrite whatever the server has"
  /// — the user chose to keep their version after a conflict — and puts
  /// it back in line.
  Future<void> keepMineAfterConflict(String localId) async {
    final db = await _database;
    await db.transaction((txn) async {
      final saves = await txn.query(
        'outbox',
        where: "kind = 'save' AND draft_local_id = ?",
        whereArgs: [localId],
      );
      if (saves.isEmpty) {
        await txn.insert('outbox', {
          'kind': 'save',
          'draft_local_id': localId,
          'payload_json': jsonEncode({'force': true}),
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'attempts': 0,
          'last_error': null,
        });
      } else {
        for (final job in saves) {
          final payload = Map<String, dynamic>.from(_uploadPayload(job))
            ..['force'] = true;
          await txn.update(
            'outbox',
            {'payload_json': jsonEncode(payload)},
            where: 'id = ?',
            whereArgs: [job['id']],
          );
        }
      }
      await _reviveIn(txn, localId);
    });
  }

  // ---- sync lease (one draining isolate at a time)

  /// Takes, or renews, the right to drain the outbox for [ttl]. False when
  /// another isolate holds an unexpired lease.
  Future<bool> acquireSyncLease(String holder, Duration ttl) async {
    final db = await _database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final changed = await db.rawUpdate(
      'UPDATE sync_lease SET holder = ?, expires_at = ? '
      'WHERE id = 1 AND (holder IS NULL OR holder = ? OR expires_at < ?)',
      [holder, now + ttl.inMilliseconds, holder, now],
    );
    return changed == 1;
  }

  Future<void> releaseSyncLease(String holder) async {
    final db = await _database;
    await db.rawUpdate(
      'UPDATE sync_lease SET holder = NULL, expires_at = 0 '
      'WHERE id = 1 AND holder = ?',
      [holder],
    );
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
  /// change (guide section 12.6): projects, hierarchy, stage, submission,
  /// member, inbox and profile entries, and the record of the last
  /// offline download (so the next user gets a fresh one). Form-payload
  /// caches (`form:<id>`) are left alone — they're just question schemas,
  /// not permission-filtered, and
  /// keeping them lets the device still fill known forms offline after
  /// signing back in.
  Future<void> clearReadCache() async {
    final db = await _database;
    await db.delete(
      'cache',
      where: "key = 'projects' OR key = 'inbox' OR key = 'notifications' "
          "OR key = 'me' OR key = 'prefetch:status' "
          "OR key LIKE 'hierarchy:%' OR key LIKE 'members:%' "
          "OR key LIKE 'stage:%' OR key LIKE 'submission:%' OR key LIKE 'submissions:%'",
    );
  }
}
