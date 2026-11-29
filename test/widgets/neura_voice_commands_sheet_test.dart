import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_language.dart';
import 'package:neuro_companion/services/neura_voice_command.dart';
import 'package:neuro_companion/services/neura_voice_help_copy.dart';
import 'package:neuro_companion/widgets/neura_voice_commands_sheet.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final audioCalls = <String>[];
  const channels = [
    MethodChannel('neura/speech_recognition'),
    MethodChannel('flutter_tts')
  ];
  setUp(() {
    audioCalls.clear();
    for (final channel in channels) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
          (call) async {
        audioCalls.add('${channel.name}:${call.method}');
        return null;
      });
    }
  });
  tearDown(() {
    for (final channel in channels) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    }
  });
  for (final language in NeuraLanguage.values) {
    testWidgets('${language.code}: complete localized help without audio',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
        body: NeuraVoiceCommandsSheet(initialLanguage: language),
      )));
      final copy = NeuraVoiceHelpCopy.of(language);
      expect(find.text(copy.title), findsOneWidget);
      final scrollable = find
          .descendant(
            of: find.byType(NeuraVoiceCommandsSheet),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(find.text(copy.safety), 200,
          scrollable: scrollable);
      expect(find.text(copy.safety), findsOneWidget);
      for (final command in NeuraVoiceCommand.values) {
        final entry = NeuraVoiceLexicon.entry(language, command);
        await tester.scrollUntilVisible(
            find.text('“Neura, ${entry.phrase}”'), 200,
            scrollable: scrollable);
        expect(find.text('“Neura, ${entry.phrase}”'), findsOneWidget);
        expect(NeuraVoiceCommand.parse('Neura, ${entry.phrase}'), command);
      }
      await tester.scrollUntilVisible(find.text(copy.noteStartDescription), 200,
          scrollable: scrollable);
      expect(find.text(copy.noteStartDescription), findsOneWidget);
      expect(audioCalls, isEmpty);
    });
  }
  testWidgets('help language changes locally and resets when reopened',
      (tester) async {
    Future<void> show(Key key) => tester.pumpWidget(MaterialApp(
            home: Scaffold(
          body: NeuraVoiceCommandsSheet(
              key: key, initialLanguage: NeuraLanguage.es),
        )));
    await show(const ValueKey('first'));
    await tester.tap(find.byType(DropdownButton<NeuraLanguage>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Français').last);
    await tester.pumpAndSettle();
    expect(find.text('Commandes vocales'), findsOneWidget);
    await tester.scrollUntilVisible(
        find.text('“Neura, ouvre les réglages”'), 200,
        scrollable: find
            .descendant(
                of: find.byType(NeuraVoiceCommandsSheet),
                matching: find.byType(Scrollable))
            .first);
    expect(find.text('“Neura, ouvre les réglages”'), findsOneWidget);
    await show(const ValueKey('reopened'));
    await tester.pumpAndSettle();
    expect(find.text('Comandos de voz'), findsOneWidget);
    expect(audioCalls, isEmpty);
  });
}
