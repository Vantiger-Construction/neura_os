import 'dart:convert';

import 'package:flutter/services.dart';

/// User-selected context caps; neither profile changes model or permissions.
/// Standard fits several recent exchanges inside the native 4,096-token
/// window alongside the charter and a 512-token reply.
enum NeuraOfflineBudget {
  compact('Compact', 1500),
  standard('Standard', 4000);

  const NeuraOfflineBudget(this.label, this.contextBytes);
  final String label;
  final int contextBytes;

  /// Most recent turns considered before the byte cap applies (Rust matches).
  static const maxTurns = 16;

  /// Turns given up beyond the minimum when the window overflows, so the
  /// next few exchanges append to an unchanged prefix.
  static const refillTurns = 4;

  /// Bytes the window is cut back to after an overflow.
  int get refillBytes => contextBytes * 2 ~/ 3;

  /// A content-free key for matching a turn against the previous window. It
  /// keeps no copy of the text.
  static String fingerprint(Map<String, dynamic> message) {
    final text = message['content'];
    return text is String
        ? '${message['role']}:${text.length}:${text.hashCode}'
        : '${message['role']}:?';
  }

  /// Preserve the newest user turn and whole older turns within the byte cap.
  /// Never truncate user text or include an orphaned assistant response.
  ///
  /// [previous] holds the [fingerprint]s of the history turns sent last time.
  /// Ollama reuses its cached prompt evaluation only up to the first changed
  /// byte, and on a laptop CPU re-reading ~1,000 tokens takes minutes. So a
  /// window that still fits keeps its first turn and only grows; one that
  /// overflows is cut back to [refillBytes] and [refillTurns] fewer turns,
  /// instead of losing one turn per request and shifting the prefix on every
  /// reply.
  List<Map<String, dynamic>> retain(List<Map<String, dynamic>> messages,
      {String threadContext = '', List<String> previous = const []}) {
    if (messages.isEmpty || messages.last['role'] != 'user') {
      throw StateError('An offline request needs a new user message.');
    }
    final newest = messages.last['content'];
    if (newest is! String) throw StateError('Offline chat accepts text only.');
    // The brief shares the existing budget. Never displace the newest request
    // or expand native context/RAM limits to keep it.
    final threadBytes = utf8.encode(threadContext).length;
    final useThread = threadContext.isNotEmpty &&
        threadBytes <= 450 &&
        threadBytes + utf8.encode(newest).length <= contextBytes;
    final turnCap = useThread ? maxTurns - 1 : maxTurns;
    var bytes = useThread ? threadBytes : 0;
    // Sizes of the newest turns that fit, oldest first.
    final sizes = <int>[];
    for (final message in messages.reversed.take(turnCap)) {
      final text = message['content'];
      if (text is! String ||
          (message['role'] != 'user' && message['role'] != 'assistant')) {
        throw StateError('Offline chat accepts text turns only.');
      }
      final size = utf8.encode(text).length;
      if (bytes + size > contextBytes) {
        if (sizes.isEmpty) {
          throw StateError('Shorten this message or choose Standard context.');
        }
        break;
      }
      bytes += size;
      sizes.insert(0, size);
    }
    // The oldest start the caps allow.
    final earliest = messages.length - sizes.length;
    var start = earliest;
    final anchor = _anchor(messages, previous);
    if (anchor != null && anchor >= earliest) {
      start = anchor;
    } else if (anchor != null) {
      // The previous window overflowed: cut back to the low-water marks.
      for (var i = earliest; i < messages.length - 1; i++) {
        if (messages[i]['role'] == 'user' &&
            bytes <= refillBytes &&
            messages.length - i <= turnCap - refillTurns) {
          start = i;
          break;
        }
        bytes -= sizes[i - earliest];
      }
    }
    final retained = [
      for (final message in messages.skip(start))
        Map<String, dynamic>.of(message)
    ];
    while (retained.first['role'] != 'user') {
      retained.removeAt(0);
    }
    if (useThread) {
      retained.insert(0, {'role': 'user', 'content': threadContext});
    }
    return retained;
  }

  /// Where the previous window starts in [messages], if it is there intact
  /// and followed by at least the new request.
  static int? _anchor(
      List<Map<String, dynamic>> messages, List<String> previous) {
    if (previous.isEmpty) return null;
    for (var s = messages.length - 1 - previous.length; s >= 0; s--) {
      var match = true;
      for (var k = 0; k < previous.length && match; k++) {
        match = fingerprint(messages[s + k]) == previous[k];
      }
      if (match) return s;
    }
    return null;
  }
}

/// Content-free RAM snapshot, requested explicitly. No model or network work.
class NeuraOfflineMemory {
  const NeuraOfflineMemory(this.totalMiB, this.availableMiB);
  final int totalMiB;
  final int availableMiB;
  bool get admitted => totalMiB >= 7168 && availableMiB >= 3584;

  static Future<NeuraOfflineMemory?> read({
    MethodChannel channel = const MethodChannel(
      'neura/engine_synthetic_session',
    ),
  }) async {
    try {
      final values = await channel.invokeMapMethod<String, dynamic>(
        'readOfflineMemory',
      );
      if (values == null || values.length != 2) return null;
      final total = values['totalMiB'];
      final available = values['availableMiB'];
      if (total is! int ||
          available is! int ||
          total <= 0 ||
          available < 0 ||
          available > total) {
        return null;
      }
      return NeuraOfflineMemory(total, available);
    } catch (_) {
      return null;
    }
  }
}
