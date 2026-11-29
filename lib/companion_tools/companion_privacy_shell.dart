import 'companion_locale.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../encrypted_memory/companion_memory_service.dart';
import '../services/ambient_listening_service.dart';
import '../services/neura_ai_service.dart';
import '../services/neura_quick_notes.dart';
import '../services/neura_tts_service.dart';
import '../services/wake_word_listener_service.dart';
import 'companion_privacy.dart';

/// Keeps the Navigator alive but removes private content from paint, hit
/// testing and semantics. Revealing never restarts capture or a generation.
class CompanionPrivacyShell extends StatefulWidget {
  const CompanionPrivacyShell({super.key, required this.child});
  final Widget child;
  @override
  State<CompanionPrivacyShell> createState() => _CompanionPrivacyShellState();
}

class _CompanionPrivacyShellState extends State<CompanionPrivacyShell> {
  @override
  void initState() {
    super.initState();
    CompanionPrivacy.active.addListener(_changed);
    CompanionLocale.changes.addListener(_localeChanged);
  }

  void _localeChanged() {
    if (mounted) setState(() {});
  }

  void _changed() {
    if (CompanionPrivacy.active.value) {
      FocusManager.instance.primaryFocus?.unfocus();
      NeuraAiService.instance.cancelActiveGeneration();
      CompanionMemoryService.revokeAllForProfileBoundary();
      NeuraNoteSession.instance.pause();
      // Each producer also checks the curtain before starting or delivering.
      unawaited(NeuraTtsService.instance.stop().catchError((_) {}));
      unawaited(AmbientListeningService.instance.stop().catchError((_) {}));
      unawaited(WakeWordListenerService.instance.stop().catchError((_) {}));
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    CompanionPrivacy.active.removeListener(_changed);
    CompanionLocale.changes.removeListener(_localeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hidden = CompanionPrivacy.active.value;
    return Column(children: [
      Material(
          child: SafeArea(
              bottom: false,
              child: SizedBox(
                  height: hidden ? 0 : 36,
                  child: hidden
                      ? null
                      : Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                              onPressed: CompanionPrivacy.hide,
                              icon: const Icon(Icons.privacy_tip_outlined,
                                  size: 18),
                              label: Text(ct("Someone’s here"))))))),
      Expanded(
          child: Stack(fit: StackFit.expand, children: [
        TickerMode(
            enabled: !hidden,
            child: Offstage(
                offstage: hidden,
                child: ExcludeSemantics(
                    excluding: hidden,
                    child: FocusScope(
                        canRequestFocus: !hidden, child: widget.child)))),
        if (hidden)
          Material(
              color: Theme.of(context).colorScheme.surface,
              child: SafeArea(
                  child: Center(
                      child: Padding(
                          padding: const EdgeInsets.all(24),
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.privacy_tip_outlined, size: 56),
                            const SizedBox(height: 16),
                            Text(ct("Someone’s here"),
                                style: TextStyle(fontSize: 26)),
                            const SizedBox(height: 12),
                            Text(
                                ct("Personal content is hidden. New voice requests are blocked and active replies are stopping."),
                                textAlign: TextAlign.center),
                            const SizedBox(height: 20),
                            FilledButton(
                                onPressed: CompanionPrivacy.reveal,
                                child: Text(ct("Show my workspace"))),
                            Text(ct(
                                "Listening stays paused until you start it again.")),
                          ]))))),
      ])),
    ]);
  }
}
