import 'package:flutter/foundation.dart';

import '../../companion_tools/companion_privacy.dart';
import '../../profiles/local_profile_service.dart';
import '../../reliability/safe_boot.dart';

/// The question the person was still waiting on when they left the chat.
///
/// Leaving chat always stops the reply. This keeps only the question, in
/// memory, so it can wait in the message box when they come back. It is never
/// saved, sent or spoken, and is handed over at most once.
class NeuraUnansweredQuestion {
  NeuraUnansweredQuestion._();
  static final NeuraUnansweredQuestion instance = NeuraUnansweredQuestion._();

  static const maxAge = Duration(minutes: 30);

  @visibleForTesting
  DateTime Function() now = DateTime.now;

  String? _text;
  DateTime? _keptAt;
  int _profileEpoch = 0;

  static bool get _allowed =>
      !LocalProfileService.instance.enabled &&
      !CompanionPrivacy.active.value &&
      !SafeBoot.instance.safeMode.value;

  void keep(String text) {
    clear();
    if (text.trim().isEmpty || !_allowed) return;
    _text = text;
    _keptAt = now();
    _profileEpoch = LocalProfileService.instance.epoch;
  }

  /// Returns the question once, or null if there is none to offer any more.
  String? take() {
    final text = _text;
    final keptAt = _keptAt;
    final sameProfile = _profileEpoch == LocalProfileService.instance.epoch;
    clear();
    if (text == null || keptAt == null || !sameProfile || !_allowed) {
      return null;
    }
    final age = now().difference(keptAt);
    return age.isNegative || age > maxAge ? null : text;
  }

  void clear() {
    _text = null;
    _keptAt = null;
  }
}
