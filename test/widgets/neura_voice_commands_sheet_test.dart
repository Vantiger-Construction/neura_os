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
      Future<void> reveal(Finder target, String reason) async {
        final position = tester.state<ScrollableState>(scrollable).position;
        // Start at the top so lookups do not depend on which lazy rows the
        // previous scroll retained. Overlapping jumps cannot skip a row.
        position.jumpTo(position.minScrollExtent);
        await tester.pump();
        for (var attempt = 0;
            attempt < 100 && target.evaluate().isEmpty;
            attempt++) {
          final previous = position.pixels;
          final minimum = position.minScrollExtent;
          final maximum = position.maxScrollExtent;
          position.jumpTo((previous + 100).clamp(minimum, maximum));
          await tester.pump();
        }
        expect(target, findsOneWidget, reason: reason);
        await tester.ensureVisible(target);
        await tester.pump();
      }

      await reveal(find.text(copy.safety), '${language.code}: safety');
      expect(find.text(copy.safety), findsOneWidget);
      for (final command in NeuraVoiceCommand.values) {
        final entry = NeuraVoiceLexicon.entry(language, command);
        await reveal(find.text('“Neura, ${entry.phrase}”'),
            '${language.code}: ${command.name}');
        expect(find.text('“Neura, ${entry.phrase}”'), findsOneWidget);
        expect(NeuraVoiceCommand.parse('Neura, ${entry.phrase}'), command);
      }
      await reveal(find.text(copy.noteStartDescription),
          '${language.code}: note consent and stop instructions');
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
