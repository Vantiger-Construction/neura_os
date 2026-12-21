import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../../relationships/services/crisis_text_scan.dart';
import '../../services/crisis_playbook_surface.dart';
import '../../services/neura_sealed_store.dart';

/// Unsent letters: write what you would never send, then let it burn away or
/// keep it sealed on this device. Letters never go to any AI model.
class NeuraUnsentLetters {
  NeuraUnsentLetters({NeuraSealedStore? store})
      : _store = store ?? NeuraSealedStore('neura.unsent_letters.v1');

  static final NeuraUnsentLetters instance = NeuraUnsentLetters();
  static const maxLetters = 20;
  static const maxLength = 5000;

  final NeuraSealedStore _store;

  Future<List<Map<String, dynamic>>> list() async =>
      NeuraSealedStore.listOf(await _store.read(), 'letters');

  Future<void> keep({required String to, required String text}) {
    final body = text.trim();
    if (body.isEmpty) throw ArgumentError('The letter is empty.');
    if (body.length > maxLength) {
      throw ArgumentError('Letters can be up to $maxLength characters.');
    }
    return _store.update((document) {
      final letters = NeuraSealedStore.listOf(document, 'letters')
        ..add({
          'id': const Uuid().v4(),
          'to': to.trim(),
          'text': body,
          'at': DateTime.now().toIso8601String(),
        });
      while (letters.length > maxLetters) {
        letters.removeAt(0);
      }
      document['letters'] = letters;
    });
  }

  Future<void> delete(String id) => _store.update((document) {
        document['letters'] = NeuraSealedStore.listOf(document, 'letters')
          ..removeWhere((letter) => letter['id'] == id);
      });
}

class NeuraUnsentLetterScreen extends StatefulWidget {
  const NeuraUnsentLetterScreen({super.key, this.letters});

  final NeuraUnsentLetters? letters;

  static const prompts = [
    'What do you wish they knew?',
    'What did you never get to say?',
    'What are you still carrying from this?',
    'What would you thank them for, if anything?',
    'What do you need to let go of?',
    'What would you like to say goodbye to?',
  ];

  @override
  State<NeuraUnsentLetterScreen> createState() =>
      _NeuraUnsentLetterScreenState();
}

class _NeuraUnsentLetterScreenState extends State<NeuraUnsentLetterScreen>
    with SingleTickerProviderStateMixin {
  final _to = TextEditingController();
  final _text = TextEditingController();
  late final AnimationController _burn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  );
  int _prompt = 0;
  String? _support;

  NeuraUnsentLetters get _letters =>
      widget.letters ?? NeuraUnsentLetters.instance;

  @override
  void dispose() {
    _burn.dispose();
    _to.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Crisis language in a private letter still deserves support.
  bool _checkSafety() {
    final text = _text.text;
    final scan = CrisisTextScan.of(text);
    if (!scan.crisis) return true;
    // Support always shows; the grounding steps join it when available.
    final playbook = CrisisPlaybookSurface.select(scan, text);
    setState(() => _support =
        playbook == null ? '' : CrisisPlaybookSurface.format(playbook));
    return false;
  }

  Future<void> _letGo() async {
    if (_text.text.trim().isEmpty || _burn.isAnimating) return;
    if (!_checkSafety()) return;
    await _burn.forward(from: 0);
    if (!mounted) return;
    setState(() {
      _text.clear();
      _to.clear();
      _burn.reset();
    });
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Let go. Nothing was kept.'),
    ));
  }

  Future<void> _keep() async {
    if (_text.text.trim().isEmpty) return;
    if (!_checkSafety()) return;
    String message;
    try {
      await _letters.keep(to: _to.text, text: _text.text);
      message = 'Sealed on this device.';
      setState(() {
        _text.clear();
        _to.clear();
      });
    } on ArgumentError catch (error) {
      message = '${error.message}';
    } catch (_) {
      message = 'The letter could not be saved.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openKept() => Navigator.push<void>(
        context,
        MaterialPageRoute(builder: (_) => _KeptLetters(letters: _letters)),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Unsent letter'),
        actions: [
          TextButton(onPressed: _openKept, child: const Text('Kept letters')),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              "Write what you'd never send. It won't go to anyone, or to any "
              'AI. When you finish, let it go, or keep it sealed here.',
              style: theme.textTheme.bodyLarge,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _to,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Dear… (optional)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 4),
            Row(children: [
              Expanded(
                child: Text(
                  NeuraUnsentLetterScreen.prompts[_prompt],
                  style: theme.textTheme.titleSmall,
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _prompt =
                    (_prompt + 1) % NeuraUnsentLetterScreen.prompts.length),
                child: const Text('Another prompt'),
              ),
            ]),
            AnimatedBuilder(
              animation: _burn,
              builder: (context, child) => _Burning(
                progress: _burn.value,
                child: child!,
              ),
              child: TextField(
                key: const Key('unsent-letter-text'),
                controller: _text,
                minLines: 8,
                maxLines: 20,
                maxLength: NeuraUnsentLetters.maxLength,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            if (_support != null)
              Card(
                color: theme.colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'What you wrote sounds really heavy. You deserve '
                        'support right now, not only a letter.',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      if (_support!.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(_support!),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                        'If you might act on thoughts of harming yourself, '
                        'please contact your local emergency number or a '
                        'crisis line now.',
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                key: const Key('unsent-let-go'),
                onPressed: _letGo,
                icon: const Icon(Icons.local_fire_department_outlined),
                label: const Text('Let it go'),
              ),
              OutlinedButton.icon(
                onPressed: _keep,
                icon: const Icon(Icons.lock_outline),
                label: const Text('Keep it sealed'),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// The letter fades, lifts and scatters into embers.
class _Burning extends StatelessWidget {
  const _Burning({required this.progress, required this.child});

  final double progress;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (progress == 0) return child;
    return Stack(children: [
      Opacity(
        opacity: (1 - progress).clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, -24 * progress),
          child: child,
        ),
      ),
      Positioned.fill(
        child: IgnorePointer(
          child: CustomPaint(painter: _EmberPainter(progress)),
        ),
      ),
    ]);
  }
}

class _EmberPainter extends CustomPainter {
  _EmberPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(5);
    for (var i = 0; i < 60; i++) {
      final x = rnd.nextDouble() * size.width;
      final start = size.height * (0.4 + rnd.nextDouble() * 0.6);
      final y = start - size.height * progress * (0.6 + rnd.nextDouble());
      final fade = math.sin(math.pi * progress).clamp(0.0, 1.0);
      final paint = Paint()
        ..color = Color.lerp(
          const Color(0xFFFFB74D),
          const Color(0xFFFF7043),
          rnd.nextDouble(),
        )!
            .withValues(alpha: 0.8 * fade);
      canvas.drawCircle(Offset(x, y), 1.5 + rnd.nextDouble() * 2.5, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _EmberPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _KeptLetters extends StatefulWidget {
  const _KeptLetters({required this.letters});

  final NeuraUnsentLetters letters;

  @override
  State<_KeptLetters> createState() => _KeptLettersState();
}

class _KeptLettersState extends State<_KeptLetters> {
  List<Map<String, dynamic>>? _items;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await widget.letters.list();
      if (mounted) setState(() => _items = items.reversed.toList());
    } catch (_) {
      if (mounted) setState(() => _items = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(title: const Text('Kept letters')),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
              ? const Center(child: Text('No letters are kept.'))
              : ListView(children: [
                  for (final letter in items)
                    ExpansionTile(
                      title: Text(
                        (letter['to'] as String? ?? '').isEmpty
                            ? 'A letter'
                            : 'To ${letter['to']}',
                      ),
                      subtitle: Text(
                        MaterialLocalizations.of(context).formatMediumDate(
                          DateTime.tryParse('${letter['at']}') ??
                              DateTime.now(),
                        ),
                      ),
                      childrenPadding: const EdgeInsets.all(16),
                      children: [
                        SelectableText('${letter['text']}'),
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () async {
                              await widget.letters.delete('${letter['id']}');
                              await _load();
                            },
                            child: const Text('Delete'),
                          ),
                        ),
                      ],
                    ),
                ]),
    );
  }
}
