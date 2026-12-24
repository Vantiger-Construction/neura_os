import '../../guardrails/support_audience.dart';
import '../../guardrails/support_resources.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../reliability/safe_boot.dart';
import 'support_center_screen.dart';
import 'support_page_shortcuts.dart';

enum SupportRegion {
  unitedStates(
      'United States',
      'Call or text 988',
      '988 Suicide & Crisis Lifeline, available 24/7.',
      'https://988lifeline.org/',
      '911'),
  canada(
      'Canada',
      'Call or text 9-8-8',
      'Canada’s Suicide Crisis Helpline, available 24/7.',
      'https://988.ca/get-help/help-right-now',
      '911',
      'Kids Help Phone: call 1-800-668-6868 or text CONNECT to 686868, free '
          'and available 24/7.'),
  ukIreland(
      'United Kingdom / Ireland',
      'Call 116 123',
      'Samaritans, available 24/7. This is a phone service.',
      'https://www.samaritans.org/how-we-can-help/contact-samaritan/talk-us-phone/',
      '999 or 112',
      'Childline: call 0800 1111 in the UK or 1800 66 66 66 in Ireland, free '
          'and available 24/7.'),
  australia(
      'Australia',
      'Call 13 11 14',
      'Lifeline, available 24/7.',
      'https://www.lifeline.org.au/',
      '000',
      'Kids Helpline: call 1800 55 1800, free and available 24/7 for ages '
          '5 to 25.'),
  newZealand(
      'New Zealand',
      'Call or text 1737',
      'Need to Talk?, available 24/7.',
      'https://1737.org.nz/',
      '111',
      'Youthline: call 0800 376 633 or text 234, free and available 24/7.'),
  germany(
      'Germany',
      'Call 0800 111 0 111 or 0800 111 0 222',
      'TelefonSeelsorge, free and available 24/7.',
      'https://familienportal.de/familienportal/lebenslagen/krise-und-konflikt/krisetelefone-anlaufstellen/krisentelefone-und-anlaufstellen-in-notlagen-124544',
      '112'),
  france(
      'France',
      'Call 3114',
      'Numéro national de prévention du suicide, free and available 24/7.',
      'https://www.sante.fr/le-numero-national-de-prevention-du-suicide-0',
      '112'),
  spain(
      'Spain',
      'Call 024',
      'Línea de atención a la conducta suicida, free and available 24/7.',
      'https://www.sanidad.gob.es/linea024/home.htm',
      '112'),
  netherlands(
      'Netherlands',
      'Call 113',
      '113 Zelfmoordpreventie, free and available 24/7.',
      'https://www.rijksoverheid.nl/contact/contactgids/stichting-113-zelfmoordpreventie',
      '112'),
  india('India', 'Call 14416', 'Tele-MANAS, toll-free and available 24/7.',
      'https://pib.gov.in/PressReleasePage.aspx?PRID=1866498', '112'),
  elsewhere(
      'Somewhere else',
      'Contact your local crisis service',
      'Ask a local health service for the current crisis line in your country.',
      '',
      'your local emergency number');

  const SupportRegion(
      this.label, this.contact, this.detail, this.source, this.emergency,
      [this.youth = '']);
  final String label;
  final String contact;
  final String detail;
  final String source;
  final String emergency;

  /// A reviewed line for children and young people, or empty where the
  /// main line serves every age.
  final String youth;
}

/// Public contacts and temporary user-edited drafts; no sending or inference.
class HumanSupportScreen extends StatefulWidget {
  const HumanSupportScreen(
      {super.key,
      this.urgentOnly = false,
      this.copyText,
      this.trustedContactsBuilder,
      this.youth});
  final bool urgentOnly;
  final Future<void> Function(String)? copyText;
  final WidgetBuilder? trustedContactsBuilder;

  /// Whether to add youth lines. Defaults to [neuraSupportIsYoung].
  final bool? youth;

  @override
  State<HumanSupportScreen> createState() => _HumanSupportScreenState();
}

class _HumanSupportScreenState extends State<HumanSupportScreen>
    with WidgetsBindingObserver {
  final _draft = TextEditingController();
  SupportRegion? _region;
  late final bool _young = widget.youth ?? neuraSupportIsYoung();
  String? _notice;
  String? _proposedTemplate;
  bool _foreground = true;
  int _epoch = 0;
  int _draftGeneration = 0;
  int _templateRevision = 0;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _draft.addListener(_draftChanged);
    WidgetsBinding.instance.addObserver(this);
    SafeBoot.instance.safeMode.addListener(_safetyChanged);
    SafeBoot.instance.restartRequired.addListener(_safetyChanged);
  }

  void _draftChanged() {
    _epoch++;
    _templateRevision++;
    if (_proposedTemplate != null || _notice != null) {
      setState(() {
        _proposedTemplate = null;
        _notice = null;
      });
    }
  }

  void _useTemplate(String text) {
    _templateRevision++;
    _proposedTemplate = null;
    _notice = null;
    _draft.text = text;
    setState(() {});
  }

  void _requestTemplate(String text, int generation) {
    if (!mounted ||
        generation != _draftGeneration ||
        !_foreground ||
        ModalRoute.isCurrentOf(context) == false ||
        SafeBoot.instance.restartRequired.value) {
      return;
    }
    _templateRevision++;
    if (_draft.text.trim().isEmpty || _draft.text == text) {
      _useTemplate(text);
    } else {
      setState(() => _proposedTemplate = text);
    }
  }

  Widget _replacementChoice(String proposal) {
    final epoch = _epoch;
    final revision = _templateRevision;
    return Card(
        child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Replace your current draft?',
            style: Theme.of(context).textTheme.titleMedium),
        const Text(
            'Your writing stays unchanged unless you choose Replace draft.'),
        const SizedBox(height: 8),
        Text(proposal),
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(
              onPressed: () => setState(() {
                    _templateRevision++;
                    _proposedTemplate = null;
                  }),
              child: const Text('Keep my writing')),
          FilledButton(
              onPressed: () {
                if (mounted &&
                    _foreground &&
                    ModalRoute.isCurrentOf(context) != false &&
                    !SafeBoot.instance.restartRequired.value &&
                    epoch == _epoch &&
                    revision == _templateRevision &&
                    _proposedTemplate == proposal) {
                  _useTemplate(proposal);
                }
              },
              child: const Text('Replace draft')),
        ]),
      ]),
    ));
  }

  void _clear() {
    _epoch++;
    _draftGeneration++;
    _templateRevision++;
    _proposedTemplate = null;
    _notice = null;
    _draft.clear();
    _notice =
        'Temporary draft cleared. Anything you already copied remains on your clipboard.';
  }

  void _safetyChanged() {
    if (mounted) setState(_clear);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _clear();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground && mounted) setState(_clear);
  }

  Future<void> _copy(int generation) async {
    if (!mounted ||
        generation != _draftGeneration ||
        !_foreground ||
        ModalRoute.isCurrentOf(context) == false ||
        _draft.text.trim().isEmpty) {
      return;
    }
    final epoch = _epoch;
    try {
      await (widget.copyText ??
          (text) => Clipboard.setData(ClipboardData(text: text)))(_draft.text);
      if (!mounted || epoch != _epoch) return;
      setState(
          () => _notice = 'Copied to the system clipboard. Nothing was sent. '
              'Review the recipient and text before sharing.');
    } catch (_) {
      if (!mounted || epoch != _epoch) return;
      setState(() => _notice = 'Could not copy. Your draft is still here.');
    }
  }

  @override
  void dispose() {
    _epoch++;
    WidgetsBinding.instance.removeObserver(this);
    SafeBoot.instance.safeMode.removeListener(_safetyChanged);
    SafeBoot.instance.restartRequired.removeListener(_safetyChanged);
    _draft.removeListener(_draftChanged);
    _draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final generation = _draftGeneration;
    final scaffold = Scaffold(
      appBar: AppBar(
          title: Text(widget.urgentOnly
              ? 'Urgent human support'
              : 'Help me reach someone')),
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(padding: const EdgeInsets.all(20), children: [
          Text('You can reach a person',
              style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 12),
          const Text(
              'If you or someone else is in immediate danger, contact local emergency services '
              'or go to an emergency department. Neura cannot monitor emergencies or contact help for you.'),
          const SizedBox(height: 16),
          const Text('Where are you now? (not saved)'),
          const SizedBox(height: 8),
          // Inline selection does not cover the route or clear its draft.
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final region in SupportRegion.values)
              ChoiceChip(
                label: Text(region == SupportRegion.ukIreland
                    ? 'UK / Ireland'
                    : region.label),
                selected: _region == region,
                materialTapTargetSize: MaterialTapTargetSize.padded,
                onSelected: (_) => setState(() => _region = region),
              ),
          ]),
          const SizedBox(height: 12),
          if (_region case final region?)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SelectableText(region.contact,
                              style: Theme.of(context).textTheme.titleLarge),
                          Text(region.detail),
                          Text('Immediate danger: ${region.emergency}.'),
                          if (_young && region.youth.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            SelectableText(
                              'For young people: ${region.youth}',
                              key: const ValueKey<String>('youth-line'),
                            ),
                          ],
                          if (_young) ...[
                            const SizedBox(height: 8),
                            const Text(SupportResources.youthTrustedAdult),
                          ],
                          if (region.source.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            SelectableText(region.source),
                          ],
                          const SizedBox(height: 8),
                          const Text(
                              'Contact details checked 14 November 2026. Available here offline; '
                              'calling or texting uses your phone service.'),
                        ]))),
          if (!widget.urgentOnly) ...[
            const SizedBox(height: 20),
            const Text(
                'For ongoing difficulties, a qualified health professional can help you explore '
                'support and treatment. You can bring notes or someone you trust.'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(
                  onPressed: () => _requestTemplate(
                      'I have been having a difficult time. Would you be available to talk or check in with me?',
                      generation),
                  child: const Text('Start a message')),
              OutlinedButton(
                  onPressed: () => _requestTemplate(
                      'What I have noticed:\n\nHow it affects my day:\n\n'
                      'What I would like help with:\n\nQuestions: What support options are available? '
                      'What should I do if things get worse?',
                      generation),
                  child: const Text('Prepare appointment notes')),
            ]),
            const SizedBox(height: 12),
            if (_proposedTemplate case final proposal?)
              _replacementChoice(proposal),
            TextField(
                key: ValueKey(_draftGeneration),
                controller: _draft,
                minLines: 5,
                maxLines: 10,
                maxLength: 2000,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                    labelText: 'Your draft (optional)',
                    border: OutlineInputBorder())),
            const Text(
                'This draft stays in this screen and clears when you leave the screen or app. '
                'Copying puts it on the system clipboard, outside Neura. Nothing is sent automatically.'),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(
                  onPressed: () => _copy(generation),
                  child: const Text('Copy reviewed draft')),
              OutlinedButton(
                  onPressed: () => setState(_clear),
                  child: const Text('Clear draft')),
            ]),
            if (_notice != null)
              Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Semantics(liveRegion: true, child: Text(_notice!))),
            const SizedBox(height: 12),
            TextButton.icon(
                onPressed: () {
                  setState(_clear);
                  Navigator.of(context).push(MaterialPageRoute<void>(
                      builder: widget.trustedContactsBuilder ??
                          (_) => const SupportCenterScreen()));
                },
                icon: const Icon(Icons.contacts_outlined),
                label: const Text('Open my trusted contacts')),
          ],
        ]),
      ))),
    );
    return SupportPageShortcuts(child: scaffold);
  }
}
