import 'package:flutter/material.dart';

import '../services/neura_language.dart';
import '../services/neura_voice_command.dart';
import '../services/neura_voice_help_copy.dart';

/// Read-only help. Choosing a language is temporary and never starts audio.
class NeuraVoiceCommandsSheet extends StatefulWidget {
  const NeuraVoiceCommandsSheet({super.key, required this.initialLanguage});
  final NeuraLanguage initialLanguage;
  @override
  State<NeuraVoiceCommandsSheet> createState() =>
      _NeuraVoiceCommandsSheetState();
}

class _NeuraVoiceCommandsSheetState extends State<NeuraVoiceCommandsSheet> {
  late NeuraLanguage _language;
  @override
  void initState() {
    super.initState();
    _language = widget.initialLanguage;
  }

  @override
  Widget build(BuildContext context) {
    final copy = NeuraVoiceHelpCopy.of(_language);
    return SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.75,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(copy.title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            Text(copy.languageLabel),
            DropdownButton<NeuraLanguage>(
              value: _language,
              isExpanded: true,
              items: [
                for (final language in NeuraLanguage.values)
                  DropdownMenuItem(
                      value: language, child: Text(language.nativeName)),
              ],
              onChanged: (language) {
                if (language != null) setState(() => _language = language);
              },
            ),
            Text(copy.intro),
            const SizedBox(height: 12),
            Text(copy.safety),
            for (final group in NeuraVoiceCommandGroup.values) ...[
              Padding(
                padding: const EdgeInsets.only(top: 16, bottom: 8),
                child: Text(copy.group(group),
                    style: Theme.of(context).textTheme.titleMedium),
              ),
              for (final command
                  in NeuraVoiceCommand.values.where((c) => c.group == group))
                ListTile(
                  dense: true,
                  title: Text(
                      '“Neura, ${NeuraVoiceLexicon.entry(_language, command).phrase}”'),
                  subtitle: Text(
                      NeuraVoiceLexicon.entry(_language, command).description),
                ),
            ],
            Padding(
              padding: const EdgeInsets.only(top: 16, bottom: 8),
              child: Text(copy.notesTitle,
                  style: Theme.of(context).textTheme.titleMedium),
            ),
            ListTile(
                dense: true,
                title: Text(copy.noteOne),
                subtitle: Text(copy.noteOneDescription)),
            ListTile(
                dense: true,
                title: Text(copy.noteStart),
                subtitle: Text(copy.noteStartDescription)),
            Text(copy.languages),
          ],
        ),
      ),
    );
  }
}
