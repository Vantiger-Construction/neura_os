import 'dart:async';

import 'package:flutter/material.dart';

import '../../../services/neura_voice_pack.dart';

class VoiceLabScreen extends StatefulWidget {
  const VoiceLabScreen({super.key}) : _testVoice = null;
  @visibleForTesting
  const VoiceLabScreen.forTesting(NeuraVoicePack voice, {super.key})
      : _testVoice = voice;
  final NeuraVoicePack? _testVoice;

  @override
  State<VoiceLabScreen> createState() => _VoiceLabScreenState();
}

class _VoiceLabScreenState extends State<VoiceLabScreen> {
  StreamSubscription? _sub;
  NeuraVoiceFrame _last = const NeuraVoiceFrame(
    talkLevel: 0,
    rest: 1,
    aa: 0,
    ee: 0,
    oo: 0,
    ff: 0,
    mm: 0,
  );

  late final _voice = widget._testVoice ?? NeuraVoicePack.I;
  bool _ownsMic = false;
  bool _ownsClip = false;
  int _request = 0;
  bool get _micOn => _ownsMic && _voice.microphoneActive;

  @override
  void initState() {
    super.initState();
    _sub = _voice.stream.listen((f) {
      if (!mounted) return;
      setState(() => _last = f);
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    unawaited(_stopAudio(report: false));
    super.dispose();
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _stopAudio({bool report = true}) async {
    ++_request;
    final mic = _ownsMic;
    final clip = _ownsClip;
    _ownsMic = false;
    _ownsClip = false;
    if (report && mounted) setState(() => _last = NeuraVoiceFrame.idle);
    try {
      await Future.wait([
        if (mic) _voice.stopMic(),
        if (clip) _voice.stop(),
      ]);
    } catch (_) {
      if (report) {
        _notice(
            'Audio shutdown was not confirmed. Close Neura before retrying.');
      }
    }
  }

  Future<void> _toggleMic() async {
    if (_ownsMic) return _stopAudio();
    final request = ++_request;
    setState(() => _ownsMic = true);
    try {
      await _voice.startMic();
    } catch (_) {
      if (request == _request) _notice('Microphone unavailable.');
    } finally {
      if (mounted && request == _request) {
        setState(() => _ownsMic = _voice.microphoneActive);
      }
    }
  }

  Future<void> _play(String asset) async {
    _ownsClip = true;
    try {
      await _voice.playAsset(asset);
    } catch (_) {
      if (_ownsClip) {
        _notice('Playback unavailable. Check audio shutdown before retrying.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _last.talkLevel;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Neura Voice Lab'),
        actions: [
          IconButton(
            tooltip: 'Stop audio',
            icon: const Icon(Icons.stop),
            onPressed: _stopAudio,
          ),
          IconButton(
            tooltip: _micOn ? 'Stop mic' : 'Start mic',
            icon: Icon(_micOn ? Icons.mic_off : Icons.mic_none),
            onPressed: _toggleMic,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Offline voice + real-time visemes.\n'
            '• Playing a clip uses its viseme timeline if present (assets/audio/neura/visemes/<stem>.json).\n'
            '• Otherwise, Neura lip-syncs using your mic (if enabled).',
          ),
          const SizedBox(height: 16),
          _Bar(label: 'talkLevel', v: t),
          const SizedBox(height: 8),
          Wrap(
            runSpacing: 8,
            spacing: 8,
            children: [
              _ChipBar(label: 'rest', v: _last.rest),
              _ChipBar(label: 'aa', v: _last.aa),
              _ChipBar(label: 'ee', v: _last.ee),
              _ChipBar(label: 'oo', v: _last.oo),
              _ChipBar(label: 'ff', v: _last.ff),
              _ChipBar(label: 'mm', v: _last.mm),
            ],
          ),
          const SizedBox(height: 24),
          const Text('Sample clips:'),
          const SizedBox(height: 8),
          _Btn(
            label: 'Recording.wav',
            onTap: () => _play('Recording.wav'),
          ),
          _Btn(
            label: 'Recording_upbeat.wav',
            onTap: () => _play('Recording_upbeat.wav'),
          ),
          _Btn(
            label: 'to_tigger_vxxx1.wav',
            onTap: () => _play('to_tigger_vxxx1.wav'),
          ),
          _Btn(
            label: 'to_tigger_vxxx2.wav',
            onTap: () => _play('to_tigger_vxxx2.wav'),
          ),
          _Btn(
            label: 'to_tigger_vxxx3.wav',
            onTap: () => _play('to_tigger_vxxx3.wav'),
          ),
        ],
      ),
    );
  }
}

class _Btn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _Btn({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FilledButton.tonalIcon(
        onPressed: onTap,
        icon: const Icon(Icons.play_arrow),
        label: Text(label),
      ),
    );
  }
}

class _Bar extends StatelessWidget {
  final String label;
  final double v;
  const _Bar({required this.label, required this.v});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label: ${v.toStringAsFixed(2)}'),
        const SizedBox(height: 6),
        LinearProgressIndicator(value: v.clamp(0, 1)),
      ],
    );
  }
}

class _ChipBar extends StatelessWidget {
  final String label;
  final double v;
  const _ChipBar({required this.label, required this.v});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 140,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label ${v.toStringAsFixed(2)}',
              style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 4),
          LinearProgressIndicator(value: v.clamp(0, 1)),
        ],
      ),
    );
  }
}
