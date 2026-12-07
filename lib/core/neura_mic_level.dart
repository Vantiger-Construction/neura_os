import 'package:flutter/foundation.dart';

/// How loud the microphone is while Neura listens, 0 (silent) to 1.
///
/// Presentation only, for the avatar ring: it is reported by the recognizer
/// that is already listening (no second capture), carries no audio or text,
/// and returns to 0 when listening stops. Deliberately not a NeuraEventBus
/// event: the bus is mirrored into the on-disk timeline, and this changes
/// about ten times a second.
abstract final class NeuraMicLevel {
  static final ValueNotifier<double> I = ValueNotifier<double>(0);
}
