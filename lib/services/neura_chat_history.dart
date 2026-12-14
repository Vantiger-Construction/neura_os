import 'package:flutter/foundation.dart';

import '../core/memory/encrypted_record_store.dart';
import '../startup/neura_prefs_cache.dart';

/// One saved chat message.
@immutable
class NeuraSavedChatTurn {
  const NeuraSavedChatTurn({
    required this.isUser,
    required this.text,
    required this.at,
  });

  final bool isUser;
  final String text;
  final DateTime at;
}

/// Chat history kept on this device only (on by default, can be turned off),
/// encrypted with the same OS-backed key as journals and dreams.
/// - On by default; turning it off deletes what was saved and keeps it off.
/// - Holds text only, for [maxAge] and at most [maxTurns] messages.
/// - Saved chats are shown back to the person. They are never sent to a
///   model as context and never copied into companion memory.
/// - A local data wipe revokes, drains and removes it with the other stores.
class NeuraChatHistory {
  NeuraChatHistory._();

  static final NeuraChatHistory instance = NeuraChatHistory._();

  @visibleForTesting
  static const enabledKey = 'neura_chat_history_enabled';

  @visibleForTesting
  static const storageKey = 'neura_chat_history_v1';

  /// Oldest message kept.
  static const maxAge = Duration(days: 30);

  /// Most messages kept; older ones are dropped first.
  static const maxTurns = 500;

  /// Longest single message kept; a longer one is saved shortened.
  static const maxTextChars = 8000;

  final _records = EncryptedRecordStore.ordered(
    key: storageKey,
    label: 'saved chats',
    validateRecord: (row) {
      if (_parse(row) == null) {
        throw const FormatException('Invalid saved chat turn.');
      }
    },
  );

  DateTime Function() _now = DateTime.now;

  @visibleForTesting
  set clock(DateTime Function() now) => _now = now;

  int _settingRevision = 0;
  bool _paused = false;

  bool get enabled =>
      !_paused && (NeuraPrefsCache.prefsOrNull?.getBool(enabledKey) ?? true);

  /// Pause synchronously, including while an earlier save drains. Only a
  /// confirmed, current setting change may re-admit saves after a failure.
  Future<void> setEnabled(bool on) async {
    final revision = ++_settingRevision;
    _paused = true;
    await _records.setLogEnabled(enabledKey, on);
    if (revision == _settingRevision) _paused = false;
  }

  /// Deletes every saved message and keeps the setting as it is.
  Future<void> deleteAll() => _records.delete();

  /// Saved messages, oldest first, within [maxAge]. Empty when saving is off.
  Future<List<NeuraSavedChatTurn>> load() async {
    if (!enabled) return const [];
    final cutoff = _now().subtract(maxAge);
    final revision = _settingRevision;
    final generation = _records.generation;
    final rows = await _records.read();
    _records.requireGeneration(generation);
    if (!enabled || revision != _settingRevision) return const [];
    return [
      for (final row in rows)
        if (_parse(row) case final turn? when turn.at.isAfter(cutoff)) turn,
    ];
  }

  /// Saves one finished exchange. Does nothing when saving is off, including
  /// when it was turned off while this save waited its turn.
  Future<void> saveExchange(String userText, String reply) async {
    if (!enabled || userText.trim().isEmpty || reply.trim().isEmpty) return;
    final at = _now();
    try {
      await _records.update((records) {
        if (!enabled) throw const _SavingOff();
        records
          ..add(_row(true, userText, at))
          ..add(_row(false, reply, at));
        final cutoff = at.subtract(maxAge);
        records.removeWhere((row) {
          final turn = _parse(row);
          return turn == null || !turn.at.isAfter(cutoff);
        });
        if (records.length > maxTurns) {
          records.removeRange(0, records.length - maxTurns);
        }
      });
    } on _SavingOff {
      return;
    }
  }

  /// Stop admitting saves before the first asynchronous wipe operation.
  static void suspendForDataWipe() => instance._records.suspendForDataWipe();

  /// Revokes and drains saving for a local-data wipe.
  Future<void> resetAfterDataWipe() => _records.resetAfterDataWipe();

  /// Re-admits saving after a completed wipe. The wipe leaves no settings
  /// behind, so saving returns to its fresh-install default (on) for new
  /// chats; everything saved before the wipe is gone.
  void resumeAfterDataWipe() {
    _records.resumeAfterDataWipe();
    ++_settingRevision;
    _paused = false;
  }

  static Map<String, dynamic> _row(bool isUser, String text, DateTime at) => {
        'role': isUser ? 'user' : 'assistant',
        'text': text.length > maxTextChars
            ? '${text.substring(0, maxTextChars)}…'
            : text,
        'at': at.toUtc().toIso8601String(),
      };

  static NeuraSavedChatTurn? _parse(Map<String, dynamic> row) {
    final role = row['role'];
    final text = row['text'];
    final at =
        DateTime.tryParse(row['at'] is String ? row['at'] as String : '');
    if ((role != 'user' && role != 'assistant') || text is! String) {
      return null;
    }
    if (at == null) return null;
    return NeuraSavedChatTurn(isUser: role == 'user', text: text, at: at);
  }
}

class _SavingOff implements Exception {
  const _SavingOff();
}
