import 'dart:math';

final Random _random = Random.secure();

/// A random 128-bit id as 32 hex characters, for tagging a draft or a
/// queued file so the server can recognise a repeat of the same request
/// (a retry after a lost response) instead of creating it twice.
String newClientId() {
  final buffer = StringBuffer();
  for (var i = 0; i < 16; i++) {
    buffer.write(_random.nextInt(256).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}
