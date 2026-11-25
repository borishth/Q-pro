import 'dart:typed_data';

/// Decodes the WAV file the recorder writes into the float samples the
/// Cactus engine wants.
///
/// Whistle takes 16 kHz mono float samples in [-1, 1]. The recorder is
/// already configured to produce exactly that as PCM16
/// (mic_dictation_button.dart), so this is a header parse and a scale — no
/// resampling, and no ffmpeg. The previous engine re-encoded every clip
/// through ffmpeg to reach the same place.
///
/// The chunks are walked rather than assuming the usual 44-byte header:
/// a WAV may carry `LIST`/`fact` chunks before `data`, and reading from a
/// fixed offset would then feed metadata to the decoder as audio.
class WavData {
  const WavData({
    required this.samples,
    required this.sampleRate,
    required this.channels,
  });

  final Float32List samples;
  final int sampleRate;
  final int channels;

  Duration get duration => Duration(
        milliseconds: sampleRate == 0
            ? 0
            : (samples.length * 1000 / sampleRate).round(),
      );
}

class WavFormatException implements Exception {
  WavFormatException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Reads a PCM WAV file. Mixes a stereo clip down to mono, since the engine
/// takes one channel and a recorder that ignores `numChannels` would
/// otherwise transcribe interleaved channels as noise.
WavData decodeWav(Uint8List bytes) {
  if (bytes.length < 12) {
    throw WavFormatException('Recording is too short to be audio');
  }

  final view = ByteData.sublistView(bytes);

  String tag(int offset) =>
      String.fromCharCodes(bytes.sublist(offset, offset + 4));

  if (tag(0) != 'RIFF' || tag(8) != 'WAVE') {
    throw WavFormatException('Recording is not a WAV file');
  }

  int? sampleRate;
  int? channels;
  int? bitsPerSample;
  int? formatTag;
  int? dataStart;
  int? dataLength;

  // Chunks start right after the 12-byte RIFF/WAVE header and are each
  // 8 bytes of id + size, padded to an even length.
  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final id = tag(offset);
    final size = view.getUint32(offset + 4, Endian.little);
    final body = offset + 8;

    if (id == 'fmt ' && body + 16 <= bytes.length) {
      formatTag = view.getUint16(body, Endian.little);
      channels = view.getUint16(body + 2, Endian.little);
      sampleRate = view.getUint32(body + 4, Endian.little);
      bitsPerSample = view.getUint16(body + 14, Endian.little);
    } else if (id == 'data') {
      dataStart = body;
      // A stream written without a final seek can leave the declared size
      // at 0 or past the real end; trust the file length in that case.
      final declared = size;
      final available = bytes.length - body;
      dataLength =
          (declared == 0 || declared > available) ? available : declared;
      break;
    }

    offset = body + size + (size.isOdd ? 1 : 0);
  }

  if (sampleRate == null || channels == null || bitsPerSample == null) {
    throw WavFormatException('Recording has no format header');
  }
  if (dataStart == null || dataLength == null || dataLength <= 0) {
    throw WavFormatException('Recording contains no audio');
  }
  // 1 = PCM, 3 = IEEE float. Anything else is compressed and would need a
  // decoder this app deliberately doesn't carry.
  if (formatTag != 1 && formatTag != 3) {
    throw WavFormatException('Recording is not uncompressed PCM');
  }
  if (channels < 1) {
    throw WavFormatException('Recording has no audio channels');
  }

  final Float32List mono;
  if (formatTag == 3 && bitsPerSample == 32) {
    mono = _readFloat32(view, dataStart, dataLength, channels);
  } else {
    mono = switch (bitsPerSample) {
      16 => _readPcm16(view, dataStart, dataLength, channels),
      8 => _readPcm8(bytes, dataStart, dataLength, channels),
      _ => throw WavFormatException(
          'Recording is $bitsPerSample-bit, which is not supported',
        ),
    };
  }

  return WavData(samples: mono, sampleRate: sampleRate, channels: channels);
}

Float32List _readPcm16(
    ByteData view, int start, int length, int channels) {
  final frames = length ~/ (2 * channels);
  final out = Float32List(frames);
  for (var f = 0; f < frames; f++) {
    var sum = 0.0;
    for (var c = 0; c < channels; c++) {
      final i = start + (f * channels + c) * 2;
      sum += view.getInt16(i, Endian.little) / 32768.0;
    }
    out[f] = sum / channels;
  }
  return out;
}

Float32List _readPcm8(
    Uint8List bytes, int start, int length, int channels) {
  final frames = length ~/ channels;
  final out = Float32List(frames);
  for (var f = 0; f < frames; f++) {
    var sum = 0.0;
    for (var c = 0; c < channels; c++) {
      // 8-bit WAV is unsigned, centred on 128.
      sum += (bytes[start + f * channels + c] - 128) / 128.0;
    }
    out[f] = sum / channels;
  }
  return out;
}

Float32List _readFloat32(
    ByteData view, int start, int length, int channels) {
  final frames = length ~/ (4 * channels);
  final out = Float32List(frames);
  for (var f = 0; f < frames; f++) {
    var sum = 0.0;
    for (var c = 0; c < channels; c++) {
      sum += view.getFloat32(start + (f * channels + c) * 4, Endian.little);
    }
    out[f] = sum / channels;
  }
  return out;
}

/// Peak absolute amplitude, used to tell a silent recording apart from one
/// the model simply couldn't make out — the two need different advice.
double peakAmplitude(Float32List samples) {
  var peak = 0.0;
  for (final s in samples) {
    final a = s.abs();
    if (a > peak) peak = a;
  }
  return peak;
}
