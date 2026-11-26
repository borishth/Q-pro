import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/models/permissions.dart';
import '../../../core/network/app_errors.dart';
import '../../../core/network/session.dart';
import '../../../core/network/file_urls.dart';
import '../../../core/widgets/attachment_view.dart';
import '../../../core/services/connectivity_service.dart';
import '../../../core/services/geo_stamp_service.dart';
import '../../../core/services/photo_stamper.dart';
import '../../../core/storage/attachment_store.dart';
import '../../../core/storage/conflict_guard.dart';
import '../../../core/storage/outbox_db.dart';
import '../../../core/storage/outbox_sync.dart';
import '../../../core/storage/submission_creator.dart';
import '../../../core/storage/submission_submitter.dart';
import '../../../core/theme/app_colors.dart';

import 'package:q_pro/core/theme/app_theme.dart';
import 'package:q_pro/core/widgets/app_button.dart';

import '../../../core/widgets/app_nav_bar.dart';
import '../../../core/widgets/mic_dictation_button.dart';
import '../../../core/widgets/scale_button.dart';
import '../../../core/widgets/state_views.dart';
import '../models/dictation_keywords.dart';
import '../models/field_behaviour.dart';
import '../models/form_payload.dart';
import '../models/question.dart';
import '../models/submission_detail.dart';
import 'form_section_picker.dart';
import 'link_picker_page.dart';
import 'signature_capture_page.dart';

String _pad4(int n) => n.toString().padLeft(4, '0');
String _pad2(int n) => n.toString().padLeft(2, '0');

/// Private file URLs come back as `/private/files/...`; join them with the
/// base URL and load with `sdk.api.requestHeaders` so the auth header rides
/// along (see the Flutter API Guide section 8).
String _absoluteFileUrl(String url) {
  if (url.startsWith('http://') || url.startsWith('https://')) return url;
  final base = sdk.baseUrl.endsWith('/')
      ? sdk.baseUrl.substring(0, sdk.baseUrl.length - 1)
      : sdk.baseUrl;
  final path = url.startsWith('/') ? url : '/$url';
  return '$base$path';
}

bool _isAnswered(dynamic value) {
  if (value == null) return false;
  if (value is String) return value.trim().isNotEmpty;
  // A table's rows and a multi-select's options are both lists, and a
  // freshly added table row is a map of empty cells. Either is a shape
  // waiting to be filled, not an answer, so look inside before counting
  // it: the list counts once something in it does.
  if (value is List) return value.any(_isAnswered);
  if (value is Map) return value.values.any(_isAnswered);
  return true;
}

// ---------------- FORM FILL SCREEN ----------------

class FormFillPage extends StatefulWidget {
  final String? formId;
  final String? stageId;
  final String? formTitle;
  final String? resumeLocalId;

  /// A submission the server already has (e.g. one sent back for rework)
  /// to edit and submit again, rather than starting a new one.
  final String? editSubmissionName;

  /// The project this fill is for. Limits which question sets are offered;
  /// null shows only sets that are not tied to a project.
  final String? projectId;

  const FormFillPage({
    super.key,
    required this.formId,
    required this.stageId,
    required this.formTitle,
    this.projectId,
  }) : resumeLocalId = null,
       editSubmissionName = null;

  /// Reopens an existing local draft (from the Drafts screen) for editing
  /// — whether it's merely queued or stuck in `attention` — instead of
  /// starting a brand new one.
  const FormFillPage.resume({
    super.key,
    required this.resumeLocalId,
    this.projectId,
  }) : formId = null,
       stageId = null,
       formTitle = null,
       editSubmissionName = null;

  /// Opens server submission [editSubmissionName] with its current answers
  /// for editing. The local draft carries the server name from the start,
  /// so Save Draft updates that same submission and Submit resubmits it —
  /// through the outbox exactly like any other draft.
  const FormFillPage.editSubmission({
    super.key,
    required String this.editSubmissionName,
    this.projectId,
  }) : formId = null,
       stageId = null,
       formTitle = null,
       resumeLocalId = null;

  @override
  State<FormFillPage> createState() => _FormFillPageState();
}

class _FormFillPageState extends State<FormFillPage>
    with WidgetsBindingObserver {
  /// Every write of this draft's answers and skip marks, chained so each
  /// lands after the one before it. Save Draft, Submit and Back wait for
  /// it, so the last thing typed is on the phone before anything else
  /// happens to the draft.
  Future<void> _writes = Future<void>.value();

  void _queueWrite(Future<void> Function() write) {
    _writes = _writes.then((_) => write()).catchError((Object e) {
      debugPrint('Draft write failed: $e');
    });
  }

  /// Questions the user has changed (or that a rule cleared) on this
  /// screen. Only these are written back: the draft can gain answers from
  /// elsewhere while the screen is open — a background sync taking in
  /// someone else's change from the server — and writing the whole map
  /// would put the old ones back.
  final Set<String> _touched = {};

  /// The touched answers as they stand; a cleared one as an explicit null,
  /// so the server hears it was cleared.
  Map<String, Object?> _touchedPatch() => {
    for (final k in _touched) k: answers.containsKey(k) ? answers[k] : null,
  };

  /// Writes the user's changes now (in the chain).
  void _writeAnswersNow() {
    final current = submission;
    if (current == null || isViewOnly || _touched.isEmpty) return;
    final patch = _touchedPatch();
    _queueWrite(
      () => OutboxDatabase.instance.patchDraftAnswers(current.name, patch),
    );
  }

  /// Takes into the screen what the draft gained elsewhere — answers to
  /// questions the user hasn't changed here — so what's on screen, and
  /// what Save or Submit sends, is the draft as it really is.
  Future<void> _pullFromDb() async {
    final current = submission;
    if (current == null || !isLocalDraft) return;
    final draft = await OutboxDatabase.instance.getDraft(current.name);
    if (draft == null || !mounted) return;
    final stored = Map<String, dynamic>.from(
      jsonDecode(draft['answers_json'] as String) as Map,
    );
    final changed = <String>[
      for (final k in {...stored.keys, ...answers.keys})
        if (!_touched.contains(k) &&
            jsonEncode(stored[k]) != jsonEncode(answers[k]))
          k,
    ];
    if (changed.isEmpty) return;
    setState(() {
      for (final k in changed) {
        if (stored.containsKey(k)) {
          answers[k] = stored[k];
        } else {
          answers.remove(k);
        }
      }
    });
  }

  /// The draft's answers as the database holds them, after the user's
  /// changes have been written — what a save or submit sends.
  Future<Map<String, dynamic>> _storedAnswers(String localId) async {
    final draft = (await OutboxDatabase.instance.getDraft(localId))!;
    return Map<String, dynamic>.from(
      jsonDecode(draft['answers_json'] as String) as Map,
    );
  }

  /// Going to the background is where Android may end the app without
  /// warning: make sure what's on screen is on the phone.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _writeAnswersNow();
    }
  }

  bool isLoading = true;
  bool isSubmitting = false;
  bool isSavingDraft = false;
  String? errorMessage;
  SubmissionDetail? submission;
  final Map<String, dynamic> answers = {};
  final Map<String, bool> uploading = {};

  /// Question ids whose photo is having its location stamp applied —
  /// waiting on a GPS fix, so worth showing rather than looking frozen.
  final Map<String, bool> stamping = {};
  final Map<String, String> pendingUploadPaths = {};

  /// Photos picked for an image question and still waiting to upload, in
  /// the order they were added. Uploaded ones live in [answers] as a list
  /// of links. Together they are capped at [maxPhotos].
  final Map<String, List<String>> pendingPhotoPaths = {};

  /// How many photos one image question can hold.
  static const maxPhotos = 5;
  final ImagePicker _imagePicker = ImagePicker();

  /// True once this page is working against a local draft row rather than
  /// calling the server directly. Always the case: opening a form creates
  /// nothing on the server, and edits only land in this device's draft row
  /// until the user taps Save Draft or Submit.
  bool isLocalDraft = false;

  /// True while this fill has never been saved or submitted, so it exists
  /// only on this device (a `scratch` draft row). The next time the same
  /// form is opened, [openForm] hands it back.
  bool isScratch = false;

  /// True once Save Draft or Submit has sent (or queued) this fill.
  bool savedToServer = false;

  /// Edits made since the last Save Draft — the server doesn't have them
  /// yet, and leaving would drop them, so the back button asks first.
  bool hasUnsavedEdits = false;

  /// True once a background sync finishes this exact draft (its `submit`
  /// job completed) while this screen was still open — further edits are
  /// blocked so the user can't queue a second submit on an already-done
  /// draft (see `_reconcileWithBackgroundSync`).
  bool backgroundSynced = false;

  /// True when this page opened a draft that has already been submitted —
  /// the Drafts screen's "View". The server has it and reopening can't send
  /// it again, so every field renders disabled and the submit bar is
  /// replaced by a note saying as much.
  bool isViewOnly = false;

  /// The section (e.g. "A. DETAILS OF WORKS") whose questions are showing,
  /// picked from the dropdown at the top right. Null means the first one.
  /// Answers live in [answers] keyed by question id, so switching sections
  /// never drops anything already entered.
  String? selectedGroupId;

  /// The question list, so choosing a section can start it from the top.
  final ScrollController _listController = ScrollController();

  /// The one question whose answer field is open, if any.
  String? expandedQuestionId;

  final Map<String, GlobalKey> _questionKeys = {};

  /// Questions shown inside another question's card, keyed by the id of the
  /// question their `depends_on` rule points at (e.g. a "Remarks" textarea
  /// under the Select it depends on). Rebuilt on every build.
  Map<String, List<Question>> _dependents = const {};

  /// The last "Skip section" batch, by section id: the ids it marked, so
  /// that section can offer Undo when the user is looking at it. Dropped
  /// once undone or dismissed.
  final Map<String, List<String>> sectionSkipBatches = {};

  /// Questions the user has tapped Skip on, so the row can say so. Held
  /// for this visit only: nothing is sent and nothing is saved to the
  /// draft, because a skip is a note to the user, not an answer.
  final Set<String> skippedQuestionIds = {};

  /// The numbered questions on show, in the order they are listed. Skip
  /// reads this to find what comes after the question being skipped.
  /// Rebuilt on every build, alongside [_dependents].
  List<Question> _topLevel = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    isOnline.addListener(_handleConnectivityChange);
    OutboxSync.instance.pendingCount.addListener(_handleQueueChange);
    // A cold GPS fix and NTP sync take seconds; start them now so a photo
    // taken later in the form doesn't wait on them.
    PhotoStampService.instance.prewarm();
    _load();
  }

  /// Whichever way this screen was opened: a new fill, a local draft, or
  /// a server submission to edit.
  Future<void> _load() {
    final editName = widget.editSubmissionName;
    if (editName != null) return _openServerSubmission(editName);
    final resumeId = widget.resumeLocalId;
    if (resumeId != null) return _resumeDraft(resumeId);
    return openForm();
  }

  /// The server's answers as they were when [_openServerSubmission] copied
  /// them into a new local draft. Leaving with the answers still equal to
  /// this (and nothing saved or queued) drops that copy again, so merely
  /// looking at a returned submission doesn't leave it "In Progress".
  String? _editBaseline;

  /// Loads a submission the server already has (one sent back for rework,
  /// say) into a local draft that carries its server name, then opens that
  /// draft. An earlier unsent edit of the same submission is continued
  /// instead of being overwritten by the server's copy.
  Future<void> _openServerSubmission(String serverName) async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    final open = await OutboxDatabase.instance.findOpenDraftForSubmission(
      serverName,
    );
    if (!mounted) return;
    if (open != null) {
      await _resumeDraft(open['local_id'] as String);
      return;
    }

    final SubmissionDetail detail;
    try {
      detail = await infrive.getSubmission(serverName);
    } catch (error) {
      if (!mounted) return;
      if (isSessionExpired(error)) {
        signOutToLogin(context);
        return;
      }
      setState(() {
        errorMessage = error is NetworkException
            ? 'Opening a submission to edit needs a connection the first '
                  'time. Connect and try again.'
            : describeError(error);
        isLoading = false;
      });
      return;
    }
    if (!mounted) return;

    if (!detail.editable || detail.form.id.isEmpty) {
      setState(() {
        errorMessage =
            "This submission can't be edited right now "
            '(status: ${detail.status}).';
        isLoading = false;
      });
      return;
    }

    // Only when nothing is saved for this form yet: the full definition
    // from `get_form` (or the offline download) is richer than the copy
    // embedded in a submission, and must not be overwritten by it.
    if (await infrive.cachedFormJson(detail.form.id) == null) {
      await _cacheFormPayload(detail.form, formId: detail.form.id);
    }
    final localId = 'local-${DateTime.now().microsecondsSinceEpoch}';
    await OutboxDatabase.instance.insertDraft(
      localId: localId,
      serverName: detail.name,
      form: detail.form.id,
      stage: detail.stage.isEmpty ? null : detail.stage,
      answers: detail.answers,
      // Same state `setDraftServerName` gives a draft the server knows.
      state: 'syncing',
    );
    // The server's answers now: what a later save measures someone else's
    // changes against.
    await OutboxDatabase.instance.setServerSnapshot(localId, detail.answers);
    // The version being edited: a save is refused if someone else changes
    // it in the meantime (once the server checks).
    await OutboxDatabase.instance.setDraftBaseModified(
      localId,
      detail.modified,
    );
    _editBaseline = jsonEncode(detail.answers);
    if (!mounted) return;
    await _resumeDraft(localId);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _listController.dispose();
    isOnline.removeListener(_handleConnectivityChange);
    OutboxSync.instance.pendingCount.removeListener(_handleQueueChange);
    super.dispose();
  }

  void _handleConnectivityChange() {
    if (mounted) setState(() {});
  }

  void _handleQueueChange() {
    unawaited(_reconcileWithBackgroundSync());
  }

  /// A background sync can finish work on *this* draft while this screen
  /// is still open — most importantly, an upload completing. Without
  /// this, the screen's in-memory `answers` never learns the real file
  /// URL the queue wrote to the database, so hitting Submit afterwards
  /// would push the old, URL-less answers and silently drop the photo.
  /// Only the specific fields the queue actually finished are pulled in —
  /// never the whole answers map — so a field the user is mid-typing in
  /// right now is never clobbered by a stale background snapshot of it.
  Future<void> _reconcileWithBackgroundSync() async {
    final current = submission;
    if (current == null || !isLocalDraft || isViewOnly || !mounted) return;

    final draft = await OutboxDatabase.instance.getDraft(current.name);
    if (draft == null || !mounted) return;

    if (draft['state'] == 'synced') {
      if (!backgroundSynced) {
        setState(() => backgroundSynced = true);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text("This draft finished syncing in the background."),
          ),
        );
      }
      return;
    }

    final stillPendingUploads = await OutboxDatabase.instance
        .pendingUploadsForDraft(current.name);
    final stillPendingPhotos = await OutboxDatabase.instance
        .pendingUploadListsForDraft(current.name);
    if (!mounted) return;

    final completedQuestionIds = pendingUploadPaths.keys
        .where((questionId) => !stillPendingUploads.containsKey(questionId))
        .toList();
    // An image question whose waiting list shrank: some photo finished (its
    // link is now in the saved answer) or was cancelled.
    final photoQuestionIds = pendingPhotoPaths.keys
        .where(
          (questionId) =>
              (stillPendingPhotos[questionId]?.length ?? 0) <
              pendingPhotoPaths[questionId]!.length,
        )
        .toList();
    if (completedQuestionIds.isEmpty && photoQuestionIds.isEmpty) {
      await _pullFromDb();
      return;
    }

    final syncedAnswers =
        jsonDecode(draft['answers_json'] as String) as Map<String, dynamic>;

    setState(() {
      for (final questionId in completedQuestionIds) {
        pendingUploadPaths.remove(questionId);
        if (syncedAnswers.containsKey(questionId)) {
          answers[questionId] = syncedAnswers[questionId];
        }
      }
      for (final questionId in photoQuestionIds) {
        final still = stillPendingPhotos[questionId] ?? const <String>[];
        if (still.isEmpty) {
          pendingPhotoPaths.remove(questionId);
        } else {
          pendingPhotoPaths[questionId] = [...still];
        }
        if (syncedAnswers.containsKey(questionId)) {
          answers[questionId] = syncedAnswers[questionId];
        }
      }
    });
  }

  /// Opens the form for filling without creating anything on the server:
  /// the questions come from a read-only `get_form` (or the cache when
  /// offline), and the answers live in a local `scratch` draft until the
  /// user taps Save Draft or Submit. A fill left unfinished last time is
  /// restored instead of starting over.
  Future<void> openForm() async {
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    final formId = widget.formId!;

    if (isOnline.value) {
      try {
        // Saves the definition on the device as it goes (`form:<id>`).
        await infrive.getForm(formId);
      } catch (error) {
        if (error is! NetworkException) {
          if (!mounted) return;
          if (isSessionExpired(error)) {
            signOutToLogin(context);
            return;
          }

          setState(() {
            errorMessage = describeError(error);
            isLoading = false;
          });
          return;
        }
        // Lost connection mid-request: fall back to the cached questions.
      }
    }

    final unfinished = await OutboxDatabase.instance.getScratchDraft(
      formId,
      widget.stageId,
    );
    if (!mounted) return;

    if (unfinished != null) {
      await _resumeDraft(unfinished['local_id'] as String);
    } else {
      await _createScratchDraft();
    }
  }

  Future<void> _cacheFormPayload(FormPayload form, {String? formId}) {
    return OutboxDatabase.instance.cachePut('form:${formId ?? widget.formId!}', {
      'id': form.id,
      'title': form.title,
      'version': form.version,
      'questions': [
        for (final q in form.questions)
          {
            'id': q.id,
            'type': q.type,
            'label': q.label,
            'required': q.required,
            'options': q.options,
            'help': q.help,
            'rule': q.rule,
            'parent': q.parent,
            'default': q.defaultValue,
          },
      ],
      'question_sets': [
        for (final set in form.questionSets)
          {'id': set.id, 'title': set.title, 'projects': set.projects},
      ],
    });
  }

  Future<void> _createScratchDraft() async {
    final cached = await OutboxDatabase.instance.cacheGet(
      'form:${widget.formId!}',
    );
    if (!mounted) return;

    if (cached == null) {
      setState(() {
        errorMessage =
            "This form hasn't been downloaded to this phone yet, so it "
            "can't be filled offline. Connect once and it will download "
            'with the rest of your forms.';
        isLoading = false;
      });
      return;
    }

    final localId = 'local-${DateTime.now().microsecondsSinceEpoch}';
    await OutboxDatabase.instance.insertDraft(
      localId: localId,
      form: widget.formId!,
      stage: widget.stageId,
      answers: const {},
      state: OutboxDatabase.scratchState,
    );

    if (!mounted) return;
    setState(() {
      isLocalDraft = true;
      isScratch = true;
      submission = SubmissionDetail(
        name: localId,
        status: 'Draft',
        project: '',
        stage: widget.stageId ?? '',
        form: FormPayload.fromJson(cached as Map<String, dynamic>),
        answers: const {},
        editable: true,
        permissions: Permissions.none,
        transitions: const [],
        history: const [],
      );
      isLoading = false;
    });
  }

  /// Reopens a draft the Drafts screen listed (queued or `attention`) so
  /// the user can change something before it's tried again. Restores both
  /// the saved answers and any photo/signature/file still waiting to
  /// upload. A draft in `attention` stays stopped while it's only being
  /// looked at: Save Draft or Submit is what puts it, and every job that
  /// failed, back in line ([OutboxDatabase.reviveDraft]).
  Future<void> _resumeDraft(String localId) async {
    final draft = await OutboxDatabase.instance.getDraft(localId);
    if (!mounted) return;

    if (draft == null) {
      setState(() {
        errorMessage = "This draft isn't available anymore.";
        isLoading = false;
      });
      return;
    }

    final formId = draft['form'] as String;
    final cached = await OutboxDatabase.instance.cacheGet('form:$formId');
    final pendingUploads = await OutboxDatabase.instance.pendingUploadsForDraft(
      localId,
    );
    final pendingLists = await OutboxDatabase.instance
        .pendingUploadListsForDraft(localId);
    if (!mounted) return;

    if (cached == null) {
      setState(() {
        errorMessage =
            "This form's questions aren't cached anymore, so "
            "it can't be edited here.";
        isLoading = false;
      });
      return;
    }

    // Already submitted: this is a look back at what was sent, not an edit.
    final submitted = draft['state'] == OutboxDatabase.syncedState;

    final savedAnswers =
        jsonDecode(draft['answers_json'] as String) as Map<String, dynamic>;

    setState(() {
      isLocalDraft = true;
      isViewOnly = submitted;
      isScratch = draft['state'] == OutboxDatabase.scratchState;
      submission = SubmissionDetail(
        name: localId,
        status: submitted ? 'Submitted' : 'Draft',
        project: '',
        stage: (draft['stage'] as String?) ?? '',
        form: FormPayload.fromJson(cached as Map<String, dynamic>),
        answers: savedAnswers,
        editable: !submitted,
        permissions: Permissions.none,
        transitions: const [],
        history: const [],
      );
      answers
        ..clear()
        ..addAll(savedAnswers);
      // Image questions hold several waiting photos; the rest hold one.
      final imageIds = {
        for (final q in submission!.form.questions)
          if (q.type == 'image') q.id,
      };
      pendingUploadPaths.addAll({
        for (final e in pendingUploads.entries)
          if (!imageIds.contains(e.key)) e.key: e.value,
      });
      pendingPhotoPaths.addAll({
        for (final e in pendingLists.entries)
          if (imageIds.contains(e.key)) e.key: [...e.value],
      });
      _restoreSkips(draft['skipped_json'] as String?);
      isLoading = false;
    });
  }

  /// Reads back the skip marks saved with this draft. Anything malformed
  /// is dropped rather than thrown: a note about which questions the user
  /// stepped past is never worth failing to open the form over.
  void _restoreSkips(String? json) {
    skippedQuestionIds.clear();
    sectionSkipBatches.clear();
    if (json == null || json.isEmpty) return;
    try {
      final stored = jsonDecode(json) as Map<String, dynamic>;
      final questions = stored['questions'];
      if (questions is List) {
        skippedQuestionIds.addAll(questions.map((e) => '$e'));
      }
      final sections = stored['sections'];
      if (sections is Map) {
        for (final entry in sections.entries) {
          final ids = entry.value;
          if (ids is List) {
            sectionSkipBatches['${entry.key}'] = [
              for (final id in ids) '$id',
            ];
          }
        }
      }
    } catch (_) {
      skippedQuestionIds.clear();
      sectionSkipBatches.clear();
    }
  }

  /// Writes the skip marks to this draft's row. Called after every change
  /// to them, so leaving the form and coming back shows the same state.
  void _persistSkips() {
    final draft = submission?.name;
    if (draft == null || !isLocalDraft) return;
    final questions = Set<String>.of(skippedQuestionIds);
    final sections = {
      for (final e in sectionSkipBatches.entries) e.key: List.of(e.value),
    };
    _queueWrite(
      () => OutboxDatabase.instance.updateDraftSkips(
        draft,
        questionIds: questions,
        sectionBatches: sections,
      ),
    );
  }

  /// Removes the answer of every question a `depends_on` rule now hides,
  /// so stale data is never saved or submitted. Repeats until nothing more
  /// changes: clearing one answer can hide the questions that depend on it.
  /// A photo or file still queued for a hidden question is dropped too.
  void _clearHiddenAnswers() {
    final form = submission?.form;
    if (form == null) return;
    var changed = true;
    while (changed) {
      changed = false;
      for (final q in form.questions) {
        if (q.isSection) continue;
        if (!answers.containsKey(q.id) &&
            !pendingUploadPaths.containsKey(q.id) &&
            !pendingPhotoPaths.containsKey(q.id)) {
          continue;
        }
        final rule = FieldBehaviour.parse(q.rule).dependsOn;
        if (rule.isEmpty || dependsMet(rule, answers)) continue;
        answers.remove(q.id);
        _touched.add(q.id);
        final hadFile = pendingUploadPaths.remove(q.id) != null;
        final hadPhotos = pendingPhotoPaths.remove(q.id) != null;
        if (hadFile || hadPhotos) {
          final draft = submission?.name;
          if (draft != null) {
            unawaited(
              OutboxDatabase.instance
                  .cancelUpload(draft, q.id)
                  .then((_) => OutboxSync.instance.refreshPendingCount()),
            );
          }
        }
        changed = true;
      }
    }
  }

  void updateAnswer(String questionId, dynamic value) {
    // A submitted draft is the record of what was sent; nothing changes it.
    if (isViewOnly) return;
    var wasSkipped = false;
    setState(() {
      answers[questionId] = value;
      _touched.add(questionId);
      // Coming back and answering retires the skip mark: the user has
      // dealt with the question, so the row should stop flagging it.
      wasSkipped = skippedQuestionIds.remove(questionId);
      _clearHiddenAnswers();
      if (savedToServer) hasUnsavedEdits = true;
    });
    if (wasSkipped) _persistSkips();

    final current = submission;
    if (current == null) return;

    // Edits only ever land in this device's draft row; the server hears
    // about them when the user taps Save Draft or Submit.
    _writeAnswersNow();
  }

  /// Links of the photos already uploaded for [question].
  List<String> _uploadedPhotos(Question question) =>
      fileAnswerUrls(answers[question.id]);

  /// Local files of the photos still waiting to upload for [question].
  List<String> _pendingPhotos(Question question) =>
      pendingPhotoPaths[question.id] ?? const [];

  int _photoCount(Question question) =>
      _uploadedPhotos(question).length + _pendingPhotos(question).length;

  /// Whether [question] has an answer for progress and the ticks: a saved
  /// value, or a photo / file picked and still waiting to upload.
  bool _hasAnswer(Question question) =>
      _isAnswered(answers[question.id]) ||
      pendingUploadPaths.containsKey(question.id) ||
      _pendingPhotos(question).isNotEmpty;

  /// Adds photos to an image question, up to [maxPhotos] in all: one from
  /// the camera, or several from the gallery at once. Each is stamped with
  /// the location and time, then queued to upload.
  Future<void> addPhotos(Question question, ImageSource source) async {
    final room = maxPhotos - _photoCount(question);
    if (room <= 0) return;

    final List<XFile> picked;
    if (source == ImageSource.camera) {
      final one = await _imagePicker.pickImage(
        source: ImageSource.camera,
        imageQuality: 70,
        maxWidth: 1600,
      );
      picked = one == null ? const [] : [one];
    } else {
      picked = await _imagePicker.pickMultiImage(
        imageQuality: 70,
        maxWidth: 1600,
        limit: room,
      );
    }
    if (picked.isEmpty || !mounted) return;

    if (picked.length > room) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Up to $maxPhotos photos per question. '
            'Added the first $room.',
          ),
        ),
      );
    }
    for (final photo in picked.take(room)) {
      final stamped = await _geoStamped(question, File(photo.path));
      if (!mounted) return;
      await _queuePhoto(question, stamped);
    }
  }

  Future<void> _queuePhoto(Question question, File picked) async {
    final current = submission;
    if (current == null) return;
    // Into the app's own storage first: the picker's copy sits in a cache
    // folder the OS may empty before the photo is ever sent.
    final file = await AttachmentStore.instance.adopt(
      picked,
      draftLocalId: current.name,
    );
    if (!mounted) return;
    // Queue first, then show it: a background sync that runs in between
    // then sees the photo in the queue and in the list alike.
    await OutboxDatabase.instance.enqueuePhotoUpload(
      current.name,
      question.id,
      file.path,
    );
    if (!mounted) return;
    setState(() {
      pendingPhotoPaths.putIfAbsent(question.id, () => []).add(file.path);
      if (savedToServer) hasUnsavedEdits = true;
    });
    OutboxSync.instance.wake();
  }

  /// Removes one photo: an uploaded one ([url]) comes off the answer; one
  /// still waiting ([path]) is taken out of the upload queue and deleted.
  Future<void> removePhoto(
    Question question, {
    String? url,
    String? path,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove this photo?'),
        content: const Text('It will not be sent with this form.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final current = submission;
    if (current == null) return;
    if (path != null) {
      await OutboxDatabase.instance.cancelUpload(
        current.name,
        question.id,
        path: path,
      );
      if (!mounted) return;
      setState(() {
        final list = pendingPhotoPaths[question.id];
        list?.remove(path);
        if (list != null && list.isEmpty) {
          pendingPhotoPaths.remove(question.id);
        }
        // A draft saved before attachments could be a list keeps its one
        // file in the single slot; that is the copy being removed here.
        if (pendingUploadPaths[question.id] == path) {
          pendingUploadPaths.remove(question.id);
        }
        if (savedToServer) hasUnsavedEdits = true;
      });
      unawaited(File(path).delete().then((_) {}, onError: (_) {}));
      unawaited(OutboxSync.instance.refreshPendingCount());
    } else if (url != null) {
      final remaining = withoutAttachment(answers[question.id], url);
      updateAnswer(question.id, remaining.isEmpty ? null : remaining);
    }
  }

  /// Burns the current position and time onto a photo before it is queued.
  ///
  /// Gallery picks are stamped as well as camera shots: the band records
  /// where and when the stamp was applied, which for a gallery photo is
  /// not where the shot was taken. A failure here never costs the photo —
  /// the original is attached unstamped.
  Future<File> _geoStamped(Question question, File photo) async {
    setState(() => stamping[question.id] = true);
    try {
      final stamp = await PhotoStampService.instance.capture();
      if (mounted && stamp.failure != null) {
        _reportStampFailure(stamp.failure!);
      }
      return await stampPhoto(photo, stamp);
    } catch (_) {
      return photo;
    } finally {
      if (mounted) setState(() => stamping.remove(question.id));
    }
  }

  /// Tells the user the photo went up without a location, and offers the
  /// one action that can actually fix it. A denied permission can only be
  /// undone in system settings; a missed fix is just worth retrying.
  void _reportStampFailure(GeoStampFailure failure) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 6),
          content: Text('${failure.label} — stamping the time only.'),
          action: failure.openSettingsHelps
              ? SnackBarAction(
                  label: 'Settings',
                  onPressed: () => failure == GeoStampFailure.servicesOff
                      ? Geolocator.openLocationSettings()
                      : Geolocator.openAppSettings(),
                )
              : SnackBarAction(
                  label: 'Retry',
                  onPressed: PhotoStampService.instance.prewarm,
                ),
        ),
      );
  }

  /// Document types the "Documents" choice accepts. `FileType.custom`
  /// with this list, rather than `FileType.any`, so the browser opens on
  /// the documents the user is after -- a PDF test report, a challan scan
  /// -- instead of every file on the phone. Image formats are deliberately
  /// absent: photos have their own choice, which opens the gallery.
  static const _documentExtensions = [
    'pdf',
    'doc',
    'docx',
    'xls',
    'xlsx',
    'csv',
    'txt',
  ];

  /// The "Upload" button on an attachment question: asks what kind of
  /// thing is being attached, then opens the matching place on the phone
  /// -- the photo gallery or the file browser. Two separate pickers
  /// because the phone has two separate stores, and landing in the wrong
  /// one means backing out and starting again.
  Future<void> chooseUploadSource(Question question) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.colors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppRadius.lg),
        ),
      ),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              decoration: BoxDecoration(
                color: context.colors.border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            _uploadSourceTile(
              sheet,
              value: 'photos',
              icon: Icons.photo_library_outlined,
              title: 'Photos',
              subtitle: 'Pick from your gallery',
            ),
            _uploadSourceTile(
              sheet,
              value: 'documents',
              icon: Icons.description_outlined,
              title: 'Documents',
              subtitle: 'PDF, Word, Excel or text files',
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'photos') {
      await pickPhotoAsFile(question);
    } else {
      await pickGenericFile(question);
    }
  }

  Widget _uploadSourceTile(
    BuildContext sheet, {
    required String value,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return ListTile(
      onTap: () => Navigator.of(sheet).pop(value),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: context.colors.orange.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Icon(icon, color: context.colors.orange, size: 20),
      ),
      title: Text(
        title,
        style: context.text.bodyLarge!.copyWith(
          fontWeight: FontWeight.w700,
          color: context.colors.text,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: context.text.bodySmall!.copyWith(color: context.colors.muted),
      ),
    );
  }

  /// Gallery photos attached to an attachment question. Deliberately not
  /// geo-stamped: the stamp records where and when it was applied, which
  /// for a picture taken yesterday on the other side of the site would be
  /// a false record. Only the camera, which shoots here and now, earns it.
  Future<void> pickPhotoAsFile(Question question) async {
    final room = _attachmentRoom(question);
    if (room <= 0) return;
    final picked = await _imagePicker.pickMultiImage(
      imageQuality: 70,
      maxWidth: 1600,
      limit: room,
    );
    if (picked.isEmpty || !mounted) return;
    if (picked.length > room) _reportAttachmentLimit(room);
    for (final photo in picked.take(room)) {
      await _queuePhoto(question, File(photo.path));
      if (!mounted) return;
    }
  }

  Future<void> pickGenericFile(Question question) async {
    final room = _attachmentRoom(question);
    if (room <= 0) return;
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: _documentExtensions,
      allowMultiple: true,
    );
    final files = result?.files ?? const [];
    final paths = [
      for (final f in files)
        if (f.path != null) f.path!,
    ];
    if (paths.isEmpty || !mounted) return;
    if (paths.length > room) _reportAttachmentLimit(room);
    for (final path in paths.take(room)) {
      await _queuePhoto(question, File(path));
      if (!mounted) return;
    }
  }

  /// Attachments a question can still take before it hits [maxPhotos].
  int _attachmentRoom(Question question) =>
      maxPhotos - _attachmentCount(question);

  /// Everything attached to [question]: links already uploaded, files this
  /// queue is still carrying, and -- for a draft saved before attachments
  /// could be a list -- the one file the old single-slot path left behind.
  List<String> _pendingAttachments(Question question) => [
    ?pendingUploadPaths[question.id],
    ..._pendingPhotos(question),
  ];

  int _attachmentCount(Question question) =>
      _uploadedPhotos(question).length + _pendingAttachments(question).length;

  void _reportAttachmentLimit(int room) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Up to $maxPhotos per question. Added the first $room.',
        ),
      ),
    );
  }

  /// Photographs a document straight onto an attachment question, so a
  /// paper challan needs no detour through the gallery. The one source
  /// here that is geo-stamped: it is shot on the spot, so the place and
  /// time burned into it are the photo's own.
  Future<void> captureFileAnswer(Question question) async {
    if (_attachmentRoom(question) <= 0) return;
    final shot = await _imagePicker.pickImage(
      source: ImageSource.camera,
      imageQuality: 70,
      maxWidth: 1600,
    );
    if (shot == null || !mounted) return;
    final stamped = await _geoStamped(question, File(shot.path));
    if (!mounted) return;
    await _queuePhoto(question, stamped);
  }

  Future<void> captureSignature(Question question) async {
    final bytes = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) => const SignatureCapturePage(),
        fullscreenDialog: true,
      ),
    );
    if (bytes == null || !mounted) return;

    final file = await File(
      '${Directory.systemTemp.path}/signature_${DateTime.now().millisecondsSinceEpoch}.png',
    ).writeAsBytes(bytes);
    await uploadFileAnswer(question, file);
  }

  Future<void> uploadFileAnswer(Question question, File picked) async {
    final current = submission;
    if (current == null) return;
    final file = await AttachmentStore.instance.adopt(
      picked,
      draftLocalId: current.name,
    );
    if (!mounted) return;

    // Picking is always local — only the actual upload needs the network
    // and a draft the server already knows about, so it's queued and waits
    // for the draft's first Save Draft or Submit.
    setState(() => pendingUploadPaths[question.id] = file.path);
    await OutboxDatabase.instance.enqueueUpload(
      current.name,
      question.id,
      file.path,
    );
    OutboxSync.instance.wake();
  }

  Future<void> submit() async {
    final current = submission;
    if (current == null) return;

    setState(() => isSubmitting = true);
    await _writes;
    await OutboxDatabase.instance.patchDraftAnswers(
      current.name,
      _touchedPatch(),
    );
    await _pullFromDb();
    // Submitting again is trying again: out of attention, failed jobs
    // back in line.
    await OutboxDatabase.instance.reviveDraft(current.name);

    // Straight to the server when there's a connection and nothing at all
    // queued for this draft, so a problem (a missing required answer, say)
    // shows up right here. Otherwise it goes through the queue, which
    // keeps the save -> upload -> submit order — and never runs alongside
    // a direct call for the same draft.
    if (isOnline.value &&
        pendingUploadPaths.isEmpty &&
        pendingPhotoPaths.isEmpty &&
        !await OutboxDatabase.instance.hasPendingJobs(current.name)) {
      try {
        await _saveToServer(current.name);
        // Re-reads the server first and records what it saw, so if this
        // reply is lost the queue can tell it went through and won't send
        // it again — and checks nobody changed the same answers meanwhile.
        final draft = (await OutboxDatabase.instance.getDraft(current.name))!;
        final stored = await _storedAnswers(current.name);
        await SubmissionSubmitter(infrive).submit(
          draft,
          answers: stored,
          comment: _skipNote(),
          prepare: (before) =>
              ConflictGuard(infrive).prepare(draft, stored, before),
        );
        await OutboxDatabase.instance.setDraftState(current.name, 'synced');

        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Submitted.')));
        Navigator.of(context).pop();
        return;
      } catch (error) {
        if (!mounted) return;
        if (isSessionExpired(error)) {
          signOutToLogin(context);
          return;
        }
        if (error is AnswerConflict) {
          await _holdForConflict(current.name, error, submit: true);
          return;
        }
        // Lost connection mid-request, or the server failing (5xx): the
        // outcome is unknown, so queue it — the queue checks the server
        // before sending again. Anything else is the server saying no.
        final unknown =
            error is NetworkException ||
            (error is FrappeException && (error.statusCode ?? 0) >= 500);
        if (!unknown) {
          setState(() => isSubmitting = false);
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(describeError(error))));
          return;
        }
      }
    }

    // In one go: answers, the save with its photos behind it, the submit
    // last. The note goes into the job now: by the time the queue drains,
    // this screen is long gone and the skip marks with it.
    await OutboxDatabase.instance.queueDraft(
      current.name,
      patch: _touchedPatch(),
      submit: true,
      submitPayload: {'comment': ?_skipNote()},
    );
    if (mounted) setState(() => isScratch = false);
    OutboxSync.instance.wake();

    if (!mounted) return;
    setState(() => isSubmitting = false);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text("Saved — it'll submit as soon as it can sync."),
      ),
    );
    Navigator.of(context).pop();
  }

  /// Writes the draft's answers to the server — creating the submission the
  /// first time — and returns its name. The name is stored on the draft
  /// right away, so a retry updates that submission instead of creating
  /// another one. A create goes through [SubmissionCreator], which checks
  /// the server first when an earlier create for this draft went
  /// unanswered, so a lost reply doesn't become a second submission.
  Future<String> _saveToServer(String localId) async {
    final draft = (await OutboxDatabase.instance.getDraft(localId))!;
    final stored = await _storedAnswers(localId);
    final existing = draft['server_name'] as String?;
    final String name;
    SubmissionDetail? saved;
    if (existing == null) {
      final created = await SubmissionCreator(infrive).create(draft, stored);
      name = created.name;
      saved = created.detail;
      if (created.reused) {
        // It holds what the earlier try sent; send what's here now.
        saved = await infrive.saveSubmission(
          form: draft['form'] as String,
          stage: draft['stage'] as String?,
          submission: name,
          answers: stored,
        );
        await OutboxDatabase.instance.setServerSnapshot(localId, saved.answers);
      }
    } else {
      name = existing;
      // Someone may have changed this submission since this phone last
      // synced: take in their changes to questions not touched here, and
      // stop if the same questions were changed differently on both sides.
      final server = await infrive.getSubmission(existing);
      final toSend = await ConflictGuard(infrive).prepare(
        draft,
        stored,
        server,
      );
      await OutboxDatabase.instance.markSaveSent(localId, toSend);
      saved = await infrive.saveSubmission(
        form: draft['form'] as String,
        stage: draft['stage'] as String?,
        submission: existing,
        answers: toSend,
        clientUuid: draft['client_uuid'] as String?,
        expectedModified: draft['base_modified'] as String?,
      );
      await OutboxDatabase.instance.setServerSnapshot(localId, saved.answers);
      await OutboxDatabase.instance.clearConflict(localId);
      await _pullFromDb();
    }
    await OutboxDatabase.instance.setDraftBaseModified(
      localId,
      saved?.modified,
    );
    if (mounted) setState(() => isScratch = false);
    return name;
  }

  /// The same answers were changed on the server too. Nothing was sent:
  /// the Save (or Submit) is queued, and waits — the draft shows as
  /// "Changed on server" on the Drafts screen until the user picks which
  /// answers to keep. Then it carries on by itself.
  Future<void> _holdForConflict(
    String localId,
    AnswerConflict conflict, {
    required bool submit,
  }) async {
    await OutboxDatabase.instance.queueDraft(
      localId,
      patch: _touchedPatch(),
      submit: submit,
      submitPayload: submit ? {'comment': ?_skipNote()} : null,
    );
    await OutboxDatabase.instance.setDraftState(
      localId,
      OutboxDatabase.conflictState,
      error: conflict.message,
    );
    unawaited(OutboxSync.instance.refreshPendingCount());
    if (!mounted) return;
    setState(() {
      isSubmitting = false;
      isSavingDraft = false;
      isScratch = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 6),
        content: Text('${conflict.message} Open Drafts to choose.'),
      ),
    );
    if (submit) Navigator.of(context).pop();
  }

  /// Takes a never-saved draft off the scratch shelf once it's headed to
  /// the server through the queue, so it shows up as a pending draft.
  Future<void> _leaveScratch(String localId) async {
    final draft = await OutboxDatabase.instance.getDraft(localId);
    if (draft?['state'] == OutboxDatabase.scratchState) {
      await OutboxDatabase.instance.setDraftState(localId, 'local');
    }
    if (mounted) setState(() => isScratch = false);
  }

  Future<void> saveDraft() async {
    final current = submission;
    if (current == null) return;

    setState(() => isSavingDraft = true);
    await _writes;
    await OutboxDatabase.instance.patchDraftAnswers(
      current.name,
      _touchedPatch(),
    );
    await _pullFromDb();
    await OutboxDatabase.instance.reviveDraft(current.name);

    // Same split as submit: direct when it can be, queued otherwise.
    if (isOnline.value &&
        pendingUploadPaths.isEmpty &&
        pendingPhotoPaths.isEmpty &&
        !await OutboxDatabase.instance.hasPendingJobs(current.name)) {
      try {
        await _saveToServer(current.name);

        if (!mounted) return;
        setState(() {
          isSavingDraft = false;
          savedToServer = true;
          hasUnsavedEdits = false;
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Draft saved.')));
        return;
      } catch (error) {
        if (!mounted) return;
        if (isSessionExpired(error)) {
          signOutToLogin(context);
          return;
        }
        if (error is AnswerConflict) {
          await _holdForConflict(current.name, error, submit: false);
          return;
        }
        if (error is! NetworkException) {
          setState(() => isSavingDraft = false);
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(describeError(error))));
          return;
        }
        // Lost connection mid-request: queue it instead.
      }
    }

    await OutboxDatabase.instance.queueDraft(
      current.name,
      patch: _touchedPatch(),
    );
    if (mounted) setState(() => isScratch = false);
    OutboxSync.instance.wake();

    if (!mounted) return;
    setState(() {
      isSavingDraft = false;
      savedToServer = true;
      hasUnsavedEdits = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          isOnline.value
              ? 'Draft saved — attachments are still uploading.'
              : "Saved offline — it'll sync once you're back online.",
        ),
      ),
    );
  }

  /// Clears an unsaved fill: nothing was ever sent to the server, so this
  /// just drops the local copy (and any photos queued with it) and leaves.
  Future<void> _confirmAndClear() async {
    final current = submission;
    if (current == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear this form?'),
        content: const Text(
          "Everything you've entered will be removed. Nothing has been saved yet.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep editing'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    await OutboxDatabase.instance.deleteDraftAndJobs(current.name);
    unawaited(OutboxSync.instance.refreshPendingCount());
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  /// Back was pressed: the work stays on this device, no questions asked.
  ///
  /// Every edit is already in the draft row ([updateAnswer]), so there is
  /// nothing here that isn't written — but a fill that was never saved sits
  /// in [OutboxDatabase.scratchState], which keeps it off the Drafts
  /// screen. Leaving with something entered promotes it to a real local
  /// draft; leaving with nothing entered drops the empty row rather than
  /// littering the screen with blank forms. Either way the server hears
  /// nothing until Save Draft or Submit.
  Future<void> _saveLocallyAndLeave() async {
    final current = submission;
    if (current == null || isViewOnly) {
      if (mounted) Navigator.of(context).pop();
      return;
    }

    await _writes;
    await OutboxDatabase.instance.patchDraftAnswers(
      current.name,
      _touchedPatch(),
    );
    // Photos and files still waiting to upload are work too, even with
    // every written answer blank — dropping the row would bin their
    // queued jobs along with it.
    final started =
        answers.values.any(_isAnswered) ||
        pendingUploadPaths.isNotEmpty ||
        pendingPhotoPaths.values.any((paths) => paths.isNotEmpty) ||
        skippedQuestionIds.isNotEmpty;
    final untouchedEdit =
        _editBaseline != null &&
        !savedToServer &&
        pendingUploadPaths.isEmpty &&
        pendingPhotoPaths.values.every((paths) => paths.isEmpty) &&
        jsonEncode(answers) == _editBaseline &&
        !await OutboxDatabase.instance.hasPendingJobs(current.name);
    if (untouchedEdit) {
      // Opened a returned submission and changed nothing: the server copy
      // is still the truth, so don't keep a local one shadowing it.
      await OutboxDatabase.instance.deleteDraftAndJobs(current.name);
    } else if (started) {
      await _leaveScratch(current.name);
    } else if (isScratch) {
      await OutboxDatabase.instance.deleteDraftAndJobs(current.name);
    }
    unawaited(OutboxSync.instance.refreshPendingCount());

    if (mounted) {
      setState(() => hasUnsavedEdits = false);
      Navigator.of(context).pop();
    }
  }

  Future<void> _confirmAndSubmit() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.xl),
          decoration: BoxDecoration(
            color: context.colors.card,
            borderRadius: BorderRadius.circular(AppRadius.lg),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.15),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: context.colors.orange.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.assignment_turned_in_rounded,
                  color: context.colors.orange,
                  size: 32,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                'Submit this form?',
                textAlign: TextAlign.center,
                style: context.text.titleMedium!.copyWith(
                  fontWeight: FontWeight.w800,
                  color: context.colors.ink,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Once submitted, this will be sent for review and the answers above will be locked.',
                textAlign: TextAlign.center,
                style: context.text.bodyMedium!.copyWith(
                  color: context.colors.muted,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              Row(
                children: [
                  Expanded(
                    child: AppButton(
                      label: 'Keep Editing',
                      variant: AppButtonVariant.secondary,
                      onPressed: () => Navigator.pop(ctx, false),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: AppButton(
                      label: 'Submit',
                      onPressed: () => Navigator.pop(ctx, true),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    await submit();
  }

  Widget _unsupportedField(String reason) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: context.colors.light,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.colors.border),
      ),
      child: Row(
        children: [
          Icon(Icons.block, size: 16, color: context.colors.slate),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              reason,
              style: context.text.bodySmall!.copyWith(
                color: context.colors.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _linkField(
    Question question,
    String? value,
    bool enabled,
    String linkFormId,
  ) {
    final current = submission;
    // Offline the picker lists the submissions saved on this phone.
    final canPick = enabled;
    final hasValue = value != null && value.isNotEmpty;

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: canPick
          ? () async {
              final project = current != null && current.project.isNotEmpty
                  ? current.project
                  : null;
              final picked = await Navigator.of(context).push<String>(
                MaterialPageRoute(
                  builder: (_) =>
                      LinkPickerPage(formId: linkFormId, project: project),
                  fullscreenDialog: true,
                ),
              );
              if (picked != null) updateAnswer(question.id, picked);
            }
          : null,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.light,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppColors.border),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Icon(Icons.link, color: AppColors.navy, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                hasValue
                    ? value
                    : canPick
                    ? 'Tap to select'
                    : 'Needs an internet connection',
                style: context.text.bodyMedium!.copyWith(
                  fontWeight: hasValue ? FontWeight.w600 : FontWeight.w400,
                  color: hasValue ? context.colors.text : context.colors.muted,
                ),
              ),
            ),
            if (canPick)
              Icon(Icons.arrow_forward_ios, size: 14, color: AppColors.navy),
          ],
        ),
      ),
    );
  }

  Widget _filePreview(Question question, String? url, IconData fallbackIcon) {
    final pendingPath = pendingUploadPaths[question.id];

    Widget content;
    if (pendingPath != null) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.file(File(pendingPath), fit: BoxFit.contain),
      );
    } else if (url != null && url.isNotEmpty) {
      content = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          _absoluteFileUrl(url),
          headers: sdk.api.requestHeaders,
          fit: BoxFit.contain,
          errorBuilder: (_, _, _) => Icon(
            Icons.broken_image_outlined,
            size: 40,
            color: AppColors.slate,
          ),
        ),
      );
    } else {
      content = Icon(fallbackIcon, size: 40, color: AppColors.slate);
    }

    return Container(
      height: 140,
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.light,
        border: Border.all(color: AppColors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: content,
    );
  }

  /// Picking a photo/signature is always local, so the buttons stay
  /// enabled offline too — only whether the bytes go straight to the
  /// server or get queued changes (see `uploadFileAnswer`).
  /// A photo stays queued until the outbox drains it, which happens within
  /// seconds when there's a connection — so the note has to follow
  /// connectivity rather than assuming a queued file means offline.
  Widget _queuedUploadNote(Question question) {
    if (pendingUploadPaths[question.id] == null &&
        (pendingPhotoPaths[question.id]?.isEmpty ?? true)) {
      return const SizedBox.shrink();
    }
    return ValueListenableBuilder<bool>(
      valueListenable: isOnline,
      builder: (context, online, _) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Row(
          children: [
            Icon(
              online ? Icons.cloud_upload_outlined : Icons.cloud_off_outlined,
              size: 13,
              color: context.colors.orange,
            ),
            const SizedBox(width: AppSpacing.xs + 2),
            Expanded(
              child: Text(
                online
                    ? 'Queued for upload.'
                    : "Will upload when you're back online.",
                style: context.text.labelLarge!.copyWith(
                  color: context.colors.orange,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// An image question: up to [maxPhotos] thumbnails, each removable, then
  /// Camera / Gallery while there is room. Uploaded photos open full screen.
  Widget _imageField(Question question, bool enabled) {
    final uploaded = _uploadedPhotos(question);
    final pending = _pendingPhotos(question);
    final count = uploaded.length + pending.length;
    final full = count >= maxPhotos;
    final isStamping = stamping[question.id] ?? false;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count / $maxPhotos photos',
          style: context.text.bodySmall!.copyWith(
            fontWeight: FontWeight.w600,
            color: context.colors.muted,
          ),
        ),
        if (count > 0) ...[
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final url in uploaded)
                _photoTile(
                  key: ValueKey('photo-url-$url'),
                  image: AttachmentImage(url: url, size: _photoTileSize),
                  waiting: false,
                  onRemove: enabled
                      ? () => removePhoto(question, url: url)
                      : null,
                ),
              for (final path in pending)
                _photoTile(
                  key: ValueKey('photo-path-$path'),
                  image: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: Image.file(
                      File(path),
                      width: _photoTileSize,
                      height: _photoTileSize,
                      fit: BoxFit.cover,
                      cacheWidth: 300,
                      errorBuilder: (_, _, _) => Container(
                        width: _photoTileSize,
                        height: _photoTileSize,
                        color: context.colors.light,
                        child: Icon(
                          Icons.image_outlined,
                          color: context.colors.muted,
                        ),
                      ),
                    ),
                  ),
                  waiting: true,
                  onRemove: enabled
                      ? () => removePhoto(question, path: path)
                      : null,
                ),
            ],
          ),
        ],
        _queuedUploadNote(question),
        const SizedBox(height: AppSpacing.md),
        if (isStamping)
          Row(
            children: [
              SizedBox(
                height: 14,
                width: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: context.colors.orange,
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Text(
                'Adding location…',
                style: context.text.bodySmall!.copyWith(
                  color: context.colors.muted,
                ),
              ),
            ],
          )
        else if (enabled && !full)
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => addPhotos(question, ImageSource.camera),
                  icon: const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => addPhotos(question, ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('Gallery'),
                ),
              ),
            ],
          )
        else if (enabled && full)
          Text(
            'Photo limit reached. Remove one to add another.',
            style: context.text.bodySmall!.copyWith(
              color: context.colors.muted,
            ),
          ),
      ],
    );
  }

  static const double _photoTileSize = 92;

  /// One photo thumbnail with a remove button, and a cloud badge while it
  /// is still waiting to upload.
  Widget _photoTile({
    required Key key,
    required Widget image,
    required bool waiting,
    required VoidCallback? onRemove,
  }) {
    return SizedBox(
      key: key,
      width: _photoTileSize,
      height: _photoTileSize,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: image),
          if (waiting)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.cloud_upload_outlined,
                  size: 12,
                  color: AppColors.white,
                ),
              ),
            ),
          if (onRemove != null)
            Positioned(
              right: -6,
              top: -6,
              child: Semantics(
                button: true,
                label: 'Remove photo',
                child: InkWell(
                  onTap: onRemove,
                  customBorder: const CircleBorder(),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: context.colors.card,
                      shape: BoxShape.circle,
                      border: Border.all(color: context.colors.border),
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: context.colors.text,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// One attached file as a row: an icon that says whether it is a photo
  /// or a document, its name, a cloud badge while it is still queued, and
  /// a remove button.
  Widget _attachmentRow({
    required Key key,
    required String name,
    required bool waiting,
    required VoidCallback? onRemove,
  }) {
    final isPhoto = _photoExtensions.any(
      (e) => name.toLowerCase().endsWith('.$e'),
    );
    return Container(
      key: key,
      margin: const EdgeInsets.only(top: AppSpacing.sm),
      decoration: BoxDecoration(
        color: context.colors.light,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.colors.border),
      ),
      padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
      child: Row(
        children: [
          Icon(
            isPhoto ? Icons.image_outlined : Icons.description_outlined,
            color: context.colors.navy,
            size: 18,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.bodyMedium!.copyWith(
                color: context.colors.text,
              ),
            ),
          ),
          if (waiting)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Icon(
                Icons.cloud_upload_outlined,
                size: 16,
                color: context.colors.muted,
              ),
            ),
          if (onRemove != null)
            IconButton(
              onPressed: onRemove,
              tooltip: 'Remove',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              color: context.colors.muted,
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
    );
  }

  static const _photoExtensions = ['jpg', 'jpeg', 'png', 'heic', 'webp'];

  Widget _signatureField(Question question, String? url, bool enabled) {
    final isUploading = uploading[question.id] ?? false;
    final hasFile =
        pendingUploadPaths[question.id] != null ||
        (url != null && url.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _filePreview(question, url, Icons.draw_outlined),
        _queuedUploadNote(question),
        const SizedBox(height: 10),
        if (isUploading)
          LinearProgressIndicator(
            color: AppColors.orange,
            backgroundColor: AppColors.light,
          )
        else if (enabled)
          OutlinedButton.icon(
            onPressed: () => captureSignature(question),
            icon: const Icon(Icons.draw_outlined, size: 16),
            label: Text(hasFile ? 'Redo signature' : 'Add signature'),
          ),
      ],
    );
  }

  /// An attachment question: up to [maxPhotos] files in all, from the
  /// camera, the gallery or the file browser, each one removable. They
  /// accumulate rather than replace, so five photographs of a lot all
  /// reach the server instead of only the last one.
  Widget _fileField(Question question, String? url, bool enabled) {
    final isUploading = uploading[question.id] ?? false;
    final uploaded = _uploadedPhotos(question);
    final pending = _pendingAttachments(question);
    final count = uploaded.length + pending.length;
    final full = count >= maxPhotos;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$count / $maxPhotos attached',
          style: context.text.bodySmall!.copyWith(
            fontWeight: FontWeight.w600,
            color: context.colors.muted,
          ),
        ),
        if (count == 0) ...[
          const SizedBox(height: AppSpacing.sm),
          Text(
            'Nothing attached yet.',
            style: context.text.bodyMedium!.copyWith(
              color: context.colors.muted,
            ),
          ),
        ],
        for (final link in uploaded)
          _attachmentRow(
            key: ValueKey('file-url-$link'),
            name: link.split('/').last,
            waiting: false,
            onRemove: enabled
                ? () => removePhoto(question, url: link)
                : null,
          ),
        for (final path in pending)
          _attachmentRow(
            key: ValueKey('file-path-$path'),
            name: path.split('/').last,
            waiting: true,
            onRemove: enabled
                ? () => removePhoto(question, path: path)
                : null,
          ),
        _queuedUploadNote(question),
        const SizedBox(height: 10),
        if (isUploading)
          LinearProgressIndicator(
            color: AppColors.orange,
            backgroundColor: AppColors.light,
          )
        else if (enabled && !full)
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => captureFileAnswer(question),
                  icon: const Icon(Icons.photo_camera_outlined, size: 16),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => chooseUploadSource(question),
                  icon: const Icon(Icons.file_upload_outlined, size: 16),
                  label: const Text('Upload'),
                ),
              ),
            ],
          )
        else if (enabled && full)
          Text(
            'Limit reached. Remove one to attach another.',
            style: context.text.bodySmall!.copyWith(
              color: context.colors.muted,
            ),
          ),
      ],
    );
  }

  /// Table answers: one card per row, with a text field per column. The
  /// column names come from `question.options`.
  Widget _tableField(Question question, dynamic value, bool enabled) {
    final rows = value is List
        ? value.map((e) => Map<String, dynamic>.from(e as Map)).toList()
        : <Map<String, dynamic>>[];
    final columns = question.options;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (columns.isEmpty)
          _unsupportedField('This table has no columns configured.')
        else ...[
          for (var i = 0; i < rows.length; i++)
            Container(
              margin: const EdgeInsets.only(bottom: AppSpacing.sm),
              decoration: BoxDecoration(
                color: context.colors.light,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: context.colors.border),
              ),
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Row ${i + 1}',
                          style: context.text.bodySmall!.copyWith(
                            fontWeight: FontWeight.w700,
                            color: context.colors.ink,
                          ),
                        ),
                      ),
                      if (enabled)
                        GestureDetector(
                          onTap: () {
                            final updated = List<Map<String, dynamic>>.from(
                              rows,
                            )..removeAt(i);
                            updateAnswer(question.id, updated);
                          },
                          child: const Icon(
                            Icons.delete_outline,
                            size: 18,
                            color: AppColors.red,
                          ),
                        ),
                    ],
                  ),
                  for (final column in columns)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.sm),
                      child: Container(
                        decoration: BoxDecoration(
                          color: context.colors.card,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          border: Border.all(color: context.colors.border),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                        ),
                        child: TextFormField(
                          key: ValueKey('${question.id}-row$i-$column'),
                          initialValue: rows[i][column]?.toString() ?? '',
                          enabled: enabled,
                          style: context.text.bodySmall!.copyWith(
                            color: context.colors.text,
                          ),
                          decoration: InputDecoration(
                            labelText: column,
                            labelStyle: context.text.labelLarge!.copyWith(
                              color: context.colors.muted,
                              fontWeight: FontWeight.w400,
                            ),
                            isDense: true,
                            border: InputBorder.none,
                          ),
                          onChanged: (v) {
                            final updated = List<Map<String, dynamic>>.from(
                              rows,
                            );
                            updated[i] = {...updated[i], column: v};
                            updateAnswer(question.id, updated);
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (enabled)
            OutlinedButton.icon(
              onPressed: () {
                final updated = List<Map<String, dynamic>>.from(rows)
                  ..add({for (final c in columns) c: ''});
                updateAnswer(question.id, updated);
              },
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add row'),
            ),
        ],
      ],
    );
  }

  Widget _optionRow(String label, bool selected, VoidCallback? onTap) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            color: selected
                ? context.colors.orange
                : context.colors.orange.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: selected ? context.colors.orange : context.colors.border,
              width: selected ? 1.8 : 1.0,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: context.colors.orange.withValues(alpha: 0.25),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : [],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: context.text.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w700,
                  color: selected
                      ? context.colors.onAccent
                      : context.colors.text,
                ),
              ),
              Icon(
                selected ? Icons.check_circle_rounded : Icons.circle_outlined,
                color: selected
                    ? context.colors.onAccent
                    : context.colors.slate,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _multiSelectField(Question question, dynamic value, bool enabled) {
    final selected = value is List
        ? value.map((e) => '$e').toSet()
        : <String>{};

    return Column(
      children: [
        for (final option in question.options)
          _optionRow(
            option,
            selected.contains(option),
            enabled
                ? () {
                    final updated = Set<String>.from(selected);
                    if (selected.contains(option)) {
                      updated.remove(option);
                    } else {
                      updated.add(option);
                    }
                    updateAnswer(question.id, updated.toList());
                  }
                : null,
          ),
      ],
    );
  }

  Widget _singleSelectField(Question question, String? value, bool enabled) {
    final options = question.options;

    // A long option list collapses to a dropdown instead of a wall of rows.
    if (options.length > 5) {
      final current = value != null && options.contains(value) ? value : null;
      return Container(
        decoration: BoxDecoration(
          color: context.colors.light,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: context.colors.border),
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        child: DropdownButtonHideUnderline(
          child: DropdownButtonFormField<String>(
            initialValue: current,
            decoration: const InputDecoration(
              border: InputBorder.none,
              isDense: true,
            ),
            hint: Text(
              'Select an option...',
              style: context.text.bodyMedium!.copyWith(
                color: context.colors.muted,
              ),
            ),
            icon: Icon(
              Icons.keyboard_arrow_down_rounded,
              color: context.colors.ink,
            ),
            items: [
              for (final option in options)
                DropdownMenuItem(
                  value: option,
                  child: Text(
                    option,
                    style: context.text.bodyMedium!.copyWith(
                      color: context.colors.text,
                    ),
                  ),
                ),
            ],
            onChanged: enabled ? (v) => updateAnswer(question.id, v) : null,
          ),
        ),
      );
    }

    return Column(
      children: [
        for (final option in options)
          _optionRow(
            option,
            value?.trim() == option.trim(),
            enabled ? () => updateAnswer(question.id, option) : null,
          ),
      ],
    );
  }

  Widget _datePickerField(
    Question question,
    dynamic value,
    bool enabled, {
    required bool withTime,
  }) {
    final text = value as String? ?? '';

    return GestureDetector(
      onTap: enabled
          ? () async {
              final date = await showDatePicker(
                context: context,
                initialDate: DateTime.tryParse(text) ?? DateTime.now(),
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (date == null || !mounted) return;

              var result = date;
              if (withTime) {
                final time = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay.now(),
                );
                if (time == null || !mounted) return;
                result = DateTime(
                  date.year,
                  date.month,
                  date.day,
                  time.hour,
                  time.minute,
                );
              }

              final formatted = withTime
                  ? '${_pad4(result.year)}-${_pad2(result.month)}-${_pad2(result.day)} '
                        '${_pad2(result.hour)}:${_pad2(result.minute)}:00'
                  : '${_pad4(result.year)}-${_pad2(result.month)}-${_pad2(result.day)}';
              updateAnswer(question.id, formatted);
            }
          : null,
      child: Container(
        decoration: BoxDecoration(
          color: context.colors.light,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: context.colors.border),
        ),
        padding: const EdgeInsets.symmetric(
          vertical: AppSpacing.lg,
          horizontal: AppSpacing.lg,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              text.isEmpty ? 'Choose a date...' : text,
              style: context.mono.bodySmall!.copyWith(
                fontWeight: FontWeight.w600,
                color: text.isEmpty
                    ? context.colors.muted
                    : context.colors.text,
              ),
            ),
            Icon(
              withTime
                  ? Icons.access_time_outlined
                  : Icons.calendar_today_outlined,
              color: context.colors.ink,
              size: 16,
            ),
          ],
        ),
      ),
    );
  }

  Widget _ratingField(Question question, dynamic value, bool enabled) {
    final rating = value is num ? value.round() : 0;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: List.generate(5, (index) {
        final starPos = index + 1;
        final filled = rating >= starPos;
        return GestureDetector(
          onTap: enabled ? () => updateAnswer(question.id, starPos) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
            child: Icon(
              filled ? Icons.star_rounded : Icons.star_border_rounded,
              color: filled ? AppColors.star : context.colors.slate,
              size: 32,
            ),
          ),
        );
      }),
    );
  }

  Widget _switchField(
    dynamic value,
    bool enabled,
    String onLabel,
    String offLabel,
    void Function(bool) onChanged,
  ) {
    final checked = value == true;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: context.colors.light,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            value == null ? 'Not answered' : (checked ? onLabel : offLabel),
            style: context.text.bodySmall!.copyWith(
              fontWeight: FontWeight.w600,
              color: value == null
                  ? context.colors.muted
                  : (checked ? AppColors.green : context.colors.muted),
            ),
          ),
          Switch(
            value: checked,
            activeThumbColor: context.colors.orange,
            activeTrackColor: context.colors.orange.withValues(alpha: 0.3),
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }

  Widget _textLikeField(
    Question question,
    dynamic value,
    bool enabled, {
    bool multiline = false,
    bool numeric = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: context.colors.light,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: context.colors.border),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: multiline ? 10 : 2,
      ),
      child: _DictatableTextField(
        key: ValueKey('text-${question.id}'),
        initialText: numeric
            ? (value?.toString() ?? '')
            : (value as String? ?? ''),
        enabled: enabled,
        multiline: multiline,
        numeric: numeric,
        hint: question.help?.isNotEmpty == true
            ? question.help!
            : (numeric ? 'Enter value...' : 'Type here...'),
        keywords: _dictationKeywordsFor(question),
        onChanged: (v) =>
            updateAnswer(question.id, numeric ? num.tryParse(v) : v),
      ),
    );
  }

  /// Vocabulary to bias this question's dictation towards, so site terms the
  /// speech model has never seen beat the everyday words that sound like
  /// them. Numeric fields have no mic, so this is only ever built for the
  /// fields that can use it.
  List<String> _dictationKeywordsFor(Question question) {
    final form = submission?.form;
    if (form == null) return const [];
    final section = form.groups(widget.projectId).firstWhere(
      (g) => g.questions.any((q) => q.id == question.id),
      orElse: () => const FormGroup(id: '', title: '', questions: []),
    );
    return dictationKeywords(
      question,
      formTitle: form.title,
      sectionTitle: section.title.isEmpty ? null : section.title,
    );
  }

  Widget _questionField(
    Question question,
    dynamic value,
    bool enabled,
    String link,
  ) {
    if (link.isNotEmpty) {
      return _linkField(question, value as String?, enabled, link);
    }

    switch (question.type) {
      case 'text':
        return _textLikeField(question, value, enabled);

      case 'textarea':
        return _textLikeField(question, value, enabled, multiline: true);

      case 'number':
      case 'currency':
        return _textLikeField(question, value, enabled, numeric: true);

      case 'rating':
        return _ratingField(question, value, enabled);

      case 'date':
        return _datePickerField(question, value, enabled, withTime: false);

      case 'datetime':
        return _datePickerField(question, value, enabled, withTime: true);

      case 'yes_no':
        return _switchField(
          value,
          enabled,
          'Yes',
          'No',
          (v) => updateAnswer(question.id, v),
        );

      case 'checkbox':
        if (question.options.isEmpty) {
          return _switchField(
            value,
            enabled,
            'Checked',
            'Unchecked',
            (v) => updateAnswer(question.id, v),
          );
        }
        return _multiSelectField(question, value, enabled);

      case 'multi_select':
        return _multiSelectField(question, value, enabled);

      case 'select':
      case 'radio':
        return _singleSelectField(question, value as String?, enabled);

      case 'table':
        return _tableField(question, value, enabled);

      case 'image':
        return _imageField(question, enabled);

      case 'signature':
        return _signatureField(
          question,
          fileAnswerUrls(value).firstOrNull,
          enabled,
        );

      case 'file':
        return _fileField(question, fileAnswerUrls(value).firstOrNull, enabled);

      default:
        return _textLikeField(question, value, enabled);
    }
  }

  /// One question as an accordion card. Collapsed: number, title, required
  /// mark and completion indicator. Expanded (one at a time): help text and
  /// the question's own answer field, unchanged from before.
  /// The questions that depend on [parentId], drawn inside its card under
  /// its own answer field: label, help, then the field. Not numbered — they
  /// belong to the question above. Nested dependents follow the same way.
  List<Widget> _buildDependents(String parentId, int depth) {
    final children = _dependents[parentId];
    if (children == null || depth > 4) return const [];
    return [
      for (final child in children)
        Container(
          key: ValueKey('dependent-${child.id}'),
          margin: const EdgeInsets.only(top: AppSpacing.lg),
          padding: const EdgeInsets.only(left: AppSpacing.md),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: context.colors.orange.withValues(alpha: 0.45),
                width: 2,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  text: child.label,
                  children: [
                    if (child.required)
                      TextSpan(
                        text: ' *',
                        style: context.text.bodyMedium!.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppColors.red,
                        ),
                      ),
                  ],
                ),
                style: context.text.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w600,
                  color: context.colors.text,
                ),
              ),
              if (child.help != null && child.help!.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  child.help!,
                  style: context.text.labelLarge!.copyWith(
                    color: context.colors.muted,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              ],
              const SizedBox(height: AppSpacing.sm),
              _questionField(
                child,
                answers[child.id],
                !FieldBehaviour.parse(child.rule).readOnly && !isViewOnly,
                FieldBehaviour.parse(child.rule).link,
              ),
              ..._buildDependents(child.id, depth + 1),
            ],
          ),
        ),
    ];
  }

  Widget buildQuestion(Question question, int number) {
    final behaviour = FieldBehaviour.parse(question.rule);
    final enabled = !behaviour.readOnly && !isViewOnly;
    final expanded = expandedQuestionId == question.id;
    final answered = _hasAnswer(question);
    // An answer always wins: a question answered after being skipped is
    // answered, not skipped.
    final skipped = !answered && skippedQuestionIds.contains(question.id);

    return Container(
      key: _questionKeys.putIfAbsent(question.id, GlobalKey.new),
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      decoration: BoxDecoration(
        color: context.colors.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: expanded
              ? context.colors.orange.withValues(alpha: 0.55)
              : context.colors.border,
        ),
        boxShadow: expanded
            ? AppColors.glowSubtle(context.colors.orange)
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            button: true,
            expanded: expanded,
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.lg),
              onTap: () => toggleQuestion(question),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: expanded
                            ? context.colors.orange
                            : context.colors.text.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                      ),
                      child: Center(
                        child: Text(
                          number.toString().padLeft(2, '0'),
                          style: context.mono.labelLarge!.copyWith(
                            fontWeight: FontWeight.w700,
                            color: expanded
                                ? AppColors.white
                                : context.colors.text,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: Text.rich(
                          TextSpan(
                            text: question.label,
                            children: [
                              if (question.required)
                                TextSpan(
                                  text: ' *',
                                  style: context.text.bodyLarge!.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.red,
                                  ),
                                ),
                            ],
                          ),
                          style: context.text.bodyLarge!.copyWith(
                            fontWeight: FontWeight.w600,
                            color: context.colors.text,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    _CompletionIndicator(
                      answered: answered,
                      skipped: skipped,
                      required: question.required,
                    ),
                  ],
                ),
              ),
            ),
          ),
          // The answer field is only built while open; its value lives in
          // [answers], so closing and reopening shows it again unchanged.
          AnimatedSize(
            duration: AppMotion.medium,
            curve: AppMotion.curve,
            alignment: Alignment.topCenter,
            child: !expanded
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      0,
                      AppSpacing.lg,
                      AppSpacing.lg,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Divider(height: 1, color: context.colors.border),
                        const SizedBox(height: AppSpacing.lg),
                        if (question.help != null &&
                            question.help!.isNotEmpty) ...[
                          Text(
                            question.help!,
                            style: context.text.labelLarge!.copyWith(
                              color: context.colors.muted,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                        ],
                        if (!enabled) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: AppSpacing.xs,
                            ),
                            decoration: BoxDecoration(
                              color: context.colors.light,
                              borderRadius: BorderRadius.circular(AppRadius.sm),
                              border: Border.all(color: context.colors.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.lock_outline,
                                  size: 12,
                                  color: context.colors.muted,
                                ),
                                const SizedBox(width: AppSpacing.xs),
                                Text(
                                  'READ ONLY',
                                  style: context.mono.labelSmall!.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: context.colors.muted,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                        ],
                        _questionField(
                          question,
                          answers[question.id],
                          enabled,
                          behaviour.link,
                        ),
                        ..._buildDependents(question.id, 1),
                        // Skip belongs to the question you are looking at,
                        // so it waits until the card is open. Nothing to
                        // skip past on a form you can only read.
                        if (!isViewOnly) ...[
                          const SizedBox(height: AppSpacing.sm),
                          Align(
                            alignment: Alignment.centerRight,
                            child: _SkipButton(
                              onPressed: () => skipQuestion(question),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  /// Heads a submitted draft in place of the required-fields progress.
  Widget _buildViewOnlyBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.lg),
      decoration: BoxDecoration(
        color: context.colors.tagGreenBg,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.green.withValues(alpha: 0.25)),
      ),
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Row(
        children: [
          const Icon(Icons.lock_outline, size: 18, color: AppColors.green),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              'Submitted — these answers are read only.',
              style: context.text.bodySmall!.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.green,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Stands in for [_buildSubmitBar] on a submitted draft.
  Widget _buildViewOnlyBar() {
    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        MediaQuery.of(context).padding.bottom + 16,
      ),
      decoration: BoxDecoration(
        color: context.colors.card,
        border: Border(top: BorderSide(color: context.colors.border)),
      ),
      child: ScaleButton(
        onTap: () => Navigator.of(context).maybePop(),
        scaleBound: 0.97,
        child: Container(
          height: 50,
          decoration: BoxDecoration(
            color: context.colors.light,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: context.colors.border, width: 1.5),
          ),
          alignment: Alignment.center,
          child: Text(
            'Done',
            style: context.text.titleSmall!.copyWith(
              fontWeight: FontWeight.w700,
              color: context.colors.ink,
            ),
          ),
        ),
      ),
    );
  }

  /// Whole-form progress as one slim line: how many are answered, how many
  /// required are left, and a thin bar.
  Widget _buildProgressCard(int done, int total, int requiredOpen) {
    final progress = total == 0 ? 0.0 : done / total;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '$done of $total answered',
                style: context.text.bodySmall!.copyWith(
                  fontWeight: FontWeight.w600,
                  color: context.colors.text,
                ),
              ),
              const Spacer(),
              if (requiredOpen > 0)
                Text(
                  requiredOpen == 1
                      ? '1 required left'
                      : '$requiredOpen required left',
                  style: context.text.bodySmall!.copyWith(
                    fontWeight: FontWeight.w600,
                    color: AppColors.yellow,
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: context.colors.border,
              valueColor: AlwaysStoppedAnimation(
                done == total && total > 0
                    ? AppColors.green
                    : context.colors.orange,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubmitBar() {
    final busy = isSubmitting || isSavingDraft;
    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        MediaQuery.of(context).padding.bottom + 16,
      ),
      decoration: BoxDecoration(
        color: context.colors.card,
        border: Border(top: BorderSide(color: context.colors.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: AppButton(
              label: 'Save Draft',
              icon: Icons.save_outlined,
              trailingIcon: true,
              variant: AppButtonVariant.secondary,
              loading: isSavingDraft,
              onPressed: busy ? null : saveDraft,
            ),
          ),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: AppButton(
              label: 'Submit',
              icon: Icons.send_rounded,
              trailingIcon: true,
              loading: isSubmitting,
              onPressed: busy ? null : _confirmAndSubmit,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = submission;
    final groups = current == null
        ? const <FormGroup>[]
        : current.form.groups(widget.projectId);
    // Only groups with something to show; hidden questions are skipped.
    final groupViews = <({FormGroup group, List<Question> visible})>[];
    for (final g in groups) {
      final v = _visibleOf(g.questions);
      if (v.isNotEmpty) groupViews.add((group: g, visible: v));
    }
    // The section on show: the one picked, else the first with questions.
    final selectedIndex = groupViews.isEmpty
        ? -1
        : groupViews
              .indexWhere((gv) => gv.group.id == selectedGroupId)
              .clamp(0, groupViews.length - 1);
    final selectedView = selectedIndex < 0 ? null : groupViews[selectedIndex];
    // Progress covers the whole form, not just the section on show.
    final List<Question> visible = current == null
        ? const []
        : groups.isEmpty
        ? _visibleOf(current.form.questions)
        : [for (final gv in groupViews) ...gv.visible];
    final List<Question> shown = selectedView?.visible ?? visible;
    // A question whose depends_on points at another question on show goes
    // inside that question's card; everything else is a numbered item.
    final shownIds = {for (final q in shown) q.id};
    final dependents = <String, List<Question>>{};
    final topLevel = <Question>[];
    for (final q in shown) {
      final d = parseDependsOn(q.rule);
      if (d != null &&
          d.questionCode != q.id &&
          shownIds.contains(d.questionCode)) {
        dependents.putIfAbsent(d.questionCode, () => []).add(q);
      } else {
        topLevel.add(q);
      }
    }
    _dependents = dependents;
    _topLevel = topLevel;
    final answeredCount = visible.where((q) => _hasAnswer(q)).length;
    final requiredOpen = visible
        .where((q) => q.required && !_hasAnswer(q))
        .length;

    return PopScope(
      // Always intercepted: leaving is what commits the fill to this
      // device's draft row, so the pop happens after that write.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _saveLocallyAndLeave();
      },
      child: Scaffold(
        backgroundColor: context.colors.light,
        body: Column(
          children: [
            Container(
              color: context.colors.navy,
              child: Column(
                children: [
                  SizedBox(height: MediaQuery.of(context).padding.top + 8),
                  AppNavBar(
                    title: current?.form.title ?? widget.formTitle ?? 'Draft',
                    breadcrumb: current != null
                        ? 'FORM · ${current.form.id}'
                        : null,
                    onBack: () => Navigator.of(context).maybePop(),
                    trailing: groupViews.length > 1
                        ? FormSectionPicker(
                            selectedId: selectedView?.group.id,
                            onSelected: selectSection,
                            sections: [
                              for (final gv in groupViews)
                                SectionOption(
                                  id: gv.group.id,
                                  title: gv.group.title,
                                  answered: gv.visible
                                      .where((q) => _hasAnswer(q))
                                      .length,
                                  total: gv.visible.length,
                                  requiredOpen: gv.visible
                                      .where(
                                        (q) => q.required && !_hasAnswer(q),
                                      )
                                      .length,
                                  skipped: _skippedIn(gv.visible),
                                ),
                            ],
                          )
                        : null,
                  ),
                ],
              ),
            ),
            Expanded(
              child: isLoading
                  ? Center(
                      child: CircularProgressIndicator(
                        color: context.colors.navy,
                      ),
                    )
                  : errorMessage != null
                  ? ErrorStateView(
                      message: errorMessage!,
                      onRetry: _load,
                    )
                  : current == null
                  ? const SizedBox.shrink()
                  : ListView(
                      controller: _listController,
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      children: [
                        if (isViewOnly) _buildViewOnlyBanner(),
                        if (!isViewOnly && visible.isNotEmpty)
                          _buildProgressCard(
                            answeredCount,
                            visible.length,
                            requiredOpen,
                          ),
                        if (selectedView != null)
                          FormSectionHeader(
                            title: selectedView.group.title,
                            position: selectedIndex + 1,
                            count: groupViews.length,
                            skippedCount: _skippedIn(selectedView.visible),
                            // Nothing left to wave past once every question
                            // is either answered or already skipped.
                            onSkipSection:
                                isViewOnly ||
                                    _nothingLeftToSkip(selectedView.visible)
                                ? null
                                : () => skipSection(
                                    selectedView.group.id,
                                    selectedView.visible,
                                    selectedIndex < groupViews.length - 1
                                        ? groupViews[selectedIndex + 1].group.id
                                        : null,
                                  ),
                          ),
                        // Only ever rendered inside the section it belongs
                        // to, so skipping one section never puts a notice
                        // over the next one's questions.
                        if (selectedView != null &&
                            _pendingUndoIn(selectedView) > 0)
                          SectionSkipBanner(
                            count: _pendingUndoIn(selectedView),
                            onUndo: () =>
                                undoSectionSkip(selectedView.group.id),
                            onDismiss: () => dismissSectionSkip(
                              selectedView.group.id,
                            ),
                          ),
                        for (var i = 0; i < topLevel.length; i++)
                          buildQuestion(topLevel[i], i + 1),
                        if (selectedView != null && groupViews.length > 1)
                          SectionNavButtons(
                            previousTitle: selectedIndex > 0
                                ? groupViews[selectedIndex - 1].group.title
                                : null,
                            nextTitle: selectedIndex < groupViews.length - 1
                                ? groupViews[selectedIndex + 1].group.title
                                : null,
                            onPrevious: () => selectSection(
                              groupViews[selectedIndex - 1].group.id,
                            ),
                            onNext: () => selectSection(
                              groupViews[selectedIndex + 1].group.id,
                            ),
                          ),
                        if (backgroundSynced)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Text(
                              'Already submitted — further edits here would start a new draft.',
                              textAlign: TextAlign.center,
                              style: context.text.bodySmall,
                            ),
                          ),
                        if (isScratch)
                          Center(
                            child: TextButton.icon(
                              onPressed: (isSubmitting || isSavingDraft)
                                  ? null
                                  : _confirmAndClear,
                              icon: const Icon(Icons.delete_outline, size: 16),
                              label: const Text('Clear form'),
                              style: TextButton.styleFrom(
                                foregroundColor: context.colors.muted,
                                textStyle: context.text.bodySmall,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
        bottomNavigationBar:
            (isLoading || errorMessage != null || current == null)
            ? null
            : isViewOnly
            ? _buildViewOnlyBar()
            : _buildSubmitBar(),
      ),
    );
  }

  /// How many questions the section's pending Undo would put back: the
  /// ones its last batch marked that are still skipped and unanswered.
  /// Zero means there is nothing to offer, so no banner.
  int _pendingUndoIn(({FormGroup group, List<Question> visible}) view) {
    final marked = sectionSkipBatches[view.group.id];
    if (marked == null) return 0;
    final ids = marked.toSet();
    return view.visible
        .where((q) => ids.contains(q.id) && !_hasAnswer(q))
        .length;
  }

  /// How many of [questions] are still unanswered and marked as skipped.
  int _skippedIn(List<Question> questions) => questions
      .where((q) => !_hasAnswer(q) && skippedQuestionIds.contains(q.id))
      .length;

  /// True once every one of [questions] is answered or already skipped, so
  /// "Skip section" would have nothing left to do.
  bool _nothingLeftToSkip(List<Question> questions) => questions.every(
    (q) => _hasAnswer(q) || skippedQuestionIds.contains(q.id),
  );

  /// [questions] minus hidden ones and those whose `depends_on` condition
  /// isn't met by the current answers (from any set).
  List<Question> _visibleOf(Iterable<Question> questions) {
    final result = <Question>[];
    for (final q in questions) {
      final behaviour = FieldBehaviour.parse(q.rule);
      if (behaviour.hidden) continue;
      if (behaviour.dependsOn.isNotEmpty &&
          !dependsMet(behaviour.dependsOn, answers)) {
        continue;
      }
      result.add(q);
    }
    return result;
  }

  void selectSection(String id) {
    if (id == selectedGroupId) return;
    setState(() {
      selectedGroupId = id;
      expandedQuestionId = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_listController.hasClients) _listController.jumpTo(0);
    });
  }

  /// Opens [question] (closing any other) or closes it if already open, then
  /// scrolls it into view so the answer field isn't left below the fold.
  void toggleQuestion(Question question) {
    final opening = expandedQuestionId != question.id;
    setState(() => expandedQuestionId = opening ? question.id : null);
    if (!opening) return;
    _revealQuestion(question);
  }

  /// Marks [question] skipped and opens the next one in the section.
  /// Nothing is recorded as an answer: a skipped question is still
  /// unanswered, still counts in "required left" and still holds up
  /// Submit -- this is a way past a question you can't answer yet.
  /// On the last question there is nothing to move to, so it just closes.
  ///
  /// A question that already holds an answer asks first. Skipped and
  /// answered are opposites -- the row shows the tick, not the mark -- so
  /// skipping one that has an answer means clearing it, and that is not
  /// something to do to somebody's typing without asking.
  Future<void> skipQuestion(Question question) async {
    if (_hasAnswer(question)) {
      final confirmed = await _confirmSkipAnswered();
      if (confirmed != true || !mounted) return;
      await _clearAnswerFor(question);
      if (!mounted) return;
    }

    final at = _topLevel.indexWhere((q) => q.id == question.id);
    final next = at >= 0 && at + 1 < _topLevel.length
        ? _topLevel[at + 1]
        : null;
    setState(() {
      skippedQuestionIds.add(question.id);
      expandedQuestionId = next?.id;
    });
    _persistSkips();
    if (next != null) _revealQuestion(next);
  }

  Future<bool?> _confirmSkipAnswered() => showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Skip this question?'),
      content: const Text(
        'You have already answered this one. Skipping it will erase that '
        'answer.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('No'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Yes'),
        ),
      ],
    ),
  );

  /// Empties [question] completely: its saved value, any file or photo
  /// still queued for it, and the queued uploads themselves, so nothing
  /// it once held reaches the server.
  Future<void> _clearAnswerFor(Question question) async {
    final draft = submission?.name;
    if (draft != null) {
      await OutboxDatabase.instance.cancelUpload(draft, question.id);
      await OutboxSync.instance.refreshPendingCount();
      if (!mounted) return;
    }
    setState(() {
      pendingUploadPaths.remove(question.id);
      pendingPhotoPaths.remove(question.id);
    });
    // Goes through updateAnswer so the draft row and the hidden-question
    // sweep both see it, exactly as clearing the field by hand would.
    updateAnswer(question.id, null);
  }

  /// The line sent with a submission so the approver can see what was
  /// stepped past. Skips are a note to the user and live only on this
  /// device, so without this they would never leave the phone; the
  /// workflow comment is the one channel that already reaches the
  /// approver without the server needing to know about skips at all.
  /// Null when nothing was skipped, so an ordinary submission carries no
  /// comment it didn't have before.
  String? _skipNote() {
    final form = submission?.form;
    if (form == null || skippedQuestionIds.isEmpty) return null;

    // Only questions actually on show and still unanswered: a skip the
    // user went back and answered is not worth reporting, and neither is
    // one on a question a depends_on rule has since hidden.
    final visible = _visibleOf(form.questions);
    final reported = [
      for (final q in visible)
        if (!q.isSection &&
            !_hasAnswer(q) &&
            skippedQuestionIds.contains(q.id))
          q,
    ];
    if (reported.isEmpty) return null;

    final answerable = visible.where((q) => !q.isSection).length;
    final lines = [
      'Skipped ${reported.length} of $answerable questions:',
      for (final q in reported) '- ${_shortLabel(q)}',
    ];
    return lines.join('\n');
  }

  /// A question's label on one line, cut short so a form of long checklist
  /// sentences still produces a comment somebody can read.
  static String _shortLabel(Question question) {
    final label = question.label.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (label.length <= 70) return label;
    return '${label.substring(0, 69)}\u2026';
  }

  /// Marks every question in the section still without an answer as skipped
  /// and moves on to [nextGroupId]. Answers already given are left alone, so
  /// this never undoes work. Like a single Skip it records nothing: the
  /// section's required questions still hold up Submit. On the last section
  /// there is nowhere to go, so it just closes whatever is open.
  void skipSection(
    String groupId,
    List<Question> questions,
    String? nextGroupId,
  ) {
    // Only the ones this tap actually skips, so Undo puts back exactly
    // what it took and leaves earlier single skips standing.
    final marked = [
      for (final q in questions)
        if (!_hasAnswer(q) && !skippedQuestionIds.contains(q.id)) q.id,
    ];
    if (marked.isEmpty) return;

    setState(() {
      skippedQuestionIds.addAll(marked);
      sectionSkipBatches[groupId] = marked;
      expandedQuestionId = null;
    });
    _persistSkips();
    if (nextGroupId != null) selectSection(nextGroupId);
  }

  /// Drops [groupId]'s Undo offer, leaving the skip marks themselves.
  void dismissSectionSkip(String groupId) {
    if (sectionSkipBatches.remove(groupId) == null) return;
    setState(() {});
    _persistSkips();
  }

  /// Puts back everything the last "Skip section" on [groupId] marked.
  void undoSectionSkip(String groupId) {
    final marked = sectionSkipBatches[groupId];
    if (marked == null) return;
    setState(() {
      skippedQuestionIds.removeAll(marked);
      sectionSkipBatches.remove(groupId);
    });
    _persistSkips();
  }

  /// Scrolls [question] into view once the card has had time to open: the
  /// card's own height changes first, so measuring before that lands short.
  void _revealQuestion(Question question) {
    Future<void>.delayed(const Duration(milliseconds: 280), () {
      final ctx = _questionKeys[question.id]?.currentContext;
      if (ctx == null || !ctx.mounted) return;
      Scrollable.ensureVisible(
        ctx,
        duration: AppMotion.slow,
        curve: AppMotion.curve,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }
}

/// Text answer field that owns its controller so dictated text can be
/// appended. Shows a mic button for editable text and textarea fields only.
/// Numeric fields have none.
class _DictatableTextField extends StatefulWidget {
  const _DictatableTextField({
    super.key,
    required this.initialText,
    required this.enabled,
    required this.multiline,
    required this.numeric,
    required this.hint,
    required this.onChanged,
    this.keywords = const [],
  });

  final String initialText;
  final bool enabled;
  final bool multiline;
  final bool numeric;
  final String hint;
  final ValueChanged<String> onChanged;

  /// Passed through to the mic button — see [dictationKeywords].
  final List<String> keywords;

  @override
  State<_DictatableTextField> createState() => _DictatableTextFieldState();
}

class _DictatableTextFieldState extends State<_DictatableTextField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialText,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _appendDictation(String text) {
    final existing = _controller.text.trim();
    final merged = existing.isEmpty ? text : '$existing $text';
    _controller.text = merged;
    widget.onChanged(merged);
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: widget.multiline
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            enabled: widget.enabled,
            maxLines: widget.multiline ? 4 : 1,
            keyboardType: widget.numeric
                ? const TextInputType.numberWithOptions(decimal: true)
                : TextInputType.text,
            style: context.text.bodyMedium!.copyWith(
              color: widget.enabled
                  ? context.colors.text
                  : context.colors.muted,
            ),
            decoration: InputDecoration(
              hintText: widget.hint,
              hintStyle: context.text.bodyMedium!.copyWith(
                color: context.colors.muted,
              ),
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              disabledBorder: InputBorder.none,
              filled: false,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
            onChanged: widget.onChanged,
          ),
        ),
        if (!widget.numeric && widget.enabled) ...[
          const SizedBox(width: AppSpacing.xs),
          MicDictationButton(
            onTranscribed: _appendDictation,
            keywords: widget.keywords,
          ),
        ],
      ],
    );
  }
}

/// The "Skip" at the foot of an opened question: moves on to the next one
/// without touching this one's answer.
class _SkipButton extends StatelessWidget {
  const _SkipButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: context.colors.muted,
        textStyle: context.text.bodySmall!.copyWith(
          fontWeight: FontWeight.w600,
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
        // Narrower than a stock TextButton so it fits beside the tick,
        // but still tall enough to be a comfortable tap target.
        minimumSize: const Size(0, 36),
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: const Text('Skip'),
    );
  }
}

/// Small status mark on a question card: a green check once it has an
/// answer, a grey "Skipped" once the user has stepped past it, and nothing
/// at all while it is simply still open.
class _CompletionIndicator extends StatelessWidget {
  const _CompletionIndicator({
    required this.answered,
    required this.skipped,
    required this.required,
  });

  final bool answered;
  final bool skipped;
  final bool required;

  @override
  Widget build(BuildContext context) {
    if (!answered) {
      // The red * on the label already says "required", so a question
      // nobody has been past yet shows nothing here.
      if (!skipped) {
        return Semantics(
          label: required ? 'Required, not answered' : 'Not answered',
          child: const SizedBox(width: 24, height: 24),
        );
      }
      return Semantics(
        label: required ? 'Skipped, still required' : 'Skipped',
        excludeSemantics: true,
        child: Container(
          height: 24,
          margin: const EdgeInsets.only(top: 2),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          decoration: BoxDecoration(
            color: context.colors.text.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          alignment: Alignment.center,
          child: Text(
            'Skipped',
            style: context.text.labelSmall!.copyWith(
              fontWeight: FontWeight.w700,
              color: context.colors.muted,
            ),
          ),
        ),
      );
    }
    return Semantics(
      label: 'Answered',
      excludeSemantics: true,
      child: Container(
        width: 24,
        height: 24,
        margin: const EdgeInsets.only(top: 2),
        decoration: const BoxDecoration(
          color: AppColors.green,
          shape: BoxShape.circle,
        ),
        child: const Icon(
          Icons.check_rounded,
          size: 14,
          color: AppColors.white,
        ),
      ),
    );
  }
}
