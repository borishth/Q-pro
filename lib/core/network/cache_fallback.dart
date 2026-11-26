import 'package:frappe_mobile_sdk/frappe_mobile_sdk.dart' show NetworkException;

import '../services/connectivity_service.dart';

/// A value and whether it came from this device's saved copy rather than
/// the server, so a screen can say "saved from your last visit".
class Fetched<T> {
  const Fetched(this.value, {this.fromCache = false});

  final T value;
  final bool fromCache;
}

/// The server's answer when it can be reached; otherwise the last copy
/// saved on this device.
///
/// Offline, the network isn't tried at all: each failed GET costs the SDK
/// a few seconds of retries, which across a project's dozens of stages
/// kept a screen on its spinner long after the answer was obviously "use
/// what's saved". Online, a call that can't get through (timeout, dropped
/// signal) falls back the same way. Anything else — the server refusing,
/// say — is rethrown, because a saved copy would hide a real problem.
///
/// Throws [NetworkException] when there's no connection and nothing saved,
/// which screens already show as "You're offline".
Future<Fetched<T>> liveOrCached<T>(
  Future<T> Function() live,
  Future<T?> Function() cached,
) async {
  if (!isOnline.value) return _saved(await cached());
  try {
    return Fetched(await live());
  } on NetworkException {
    return _saved(await cached());
  }
}

Fetched<T> _saved<T>(T? value) {
  if (value == null) {
    throw NetworkException("Not saved on this device yet");
  }
  return Fetched(value, fromCache: true);
}
