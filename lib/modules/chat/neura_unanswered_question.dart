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
  NeuraUnansweredQuestion._() {
    // Turning either on drops the question, even if it is off again before
    // the next visit.
    CompanionPrivacy.active.addListener(_dropIfProtected);
    SafeBoot.instance.safeMode.addListener(_dropIfProtected);
  }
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

  void _dropIfProtected() {
    if (!_allowed) clear();
  }

  /// [profileEpoch] is the profile state when the question was sent. A
  /// question from before a profile change is not kept.
  void keep(String text, {required int profileEpoch}) {
    clear();
    if (text.trim().isEmpty ||
        !_allowed ||
        profileEpoch != LocalProfileService.instance.epoch) {
      return;
    }
    _text = text;
    _keptAt = now();
    _profileEpoch = profileEpoch;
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
