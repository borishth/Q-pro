import 'dart:convert';

import '../../features/forms/models/submission_detail.dart';
import '../network/infrive_api.dart';
import 'answer_normalizer.dart';
import 'outbox_db.dart';

/// The same questions were changed on this phone and on the server, to
/// different answers. Nothing was sent; the draft waits for the user.
class AnswerConflict implements Exception {
  const AnswerConflict(this.questions, this.message);

  /// Question ids changed on both sides.
  final List<String> questions;
  final String message;

  @override
  String toString() => message;
}

/// Stops a save or submit from silently overwriting someone else's change
/// to the same submission.
///
/// The server keeps the last answer written to each question, and its
/// `modified` stamp doesn't move when answers change, so it can't warn on
/// its own. The phone sends every answer it holds on each save — so even a
/// question the user never touched here would put back the old answer over
/// a newer one from the web. So before each update the server's current
/// answers are compared, question by question, with two others: the
/// server's answers when this draft was last in step with it (the snapshot,
/// `drafts.server_answers_json`) and the phone's.
///
/// | changed…            | then                                          |
/// |---------------------|-----------------------------------------------|
/// | only on the server  | their answer is taken into the draft          |
/// | only on the phone   | the phone's answer is sent                    |
/// | on both, the same   | nothing to resolve                            |
/// | on both, differently| a conflict: nothing is sent ([AnswerConflict])|
///
/// Answers are compared in the server's stored format ([AnswerNormalizer]).
/// A question the phone has never had an answer for counts as unchanged on
/// the phone; one it holds as blank was cleared on purpose.
///
/// With no snapshot (a draft from before this check existed) there's
/// nothing to measure against: the phone's answers are sent as they are.
class ConflictGuard {
  ConflictGuard(this._api, {OutboxDatabase? db})
    : _db = db ?? OutboxDatabase.instance;

  final InfriveApi _api;
  final OutboxDatabase _db;

  /// The answers to send for [draft], given the phone's [local] answers
  /// and [server] as it is now. Answers taken from the server are written
  /// into the draft before this returns. With [keepMine] (the user chose
  /// their version after a conflict) questions in conflict keep the
  /// phone's answer; everything else is merged as usual.
  Future<Map<String, dynamic>> prepare(
    Map<String, dynamic> draft,
    Map<String, dynamic> local,
    SubmissionDetail server, {
    bool keepMine = false,
  }) async {
    final localId = draft['local_id'] as String;
    final baseRaw = draft['server_answers_json'] as String?;
    if (baseRaw == null) return local;
    final base = Map<String, dynamic>.from(jsonDecode(baseRaw) as Map);
    final theirs = server.answers;

    final normalizer = AnswerNormalizer.fromFormJson(
      await _api.cachedFormJson(draft['form'] as String),
    );
    String norm(String k, Object? v) => jsonEncode(normalizer.normalize(k, v));

    // What this phone's saves sent since the last reply that came back:
    // the server may hold any of them, and a change that is the phone's
    // own must not be taken for someone else's.
    final sentSaves = OutboxDatabase.decodeSentSaves(
      draft['save_sent_json'] as String?,
    );

    final merged = Map<String, dynamic>.from(local);
    final adopted = <String, Object?>{};
    final conflicts = <String, dynamic>{};

    for (final k in {...base.keys, ...local.keys, ...theirs.keys}) {
      final b = norm(k, base[k]);
      final t = norm(k, theirs[k]);
      final mineChanged = local.containsKey(k) && norm(k, local[k]) != b;
      final ours = sentSaves.any(
        (sent) => sent.containsKey(k) && norm(k, sent[k]) == t,
      );
      final theirsChanged = t != b && !ours;
      if (!theirsChanged) continue;
      if (!mineChanged) {
        merged[k] = theirs[k];
        adopted[k] = theirs[k];
      } else if (norm(k, local[k]) != t && !keepMine) {
        conflicts[k] = theirs[k];
      }
    }

    if (adopted.isNotEmpty) await _db.patchDraftAnswers(localId, adopted);
    if (conflicts.isNotEmpty) {
      await _db.setConflict(localId, conflicts);
      throw AnswerConflict(
        conflicts.keys.toList(),
        'Someone else changed ${_names(conflicts.keys)} on the '
        'server since you last synced, and so did you. Choose which '
        'answers to keep.',
      );
    }
    return merged;
  }

  /// "Q4" / "Q4 and Q7" / "Q4, Q7 and 2 more", by question id.
  static String _names(Iterable<String> ids) {
    final list = ids.toList();
    final shown = list.take(2).join(list.length == 2 ? ' and ' : ', ');
    if (list.length <= 2) return list.length == 1 ? list.single : shown;
    return '$shown and ${list.length - 2} more';
  }
}
