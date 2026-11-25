import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart'
    show kDebugMode, debugPrint, listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/cactus_engine.dart';
import '../services/wav_decoder.dart';
import '../theme/app_colors.dart';

/// One-time onboarding-hint flags (persisted across launches). Users often
/// press-and-hold the mic like a walkie-talkie; we explain tap/tap once.
const String _kHoldHintShownKey = 'mic_dictation_hold_hint_shown';
const String _kStopHintShownKey = 'mic_dictation_stop_hint_shown';

enum MicPhase { idle, recording, transcribing }

/// Mic recording + offline Whistle transcription lifecycle for one field.
class MicDictationController extends ChangeNotifier {
  MicDictationController({this.keywords = const []});

  /// Words and phrases to bias this field's transcription towards — the
  /// question's own label and option values. The decoder lifts their
  /// probability while it runs, which is what lets site vocabulary beat the
  /// ordinary words that sound like it. See [CactusEngine.transcribe].
  final List<String> keywords;

  final _recorder = AudioRecorder();
  Timer? _pulseTimer;
  bool _disposed = false;

  MicPhase phase = MicPhase.idle;
  bool pulseOn = false;

  /// Fired once with the transcribed text.
  void Function(String text)? onResult;

  /// Fired once with a user-facing error message.
  void Function(String message)? onError;

  /// Fired when a recording starts.
  VoidCallback? onRecordingStarted;

  void _set({MicPhase? phase, bool? pulseOn}) {
    this.phase = phase ?? this.phase;
    this.pulseOn = pulseOn ?? this.pulseOn;
    if (!_disposed) notifyListeners();
  }

  Future<void> toggle() async {
    switch (phase) {
      case MicPhase.idle:
        await _start();
      case MicPhase.recording:
        await _stopAndTranscribe();
      case MicPhase.transcribing:
        break; // ignore taps while transcribing
    }
  }

  Future<void> _start() async {
    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      onError?.call(
        status.isPermanentlyDenied
            ? "Microphone is blocked for Q-Pro. Allow it in the phone's "
                  'app settings.'
            : 'Microphone permission denied',
      );
      return;
    }

    try {
      final tmp = await getTemporaryDirectory();
      final path =
          '${tmp.path}/dictation_${DateTime.now().millisecondsSinceEpoch}.wav';

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          // What the model takes, so nothing has to be resampled between
          // here and the engine.
          sampleRate: kWhistleSampleRate,
          numChannels: 1,
        ),
        path: path,
      );
    } catch (e) {
      // e.g. the microphone is in use by another app. Without this the tap
      // simply did nothing.
      _set(phase: MicPhase.idle, pulseOn: false);
      onError?.call("Couldn't start recording: $e");
      return;
    }

    _set(phase: MicPhase.recording, pulseOn: true);
    onRecordingStarted?.call();
    _pulseTimer?.cancel();
    _pulseTimer = Timer.periodic(
      const Duration(milliseconds: 425),
      (_) => _set(pulseOn: !pulseOn),
    );
  }

  Future<void> _stopAndTranscribe() async {
    _pulseTimer?.cancel();
    _pulseTimer = null;

    final path = await _recorder.stop();
    if (path == null || path.isEmpty) {
      _set(phase: MicPhase.idle, pulseOn: false);
      onError?.call('Recording failed — no audio captured');
      return;
    }

    _set(phase: MicPhase.transcribing, pulseOn: false);

    try {
      // The recorder already writes 16 kHz mono PCM16, which is what the
      // engine takes, so this is a header parse and a scale rather than a
      // re-encode.
      final audio = decodeWav(await File(path).readAsBytes());

      if (kDebugMode) {
        debugPrint(
          '[dictation] ${audio.duration.inMilliseconds}ms, '
          '${audio.sampleRate}Hz x${audio.channels}, '
          '${audio.samples.length} samples, '
          'peak ${peakAmplitude(audio.samples).toStringAsFixed(3)} '
          '(peak ~0 = silence)',
        );
      }

      // Nothing was captured: the model would return an empty transcript and
      // the user would be told to speak more clearly, which is the wrong
      // advice for a mic that recorded nothing.
      if (audio.samples.isEmpty || peakAmplitude(audio.samples) < 0.005) {
        _set(phase: MicPhase.idle);
        onError?.call("Didn't pick up any sound — check the microphone");
        return;
      }

      final text = await CactusEngine.instance.transcribe(
        audio.samples,
        keywords: keywords,
      );

      debugPrint('[dictation] transcript: "$text"');
      _set(phase: MicPhase.idle);
      if (text.isEmpty) {
        onError?.call("Couldn't understand — try speaking clearly");
      } else {
        onResult?.call(text);
      }
    } on WavFormatException catch (e) {
      _set(phase: MicPhase.idle);
      onError?.call(e.message);
    } on CactusException catch (e) {
      _set(phase: MicPhase.idle);
      onError?.call(e.message);
    } catch (e) {
      _set(phase: MicPhase.idle);
      onError?.call('Transcription error: $e');
    } finally {
      unawaited(() async {
        try {
          final f = File(path);
          if (f.existsSync()) await f.delete();
        } catch (_) {}
      }());
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pulseTimer?.cancel();
    _recorder.dispose();
    super.dispose();
  }
}

/// Icon-only button that records the mic and transcribes it offline via the
/// bundled Whistle model, then hands the text back through [onTranscribed].
/// Adds no container/border, so it drops into a field's trailing-icon slot.
class MicDictationButton extends StatefulWidget {
  const MicDictationButton({
    super.key,
    required this.onTranscribed,
    this.iconSize = 20,
    this.idleColor,
    this.keywords = const [],
  });

  final ValueChanged<String> onTranscribed;
  final double iconSize;
  final Color? idleColor;

  /// Vocabulary to bias this field's transcription towards — see
  /// [MicDictationController.keywords].
  final List<String> keywords;

  @override
  State<MicDictationButton> createState() => _MicDictationButtonState();
}

class _MicDictationButtonState extends State<MicDictationButton> {
  late MicDictationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = MicDictationController(keywords: widget.keywords);
    _wire();
  }

  void _wire() {
    _controller.onResult = (t) => widget.onTranscribed(t);
    _controller.onError = _showSnack;
    _controller.onRecordingStarted = _maybeShowStopHint;
  }

  @override
  void didUpdateWidget(MicDictationButton old) {
    super.didUpdateWidget(old);
    // The keyword list is fixed at construction, so a field whose question
    // changed under it (a rebuilt form) needs a fresh controller — but not
    // mid-dictation, which would drop the recording on the floor.
    if (!listEquals(old.keywords, widget.keywords) &&
        _controller.phase == MicPhase.idle) {
      _controller.dispose();
      _controller = MicDictationController(keywords: widget.keywords);
      _wire();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _controller.toggle,
      // A hold is a misuse in the tap-to-toggle model — coach instead.
      onLongPress: _handleHold,
      child: SizedBox(
        width: widget.iconSize + 8,
        height: widget.iconSize + 8,
        child: Center(
          child: ListenableBuilder(
            listenable: _controller,
            builder: (_, _) => _buildIcon(),
          ),
        ),
      ),
    );
  }

  Future<void> _handleHold() async {
    final prefs = await SharedPreferences.getInstance();
    final seen = prefs.getBool(_kHoldHintShownKey) ?? false;
    if (!mounted) return;

    if (seen) {
      _showSnack('Tap once to start, tap again to stop — no need to hold.');
      return;
    }
    await prefs.setBool(_kHoldHintShownKey, true);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'No need to hold',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: AppColors.navy,
            fontSize: 16,
          ),
        ),
        content: Text(
          "Just tap the mic once to start recording, then tap it again to "
          "stop. You don't have to hold the button down.",
          style: TextStyle(color: AppColors.text, fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Got it',
              style: TextStyle(
                color: AppColors.orange,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _maybeShowStopHint() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_kStopHintShownKey) ?? false) return;
    await prefs.setBool(_kStopHintShownKey, true);
    _showSnack("Recording started — tap the mic again when you're done.");
  }

  Widget _buildIcon() {
    final size = widget.iconSize;
    switch (_controller.phase) {
      case MicPhase.transcribing:
        return SizedBox(
          width: size,
          height: size,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            valueColor: AlwaysStoppedAnimation<Color>(AppColors.orange),
          ),
        );
      case MicPhase.recording:
        return AnimatedOpacity(
          opacity: _controller.pulseOn ? 1 : 0.35,
          duration: const Duration(milliseconds: 425),
          child: Icon(Icons.stop_rounded, size: size, color: AppColors.red),
        );
      case MicPhase.idle:
        return Icon(
          Icons.mic_none_rounded,
          size: size,
          color: widget.idleColor ?? AppColors.muted,
        );
    }
  }
}
