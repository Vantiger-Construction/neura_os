import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../startup/neura_error_pipeline.dart';
import 'app_log.dart';

/// Global error handling that:
/// - logs errors
/// - shows a friendly (and slightly comedic) snackbar
class ErrorHandler {
  static final _snackKey = GlobalKey<ScaffoldMessengerState>();
  static GlobalKey<ScaffoldMessengerState> get scaffoldMessengerKey =>
      _snackKey;

  /// Connects Neura's normal UI notification to the bootstrap-installed error
  /// pipeline. This method deliberately does not replace FlutterError or
  /// PlatformDispatcher callbacks; [NeuraErrorPipeline] remains their single
  /// owner for the full process lifetime.
  static void install() {
    final pipeline = NeuraErrorPipeline.instance;
    pipeline.installGlobalHandlers();
    pipeline.attachNotice(
      () => _toast('Neura contained an error and saved a private diagnostic.'),
    );
  }

  /// Called once the regular AppLog has initialized. Pending early records are
  /// copied into it, and it becomes the only sink for future captured errors.
  static Future<void> flushBootstrapToAppLog() {
    return NeuraErrorPipeline.instance.attachAppLog(
      (payload) => AppLog.instance.errorChecked('uncaught_error', payload),
    );
  }

  /// Shows [msg] the way a contained error does; for tests only.
  @visibleForTesting
  static void debugNotice(String msg) => _toast(msg);

  static bool _toastScheduled = false;

  /// Errors are often reported while a frame is being built. Showing a
  /// snackbar then would mark the messenger dirty mid-build and raise a second
  /// error, so the notice waits for the frame to end. Several errors in one
  /// frame share one notice.
  static void _toast(String msg) {
    final binding = SchedulerBinding.instance;
    final midFrame = switch (binding.schedulerPhase) {
      SchedulerPhase.persistentCallbacks ||
      SchedulerPhase.midFrameMicrotasks =>
        true,
      _ => false,
    };
    if (!midFrame) {
      _show(msg);
      return;
    }
    if (_toastScheduled) return;
    _toastScheduled = true;
    binding.addPostFrameCallback((_) {
      _toastScheduled = false;
      _show(msg);
    });
  }

  static void _show(String msg) {
    final messenger = _snackKey.currentState;
    if (messenger == null || !messenger.mounted) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 3),
        ),
      );
  }
}
