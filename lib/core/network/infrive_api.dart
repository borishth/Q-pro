import 'dart:async';

import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import '../../features/auth/models/me.dart';
import '../../features/forms/models/form_payload.dart';
import '../../features/forms/models/form_summary.dart';
import '../../features/forms/models/submission_detail.dart';
import '../../features/forms/models/submission_row.dart';
import '../../features/inbox/models/inbox_row.dart';
import '../../features/notifications/models/app_notification.dart';
import '../../features/projects/models/project.dart';
import '../../features/projects/models/project_member.dart';
import '../../features/stages/models/hierarchy.dart';
import '../../features/stages/models/stage_dashboard.dart';
import '../storage/outbox_db.dart';

/// Wraps every `infrive_app.api.*` call. Screens call this, never `sdk.api`
/// directly, so the method prefix and the `{"message": ...}` unwrapping only
/// live in one place.
class InfriveApi {
  InfriveApi(this._client);
  final FrappeClient _client;
  static const _prefix = 'infrive_app.api.';

  /// How long a call may take before it's treated as a lost connection.
  /// The SDK sets no limit of its own, so on a captive Wi-Fi or a signal
  /// that comes and goes a request could otherwise hang for minutes.
  /// Writes get longer: the server may be doing real work.
  static const readTimeout = Duration(seconds: 20);
  static const writeTimeout = Duration(seconds: 30);

  /// Whether saves and uploads carry the device's request ids
  /// (`client_uuid`, `client_file_id`) so the server can recognise a retry
  /// of something it already did. **Off until the backend accepts them**:
  /// Frappe refuses a call with an argument its method doesn't declare,
  /// so turning this on early would break every save. The ids are created
  /// and stored either way.
  static const sendRequestIds = bool.fromEnvironment(
    'SEND_REQUEST_IDS',
    defaultValue: false,
  );

  Map<String, dynamic> _clean(Map<String, dynamic> args) =>
      {for (final e in args.entries) if (e.value != null) e.key: e.value};

  Future<T> _call<T>(
    String method,
    Map<String, dynamic> args, {
    bool get = false,
  }) async {
    final dynamic res;
    try {
      res = await _client
          .call(
            '$_prefix$method',
            args: _clean(args),
            httpMethod: get ? 'GET' : 'POST',
          )
          .timeout(get ? readTimeout : writeTimeout);
    } on TimeoutException {
      // Reported the same way as no connection, so every screen's offline
      // fallback and the outbox's retry handle it. For a write this is
      // ambiguous — the server may have done it — which the outbox's
      // job `result` bookkeeping and the server's request ids cover.
      throw NetworkException('The server took too long to respond');
    }
    final body = res as Map<String, dynamic>;
    return body['message'] as T;
  }

  // ---- session and projects

  Future<Me> me() async =>
      Me.fromJson(await _call('permissions.me', {}, get: true));

  Future<List<Project>> listProjects() async {
    final raw = await _call<List>('projects.list_projects', {}, get: true);
    await OutboxDatabase.instance.cachePut('projects', raw);
    return raw
        .map((e) => Project.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Last successful [listProjects] result, or null if nothing's cached
  /// yet — used to show something while offline instead of just an error.
  Future<List<Project>?> cachedProjects() async {
    final raw = await OutboxDatabase.instance.cacheGet('projects') as List?;
    return raw
        ?.map((e) => Project.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<Project> getProject(String project) async => Project.fromJson(
        await _call('projects.get_project', {'project': project}, get: true),
      );

  /// The people on [project] (active or not), for the overview's Members
  /// tile. Open to anyone who may view the project.
  Future<List<ProjectMember>> listMembers(String project) async =>
      (await _call<List>('projects.list_members', {'project': project},
              get: true))
          .map((e) =>
              ProjectMember.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

  // ---- hierarchy

  Future<Hierarchy> getHierarchy(String project) async {
    final raw = await _call<Map<String, dynamic>>(
      'hierarchy.get_hierarchy',
      {'project': project},
      get: true,
    );
    await OutboxDatabase.instance.cachePut('hierarchy:$project', raw);
    return Hierarchy.fromJson(raw);
  }

  Future<Hierarchy?> cachedHierarchy(String project) async {
    final raw = await OutboxDatabase.instance.cacheGet('hierarchy:$project')
        as Map<String, dynamic>?;
    return raw == null ? null : Hierarchy.fromJson(raw);
  }

  Future<StageDashboard> getStage(String stage) async {
    final raw = await _call<Map<String, dynamic>>(
      'hierarchy.get_stage',
      {'stage': stage},
      get: true,
    );
    await OutboxDatabase.instance.cachePut('stage:$stage', raw);
    return StageDashboard.fromJson(raw);
  }

  Future<StageDashboard?> cachedStage(String stage) async {
    final raw = await OutboxDatabase.instance.cacheGet('stage:$stage')
        as Map<String, dynamic>?;
    return raw == null ? null : StageDashboard.fromJson(raw);
  }

  // ---- forms

  Future<List<FormSummary>> getStageForms(String project, String stage) async =>
      (await _call<List>(
        'forms.get_stage_forms',
        {'project': project, 'stage': stage},
        get: true,
      ))
          .map((e) => FormSummary.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

  /// A form's questions on their own — read-only, so opening a form to fill
  /// it doesn't create a submission on the server.
  Future<FormPayload> getForm(String form) async => FormPayload.fromJson(
        Map<String, dynamic>.from(
          await _call<Map>('forms.get_form', {'form': form}, get: true),
        ),
      );

  // ---- submissions

  Future<SubmissionDetail> getSubmission(String name) async =>
      SubmissionDetail.fromJson(
        await _call('forms.get_submission', {'submission': name}, get: true),
      );

  /// Used by the link-field picker (a Link question's answer is another
  /// submission's name) and the Stage screen's "Recent Submissions" list.
  Future<List<SubmissionRow>> getSubmissions({
    String? project,
    String? form,
    String? stage,
    String? status,
    int limit = 25,
    int start = 0,
  }) async {
    final raw = await _call<List>('forms.get_submissions', {
      'project': project,
      'form': form,
      'stage': stage,
      'status': status,
      'limit': limit,
      'start': start,
    }, get: true);
    await OutboxDatabase.instance.cachePut(
      'submissions:${project ?? ''}:${form ?? ''}:${stage ?? ''}:${status ?? ''}',
      raw,
    );
    return raw
        .map((e) => SubmissionRow.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<SubmissionRow>?> cachedSubmissions({
    String? project,
    String? form,
    String? stage,
    String? status,
  }) async {
    final raw = await OutboxDatabase.instance.cacheGet(
      'submissions:${project ?? ''}:${form ?? ''}:${stage ?? ''}:${status ?? ''}',
    ) as List?;
    return raw
        ?.map((e) => SubmissionRow.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<void> deleteSubmission(String submission) =>
      _call('forms.delete_submission', {'submission': submission});

  Future<SubmissionDetail> saveSubmission({
    required String form,
    String? stage,
    String? submission,
    Map<String, dynamic>? answers,
    String? remarks,
    String? parentSubmission,
    String? clientUuid,
  }) async =>
      SubmissionDetail.fromJson(await _call('forms.save_submission', {
        'form': form,
        'stage': stage,
        'submission': submission,
        'answers': answers,
        'remarks': remarks,
        'parent_submission': parentSubmission,
        if (sendRequestIds) 'client_uuid': clientUuid,
      }));

  Future<SubmissionDetail> submit(
    String submission, {
    Map<String, dynamic>? answers,
    String? comment,
  }) async =>
      SubmissionDetail.fromJson(await _call('forms.submit_submission', {
        'submission': submission,
        'answers': answers,
        'comment': comment,
      }));

  // ---- workflow

  Future<List<InboxRow>> inbox() async {
    final raw = await _call<List>('workflow.get_inbox', {}, get: true);
    await OutboxDatabase.instance.cachePut('inbox', raw);
    return raw
        .map((e) => InboxRow.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<InboxRow>?> cachedInbox() async {
    final raw = await OutboxDatabase.instance.cacheGet('inbox') as List?;
    return raw
        ?.map((e) => InboxRow.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  /// Runs a workflow action. [rating] is the 1-5 compliance score and is
  /// required on approvals, rejected server-side if missing; `_clean` drops
  /// it for every other action, where the server stores 0.
  Future<SubmissionDetail> transition(
    String submission,
    String action, {
    String? comment,
    int? rating,
  }) async =>
      SubmissionDetail.fromJson(await _call('workflow.transition', {
        'submission': submission,
        'action': action,
        'comment': comment,
        'rating': rating,
      }));

  // ---- notifications

  /// Every notification for the signed-in user, newest first. The server
  /// filters by session user — there is deliberately no user argument.
  Future<List<AppNotification>> notifications({int limit = 50}) async {
    final raw = await _call<List>(
      'notifications.list_notifications',
      {'limit': limit},
      get: true,
    );
    await OutboxDatabase.instance.cachePut('notifications', raw);
    return raw
        .map((e) => AppNotification.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<List<AppNotification>?> cachedNotifications() async {
    final raw =
        await OutboxDatabase.instance.cacheGet('notifications') as List?;
    return raw
        ?.map((e) => AppNotification.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
  }

  Future<int> unreadNotificationCount() async {
    final raw = await _call('notifications.unread_count', {}, get: true);
    return raw is int ? raw : int.tryParse('$raw') ?? 0;
  }

  Future<void> markNotificationRead(String name) =>
      _call('notifications.mark_read', {'name': name});

  Future<void> markAllNotificationsRead() =>
      _call('notifications.mark_all_read', {});

  /// Removes one notification for good — what a swipe-away does.
  Future<void> dismissNotification(String name) =>
      _call('notifications.dismiss', {'name': name});
}
