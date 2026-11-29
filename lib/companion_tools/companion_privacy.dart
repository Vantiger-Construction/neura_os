import 'package:flutter/foundation.dart';

/// Manual privacy curtain. Never detects people or grants microphone consent.
class CompanionPrivacy {
  CompanionPrivacy._();
  static final active = ValueNotifier<bool>(false);
  static void hide() => active.value = true;
  static void reveal() => active.value = false;
}
