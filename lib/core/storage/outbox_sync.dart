import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import '../network/app_errors.dart';
import '../network/file_upload.dart';
import '../network/file_urls.dart';
import '../network/infrive_api.dart';
import '../../features/forms/models/submission_detail.dart';
import '../services/connectivity_service.dart';
import '../utils/ids.dart';
import 'attachment_store.dart';
import 'outbox_db.dart';
import 'conflict_guard.dart';
import 'submission_creator.dart';
import 'submission_submitter.dart';
import 'upload_checker.dart';

/// What the outbox is doing right now, so the banner can say something
/// true. Without this it could only guess from [OutboxSync.pendingCount],
/// which meant a queue that had given up still read as "Syncing" forever.
enum SyncStatus {
  /// Nothing queued, or everything queued has been sent.
  idle,

  /// A drain pass is running.
  syncing,

  /// Work remains and a retry is armed — the server refused or couldn't be
  /// reached, but this is expected to recover without the user.
  retrying,

  /// A 401 stopped the queue. Nothing further is tried until the user
  /// signs in again, which calls [OutboxSync.resume].
  paused,
}

/// A draft whose last queued job just went through, so screens showing
/// that form or stage know their saved copy is out of date.
@immutable
class SyncedDraft {
  const SyncedDraft({
    required this.localId,
    required this.serverName,
    required this.form,
    this.stage,
    this.project,
  });

  final String localId;
  final String serverName;
  final String form;
  final String? stage;
  final String? project;
}

enum _JobOutcome {
  /// Finished with: sent, or dropped because it can never run.
  handled,

  /// Can't run yet: it needs its draft's server name and the `save` that
  /// supplies it hasn't run. Legitimate and common — a photo attached
  /// before the first Save Draft waits here with no save queued at all.
  /// Nothing is armed for it; whatever unblocks it wakes the queue.
  blocked,

  /// Failed transiently; a backoff timer has been armed for it.
  retry,

  /// A 401 — the whole queue is now paused.
  paused,
}

/// Drains the offline outbox (guide section 10) whenever the app is
/// online: `save`, `upload` and `submit` jobs against a draft always run
/// in that order, oldest first. A transient error (network, server 5xx)
/// retries with backoff; a 401 pauses the whole queue until the next
/// sign-in; a 403/417 marks just that job failed and its draft `attention`
/// and moves on. Nothing of that draft is deleted: its other jobs wait
/// until the user retries or edits it, so a retry sends what was asked.
///
/// Within one drain pass, a job that can't make progress yet (backoff, or
/// waiting on an earlier job for the same draft) is set aside so jobs for
/// *other* drafts still get a turn — satisfying "different submissions
/// may sync in parallel" without actually firing concurrent requests.
class OutboxSync {
  OutboxSync._(this._api, this._upload)
    : _creator = SubmissionCreator(_api),
      _submitter = SubmissionSubmitter(_api),
      _uploadChecker = UploadChecker(_api),
      _guard = ConflictGuard(_api);

  static OutboxSync? _instance;
  static OutboxSync get instance => _instance!;

  /// [upload] is swappable so tests can drive the upload path without a
  /// network; production always takes the default.
  static void init(
    InfriveApi api, {
    AttachmentUploader upload = uploadAttachment,
  }) {
    _instance ??= OutboxSync._(api, upload);
  }

  /// Drops the singleton so the next [init] builds a fresh instance — for
  /// tests only; production code never needs more than one.
  @visibleForTesting
  static void resetForTesting() {
    // A pending retry timer would otherwise fire `wake` on the instance
    // being dropped, long after the test that armed it has closed the
    // database out from under it.
    _instance?._retryTimer?.cancel();
    _instance = null;
  }

  final InfriveApi _api;
  final AttachmentUploader _upload;
  final SubmissionCreator _creator;
  final SubmissionSubmitter _submitter;
  final UploadChecker _uploadChecker;
  final ConflictGuard _guard;
  final _db = OutboxDatabase.instance;
  final ValueNotifier<int> pendingCount = ValueNotifier<int>(0);

  /// What the queue is doing, so the banner can tell "working on it" apart
  /// from "stopped, and waiting on you".
  final ValueNotifier<SyncStatus> status = ValueNotifier<SyncStatus>(
    SyncStatus.idle,
  );

  /// The outbox row id currently mid-network-call, or null between jobs —
  /// lets the Drafts screen show "uploading now" on the right item instead
  /// of just "waiting" for everything queued.
  final ValueNotifier<int?> activeJobId = ValueNotifier<int?>(null);

  /// The last draft to finish syncing. Screens reload when it changes,
  /// and the app refreshes its saved copies of what that draft touched.
  final ValueNotifier<SyncedDraft?> lastSynced = ValueNotifier(null);

  /// Called when a pass ends with work still queued — the app uses it to
  /// ask Android to run the queue once there's a network, even if the app
  /// has been closed by then. Unset in tests.
  static void Function()? onWorkLeftOver;

  /// How many times a job that keeps failing for want of a connection or
  /// a working server is tried before it's set aside for the user. With
  /// the backoff below that is about an hour and a half of trying.
  static const maxAttempts = 10;

  /// Names this isolate in the outbox's lease, so the app and a background
  /// task never drain at the same time.
  final String _leaseHolder = newClientId();
  static const _leaseTtl = Duration(minutes: 5);

  bool _running = false;
  bool _paused = false;

  /// Whether this process has already looked for drafts an earlier version
  /// left wrongly in attention after a successful submit.
  bool _repairDone = false;
  Timer? _retryTimer;
  DateTime? _retryDue;

  /// Wakes the queue after [delay] — or sooner, if a wake-up is already
  /// due before then. There is only ever one timer: each job that fails
  /// for now used to arm its own, and the ones overwritten kept running
  /// with nothing able to cancel them.
  void _armRetry(Duration delay) {
    final due = DateTime.now().add(delay);
    final current = _retryDue;
    if (_retryTimer?.isActive == true &&
        current != null &&
        current.isBefore(due)) {
      return;
    }
    _retryTimer?.cancel();
    _retryDue = due;
    _retryTimer = Timer(delay, () {
      _retryDue = null;
      wake();
    });
  }

  Future<void>? _inFlight;

  static const _backoff = [
    Duration(seconds: 5),
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
  ];

  /// Last-resort wake-up for a pass that ends with work still queued and
  /// no backoff timer of its own. The queue must never be left with
  /// nothing scheduled to pick it up again.
  static const _stallRetry = Duration(minutes: 1);

  void start() {
    isOnline.addListener(_onConnectivityChanged);
    refreshPendingCount();
    wake();
  }

  /// Un-pauses the queue (e.g. after a fresh sign-in clears the 401 that
  /// paused it) and tries again.
  void resume() {
    _paused = false;
    if (status.value == SyncStatus.paused) status.value = SyncStatus.idle;
    wake();
  }

  void _onConnectivityChanged() {
    if (isOnline.value) wake();
  }

  /// Call after enqueueing a job so it's picked up immediately instead of
  /// waiting for the next connectivity change.
  void wake() {
    unawaited(_drain());
  }

  /// Runs exactly one drain pass and waits for it — `wake()` is
  /// fire-and-forget by design (callers shouldn't block on sync), but
  /// tests need a deterministic way to await "the queue has been tried".
  @visibleForTesting
  Future<void> drainForTesting() => _drain();

  /// Runs one pass and waits for it: what a background task calls.
  Future<void> drainOnce() => _drain();

  /// The pass currently in flight, including one a fire-and-forget
  /// [wake] started. Tests that go through [resume] or [start] need this
  /// to await the work they kicked off; `pumpEventQueue` only guesses at
  /// how many turns a pass takes, and when it guesses low the drain
  /// outlives the test and touches a torn-down database.
  @visibleForTesting
  Future<void> get settled => _inFlight ?? Future<void>.value();

  Future<void> refreshPendingCount() async {
    pendingCount.value = await _db.countPending();
  }

  Future<void> _drain() {
    // Already draining: hand back the pass in flight rather than a
    // finished future, so an awaiting caller waits for the real work.
    if (_running) return _inFlight ?? Future<void>.value();
    // Can't drain — but a job was very likely just enqueued, so recount
    // anyway. Returning early without this left the banner and the Drafts
    // badge showing a stale zero for work that was already waiting.
    if (_paused || !isOnline.value) return _countWhileStopped();
    return _inFlight = _drainPass();
  }

  /// Offline (or paused), work that's waiting still needs someone to send
  /// it once a network appears — even if the app has been closed by then.
  Future<void> _countWhileStopped() async {
    await refreshPendingCount();
    if (!_paused && pendingCount.value > 0) onWorkLeftOver?.call();
  }

  Future<void> _drainPass() async {
    _running = true;
    _retryTimer?.cancel();

    // Another isolate (a background task, or the app while this is one) is
    // draining right now. Come back shortly rather than race it.
    if (!await _db.acquireSyncLease(_leaseHolder, _leaseTtl)) {
      _running = false;
      await refreshPendingCount();
      if (pendingCount.value > 0) _armRetry(_stallRetry);
      return;
    }

    // Whether anything armed its own backoff timer this pass; if nothing
    // did, `_settle` arms one rather than leaving the queue stranded.
    var armedRetry = false;

    try {
      if (!_repairDone) await _repairSubmittedDrafts();

      // Jobs set aside this pass, so other drafts' jobs still get tried:
      // - backing off after a temporary failure: set aside for the rest of
      //   the pass, whatever else happens (its timer brings it back);
      // - waiting on another job of its own draft (job id -> draft): tried
      //   again as soon as a job of that draft goes through, so a submit
      //   waiting on its draft's last upload or save goes straight after
      //   it, not a minute later.
      final backingOff = <int>{};
      final waiting = <int, String>{};

      while (isOnline.value && !_paused) {
        final jobs = (await _db.pendingJobs()).where((j) {
          final id = j['id'] as int;
          return !backingOff.contains(id) && !waiting.containsKey(id);
        }).toList();
        await refreshPendingCount();
        if (jobs.isEmpty) break;

        status.value = SyncStatus.syncing;

        // Renewed before every job, so a long pass keeps it and a pass
        // whose process was killed lets go within the lease's lifetime.
        if (!await _db.acquireSyncLease(_leaseHolder, _leaseTtl)) break;

        final job = jobs.first;
        final id = job['id'] as int;
        final draftId = job['draft_local_id'] as String;
        final outcome = await _runJob(job);
        switch (outcome) {
          case _JobOutcome.paused:
            return;
          case _JobOutcome.handled:
            waiting.removeWhere((_, d) => d == draftId);
          case _JobOutcome.retry:
            armedRetry = true;
            backingOff.add(id);
          case _JobOutcome.blocked:
            waiting[id] = draftId;
        }
      }
    } finally {
      _running = false;
      await _db.releaseSyncLease(_leaseHolder);
    }

    await _settle(armedRetry: armedRetry);
  }

  /// Works out what the queue looks like now the pass is over.
  ///
  /// The case that matters is work still queued with nothing scheduled to
  /// pick it up — that is how the queue used to wedge silently while the
  /// banner went on claiming to sync. Whatever else happened, this leaves
  /// either an empty queue or a timer.
  Future<void> _settle({required bool armedRetry}) async {
    await refreshPendingCount();

    if (pendingCount.value == 0) {
      status.value = SyncStatus.idle;
      return;
    }

    onWorkLeftOver?.call();

    // Offline or paused: the connectivity listener and `resume` are the
    // wake-ups here, and the banner reads those states directly.
    if (!isOnline.value || _paused) return;

    if (!armedRetry) _armRetry(_stallRetry);
    status.value = SyncStatus.retrying;
  }

  /// The HTTP status behind a failed call, when the server answered at all.
  static int? _statusCodeOf(Object error) => switch (error) {
    FrappeException(:final statusCode) => statusCode,
    UploadRejected(:final statusCode) => statusCode,
    _ => null,
  };

  /// A 4xx the server means: retrying won't change its answer. 408 (request
  /// timeout) and 429 (too many requests) are the exceptions: they invite a
  /// retry.
  static bool _isRefusal(int? code) =>
      code != null && code >= 400 && code < 500 && code != 408 && code != 429;

  Future<_JobOutcome> _runJob(Map<String, dynamic> job) async {
    final id = job['id'] as int;
    final kind = job['kind'] as String;
    final draftLocalId = job['draft_local_id'] as String;
    final attempts = job['attempts'] as int;

    final draft = await _db.getDraft(draftLocalId);
    if (draft == null) {
      await _db.deleteJob(id);
      return _JobOutcome.handled;
    }
    // Stopped on something the user has to see to. Its jobs stay exactly
    // as they are until a retry or an edit puts the draft back in line.
    if (draft['state'] == OutboxDatabase.attentionState ||
        draft['state'] == OutboxDatabase.conflictState) {
      return _JobOutcome.blocked;
    }

    activeJobId.value = id;
    // What the server sent back for this job, when it sent the submission.
    SubmissionDetail? response;
    try {
      final answers =
          jsonDecode(draft['answers_json'] as String) as Map<String, dynamic>;
      final serverName = draft['server_name'] as String?;
      final jobPayload = _payloadOf(job);

      switch (kind) {
        case 'save':
          // Already submitted: the server refuses any change now, and the
          // submit carried the answers. Nothing left for a save to do.
          if (draft['state'] == OutboxDatabase.syncedState) {
            await _db.deleteJob(id);
            if (!await _db.hasPendingJobs(draftLocalId)) {
              await _db.markDraftSynced(draftLocalId);
              await _releaseUploadedFiles(draftLocalId);
            }
            return _JobOutcome.handled;
          }
          if (serverName == null) {
            // Creating the submission for the first time is the one `save`
            // call that isn't naturally idempotent (a repeat creates a
            // second doc). If `result` is already set, a prior attempt's
            // request succeeded but the app died before recording the
            // name locally — reuse it instead of creating another one.
            final existingResult = job['result'] as String?;
            if (existingResult != null) {
              // The reply arrived on an earlier try; the app died before
              // the name was recorded. Nothing to send.
              await _db.setDraftServerName(draftLocalId, existingResult);
            } else {
              // Checks the server first if an earlier try went unanswered,
              // so a lost reply doesn't become a second submission.
              final created = await _creator.create(draft, answers);
              response = created.detail;
              await _db.setJobResult(id, created.name);
              // Found the one an earlier try made: it holds the answers
              // that try carried. Bring it up to date with the current ones.
              if (created.reused) {
                response = await _api.saveSubmission(
                  form: draft['form'] as String,
                  stage: draft['stage'] as String?,
                  submission: created.name,
                  answers: answers,
                );
                await _db.setServerSnapshot(draftLocalId, response.answers);
              }
            }
          } else {
            // Updating an already-known submission. Safe to repeat; the
            // stamp it carries lets the server refuse to overwrite a newer
            // change someone else made (unless the user chose theirs).
            // Read the server first: someone may have changed the same
            // submission since this phone last synced. Their changes to
            // questions not touched here are taken in; the same questions
            // changed differently on both sides stop the save.
            final server = await _api.getSubmission(serverName);
            final toSend = await _guard.prepare(
              draft,
              answers,
              server,
              keepMine: jobPayload['force'] == true,
            );
            await _db.markSaveSent(draftLocalId, toSend);
            response = await _api.saveSubmission(
              form: draft['form'] as String,
              stage: draft['stage'] as String?,
              submission: serverName,
              answers: toSend,
              expectedModified: draft['base_modified'] as String?,
              force: jobPayload['force'] == true,
            );
            await _db.setServerSnapshot(draftLocalId, response.answers);
            await _db.clearConflict(draftLocalId);
          }
          await _db.setDraftBaseModified(draftLocalId, response?.modified);

        case 'upload':
          // Needs the draft's server name first — its `save` job (a lower
          // id, so tried earlier this pass) hasn't completed yet.
          if (serverName == null) return _JobOutcome.blocked;

          final payload =
              jsonDecode(job['payload_json'] as String) as Map<String, dynamic>;
          final questionId = payload['questionId'] as String;
          final path = payload['path'] as String;
          final file = File(AttachmentStore.instance.resolve(path));

          final existingUrl = job['result'] as String?;
          String url;
          if (existingUrl != null && existingUrl.isNotEmpty) {
            // Same crash-recovery case as `save`: the file already made
            // it to the server on a prior attempt — don't send it twice.
            url = existingUrl;
          } else {
            if (!await file.exists()) {
              // The file is gone from the phone. Sending the rest as if
              // nothing happened would quietly lose it, so stop the draft
              // and say so: the user can retake it, or remove it.
              const reason =
                  'An attached photo or file is missing from this phone. '
                  'Open the draft to add it again or remove it.';
              await _db.markJobFailed(id, reason);
              await _db.setDraftState(
                draftLocalId,
                OutboxDatabase.attentionState,
                error: reason,
              );
              return _JobOutcome.handled;
            }

            // An earlier try went out and no reply came back: the file
            // may be on the server already. Look before sending a copy.
            final found = job['upload_sent_at'] == null
                ? null
                : await _uploadChecker.findUploaded(
                    submission: serverName,
                    fileName: file.uri.pathSegments.last,
                    me: _db.currentOwner,
                  );
            if (found != null) {
              url = found;
            } else {
              await _db.markUploadSent(id);
              try {
                url = await _upload(
                  file,
                  submission: serverName,
                  clientFileId: payload['fileId'] as String?,
                );
              } catch (e) {
                // Refused: nothing was stored, so nothing to look for.
                if (_uploadMadeNothing(e)) await _db.clearUploadSent(id);
                rethrow;
              }
            }
            await _db.setJobResult(id, url);
          }

          // Cancelled while it was uploading (the photo was removed, or its
          // question hidden): the answer must not get it back, and the copy
          // on the phone isn't needed.
          if (!await _db.jobExists(id)) {
            unawaited(file.delete().then((_) {}, onError: (_) {}));
            if (!await _db.hasPendingJobs(draftLocalId)) {
              await _db.markDraftSynced(draftLocalId);
              await _releaseUploadedFiles(draftLocalId);
            }
            return _JobOutcome.handled;
          }

          // On the server now, but its copy of the form doesn't point at
          // it until the save or submit carrying the link goes through.
          // Until then the phone keeps its own copy.
          await _db.addUploadedPath(draftLocalId, file.path);

          // Re-read the answers rather than reuse the copy from before the
          // upload: the user may have changed something in the meantime.
          final fresh = await _db.getDraft(draftLocalId);
          final updated = Map<String, dynamic>.from(
            fresh == null
                ? answers
                : jsonDecode(fresh['answers_json'] as String)
                      as Map<String, dynamic>,
          );
          if (payload['append'] == true) {
            // A question that takes several photos: add this one's link.
            updated[questionId] = withAttachment(updated[questionId], url);
          } else {
            updated[questionId] = url;
          }
          await _db.updateDraftAnswers(draftLocalId, updated);
          // The link has to reach the server. A queued submit sends the
          // answers itself — photo links included — and comes last, so it
          // carries this one. Queue a save only when there's no submit: a
          // save queued now would run *after* the submit and be refused,
          // since a submitted form can't be edited.
          if (!await _db.hasJobOfKind(draftLocalId, 'submit')) {
            await _db.enqueueIfAbsent('save', draftLocalId);
          }

        case 'submit':
          if (serverName == null) return _JobOutcome.blocked;
          // Last, and alone: every photo must be on the server (and in the
          // answers) before the form goes, because nothing can be added
          // once it's submitted. An upload waiting on a retry holds the
          // submit back; its retry timer wakes the queue again.
          if (await _db.hasOtherJobs(draftLocalId, exceptId: id)) {
            return _JobOutcome.blocked;
          }
          // Carries whatever the form screen attached when it queued this
          // — today that is the note about skipped questions.
          final raw = job['payload_json'] as String?;
          final comment = raw == null
              ? null
              : (jsonDecode(raw) as Map<String, dynamic>)['comment'] as String?;
          // Re-reads the server first: a submit whose reply was lost is
          // recognised from the workflow history and never sent twice.
          final submitted = await _submitter.submit(
            draft,
            answers: answers,
            comment: comment,
            // The same check as a save, on the copy the submit reads anyway.
            prepare: (before) => _guard.prepare(draft, answers, before),
          );
          response = submitted.detail;
          await _db.setDraftState(draftLocalId, OutboxDatabase.syncedState);
          await _db.setDraftBaseModified(draftLocalId, response.modified);
      }

      await _db.deleteJob(id);
      // That was the draft's last queued job, so everything the device
      // was holding for it is now on the server. Stamp it done rather
      // than letting it vanish from the Drafts screen the moment the
      // queue empties — the user gets a visible "Synced" receipt to
      // clear themselves.
      if (!await _db.hasPendingJobs(draftLocalId)) {
        await _db.markDraftSynced(draftLocalId);
        // The save or submit that just went through carried every link.
        await _releaseUploadedFiles(draftLocalId);
        _announceSynced(draft, response);
      }
      return _JobOutcome.handled;
    } catch (error) {
      final code = _statusCodeOf(error);
      if (code == 401) {
        _paused = true;
        status.value = SyncStatus.paused;
        return _JobOutcome.paused;
      }
      // Someone changed this submission on the server since the phone
      // last saw it. Overwriting would silently lose their change, and
      // retrying gets the same answer: stop and let the user choose.
      if (error is AnswerConflict || InfriveApi.isConflict(error)) {
        final reason = error is AnswerConflict
            ? error.message
            : 'Someone changed this submission on the server since you last '
                  'saved it. Keep your version, or take theirs.';
        await _db.markJobFailed(id, reason);
        await _db.setDraftState(
          draftLocalId,
          OutboxDatabase.conflictState,
          error: reason,
        );
        return _JobOutcome.handled;
      }
      // The server answered and said no: no permission, invalid data, a
      // missing record, a file it won't take. Retrying sends the same
      // request to the same answer, so stop and show the draft with the
      // server's reason instead of looping behind a "can't reach" banner.
      if (error is AuthException ||
          error is ValidationException ||
          _isRefusal(code)) {
        final reason = explainRefusal(describeError(error));
        await _db.markJobFailed(id, reason);
        await _db.setDraftState(
          draftLocalId,
          OutboxDatabase.attentionState,
          error: reason,
        );
        return _JobOutcome.handled;
      }
      // No connection, a timeout, or the server failing (5xx, 408, 429):
      // worth trying again later — up to a point. Past it, the job is set
      // aside with the reason so the user sees it's stuck, rather than the
      // banner saying "retrying" for ever.
      if (attempts + 1 >= maxAttempts) {
        final reason =
            "Couldn't get this to the server after $maxAttempts tries "
            '(${describeError(error)}). Tap Retry to try again.';
        await _db.bumpAttempt(id, describeError(error));
        await _db.markJobFailed(id, reason);
        await _db.setDraftState(
          draftLocalId,
          OutboxDatabase.attentionState,
          error: reason,
        );
        return _JobOutcome.handled;
      }
      await _db.bumpAttempt(id, describeError(error));
      final delay = _backoff[attempts.clamp(0, _backoff.length - 1)];
      _armRetry(delay);
      return _JobOutcome.retry;
    } finally {
      if (activeJobId.value == id) activeJobId.value = null;
    }
  }

  /// Puts right drafts an earlier version showed as "Needs attention"
  /// although they had been submitted. It queued a save after the submit;
  /// the server refused it ("… can no longer be edited") and the draft was
  /// marked as failed.
  ///
  /// Only acted on when the server confirms it: the submission is past its
  /// editable statuses and its history shows this user acting on it. Any
  /// other case is left exactly as it is, for the user to see.
  Future<void> _repairSubmittedDrafts() async {
    _repairDone = true;
    final me = _db.currentOwner;
    if (me == null) return;
    for (final draft in await _db.draftsRefusedAsNotEditable()) {
      final name = draft['server_name'] as String;
      try {
        final server = await _api.getSubmission(name);
        const editable = {'Draft', 'Rework Required'};
        final submittedByMe = server.history.any(
          (h) => h.by.trim().toLowerCase() == me,
        );
        if (editable.contains(server.status) || !submittedByMe) continue;
        await _db.markDraftSubmitted(draft['local_id'] as String);
        await _releaseUploadedFiles(draft['local_id'] as String);
      } on NetworkException {
        _repairDone = false; // try again on a later pass
        return;
      } catch (_) {
        // Can't confirm (no access, gone): leave it for the user.
      }
    }
    await refreshPendingCount();
  }

  /// The server's reason, put in terms the user can act on where its own
  /// wording is too terse. "Unknown question(s)" is what it says when the
  /// form was changed while this phone held a draft of the old version.
  @visibleForTesting
  static String explainRefusal(String reason) {
    if (reason.contains('Unknown question(s)')) {
      return 'This form was changed on the server since you filled it in, '
          'and some questions here no longer exist ($reason). Open the '
          'draft to check your answers, then save or submit again.';
    }
    return reason;
  }

  /// Deletes the phone's copies of [draftLocalId]'s uploaded files: the
  /// server's form now points at every one of them.
  Future<void> _releaseUploadedFiles(String draftLocalId) async {
    for (final path in await _db.takeUploadedPaths(draftLocalId)) {
      try {
        await File(path).delete();
      } catch (_) {}
    }
  }

  /// The server refused the upload (4xx), so it stored nothing. A timeout,
  /// a lost connection or a 5xx prove nothing either way.
  static bool _uploadMadeNothing(Object e) {
    if (e is UploadRejected) return e.statusCode >= 400 && e.statusCode < 500;
    return SubmissionCreator.madeNothing(e);
  }

  void _announceSynced(Map<String, dynamic> draft, SubmissionDetail? response) {
    final name = response?.name ?? draft['server_name'] as String?;
    if (name == null || name.isEmpty) return;
    final project = response?.project;
    lastSynced.value = SyncedDraft(
      localId: draft['local_id'] as String,
      serverName: name,
      form: draft['form'] as String,
      stage: draft['stage'] as String?,
      project: project == null || project.isEmpty ? null : project,
    );
  }

  static Map<String, dynamic> _payloadOf(Map<String, dynamic> job) {
    final raw = job['payload_json'] as String?;
    if (raw == null) return const {};
    final decoded = jsonDecode(raw);
    return decoded is Map<String, dynamic> ? decoded : const {};
  }
}
