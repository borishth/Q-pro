import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import '../../features/forms/models/submission_detail.dart';
import '../network/infrive_api.dart';
import 'outbox_db.dart';

/// The server can't submit this, and sending again won't change that —
/// with the reason to show the user. A [ValidationException], so the
/// outbox treats it like any other refusal: the job is kept as failed and
/// the draft needs attention.
class SubmitRefused extends ValidationException {
  SubmitRefused(super.message);
}

/// How a submit ended: sent now, or found already done by an earlier
/// attempt whose reply was lost.
typedef SubmitOutcome = ({SubmissionDetail detail, bool alreadyDone});

/// Submits a draft's submission so that a lost reply never turns into a
/// second submit, without any help from the server.
///
/// Every workflow action on the server — a submit included — adds a
/// history row naming who did it, in the same transaction as the action
/// itself (`workflow_service.run_transition`). That row is the evidence:
///
/// 1. **Before every send** (the first and each retry) the submission is
///    read fresh from the server.
/// 2. If an earlier send went unanswered and the history has gained a row
///    by this user since — it went through. Recorded as submitted; nothing
///    is sent. The status alone can't tell: a workflow state may leave it
///    unchanged, and one that allows edits would even accept a second
///    submit and move the submission on again.
/// 3. If the server no longer offers a submit and the submission has left
///    its editable statuses, it was moved on some other way: refused with
///    the reason, for the user to see — never sent again.
/// 4. Otherwise, the number of history rows is recorded and the submit is
///    sent.
/// 5. A 4xx reply (a 417 above all) is checked the same way before being
///    treated as a refusal: if the history shows the submit happened, it's
///    a success.
///
/// A timeout, a lost connection or a 5xx keep the record, so the next try
/// starts at step 2.
class SubmissionSubmitter {
  SubmissionSubmitter(this._api, {OutboxDatabase? db})
    : _db = db ?? OutboxDatabase.instance;

  final InfriveApi _api;
  final OutboxDatabase _db;

  static const editableStatuses = {'Draft', 'Rework Required'};

  /// [prepare], when given, turns the server's current copy into the
  /// answers to send — it's how a submit checks for someone else's change
  /// to the same answers (ConflictGuard) without a second read.
  Future<SubmitOutcome> submit(
    Map<String, dynamic> draft, {
    required Map<String, dynamic> answers,
    String? comment,
    Future<Map<String, dynamic>> Function(SubmissionDetail before)? prepare,
  }) async {
    final localId = draft['local_id'] as String;
    final name = draft['server_name'] as String;

    final before = await _api.getSubmission(name);
    if (_wentThrough(draft, before)) {
      await _db.clearSubmitSent(localId);
      return (detail: before, alreadyDone: true);
    }
    if (!_canSubmit(before)) {
      await _db.clearSubmitSent(localId);
      throw SubmitRefused(
        'This form is already "${before.status}" on the server, so it '
        "can't be submitted from this phone. Your copy here was not sent.",
      );
    }

    if (prepare != null) answers = await prepare(before);

    await _db.markSubmitSent(localId, baseHistory: before.history.length);
    try {
      final detail = await _api.submit(
        name,
        answers: answers,
        comment: comment,
      );
      await _db.clearSubmitSent(localId);
      return (detail: detail, alreadyDone: false);
    } catch (e) {
      if (!_isRefusal(e)) rethrow; // unknown outcome: checked next time
      // Refused — but a refusal can also be the server rejecting a repeat
      // of a submit that already happened. Look before believing it.
      final after = await _api.getSubmission(name);
      if (_wentThrough({...draft, ..._marker(before)}, after)) {
        await _db.clearSubmitSent(localId);
        return (detail: after, alreadyDone: true);
      }
      await _db.clearSubmitSent(localId);
      rethrow;
    }
  }

  Map<String, dynamic> _marker(SubmissionDetail before) => {
    'submit_sent_at': 1,
    'submit_base_history': before.history.length,
  };

  /// An earlier send for [draft] is unanswered, and [server]'s history has
  /// gained a row by this user since it went out.
  bool _wentThrough(Map<String, dynamic> draft, SubmissionDetail server) {
    if (draft['submit_sent_at'] == null) return false;
    final base = draft['submit_base_history'] as int?;
    final me = _db.currentOwner;
    if (base == null || me == null || server.history.length <= base) {
      return false;
    }
    return server.history
        .skip(base)
        .any((h) => h.by.trim().toLowerCase() == me);
  }

  /// Whether the server will take a submit now: it offers the action, or
  /// the submission is still in an editable status (a draft whose workflow
  /// hasn't started lists no actions until the submit starts it).
  static bool _canSubmit(SubmissionDetail s) =>
      s.transitions.any((t) => t.permissionAction == 'submit') ||
      editableStatuses.contains(s.status);

  static bool _isRefusal(Object e) {
    if (e is NetworkException) return false;
    final code = e is FrappeException ? e.statusCode : null;
    return code != null && code >= 400 && code < 500 && code != 401;
  }
}
