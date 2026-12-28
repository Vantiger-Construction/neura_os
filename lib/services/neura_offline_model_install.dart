import 'dart:async';

import 'package:flutter/services.dart';

import 'neura_generation_cancel.dart';

/// Where a person-initiated model install is.
enum NeuraModelInstallPhase {
  downloading,
  verifying,
  installed,
  failed,
  cancelled
}

/// Why an install failed. Never carries daemon text.
enum NeuraModelInstallFailure {
  none,
  unreachable,
  refused,
  stalled,
  mismatch,
  malformed,
}

/// One progress snapshot. [total] is 0 until Ollama reports a size.
class NeuraModelInstallProgress {
  const NeuraModelInstallProgress(
    this.phase, {
    this.completed = 0,
    this.total = 0,
    this.failure = NeuraModelInstallFailure.none,
  });

  final NeuraModelInstallPhase phase;
  final int completed;
  final int total;
  final NeuraModelInstallFailure failure;

  bool get finished =>
      phase == NeuraModelInstallPhase.installed ||
      phase == NeuraModelInstallPhase.failed ||
      phase == NeuraModelInstallPhase.cancelled;

  /// 0..1 when a size is known.
  double? get fraction => total > 0 ? completed / total : null;
}

/// Installs the reviewed offline model through the person's own Ollama, only
/// when they press Install. Windows-native; the request goes to the fixed
/// loopback daemon and names only the reviewed model. The finished download
/// is checked against the reviewed manifest before it can be used.
class NeuraOfflineModelInstaller {
  NeuraOfflineModelInstaller({
    MethodChannel channel = const MethodChannel(
      'neura/engine_synthetic_session',
    ),
    this.pollInterval = const Duration(milliseconds: 500),
  }) : _channel = channel;

  final MethodChannel _channel;
  final Duration pollInterval;

  /// Downloads and verifies the standard model, reporting progress. Ends
  /// with the final snapshot. Cancelling [cancel] stops the download and
  /// waits for Ollama to confirm it stopped.
  Future<NeuraModelInstallProgress> install({
    required NeuraGenerationCancel cancel,
    void Function(NeuraModelInstallProgress progress)? onProgress,
  }) async {
    if (cancel.isCancelled) {
      return const NeuraModelInstallProgress(NeuraModelInstallPhase.cancelled);
    }
    final Object? id;
    try {
      id = await _channel.invokeMethod<Object>('beginOllamaInstall', 0);
    } on PlatformException catch (error) {
      throw StateError(error.code == 'local_busy'
          ? 'A model install is already running.'
          : 'Model install is unavailable right now. Open Ollama, leave Safe '
              'Mode and keep Neura in front, then try again.');
    } on MissingPluginException {
      throw StateError('Model install is available only in the Windows app.');
    }
    if (id is! int || id <= 0) {
      throw StateError('Model install is unavailable right now.');
    }
    var cancelSent = false;
    while (true) {
      if (cancel.isCancelled && !cancelSent) {
        cancelSent = true;
        await _channel.invokeMethod<void>('cancelOllamaInstall', id);
      }
      final NeuraModelInstallProgress progress;
      try {
        progress = parseSnapshot(await _channel
            .invokeMapMethod<String, dynamic>('pollOllamaInstall', id));
      } on PlatformException {
        return const NeuraModelInstallProgress(
          NeuraModelInstallPhase.failed,
          failure: NeuraModelInstallFailure.unreachable,
        );
      }
      onProgress?.call(progress);
      if (progress.finished) return progress;
      await Future<void>.delayed(pollInterval);
    }
  }

  /// Validates a native `[phase, completed, total, failure]` snapshot;
  /// throws [PlatformException] for anything out of range.
  static NeuraModelInstallProgress parseSnapshot(Map<String, dynamic>? values) {
    final phase = values?['phase'];
    final completed = values?['completed'];
    final total = values?['total'];
    final failure = values?['failure'];
    if (phase is! int ||
        phase < 1 ||
        phase > 5 ||
        completed is! int ||
        total is! int ||
        failure is! int ||
        failure < 0 ||
        failure > 5 ||
        completed < 0 ||
        total < 0 ||
        (total > 0 && completed > total)) {
      throw PlatformException(code: 'invalid_snapshot');
    }
    return NeuraModelInstallProgress(
      NeuraModelInstallPhase.values[phase - 1],
      completed: completed,
      total: total,
      failure: NeuraModelInstallFailure.values[failure],
    );
  }
}
