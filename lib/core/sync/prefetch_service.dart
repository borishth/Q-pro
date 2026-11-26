import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart';

import '../../features/forms/models/field_behaviour.dart';
import '../../features/projects/project_forms.dart';
import '../network/infrive_api.dart';
import '../services/connectivity_service.dart';
import '../storage/outbox_db.dart';

/// Where the offline download stands, for the profile menu.
@immutable
class PrefetchState {
  const PrefetchState({
    this.running = false,
    this.done = 0,
    this.total = 0,
    this.forms = 0,
    this.failed = 0,
    this.lastRun,
    this.error,
  });

  final bool running;

  /// Steps finished and planned in the current run.
  final int done;
  final int total;

  /// Form definitions on this device after the last run.
  final int forms;

  /// Steps in the last run that didn't get through.
  final int failed;
  final DateTime? lastRun;

  /// Why the last run stopped early, if it did.
  final String? error;

  double? get progress => total == 0 ? null : done / total;

  PrefetchState copyWith({
    bool? running,
    int? done,
    int? total,
    int? forms,
    int? failed,
    DateTime? lastRun,
    String? error,
    bool clearError = false,
  }) => PrefetchState(
    running: running ?? this.running,
    done: done ?? this.done,
    total: total ?? this.total,
    forms: forms ?? this.forms,
    failed: failed ?? this.failed,
    lastRun: lastRun ?? this.lastRun,
    error: clearError ? null : (error ?? this.error),
  );
}

/// Downloads everything a site visit needs while there's a connection, so
/// any form the user may fill can be opened offline — not just the ones
/// they happened to open online before.
///
/// Walks the same tree the screens do: projects → each project's folder
/// tree → each reachable stage's forms → each form's full definition.
/// Along the way it also saves each form's latest submission (so the
/// project forms list shows the right status offline) and the submissions
/// a Link question can point at (so the link picker works offline).
///
/// Everything lands in the existing `cache` table through [InfriveApi]'s
/// own caching reads, under the same keys the screens read back.
///
/// A form definition is only fetched again when its version has changed.
class PrefetchService {
  PrefetchService._(this._api);

  static PrefetchService? _instance;
  static PrefetchService get instance => _instance!;

  static void init(InfriveApi api) {
    _instance ??= PrefetchService._(api);
  }

  @visibleForTesting
  static void resetForTesting() {
    _instance?.stop();
    _instance = null;
  }

  final InfriveApi _api;

  final ValueNotifier<PrefetchState> state = ValueNotifier(
    const PrefetchState(),
  );

  /// Fires after each run that saved anything, so screens showing saved
  /// data can reload.
  final ValueNotifier<int> completedRuns = ValueNotifier(0);

  static const _statusKey = 'prefetch:status';

  /// How stale the download may get before coming online refreshes it.
  static const refreshAfter = Duration(hours: 1);

  /// Requests in flight at once: enough to finish quickly, few enough not
  /// to swamp the server or a weak signal.
  static const concurrency = 4;

  /// Rows saved per linked form for the offline link picker; matches the
  /// picker's own page size, so its saved copy is found under the same key.
  static const linkRows = 50;

  Future<void>? _inFlight;
  bool _started = false;
  bool _wasOnline = true;

  /// Downloads now if the last download is missing or older than
  /// [refreshAfter], and again each time the phone comes back online.
  /// Call once the user is signed in.
  void start() {
    if (_started) return;
    _started = true;
    _wasOnline = isOnline.value;
    isOnline.addListener(_onConnectivityChanged);
    unawaited(_loadStatus().then((_) => runIfStale()));
  }

  /// Stops following the connection and forgets the last run — called on
  /// sign-out, so the next user's sign-in downloads their own forms.
  void stop() {
    if (!_started) return;
    _started = false;
    isOnline.removeListener(_onConnectivityChanged);
    state.value = const PrefetchState();
  }

  void _onConnectivityChanged() {
    final online = isOnline.value;
    if (online && !_wasOnline) unawaited(runIfStale());
    _wasOnline = online;
  }

  Future<void> runIfStale() async {
    final last = state.value.lastRun;
    if (last != null && DateTime.now().difference(last) < refreshAfter) {
      return;
    }
    await run();
  }

  /// Runs one download now (or joins the one already running). Never
  /// throws: a failed step is counted, and the rest carry on.
  Future<void> run({bool force = false}) =>
      _inFlight ??= _run(force: force).whenComplete(() => _inFlight = null);

  Future<void> _loadStatus() async {
    try {
      final raw = await OutboxDatabase.instance.cacheGet(_statusKey);
      if (raw is! Map) return;
      state.value = state.value.copyWith(
        lastRun: DateTime.tryParse('${raw['lastRun']}'),
        forms: (raw['forms'] as num?)?.toInt() ?? 0,
        failed: (raw['failed'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {}
  }

  Future<void> _run({required bool force}) async {
    if (!isOnline.value) return;
    var done = 0;
    var failed = 0;
    void step({bool ok = true}) {
      done++;
      if (!ok) failed++;
      state.value = state.value.copyWith(done: done, failed: failed);
    }

    state.value = state.value.copyWith(
      running: true,
      done: 0,
      total: 1,
      failed: 0,
      clearError: true,
    );

    try {
      final projects = await _api.listProjects();
      step();

      // Tree of every project, then every reachable stage of each.
      final stageIds = <String, String>{}; // stage id -> project
      state.value = state.value.copyWith(total: 1 + projects.length);
      await _pool([
        for (final p in projects)
          () async {
            try {
              final tree = await _api.getHierarchy(p.name);
              for (final node in reachableNodes(tree.nodes)) {
                stageIds[node.id] = p.name;
              }
              step();
            } catch (e) {
              _rethrowIfSignedOut(e);
              step(ok: false);
            }
          },
      ]);

      // Each stage's forms; and each form's latest submission there, which
      // is what the project forms list reads its status from.
      final formVersions = <String, int>{};
      state.value = state.value.copyWith(total: done + stageIds.length);
      final latestLookups = <Future<void> Function()>[];
      await _pool([
        for (final entry in stageIds.entries)
          () async {
            try {
              final stage = await _api.getStage(entry.key);
              step();
              if (!stage.of('Form').can('view')) return;
              final canSeeHistory = stage.of('Form Submission').can('view');
              for (final f in stage.forms.where((f) => f.isActive)) {
                final known = formVersions[f.id];
                if (known == null || f.version > known) {
                  formVersions[f.id] = f.version;
                }
                if (canSeeHistory) {
                  latestLookups.add(
                    () => _api.getSubmissions(
                      project: entry.value,
                      form: f.id,
                      stage: entry.key,
                      limit: 1,
                    ),
                  );
                }
              }
            } catch (e) {
              _rethrowIfSignedOut(e);
              step(ok: false);
            }
          },
      ]);

      // Form definitions: only the ones missing here or changed since.
      final toFetch = <String>[];
      for (final e in formVersions.entries) {
        final cached = await _api.cachedFormJson(e.key);
        final cachedVersion = (cached?['version'] as num?)?.toInt();
        if (force || cached == null || cachedVersion != e.value) {
          toFetch.add(e.key);
        }
      }
      state.value = state.value.copyWith(
        total: done + toFetch.length + latestLookups.length,
      );
      await _pool([
        for (final id in toFetch)
          () async {
            try {
              await _api.getForm(id);
              step();
            } catch (e) {
              _rethrowIfSignedOut(e);
              step(ok: false);
            }
          },
        for (final lookup in latestLookups)
          () async {
            try {
              await lookup();
              step();
            } catch (e) {
              _rethrowIfSignedOut(e);
              step(ok: false);
            }
          },
      ]);

      // What Link questions can point at, for the offline link picker.
      final linkTargets = <String>{};
      for (final id in formVersions.keys) {
        final json = await _api.cachedFormJson(id);
        for (final q in (json?['questions'] as List? ?? const [])) {
          if (q is! Map) continue;
          final link = FieldBehaviour.parse(q['rule']?.toString()).link;
          if (link.isNotEmpty) linkTargets.add(link);
        }
      }
      state.value = state.value.copyWith(total: done + linkTargets.length);
      await _pool([
        for (final target in linkTargets)
          () async {
            try {
              await _api.getSubmissions(form: target, limit: linkRows);
              step();
            } catch (e) {
              _rethrowIfSignedOut(e);
              step(ok: false);
            }
          },
      ]);

      final now = DateTime.now();
      state.value = state.value.copyWith(
        running: false,
        lastRun: now,
        forms: formVersions.length,
      );
      await OutboxDatabase.instance.cachePut(_statusKey, {
        'lastRun': now.toIso8601String(),
        'forms': formVersions.length,
        'failed': failed,
      });
      completedRuns.value++;
    } catch (e) {
      // Signed out, or the project list itself couldn't load: nothing
      // useful can follow. The next reconnect or sign-in tries again.
      state.value = state.value.copyWith(
        running: false,
        error: e is NetworkException
            ? 'Lost the connection — try again when you have signal.'
            : e is AuthException && e.statusCode == 401
            ? 'Sign in again to download forms.'
            : "Couldn't download forms right now.",
      );
    }
  }

  /// A 401 means every further request will fail the same way.
  static void _rethrowIfSignedOut(Object e) {
    if (e is AuthException && e.statusCode == 401) throw e;
  }

  /// Runs [tasks] with at most [concurrency] in flight. The first error a
  /// task lets out stops new tasks from starting and is rethrown.
  static Future<void> _pool(List<Future<void> Function()> tasks) async {
    var next = 0;
    Object? failure;
    Future<void> worker() async {
      while (failure == null && next < tasks.length) {
        final task = tasks[next++];
        try {
          await task();
        } catch (e) {
          failure ??= e;
        }
      }
    }

    await Future.wait([
      for (var i = 0; i < concurrency && i < tasks.length; i++) worker(),
    ]);
    if (failure != null) throw failure!;
  }
}
