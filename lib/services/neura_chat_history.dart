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
/// - Off until the person turns it on; turning it off deletes what was saved.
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

  final _records = EncryptedRecordStore(key: storageKey, label: 'saved chats');

  DateTime Function() _now = DateTime.now;

  @visibleForTesting
  set clock(DateTime Function() now) => _now = now;

  /// Whether new chat messages are being saved.
  /// On by default; turning it off is saved and deletes everything stored.
  bool get enabled => NeuraPrefsCache.prefsOrNull?.getBool(enabledKey) ?? true;

  /// Turns saving on, or turns it off and deletes everything saved. Throws
  /// if the change or the deletion cannot be confirmed.
  Future<void> setEnabled(bool on) async {
    final prefs = NeuraPrefsCache.prefs;
    if (on) {
      if (!await prefs.setBool(enabledKey, true)) {
        throw StateError('Saving chats could not be turned on.');
      }
      return;
    }
    // Stop new saves first (an explicit off, since on is the default), then
    // delete what is stored.
    if (!await prefs.setBool(enabledKey, false) || enabled) {
      throw StateError('Saving chats could not be turned off.');
    }
    await _records.delete();
  }

  /// Deletes every saved message and keeps the setting as it is.
  Future<void> deleteAll() => _records.delete();

  /// Saved messages, oldest first, within [maxAge]. Empty when saving is off.
  Future<List<NeuraSavedChatTurn>> load() async {
    if (!enabled) return const [];
    final cutoff = _now().subtract(maxAge);
    return [
      for (final row in await _records.read())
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

  /// Revokes and drains saving for a local-data wipe.
  Future<void> resetAfterDataWipe() => _records.resetAfterDataWipe();

  /// Re-admits saving after a completed wipe, with saving left off: the wipe
  /// cleared the setting, and an unset setting would mean on.
  Future<void> resumeAfterDataWipe() async {
    _records.resumeAfterDataWipe();
    if (!await NeuraPrefsCache.prefs.setBool(enabledKey, false)) {
      throw StateError('Saving chats could not be left off after the wipe.');
    }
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
