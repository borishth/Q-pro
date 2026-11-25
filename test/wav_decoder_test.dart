import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:q_pro/core/services/wav_decoder.dart';

/// The decoder that replaced the old engine's ffmpeg pass: it turns what the
/// recorder writes into the float samples Whistle takes. A mistake here
/// feeds the model noise and every dictation comes back wrong, so the header
/// shapes a real recorder (and a real OS) can produce are pinned.

/// Builds a PCM WAV. [extraChunk] inserts a chunk before `data`, which is
/// what makes a fixed 44-byte offset wrong.
Uint8List buildWav(
  List<int> samples, {
  int sampleRate = 16000,
  int channels = 1,
  int bitsPerSample = 16,
  int formatTag = 1,
  String? extraChunk,
  int? declaredDataSize,
}) {
  final bytesPerSample = bitsPerSample ~/ 8;
  final data = BytesBuilder();
  for (final s in samples) {
    if (bitsPerSample == 16) {
      final b = ByteData(2)..setInt16(0, s, Endian.little);
      data.add(b.buffer.asUint8List());
    } else if (bitsPerSample == 8) {
      data.addByte(s);
    } else if (bitsPerSample == 32 && formatTag == 3) {
      final b = ByteData(4)..setFloat32(0, s / 32768.0, Endian.little);
      data.add(b.buffer.asUint8List());
    }
  }
  final audio = data.toBytes();

  final out = BytesBuilder();
  void tag(String s) => out.add(s.codeUnits);
  void u32(int v) =>
      out.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u16(int v) =>
      out.add((ByteData(2)..setUint16(0, v, Endian.little)).buffer.asUint8List());

  tag('RIFF');
  u32(0); // size patched by readers; irrelevant here
  tag('WAVE');

  tag('fmt ');
  u32(16);
  u16(formatTag);
  u16(channels);
  u32(sampleRate);
  u32(sampleRate * channels * bytesPerSample); // byte rate
  u16(channels * bytesPerSample); // block align
  u16(bitsPerSample);

  if (extraChunk != null) {
    tag(extraChunk);
    u32(4);
    out.add([0, 0, 0, 0]);
  }

  tag('data');
  u32(declaredDataSize ?? audio.length);
  out.add(audio);
  return out.toBytes();
}

void main() {
  group('decodeWav', () {
    test('reads 16 kHz mono PCM16 into floats in [-1, 1]', () {
      final wav = buildWav([0, 16384, -16384, 32767, -32768]);
      final decoded = decodeWav(wav);

      expect(decoded.sampleRate, 16000);
      expect(decoded.channels, 1);
      expect(decoded.samples.length, 5);
      expect(decoded.samples[0], 0.0);
      expect(decoded.samples[1], closeTo(0.5, 1e-6));
      expect(decoded.samples[2], closeTo(-0.5, 1e-6));
      expect(decoded.samples[3], closeTo(1.0, 1e-4));
      expect(decoded.samples[4], closeTo(-1.0, 1e-6));
    });

    test('walks the chunks instead of assuming a 44-byte header', () {
      // A LIST chunk before `data` is legal and some recorders write one.
      // Reading from a fixed offset would decode it as audio.
      final wav = buildWav([0, 16384, -16384], extraChunk: 'LIST');
      final decoded = decodeWav(wav);

      expect(decoded.samples.length, 3);
      expect(decoded.samples[1], closeTo(0.5, 1e-6));
    });

    test('mixes a stereo clip down to mono', () {
      // Frames are interleaved L,R: (0,0) then (32767,-32768).
      final wav = buildWav([0, 0, 32767, -32768], channels: 2);
      final decoded = decodeWav(wav);

      expect(decoded.channels, 2);
      expect(decoded.samples.length, 2);
      expect(decoded.samples[0], 0.0);
      // Averaged, not interleaved through as two samples.
      expect(decoded.samples[1], closeTo(0.0, 1e-4));
    });

    test('trusts the file length when the declared data size is 0', () {
      // A recording cut short can leave the size field unpatched; the audio
      // is still there and should still be transcribed.
      final wav = buildWav([0, 16384, -16384], declaredDataSize: 0);
      final decoded = decodeWav(wav);

      expect(decoded.samples.length, 3);
    });

    test('clamps a declared data size that runs past the end of the file',
        () {
      final wav = buildWav([0, 16384], declaredDataSize: 9999);
      final decoded = decodeWav(wav);

      expect(decoded.samples.length, 2);
    });

    test('reads 32-bit float WAV', () {
      final wav = buildWav([0, 16384], bitsPerSample: 32, formatTag: 3);
      final decoded = decodeWav(wav);

      expect(decoded.samples.length, 2);
      expect(decoded.samples[1], closeTo(0.5, 1e-6));
    });

    test('reads 8-bit PCM, which is unsigned and centred on 128', () {
      final wav = buildWav([128, 255, 0], bitsPerSample: 8);
      final decoded = decodeWav(wav);

      expect(decoded.samples[0], closeTo(0.0, 1e-6));
      expect(decoded.samples[1], closeTo(0.9921875, 1e-6));
      expect(decoded.samples[2], closeTo(-1.0, 1e-6));
    });

    test('reports the clip length', () {
      final wav = buildWav(List<int>.filled(16000, 0));
      expect(decodeWav(wav).duration, const Duration(seconds: 1));
    });

    group('rejects what it cannot transcribe, with a readable reason', () {
      test('a file that is not a WAV', () {
        expect(
          () => decodeWav(Uint8List.fromList('not audio at all'.codeUnits)),
          throwsA(isA<WavFormatException>()),
        );
      });

      test('a truncated file', () {
        expect(
          () => decodeWav(Uint8List.fromList([1, 2, 3])),
          throwsA(isA<WavFormatException>()),
        );
      });

      test('a header with no audio after it', () {
        expect(
          () => decodeWav(buildWav(const [])),
          throwsA(isA<WavFormatException>()),
        );
      });

      test('a compressed format the app carries no decoder for', () {
        expect(
          () => decodeWav(buildWav([0, 1], formatTag: 85)), // MP3 in a WAV
          throwsA(isA<WavFormatException>()),
        );
      });

      test('an unsupported bit depth', () {
        expect(
          () => decodeWav(buildWav([0, 1], bitsPerSample: 24)),
          throwsA(isA<WavFormatException>()),
        );
      });
    });
  });

  group('peakAmplitude', () {
    test('is ~0 for silence, which is how a dead mic is told apart', () {
      final silent = decodeWav(buildWav(List<int>.filled(100, 0)));
      expect(peakAmplitude(silent.samples), 0.0);
    });

    test('finds the loudest sample regardless of sign', () {
      final clip = decodeWav(buildWav([0, 100, -32768, 50]));
      expect(peakAmplitude(clip.samples), closeTo(1.0, 1e-6));
    });

    test('is 0 for an empty sample list', () {
      expect(peakAmplitude(Float32List(0)), 0.0);
    });
  });
}
