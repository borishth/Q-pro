import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'attachment_store.dart';
import 'outbox_db.dart';

/// What one cleanup run removed — for tests and the debug log.
@immutable
class MaintenanceReport {
  const MaintenanceReport({
    this.receipts = 0,
    this.emptyFills = 0,
    this.forms = 0,
    this.files = 0,
  });

  final int receipts;
  final int emptyFills;
  final int forms;
  final int files;
}

/// Keeps the phone's saved data from growing for ever, without ever
/// removing something that is still needed offline.
///
/// Removes, at most once a day:
/// - "Synced" receipts on the Drafts screen older than [receiptAge] that
///   nothing is queued for;
/// - forms opened and left with nothing entered, older than [emptyFillAge];
/// - saved form definitions no saved stage lists and no draft uses, not
///   refreshed for [formAge];
/// - attachment files no queued upload refers to, older than [fileAge]
///   (the age keeps a file just picked, and not yet queued, safe).
///
/// Never touches a draft with unsent work, a draft in attention or
/// conflict, or any read cache the screens fall back on.
class StorageMaintenance {
  StorageMaintenance._();

  static const _lastRunKey = 'maintenance:last';
  static const runEvery = Duration(days: 1);
  static const receiptAge = Duration(days: 14);
  static const emptyFillAge = Duration(days: 7);
  static const formAge = Duration(days: 30);
  static const fileAge = Duration(days: 1);

  /// Runs if a day has passed since the last run. Never throws.
  static Future<void> runIfDue() async {
    try {
      final db = OutboxDatabase.instance;
      final last = await db.cacheGet(_lastRunKey);
      final at = last is Map ? DateTime.tryParse('${last['at']}') : null;
      if (at != null && DateTime.now().difference(at) < runEvery) return;
      final report = await run();
      await db.cachePut(_lastRunKey, {'at': DateTime.now().toIso8601String()});
      debugPrint(
        'Storage cleanup: ${report.receipts} receipts, '
        '${report.emptyFills} empty fills, ${report.forms} forms, '
        '${report.files} files',
      );
    } catch (e) {
      debugPrint('Storage cleanup skipped: $e');
    }
  }

  static Future<MaintenanceReport> run({DateTime? now}) async {
    final db = await OutboxDatabase.instance.rawDatabase;
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;

    final receipts = await db.rawDelete(
      '''
      DELETE FROM drafts
      WHERE synced_at IS NOT NULL AND synced_at < ?
        AND state NOT IN (?, ?)
        AND NOT EXISTS (SELECT 1 FROM outbox o WHERE o.draft_local_id = local_id)
      ''',
      [
        at - receiptAge.inMilliseconds,
        OutboxDatabase.attentionState,
        OutboxDatabase.conflictState,
      ],
    );

    final emptyFills = await db.rawDelete(
      '''
      DELETE FROM drafts
      WHERE state = ? AND updated_at < ?
        AND (answers_json IS NULL OR TRIM(answers_json) IN ('', '{}'))
        AND NOT EXISTS (SELECT 1 FROM outbox o WHERE o.draft_local_id = local_id)
      ''',
      [OutboxDatabase.scratchState, at - emptyFillAge.inMilliseconds],
    );

    final forms = await _dropUnusedForms(db, at);
    final files = await _sweepFiles(at);

    return MaintenanceReport(
      receipts: receipts,
      emptyFills: emptyFills,
      forms: forms,
      files: files,
    );
  }

  static Future<int> _dropUnusedForms(Database db, int at) async {
    final used = <String>{
      for (final row in await db.query('drafts', columns: ['form']))
        '${row['form']}',
    };
    for (final row in await db.query(
      'cache',
      columns: ['json'],
      where: "key LIKE 'stage:%'",
    )) {
      try {
        final stage = jsonDecode(row['json'] as String);
        for (final f
            in (stage is Map ? stage['forms'] as List? : null) ?? const []) {
          if (f is Map) used.add('${f['id'] ?? f['name']}');
        }
      } catch (_) {}
    }
    var removed = 0;
    for (final row in await db.query(
      'cache',
      columns: ['key'],
      where: "key LIKE 'form:%' AND fetched_at < ?",
      whereArgs: [at - formAge.inMilliseconds],
    )) {
      final key = row['key'] as String;
      if (used.contains(key.substring('form:'.length))) continue;
      removed += await db.delete('cache', where: 'key = ?', whereArgs: [key]);
    }
    return removed;
  }

  static Future<int> _sweepFiles(int at) async {
    final store = AttachmentStore.instance;
    final root = store.attachmentsDir;
    if (root == null || !await root.exists()) return 0;

    final referenced = <String>{
      for (final job in await OutboxDatabase.instance.allUploadJobs())
        if (_pathOf(job) case final p?) store.resolve(p),
      // Uploaded, but the server's form doesn't point at them yet: kept
      // until it does.
      for (final p in await OutboxDatabase.instance.allKeptUploadedPaths())
        store.resolve(p),
    };

    var removed = 0;
    await for (final entity in root.list(recursive: true)) {
      if (entity is! File || referenced.contains(entity.path)) continue;
      final age = at - (await entity.lastModified()).millisecondsSinceEpoch;
      if (age < fileAge.inMilliseconds) continue;
      try {
        await entity.delete();
        removed++;
      } catch (_) {}
    }
    // Folders of drafts that no longer hold anything.
    await for (final entity in root.list()) {
      if (entity is Directory && await entity.list().isEmpty) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
    return removed;
  }

  static String? _pathOf(Map<String, dynamic> job) {
    final raw = job['payload_json'] as String?;
    if (raw == null) return null;
    try {
      final p = jsonDecode(raw);
      return p is Map ? p['path'] as String? : null;
    } catch (_) {
      return null;
    }
  }
}
