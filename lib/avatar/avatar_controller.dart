import 'package:flutter/foundation.dart';

import 'avatar_rive_inputs.dart' as inputs;
import 'avatar_types.dart';

class AvatarController extends ChangeNotifier {
  AvatarSignals _signals = const AvatarSignals();
  final Map<String, double> _numberInputs = <String, double>{};

  AvatarSignals get signals => _signals;

  double numberInput(String key) => _numberInputs[key] ?? 0.0;

  bool _hasSpeechCue = false;
  bool get hasSpeechCue => _hasSpeechCue;

  void setNumberInput(String key, double value, {bool isStartHint = false}) {
    if (key == inputs.AvatarRiveInputs.viseme) {
      _hasSpeechCue = _signals.isTalking && !isStartHint;
    }
    _numberInputs[key] = value;
    notifyListeners();
  }

  void setListening(bool value) {
    _signals = _signals.copyWith(isListening: value);
    notifyListeners();
  }

  void setTalking(bool value) {
    if (value != _signals.isTalking) _hasSpeechCue = false;
    _signals = _signals.copyWith(isTalking: value);
    notifyListeners();
  }

  void setThinking(bool value) {
    _signals = _signals.copyWith(isThinking: value);
    notifyListeners();
  }

  void setError(bool value) {
    _signals = _signals.copyWith(isError: value);
    notifyListeners();
  }

  void setMood(double value) {
    _signals = _signals.copyWith(mood: value);
    notifyListeners();
  }

  void setEnergy(double value) {
    _signals = _signals.copyWith(energy: value);
    notifyListeners();
  }

  void pulseWave() {
    _signals = _signals.copyWith(wave: true, waveSeq: _signals.waveSeq + 1);
    notifyListeners();
    _signals = _signals.copyWith(wave: false);
    notifyListeners();
  }

  void pulseBlink() {
    _signals = _signals.copyWith(blink: true, blinkSeq: _signals.blinkSeq + 1);
    notifyListeners();
    _signals = _signals.copyWith(blink: false);
    notifyListeners();
  }
}
