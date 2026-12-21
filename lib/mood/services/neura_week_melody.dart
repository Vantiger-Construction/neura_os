import 'dart:math' as math;
import 'dart:typed_data';

import '../../modules/mood/mood_models.dart';

/// The sound of a week: one soft note per check-in, in order.
///
/// - Pitch from mood, on a major pentatonic scale so any week sounds gentle.
/// - Loudness from energy; length from the sleep before it.
/// - A warm tone (a sine with two soft overtones) with a slow attack and a
///   long release, plus a low drone in the key of the week's average mood.
///
/// Returns a mono 16-bit WAV, built entirely on this device.
class NeuraWeekMelody {
  const NeuraWeekMelody._();

  static const sampleRate = 22050;

  /// Two octaves of C major pentatonic, low to high (C4..A5).
  static const _scale = <double>[
    261.63, 293.66, 329.63, 392.00, 440.00, //
    523.25, 587.33, 659.25, 783.99, 880.00,
  ];

  static double frequencyFor(int mood) =>
      _scale[(mood.clamp(0, 10) / 10 * (_scale.length - 1)).round()];

  static Uint8List wavFor(List<MoodEntry> entries) {
    final notes = [...entries]
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final durations = [
      for (final e in notes)
        0.55 + 0.6 * ((e.sleepHours ?? 7).clamp(0.0, 12.0) / 12),
    ];
    final total = durations.fold<double>(0, (a, b) => a + b) + 1.5;
    final length = (total * sampleRate).ceil();
    final samples = Float64List(length);

    // A quiet drone an octave below the average mood's note.
    final average = notes.isEmpty
        ? 5
        : notes.map((e) => e.mood0to10).reduce((a, b) => a + b) ~/ notes.length;
    final drone = frequencyFor(average) / 2;
    for (var i = 0; i < length; i++) {
      final t = i / sampleRate;
      final fade = math.min(1.0, math.min(t / 1.0, (total - t) / 1.0));
      samples[i] += 0.06 * fade * math.sin(2 * math.pi * drone * t);
    }

    var start = 0.25;
    for (var n = 0; n < notes.length; n++) {
      final e = notes[n];
      final f = frequencyFor(e.mood0to10);
      final loud = 0.18 + 0.22 * ((e.energy0to10 ?? 5) / 10);
      final dur = durations[n];
      final release = 0.9;
      final from = (start * sampleRate).floor();
      final count = ((dur + release) * sampleRate).floor();
      for (var k = 0; k < count && from + k < length; k++) {
        final t = k / sampleRate;
        final attack = math.min(1.0, t / 0.06);
        final env = t < dur ? attack : attack * math.exp(-(t - dur) * 5);
        final wave = math.sin(2 * math.pi * f * t) +
            0.3 * math.sin(4 * math.pi * f * t) +
            0.12 * math.sin(6 * math.pi * f * t);
        samples[from + k] += loud * env * wave / 1.42;
      }
      start += dur;
    }

    var peak = 0.0;
    for (final s in samples) {
      peak = math.max(peak, s.abs());
    }
    final scale = peak > 0 ? 0.6 / peak : 0;
    final pcm = Int16List(length);
    for (var i = 0; i < length; i++) {
      pcm[i] = (samples[i] * scale * 32767).round().clamp(-32768, 32767);
    }
    return _wav(pcm);
  }

  static Uint8List _wav(Int16List pcm) {
    final dataBytes = pcm.lengthInBytes;
    final header = ByteData(44)
      ..setUint32(0, 0x52494646) // RIFF
      ..setUint32(4, 36 + dataBytes, Endian.little)
      ..setUint32(8, 0x57415645) // WAVE
      ..setUint32(12, 0x666d7420) // fmt
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little) // PCM
      ..setUint16(22, 1, Endian.little) // mono
      ..setUint32(24, sampleRate, Endian.little)
      ..setUint32(28, sampleRate * 2, Endian.little)
      ..setUint16(32, 2, Endian.little)
      ..setUint16(34, 16, Endian.little)
      ..setUint32(36, 0x64617461) // data
      ..setUint32(40, dataBytes, Endian.little);
    return Uint8List.fromList([
      ...header.buffer.asUint8List(),
      ...pcm.buffer.asUint8List(pcm.offsetInBytes, dataBytes),
    ]);
  }
}
