import 'dart:async';

import 'package:flutter/services.dart';

import 'neura_generation_cancel.dart';
import 'neura_offline_model_install.dart';

/// The Kokoro offline voice on Windows: install it (only when the person
/// presses Install), and speak one reply at a time with it. Everything runs
/// on this computer; the native side refuses in Safe Mode or in the
/// background, and Stop silences it immediately.
class NeuraKokoroVoice {
  NeuraKokoroVoice({
    MethodChannel channel = const MethodChannel(
      'neura/engine_synthetic_session',
    ),
    this.pollInterval = const Duration(milliseconds: 100),
    this.installPollInterval = const Duration(milliseconds: 500),
  }) : _channel = channel;

  static final NeuraKokoroVoice instance = NeuraKokoroVoice();

  final MethodChannel _channel;
  int _playbackGeneration = 0;
  final Duration pollInterval;
  final Duration installPollInterval;

  /// Approximate download for the confirmation text.
  static const String downloadSize = 'about 190 MB';

  Future<bool> installed() async {
    try {
      return await _channel.invokeMethod<bool>('kokoroInstalled') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Downloads and verifies the voice files, reporting progress. Ends with
  /// the final snapshot; cancelling [cancel] stops and discards the partial
  /// file in progress.
  Future<NeuraModelInstallProgress> install({
    required NeuraGenerationCancel cancel,
    void Function(NeuraModelInstallProgress progress)? onProgress,
  }) async {
    if (cancel.isCancelled) {
      return const NeuraModelInstallProgress(NeuraModelInstallPhase.cancelled);
    }
    final Object? id;
    try {
      id = await _channel.invokeMethod<Object>('beginKokoroInstall');
    } on PlatformException catch (error) {
      throw StateError(
        error.code == 'local_busy'
            ? 'A voice install is already running.'
            : 'Voice install is unavailable right now. Leave Safe Mode and '
                'keep Neura in front, then try again.',
      );
    } on MissingPluginException {
      throw StateError(
          'The offline voice is available only in the Windows app.');
    }
    if (id is! int || id <= 0) {
      throw StateError('Voice install is unavailable right now.');
    }
    var cancelSent = false;
    while (true) {
      if (cancel.isCancelled && !cancelSent) {
        cancelSent = true;
        await _channel.invokeMethod<void>('cancelKokoroInstall', id);
      }
      final NeuraModelInstallProgress progress;
      try {
        progress = NeuraOfflineModelInstaller.parseSnapshot(
          await _channel.invokeMapMethod<String, dynamic>(
            'pollKokoroInstall',
            id,
          ),
        );
      } on PlatformException {
        return const NeuraModelInstallProgress(
          NeuraModelInstallPhase.failed,
          failure: NeuraModelInstallFailure.unreachable,
        );
      }
      onProgress?.call(progress);
      if (progress.finished) return progress;
      await Future<void>.delayed(installPollInterval);
    }
  }

  /// Speaks [text] at [speed] (0.5-2.0, 1.0 normal) and completes when it
  /// finishes, fails, or [current] turns false (then it is stopped).
  /// Throws [StateError] when the voice cannot start.
  Future<void> speak(
    String text, {
    required double speed,
    required bool Function() current,
  }) async {
    final generation = ++_playbackGeneration;
    final Object? id;
    try {
      id = await _channel.invokeMethod<Object>('speakKokoro', {
        'text': text,
        'speed': speed.clamp(0.5, 2.0).toDouble(),
      });
    } on PlatformException catch (error) {
      throw StateError(
        error.code == 'voice_not_installed'
            ? 'The offline voice is not installed.'
            : 'The offline voice is unavailable.',
      );
    } on MissingPluginException {
      throw StateError(
          'The offline voice is available only in the Windows app.');
    }
    if (id is! int || id <= 0) {
      throw StateError('The offline voice is unavailable.');
    }
    // A stale poll must never send a second, untagged Stop to a newer reply.
    while (generation == _playbackGeneration) {
      if (!current()) {
        await stop();
        return;
      }
      final Object? state;
      try {
        state = await _channel.invokeMethod<Object>('kokoroState', id);
      } on PlatformException {
        throw StateError('The offline voice stopped.');
      }
      if (state == 1) return;
      if (state != 0) throw StateError('The offline voice stopped.');
      await Future<void>.delayed(pollInterval);
    }
  }

  Future<void> stop() async {
    ++_playbackGeneration;
    // The service bounds this call and disarms chat voice on failure.
    await _channel.invokeMethod<void>('stopKokoro');
  }
}
