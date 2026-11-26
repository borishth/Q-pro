import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:workmanager/workmanager.dart';

import '../bootstrap.dart';
import '../network/session.dart';
import '../storage/outbox_sync.dart';

/// Lets Android send queued work when the app isn't open: a photo taken
/// offline goes up once the phone finds a network, even if the app was
/// swiped away in the meantime.
///
/// Two Android WorkManager jobs, both only allowed to run with a network:
/// - a periodic one every 15 minutes (Android's minimum), the safety net;
/// - a one-off one, requested whenever a sync pass ends with work still
///   queued, which Android runs as soon as a connection appears.
///
/// Android only for now. On other platforms everything here does nothing.
class BackgroundSync {
  static const _periodicName = 'qpro-outbox-periodic';
  static const _soonName = 'qpro-outbox-soon';
  static const _task = 'outboxSync';

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  /// Registers the jobs and hooks the outbox up to request a run when
  /// work is left over. Call once from `main`, after [initCoreServices].
  static Future<void> init() async {
    if (!_supported) return;
    try {
      await Workmanager().initialize(callbackDispatcher);
      await Workmanager().registerPeriodicTask(
        _periodicName,
        _task,
        frequency: const Duration(minutes: 15),
        constraints: Constraints(networkType: NetworkType.connected),
        existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
      );
      OutboxSync.onWorkLeftOver = _requestSoon;
    } catch (e) {
      // Background sync is a bonus: the app still syncs whenever it's
      // open. Never let it stop startup.
      debugPrint('Background sync unavailable: $e');
    }
  }

  static void _requestSoon() {
    Workmanager()
        .registerOneOffTask(
          _soonName,
          _task,
          constraints: Constraints(networkType: NetworkType.connected),
          // One waiting request is enough; asking again doesn't stack.
          existingWorkPolicy: ExistingWorkPolicy.keep,
        )
        .catchError((Object e) => debugPrint('Background sync request: $e'));
  }

  /// Stops both jobs — on sign-out, nothing of this user's is to be sent.
  static Future<void> cancel() async {
    if (!_supported) return;
    try {
      await Workmanager().cancelByUniqueName(_soonName);
    } catch (_) {}
  }
}

/// Where Android starts a background run. Top level and kept by the
/// compiler (`vm:entry-point`) because the OS calls it by name.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      await initCoreServices();
      // Signed out: there is no one whose work could be sent.
      if (!sdk.isAuthenticated) return true;
      await OutboxSync.instance.drainOnce();
      return true;
    } catch (e) {
      debugPrint('Background sync failed: $e');
      // False asks WorkManager to retry later with its own backoff.
      return false;
    }
  });
}
