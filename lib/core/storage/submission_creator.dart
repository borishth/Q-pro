import 'dart:convert';

import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import '../../features/forms/models/submission_detail.dart';
import '../../features/forms/models/submission_row.dart';
import '../network/infrive_api.dart';
import 'answer_normalizer.dart';
import 'outbox_db.dart';

/// How a create ended: a new submission, or one an earlier attempt had
/// already made (its reply lost) and that the server shows is ours.
typedef CreateOutcome = ({String name, SubmissionDetail? detail, bool reused});

/// Creates a draft's submission on the server at most once, as far as the
/// phone can tell without help from the server.
///
/// The backend can't recognise a repeated create, so when a create's reply
/// is lost (a timeout, a dropped connection, the app killed mid-request)
/// the phone can't know whether the submission exists. Sending it again
/// could make a second one. So before any repeat, this asks the server:
///
/// 1. Before the **first** attempt, it records which of this user's drafts
///    of the form already exist on the stage (the baseline).
/// 2. Just before each attempt, it records that one is going out, and with
///    which answers.
/// 3. Next time, if that record is still there, it lists this user's Draft
///    submissions of the form on exactly this stage, keeps those that
///    weren't in the baseline and that no draft on this phone already
///    stands for, and reads each one's answers.
/// 4. If exactly one holds every answer that was sent — compared after
///    bringing both to the server's format ([AnswerNormalizer]), ignoring
///    answers the server filled in itself — that submission is ours, and
///    it's used instead of creating another.
///
/// Otherwise the create is sent again. That includes a draft that was
/// sent with no answers, or that several new submissions match: those are
/// never matched automatically, and a stray empty draft on the server is
/// the accepted cost.
///
/// A refusal from the server (any 4xx) made nothing — Frappe undoes the
/// whole request on an error — so it clears the record. Anything else
/// leaves it, for the check to run on the next attempt.
class SubmissionCreator {
  SubmissionCreator(this._api, {OutboxDatabase? db})
    : _db = db ?? OutboxDatabase.instance;

  final InfriveApi _api;
  final OutboxDatabase _db;

  /// Drafts listed per check: the server's own default page size.
  static const listLimit = 100;

  /// Candidates whose answers are read per check, newest first.
  static const maxCandidates = 5;

  /// Creates (or finds) the submission for [draft] and records its name on
  /// the draft. Throws what the server or the network threw, after the
  /// bookkeeping above.
  Future<CreateOutcome> create(
    Map<String, dynamic> draft,
    Map<String, dynamic> answers,
  ) async {
    final localId = draft['local_id'] as String;
    final form = draft['form'] as String;
    final stage = draft['stage'] as String?;

    // No one signed in: no identity to recognise a submission by, so no
    // check is possible. (The queue never runs signed out; this is for a
    // draft from before drafts had owners.)
    if (_db.currentOwner == null) {
      final detail = await _api.saveSubmission(
        form: form,
        stage: stage,
        answers: answers,
        clientUuid: draft['client_uuid'] as String?,
      );
      await _db.setDraftServerName(localId, detail.name);
      await _db.setServerSnapshot(localId, detail.answers);
      return (name: detail.name, detail: detail, reused: false);
    }

    if (draft['create_sent_at'] != null) {
      final found = await _findEarlier(draft);
      if (found != null) {
        await _db.setDraftServerName(localId, found.name);
        await _db.setServerSnapshot(localId, found.answers);
        return (name: found.name, detail: null, reused: true);
      }
    }

    final baseline = draft['create_baseline_json'] == null
        ? await _myDraftNames(form, stage)
        : null; // kept from the first attempt
    await _db.markCreateSent(localId, answers: answers, baseline: baseline);

    final SubmissionDetail detail;
    try {
      detail = await _api.saveSubmission(
        form: form,
        stage: stage,
        answers: answers,
        clientUuid: draft['client_uuid'] as String?,
      );
    } catch (e) {
      if (madeNothing(e)) await _db.clearCreateSent(localId);
      rethrow;
    }
    await _db.setDraftServerName(localId, detail.name);
    // What the server holds now: the starting point for spotting someone
    // else's changes later (ConflictGuard).
    await _db.setServerSnapshot(localId, detail.answers);
    return (name: detail.name, detail: detail, reused: false);
  }

  /// Whether [error] proves the server made nothing: it answered with a
  /// refusal (4xx). A timeout, a lost connection or a 5xx (which could be
  /// a proxy giving up on a request the server finished) prove nothing.
  static bool madeNothing(Object error) {
    if (error is NetworkException) return false;
    final code = error is FrappeException ? error.statusCode : null;
    return code != null && code >= 400 && code < 500;
  }

  /// The submission an earlier, unanswered create for [draft] made, if the
  /// server shows exactly one that can only be it. Null when there is none
  /// or it can't be told apart. Throws if the server can't be reached.
  Future<String?> findEarlierCreate(Map<String, dynamic> draft) async =>
      (await _findEarlier(draft))?.name;

  Future<({String name, Map<String, dynamic> answers})?> _findEarlier(
    Map<String, dynamic> draft,
  ) async {
    final me = _db.currentOwner;
    final sentRaw = draft['create_sent_json'] as String?;
    if (me == null || sentRaw == null) return null;
    final sent = Map<String, dynamic>.from(jsonDecode(sentRaw) as Map);

    final normalizer = AnswerNormalizer.fromFormJson(
      await _api.cachedFormJson(draft['form'] as String),
    );
    // Nothing to recognise it by: never matched automatically.
    if (normalizer.normalizeAll(sent).isEmpty) return null;

    final baseline = {
      for (final n in (jsonDecode(
        draft['create_baseline_json'] as String? ?? '[]',
      ) as List))
        '$n',
    };
    final taken = await _db.linkedServerNames();
    final candidates = [
      for (final row in await _myDrafts(
        draft['form'] as String,
        draft['stage'] as String?,
      ))
        if (!baseline.contains(row.name) && !taken.contains(row.name)) row,
    ].take(maxCandidates);

    final matches = <({String name, Map<String, dynamic> answers})>[];
    for (final row in candidates) {
      final server = await _api.getSubmission(row.name);
      if (normalizer.serverHas(sent, server.answers)) {
        matches.add((name: row.name, answers: server.answers));
      }
    }
    return matches.length == 1 ? matches.single : null;
  }

  Future<List<String>> _myDraftNames(String form, String? stage) async => [
    for (final row in await _myDrafts(form, stage)) row.name,
  ];

  /// This user's Draft submissions of [form] on exactly [stage], newest
  /// first. The server lists everyone's it may show, and the stage below
  /// as well, so both are narrowed here.
  Future<List<SubmissionRow>> _myDrafts(String form, String? stage) async {
    final me = _db.currentOwner;
    final rows = await _api.getSubmissions(
      form: form,
      stage: stage,
      status: 'Draft',
      limit: listLimit,
    );
    return [
      for (final r in rows)
        if (r.status == 'Draft' &&
            (stage == null || r.stage == stage) &&
            (r.submittedBy ?? '').trim().toLowerCase() == me)
          r,
    ];
  }
}
