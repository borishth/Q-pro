import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Whether the app can actually reach its server right now. Screens and
/// the outbox sync engine read this to decide whether to call the server
/// directly or queue work for later (Flutter API Guide section 10).
///
/// "Online" used to mean only that the phone had a network interface up —
/// so a site Wi-Fi with no internet behind it, a captive portal, or one
/// bar of signal that carries nothing all read as online, and every call
/// hung until it timed out. It now also needs the server to have answered
/// a ping recently ([ConnectivityMonitor]).
///
/// Tests set it directly; nothing else watches it until [initConnectivity].
final ValueNotifier<bool> isOnline = ValueNotifier<bool>(true);

/// Asks the server whether it's there. True only for a real answer from it.
typedef ReachabilityProbe = Future<bool> Function();

/// Follows the network interface (connectivity_plus) and confirms with a
/// ping to the server before calling the app online.
///
/// - Interface down: offline at once, no ping.
/// - Interface up: ping. Reachable → online. Not → offline, and ping again
///   every [recheckEvery] until it answers or the interface goes down.
/// - Online, and a call fails for want of a connection ([reportFailure]):
///   ping again straight away rather than waiting for the interface to
///   change — a signal can die without the interface noticing.
class ConnectivityMonitor {
  ConnectivityMonitor({
    required Stream<bool> interfaceUp,
    required bool initiallyUp,
    required this.probe,
    this.recheckEvery = const Duration(seconds: 30),
  }) : _interfaceUp = initiallyUp {
    // Optimistic until the first ping answers: a phone with signal should
    // not start up showing "Offline" for the seconds the ping takes.
    isOnline.value = initiallyUp;
    _sub = interfaceUp.listen(_onInterface);
    if (initiallyUp) unawaited(check());
  }

  final ReachabilityProbe probe;
  final Duration recheckEvery;
  late final StreamSubscription<bool> _sub;
  bool _interfaceUp;
  Timer? _recheck;
  Future<void>? _checking;

  void _onInterface(bool up) {
    _interfaceUp = up;
    if (!up) {
      _recheck?.cancel();
      isOnline.value = false;
      return;
    }
    unawaited(check());
  }

  /// Pings now (or joins the ping in flight) and updates [isOnline].
  Future<void> check() =>
      _checking ??= _check().whenComplete(() => _checking = null);

  Future<void> _check() async {
    _recheck?.cancel();
    if (!_interfaceUp) {
      isOnline.value = false;
      return;
    }
    bool reachable;
    try {
      reachable = await probe();
    } catch (_) {
      reachable = false;
    }
    if (!_interfaceUp) return; // went down while pinging
    isOnline.value = reachable;
    if (!reachable) _recheck = Timer(recheckEvery, () => unawaited(check()));
  }

  /// A call couldn't get through: confirm whether the server is still
  /// there instead of trusting the last ping.
  void reportFailure() {
    if (isOnline.value) unawaited(check());
  }

  Future<void> dispose() async {
    _recheck?.cancel();
    await _sub.cancel();
  }
}

ConnectivityMonitor? _monitor;

/// Tells the monitor a request failed for want of a connection. Safe to
/// call before [initConnectivity] (and in tests): it does nothing then.
void reportConnectionFailure() => _monitor?.reportFailure();

/// Frappe's built-in `ping` answers `{"message": "pong"}`. Anything else —
/// a captive portal's login page, a proxy's error — is not the server.
ReachabilityProbe pingProbe(String baseUrl, {http.Client? client}) {
  final root = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  final uri = Uri.parse('$root/api/method/ping');
  return () async {
    final c = client ?? http.Client();
    try {
      final res = await c.get(uri).timeout(const Duration(seconds: 6));
      return res.statusCode == 200 && res.body.contains('pong');
    } finally {
      if (client == null) c.close();
    }
  };
}

Future<void> initConnectivity({required String baseUrl}) async {
  if (_monitor != null) return;
  final connectivity = Connectivity();
  final initial = _hasConnection(await connectivity.checkConnectivity());
  _monitor = ConnectivityMonitor(
    interfaceUp: connectivity.onConnectivityChanged.map(_hasConnection),
    initiallyUp: initial,
    probe: pingProbe(baseUrl),
  );
}

bool _hasConnection(List<ConnectivityResult> results) =>
    results.any((r) => r != ConnectivityResult.none);
