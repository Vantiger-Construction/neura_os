import 'dart:async';

import 'package:flutter/material.dart';

import '../reliability/safe_boot.dart';
import '../services/neura_generation_cancel.dart';
import '../services/neura_kokoro_voice.dart';
import '../services/neura_offline_model_install.dart';
import '../services/neura_tts_service.dart';

/// Voice settings card for the Kokoro offline voice: install it only when
/// the person presses Install and confirms, then choose it for English
/// replies. Leaving the screen or Safe Mode cancels a download.
class NeuraKokoroVoiceCard extends StatefulWidget {
  const NeuraKokoroVoiceCard({super.key, this.service, this.voice});

  final NeuraTtsService? service;
  final NeuraKokoroVoice? voice;

  @override
  State<NeuraKokoroVoiceCard> createState() => _NeuraKokoroVoiceCardState();
}

class _NeuraKokoroVoiceCardState extends State<NeuraKokoroVoiceCard> {
  NeuraTtsService get _service => widget.service ?? NeuraTtsService.instance;
  NeuraKokoroVoice get _voice => widget.voice ?? NeuraKokoroVoice.instance;

  bool? _installed;
  bool _selected = false;
  NeuraGenerationCancel? _cancel;
  NeuraModelInstallProgress? _progress;
  String? _message;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    _selected = _service.kokoroSelected;
    SafeBoot.instance.safeMode.addListener(_onSafeMode);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    SafeBoot.instance.safeMode.removeListener(_onSafeMode);
    _cancel?.cancel();
    super.dispose();
  }

  void _onSafeMode() {
    if (SafeBoot.instance.safeMode.value) _cancel?.cancel();
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    final installed = await _voice.installed();
    if (!mounted) return;
    setState(() {
      _installed = installed;
      if (!installed) _selected = false;
    });
  }

  Future<void> _install() async {
    if (_cancel != null || SafeBoot.instance.safeMode.value) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Install the offline voice?'),
        content: const Text(
          'Neura will download the Kokoro voice (${NeuraKokoroVoice.downloadSize}) '
          'from Hugging Face and Microsoft, check each file against its '
          'reviewed fingerprint, and keep it on this PC. After that it speaks '
          'without the internet. Leaving this screen cancels the download.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download and install'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || SafeBoot.instance.safeMode.value) {
      return;
    }
    final cancel = NeuraGenerationCancel('kokoro-install-${++_serial}');
    setState(() {
      _cancel = cancel;
      _progress = null;
      _message = null;
    });
    String message;
    try {
      final result = await _voice.install(
        cancel: cancel,
        onProgress: (progress) {
          if (mounted && identical(_cancel, cancel)) {
            setState(() => _progress = progress);
          }
        },
      );
      message = switch (result.phase) {
        NeuraModelInstallPhase.installed =>
          'Installed and turned on for English replies.',
        NeuraModelInstallPhase.cancelled => 'Download cancelled.',
        _ => switch (result.failure) {
            NeuraModelInstallFailure.mismatch =>
              'A downloaded file did not match its reviewed fingerprint, so '
                  'it was not kept. Try again later.',
            NeuraModelInstallFailure.stalled =>
              'The download stalled. Check your connection and try again.',
            // Kokoro's failure code 5 is storage (disk full or no access).
            NeuraModelInstallFailure.malformed =>
              'There is not enough space or permission to save the voice.',
            _ => 'The download failed. Check your connection and try again.',
          },
      };
    } on StateError catch (error) {
      message = error.message.toString();
    }
    if (!mounted || !identical(_cancel, cancel)) return;
    setState(() {
      _cancel = null;
      _message = message;
    });
    await _refresh();
    // A finished install turns the voice on; the switch can turn it off.
    if (mounted && _installed == true && !_selected) await _setSelected(true);
  }

  Future<void> _setSelected(bool value) async {
    setState(() => _selected = value);
    await _service.setKokoroSelected(value);
  }

  @override
  Widget build(BuildContext context) {
    final installed = _installed;
    final blocked = SafeBoot.instance.safeMode.value;
    final progress = _progress;
    final fraction = progress?.fraction;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Offline voice (Kokoro)',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          const Text(
            'A natural-sounding English voice that runs entirely on this PC. '
            'Other languages, voice samples and the startup greeting keep '
            'the system voice.',
          ),
          const SizedBox(height: 8),
          if (installed == null)
            const Text('Checking…')
          else if (installed)
            SwitchListTile(
              key: const Key('kokoro-voice-switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Use Kokoro for English replies'),
              value: _selected,
              onChanged: blocked ? null : _setSelected,
            )
          else if (_cancel != null) ...[
            LinearProgressIndicator(value: fraction),
            const SizedBox(height: 4),
            Text(
              progress != null && fraction != null
                  ? 'Downloading… ${(fraction * 100).round()}%'
                  : 'Starting download…',
            ),
            TextButton(
              onPressed: () => _cancel?.cancel(),
              child: const Text('Cancel download'),
            ),
          ] else
            FilledButton.icon(
              key: const Key('kokoro-install-button'),
              onPressed: blocked ? null : _install,
              icon: const Icon(Icons.download_outlined),
              label: const Text('Install offline voice'),
            ),
          if (_message != null && _cancel == null) ...[
            const SizedBox(height: 4),
            Text(_message!),
          ],
        ],
      ),
    );
  }
}
