import 'dart:async';

import '../network/infrive_api.dart';
import '../storage/outbox_sync.dart';

/// After a draft finishes syncing, re-reads what it changed on the server
/// — the submission, its stage, and the stage's latest-submission row for
/// that form — so the copies saved on this phone show the new status the
/// next time they're read offline, not the one from before the submit.
///
/// Best effort: the phone is online (the sync just went through), but any
/// of these failing simply leaves the older copy in place.
class SyncCacheRefresher {
  SyncCacheRefresher(this._api);

  final InfriveApi _api;

  void attach(OutboxSync sync) {
    sync.lastSynced.addListener(() {
      final synced = sync.lastSynced.value;
      if (synced != null) unawaited(refresh(synced));
    });
  }

  Future<void> refresh(SyncedDraft synced) async {
    await Future.wait([
      _quietly(() => _api.getSubmission(synced.serverName)),
      if (synced.stage != null) _quietly(() => _api.getStage(synced.stage!)),
      if (synced.stage != null && synced.project != null)
        _quietly(
          () => _api.getSubmissions(
            project: synced.project,
            form: synced.form,
            stage: synced.stage,
            limit: 1,
          ),
        ),
    ]);
  }

  static Future<void> _quietly(Future<Object?> Function() call) async {
    try {
      await call();
    } catch (_) {}
  }
}
