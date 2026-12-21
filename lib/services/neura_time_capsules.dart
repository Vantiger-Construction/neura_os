import 'package:uuid/uuid.dart';

import 'neura_sealed_store.dart';

/// A sealed message to the user's future self, opened on a chosen day.
class NeuraTimeCapsule {
  final String id;
  final DateTime sealedAt;
  final DateTime openOn;
  final bool opened;

  const NeuraTimeCapsule({
    required this.id,
    required this.sealedAt,
    required this.openOn,
    required this.opened,
  });
}

/// Time capsules: write a message, choose a day, and it stays sealed
/// (encrypted, its text never listed) until then. Never sent to any AI.
class NeuraTimeCapsules {
  NeuraTimeCapsules({NeuraSealedStore? store, DateTime Function()? now})
      : _store = store ?? NeuraSealedStore('neura.time_capsules.v1'),
        _now = now ?? DateTime.now;

  static final NeuraTimeCapsules instance = NeuraTimeCapsules();
  static const maxCapsules = 20;
  static const maxLength = 3000;
  static const maxYears = 10;

  final NeuraSealedStore _store;
  final DateTime Function() _now;

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);

  static NeuraTimeCapsule _summary(Map<String, dynamic> item) =>
      NeuraTimeCapsule(
        id: '${item['id']}',
        sealedAt: DateTime.tryParse('${item['sealed']}') ?? DateTime(2000),
        openOn: DateTime.tryParse('${item['open']}') ?? DateTime(2000),
        opened: item['opened'] == true,
      );

  /// Every capsule, without its text.
  Future<List<NeuraTimeCapsule>> list() async => [
        for (final item
            in NeuraSealedStore.listOf(await _store.read(), 'capsules'))
          _summary(item),
      ]..sort((a, b) => a.openOn.compareTo(b.openOn));

  Future<NeuraTimeCapsule> seal(String text, DateTime openOn) {
    final body = text.trim();
    final today = _day(_now());
    final day = _day(openOn);
    if (body.isEmpty) throw ArgumentError('The capsule is empty.');
    if (body.length > maxLength) {
      throw ArgumentError('Capsules can be up to $maxLength characters.');
    }
    if (!day.isAfter(today)) {
      throw ArgumentError('Choose a day after today.');
    }
    if (day.isAfter(DateTime(today.year + maxYears, today.month, today.day))) {
      throw ArgumentError('Choose a day within $maxYears years.');
    }
    final item = {
      'id': const Uuid().v4(),
      'text': body,
      'sealed': _now().toIso8601String(),
      'open': day.toIso8601String(),
      'opened': false,
    };
    return _store.update((document) {
      final capsules = NeuraSealedStore.listOf(document, 'capsules');
      if (capsules.where((c) => c['opened'] != true).length >= maxCapsules) {
        throw ArgumentError('You have $maxCapsules sealed capsules already.');
      }
      document['capsules'] = capsules..add(item);
      return _summary(item);
    });
  }

  /// The first unopened capsule whose day has come, if any.
  Future<NeuraTimeCapsule?> ready() async {
    final today = _day(_now());
    for (final capsule in await list()) {
      if (!capsule.opened && !capsule.openOn.isAfter(today)) return capsule;
    }
    return null;
  }

  /// Opens a capsule whose day has come and returns its text.
  Future<String?> open(String id) {
    final today = _day(_now());
    return _store.update((document) {
      final capsules = NeuraSealedStore.listOf(document, 'capsules');
      for (final item in capsules) {
        if (item['id'] != id) continue;
        final summary = _summary(item);
        if (summary.openOn.isAfter(today)) return null; // Still sealed.
        item['opened'] = true;
        document['capsules'] = capsules;
        return '${item['text']}';
      }
      return null;
    });
  }

  Future<void> delete(String id) => _store.update((document) {
        document['capsules'] = NeuraSealedStore.listOf(document, 'capsules')
          ..removeWhere((c) => c['id'] == id);
      });
}
