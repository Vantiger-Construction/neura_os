import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/services/neura_speech_input.dart';
import 'package:neuro_companion/services/voice_journal_service.dart';

class _FakeInput implements NeuraSpeechInput {
  final transcripts = StreamController<String>.broadcast();
  final finals = StreamController<String>.broadcast();
  final statuses = StreamController<String>.broadcast();
  int stops = 0;
  bool _listening = false;

  @override
  Stream<String> get transcriptStream => transcripts.stream;
  @override
  Stream<String> get finalPhraseStream => finals.stream;
  @override
  Stream<String> get statusStream => statuses.stream;
  @override
  bool get isListening => _listening;
  @override
  Future<bool> startRecording() async => _listening = true;
  @override
  Future<String> stopRecording() async {
    stops++;
    _listening = false;
    return 'a quiet morning';
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a finished take stops the on-device recognizer and says so', () async {
    final input = _FakeInput();
    final service = VoiceJournalService(localInput: input);
    addTearDown(service.dispose);
    final heard = <String>[];
    final statuses = <String>[];
    service.transcriptStream.listen(heard.add);
    service.statusStream.listen(statuses.add);

    expect(await service.startRecording(), isTrue);
    expect(service.recording.value, isTrue);
    input.transcripts.add('a quiet morning');
    input.finals.add('a quiet morning');
    await pumpEventQueue();

    expect(heard, ['a quiet morning']);
    expect(input.stops, 1);
    expect(service.recording.value, isFalse);
    expect(statuses, [VoiceJournalService.takeFinished]);
  });
}
