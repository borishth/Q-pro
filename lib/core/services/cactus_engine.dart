/// FFI bindings for the Cactus 4.0.0 engine, used here for one thing only:
/// transcribing a dictation clip with the bundled Whistle model.
///
/// Mirrors `cactus.h` (vendored at android/app/src/main/cpp/cactus.h and
/// ios/Runner/cactus/cactus.h) — if the engine is upgraded, re-check the
/// signatures there against the typedefs below.
///
/// Three properties of the C API shape everything in this file:
///
///  * **The engine is global, not handle-based.** `cactus_load` and
///    `cactus_transcribe` take no context pointer, so there is exactly one
///    engine per process. Hence the singleton, and hence the queue in
///    [CactusEngine.transcribe]: two concurrent transcriptions would walk
///    over each other's state.
///  * **It loads from memory, not a path.** `cactus_load` takes the model
///    bytes, so the asset never has to be copied to the filesystem — which
///    is why there is no model-copy service any more, and none of the
///    half-written-file handling that came with one.
///  * **Native state is per-process, not per-isolate.** The weights loaded
///    here are visible to a helper isolate, so inference can run off the UI
///    thread by re-opening the library there and calling in — without
///    loading a second copy of the model.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

typedef _CactusLoadNative = Int32 Function(Pointer<Uint8>, Uint64);
typedef _CactusLoad = int Function(Pointer<Uint8>, int);

typedef _CactusModelsNative = Int32 Function();
typedef _CactusModels = int Function();

/// `cactus_models()` bit for a loaded speech (Whistle) model — `CACTUS_SPEECH`
/// in cactus.h.
const int _kCactusSpeech = 2;

typedef _CactusTranscribeNative = Int32 Function(Pointer<Float>, Int32,
    Pointer<Utf8>, Pointer<Utf8>, Int32, Pointer<Uint8>, Int32);
typedef _CactusTranscribe = int Function(Pointer<Float>, int, Pointer<Utf8>,
    Pointer<Utf8>, int, Pointer<Uint8>, int);

typedef _CactusLastErrorNative = Pointer<Utf8> Function();
typedef _CactusLastError = Pointer<Utf8> Function();

/// Thrown when the engine can't be loaded or a transcription fails. Carries
/// the engine's own `cactus_last_error` text where there is one, so the
/// dictation button can show something more useful than a generic failure.
class CactusException implements Exception {
  CactusException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The bundled Whistle model: 16.9 MB, Apache-2.0, speech-to-text for seven
/// languages (see [CactusEngine.transcribe] for why this app pins one).
const String kWhistleModelAsset = 'assets/models/whistle.cact';

/// Whistle wants 16 kHz mono, which is what the recorder is configured for
/// in mic_dictation_button.dart. Kept beside the decoder that relies on it.
const int kWhistleSampleRate = 16000;

/// Opens the engine wherever it lives on this platform. Android links it as
/// its own .so (built by android/app/src/main/cpp/CMakeLists.txt); on iOS
/// the static archive is linked into the Runner binary, so the symbols are
/// already in the process.
DynamicLibrary _openCactusLibrary() {
  if (Platform.isAndroid) return DynamicLibrary.open('libcactus_engine.so');
  return DynamicLibrary.process();
}

/// Runs `cactus_transcribe` on a helper isolate. Takes plain addresses
/// rather than `Pointer`s so the closure stays sendable; the buffers were
/// allocated on the process heap by the caller and outlive this call.
int _transcribeOnIsolate(List<int> args) {
  final transcribe = _openCactusLibrary()
      .lookupFunction<_CactusTranscribeNative, _CactusTranscribe>(
          'cactus_transcribe');
  return transcribe(
    Pointer<Float>.fromAddress(args[0]),
    args[1],
    Pointer<Utf8>.fromAddress(args[2]),
    Pointer<Utf8>.fromAddress(args[3]),
    args[4],
    Pointer<Uint8>.fromAddress(args[5]),
    args[6],
  );
}

class CactusEngine {
  CactusEngine._();
  static final CactusEngine instance = CactusEngine._();

  late final DynamicLibrary _lib = _openCactusLibrary();
  late final _CactusLoad _load =
      _lib.lookupFunction<_CactusLoadNative, _CactusLoad>('cactus_load');
  late final _CactusModels _models =
      _lib.lookupFunction<_CactusModelsNative, _CactusModels>('cactus_models');
  late final _CactusLastError _lastError =
      _lib.lookupFunction<_CactusLastErrorNative, _CactusLastError>(
          'cactus_last_error');

  Future<void>? _loading;

  /// Set once the model is in native memory. The buffer behind it is
  /// deliberately never freed: the engine keeps the weights for the life of
  /// the process, and the C API has no unload to pair a free with.
  Pointer<Uint8>? _modelBuffer;

  bool get isLoaded => _modelBuffer != null;

  /// Reads [kWhistleModelAsset] into native memory and hands it to the
  /// engine. Idempotent and safe to call from several dictation buttons at
  /// once — the first call does the work and the rest await it.
  Future<void> ensureLoaded() => _loading ??= _loadModel();

  Future<void> _loadModel() async {
    try {
      final data = await rootBundle.load(kWhistleModelAsset);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );

      // Copied into native memory rather than handed over from the Dart
      // heap: `cactus_load` keeps the pointer, and a typed-data view is not
      // guaranteed to stay put or stay alive.
      final buffer = malloc<Uint8>(bytes.length);
      buffer.asTypedList(bytes.length).setAll(0, bytes);

      if (_load(buffer, bytes.length) != 0) {
        malloc.free(buffer);
        throw CactusException(
          'Could not load the speech model${_errorSuffix()}',
        );
      }
      _modelBuffer = buffer;

      // No `cactus_init` here. That call sets up the engine's *text*
      // (chat) path — system prompt, tools — and needs a text model; with
      // only Whistle loaded it fails with "no model loaded", which used to
      // stop dictation before it started. `cactus_transcribe` needs only
      // the speech model loaded above, so check that instead.
      if (_models() & _kCactusSpeech == 0) {
        throw CactusException(
          'The speech model did not load${_errorSuffix()}',
        );
      }
    } catch (e) {
      _loading = null; // allow a retry on the next dictation
      if (e is CactusException) rethrow;
      throw CactusException('Could not load the speech model: $e');
    }
  }

  String _errorSuffix() {
    try {
      final p = _lastError();
      if (p == nullptr) return '';
      final text = p.toDartString().trim();
      return text.isEmpty ? '' : ' ($text)';
    } catch (_) {
      return '';
    }
  }

  /// Serialises transcriptions. The C API is a process-wide singleton with
  /// no per-call context, so overlapping calls would corrupt each other.
  Future<void> _queue = Future<void>.value();

  /// Transcribes 16 kHz mono [samples] in [-1, 1].
  ///
  /// [language] is pinned rather than detected. Whistle supports seven
  /// languages and commits to one as a single token before it decodes the
  /// transcript, so leaving detection on lets an English clip decode as
  /// Dutch and lose the whole utterance. Cactus' own guidance is to pin the
  /// language unless the input is genuinely mixed; this app is English-only.
  ///
  /// [keywords] are words and phrases whose probability the decoder lifts
  /// while it runs — site vocabulary the model has never seen otherwise
  /// loses to ordinary words that sound like it. Cactus measures word error
  /// on listed words dropping from ~18.4% to ~4.5% with 100 keywords, with
  /// no loss on the rest, so this is where most of the accuracy on form
  /// answers comes from.
  Future<String> transcribe(
    Float32List samples, {
    String language = 'en',
    List<String> keywords = const [],
  }) {
    final previous = _queue;
    final done = Completer<void>();
    _queue = done.future;
    return Future(() async {
      await previous;
      try {
        await ensureLoaded();
        return await _runTranscribe(samples, language, keywords);
      } finally {
        done.complete();
      }
    });
  }

  Future<String> _runTranscribe(
    Float32List samples,
    String language,
    List<String> keywords,
  ) async {
    // Whistle decodes 30 s in one pass and windows anything longer itself,
    // so one buffer is enough for any clip a dictation produces.
    const outCapacity = 1 << 16;

    final pcm = malloc<Float>(samples.length);
    final out = malloc<Uint8>(outCapacity);
    final langPtr = language.toNativeUtf8();
    // The engine takes the list as one comma-separated string. A phrase
    // counts as one entry, so "setting out" is biased whole.
    final Pointer<Utf8> keywordsPtr =
        keywords.isEmpty ? nullptr : keywords.join(',').toNativeUtf8();

    try {
      pcm.asTypedList(samples.length).setAll(0, samples);

      // Inference is long and synchronous, so it runs on a helper isolate to
      // keep the UI thread free. The engine's state and these buffers are
      // process-wide, so the isolate needs nothing but the addresses.
      final rc = await Isolate.run(() => _transcribeOnIsolate([
            pcm.address,
            samples.length,
            langPtr.address,
            keywordsPtr.address,
            0, // word timestamps: the form only wants the text
            out.address,
            outCapacity,
          ]));

      // The engine's convention: a negative return is a failure (with the
      // reason in `cactus_last_error`); zero or more is success. The value
      // on success is a count, not 0 — so checking `!= 0`, as this used
      // to, turned every successful transcription into "Transcription
      // failed" with no reason given.
      if (rc < 0) {
        throw CactusException('Transcription failed${_errorSuffix()}');
      }

      return _textFrom(out, outCapacity);
    } finally {
      malloc.free(pcm);
      malloc.free(out);
      malloc.free(langPtr);
      if (keywordsPtr != nullptr) malloc.free(keywordsPtr);
    }
  }

  /// The engine writes a JSON object into [out]; the transcript is its
  /// `text`. Falls back to the raw buffer if a future engine version returns
  /// bare text instead, so an upgrade degrades to "still works".
  String _textFrom(Pointer<Uint8> out, int capacity) {
    final view = out.asTypedList(capacity);
    final end = view.indexOf(0);
    final raw = utf8.decode(
      view.sublist(0, end < 0 ? capacity : end),
      allowMalformed: true,
    );
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{')) return trimmed;
    try {
      final body = jsonDecode(trimmed);
      if (body is Map<String, dynamic>) {
        if (body['success'] == false) {
          final msg = body['error'] ?? body['message'];
          throw CactusException(
            msg is String && msg.isNotEmpty
                ? 'Transcription failed ($msg)'
                : 'Transcription failed',
          );
        }
        final text = body['text'];
        if (text is String) return text.trim();
      }
    } on CactusException {
      rethrow;
    } catch (e) {
      debugPrint('[dictation] could not parse engine response: $e');
    }
    return trimmed;
  }
}
