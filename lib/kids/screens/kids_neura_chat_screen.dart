import '../../core/memory/record_migration_revocation.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../modules/chat/neura_reply_text.dart';
import '../../persona/agents/agent_persona_catalog.dart';
import '../../persona/models/neura_audience.dart';
import '../../persona/services/neura_audience_service.dart';
import '../../services/neura_ai_service.dart';
import '../../services/neura_tts_service.dart';
import '../../widgets/neura_cloud_request_preview.dart';

/// Real Neura chat for Kids Mode. Replaces the old stub (which only ever
/// displayed the system prompt it built, never called an LLM).
///
/// Safety note: both [Guardrails] (see NeuraAiService._checkGuardrails) and
/// the outgoing system prompt (via
/// [NeuraPromptBuilder.buildSystemMessage]'s `audience` parameter) key off
/// the *global, persisted* [NeuraAudienceService] setting. Kids Mode itself
/// never set that global toggle, so without this, a child using this screen
/// would run under whatever audience the adult had last chosen in Settings.
/// This screen now force-sets it to `child` for as long as it's open and
/// restores the previous value on exit, so both guardrails and the model's
/// own system prompt are correct while a child could plausibly be typing.
///
/// Privacy note: unlike the adult chat screen, turns here are deliberately
/// NOT written to [MemoryGraphService] -- a child's conversation shouldn't
/// silently feed the same long-term memory/profile summary built from the
/// adult's own chats.
class KidsNeuraChatScreen extends StatefulWidget {
  const KidsNeuraChatScreen({super.key, this.aiService});

  /// Defaults to [NeuraAiService.instance]; tests pass their own.
  final NeuraAiService? aiService;

  @override
  State<KidsNeuraChatScreen> createState() => _KidsNeuraChatScreenState();
}

class _KidsNeuraChatScreenState extends State<KidsNeuraChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<_ChatLine> _lines = [
    _ChatLine.bot("Hi! I'm Neura. What do you want to talk about?"),
  ];

  bool _busy = false;
  NeuraAudience? _previousAudience;
  late final void Function() _leaveMigrationChildScope;

  NeuraAiService get _ai => widget.aiService ?? NeuraAiService.instance;

  StreamSubscription<String>? _reply;
  Completer<void>? _replyDone;

  @override
  void initState() {
    super.initState();
    _leaveMigrationChildScope = RecordMigrationRevocation.enterChild();
    unawaited(_forceChildAudience());
  }

  Future<void> _forceChildAudience() async {
    await NeuraAudienceService.instance.load();
    _previousAudience = NeuraAudienceService.instance.currentAudience;
    await NeuraAudienceService.instance.setAudience(NeuraAudience.child);
  }

  @override
  void dispose() {
    _leaveMigrationChildScope();
    final previous = _previousAudience;
    if (previous != null) {
      unawaited(NeuraAudienceService.instance.setAudience(previous));
    }
    unawaited(NeuraTtsService.instance.stop());
    // Leaving mid-reply stops the reply now, not at its next chunk.
    unawaited(_reply?.cancel());
    final done = _replyDone;
    if (done != null && !done.isCompleted) done.complete();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _busy) return;

    final question = _ChatLine.user(text);
    setState(() {
      _lines.add(question);
      _controller.clear();
      _busy = true;
    });
    _scrollToEnd();

    final history = _lines
        .skip(1)
        .where((l) => !l.failed && l.text.isNotEmpty)
        .map((l) => NeuraChatTurn(isUser: l.isUser, text: l.text))
        .toList();

    if (!_ai.isConfigured) {
      setState(() {
        question.failed = true;
        _lines.add(_ChatLine.notice(
            "I can't chat for real right now -- ask a grown-up to check the app setup."));
        _busy = false;
      });
      _scrollToEnd();
      return;
    }

    final botLine = _ChatLine.bot('');
    setState(() => _lines.add(botLine));
    _scrollToEnd();

    // Held so dispose can cancel it; dispose also completes [done].
    final done = _replyDone = Completer<void>();
    _reply = _ai
        .streamReply(
      history,
      agentId: AgentPersonaCatalog.generalId,
      requestCloudApproval: (preview) =>
          showNeuraCloudRequestPreview(context, preview),
    )
        .listen(
      (delta) {
        if (!mounted) return;
        setState(() => botLine.text += delta);
        _scrollToEnd();
      },
      onError: (Object error, StackTrace stack) {
        if (!done.isCompleted) done.completeError(error, stack);
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    try {
      await done.future;
      if (!mounted) return;
      await NeuraTtsService.instance.speak(botLine.text);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        question.failed = true;
        _lines.remove(botLine);
        _lines.add(_ChatLine.notice(
            "Hmm, I couldn't think of a reply just then. Try again?"));
      });
      _scrollToEnd();
    } finally {
      _reply = null;
      _replyDone = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Talk to Neura')),
      body: Column(
        children: [
          Expanded(
            // Lets a reply (a plan, a recipe, a helpline number) be selected
            // and copied: drag with a mouse, or long-press on touch screens.
            child: SelectionArea(
              child: ListView.builder(
                controller: _scrollController,
                padding: const EdgeInsets.all(12),
                itemCount: _lines.length,
                itemBuilder: (context, i) {
                  final line = _lines[i];
                  final align = line.isUser
                      ? Alignment.centerRight
                      : Alignment.centerLeft;
                  final color = line.isUser
                      ? Colors.blueGrey.shade700
                      : Colors.grey.shade900;
                  return Align(
                    alignment: align,
                    child: Container(
                      margin: const EdgeInsets.symmetric(vertical: 6),
                      padding: const EdgeInsets.all(12),
                      constraints: const BoxConstraints(maxWidth: 560),
                      decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(14)),
                      child: line.isUser || line.text.isEmpty
                          ? Text(line.text.isEmpty ? '…' : line.text)
                          : NeuraReplyText.widget(line.text),
                    ),
                  );
                },
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      enabled: !_busy,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'Type something...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    onPressed: _busy ? null : _send,
                    icon: const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatLine {
  final bool isUser;
  String text;

  /// Shown but never sent to the model: an app-written notice in Neura's
  /// place, or a question whose reply never arrived (the child asks again).
  bool failed;
  _ChatLine(this.isUser, this.text, {this.failed = false});
  factory _ChatLine.user(String t) => _ChatLine(true, t);
  factory _ChatLine.bot(String t) => _ChatLine(false, t);
  factory _ChatLine.notice(String t) => _ChatLine(false, t, failed: true);
}
