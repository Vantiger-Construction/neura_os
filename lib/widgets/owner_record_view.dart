import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../core/memory/encrypted_record_store.dart';
import '../core/memory/record_migration_revocation.dart';
import '../persona/models/neura_audience.dart';
import '../persona/services/neura_audience_service.dart';
import '../profiles/local_profile_service.dart';
import '../startup/neura_prefs_cache.dart';

/// The owner journal and dreams have no per-profile namespace. Keep a
/// revoked view closed even if a different session becomes eligible later.
mixin OwnerRecordView<T extends StatefulWidget> on State<T> {
  static const _unavailable =
      'These records are unavailable. Return to the owner session and reopen this view.';
  String? _issue;

  bool get _allowed {
    final prefs = NeuraPrefsCache.prefsOrNull;
    if (prefs == null ||
        RecordMigrationRevocation.restricted ||
        LocalProfileService.instance.enabled ||
        NeuraAudienceService.instance.currentAudience != NeuraAudience.adult) {
      return false;
    }
    final audience = prefs.get('neura_audience');
    return audience == null || audience == 'adult';
  }

  bool get recordsAccessible => mounted && _issue == null && _allowed;

  @override
  void initState() {
    super.initState();
    if (!_allowed) _issue = _unavailable;
    RecordMigrationRevocation.addListener(_revokeRecords);
  }

  @override
  void dispose() {
    RecordMigrationRevocation.removeListener(_revokeRecords);
    super.dispose();
  }

  void onRecordsUnavailable() {}

  void _revokeRecords() => _blockRecords(_unavailable);

  void _blockRecords(String reason) {
    if (!mounted || _issue == reason) return;
    _issue = reason;
    onRecordsUnavailable();
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  Future<void> loadOwnerRecords(Future<void> Function() load) async {
    if (!recordsAccessible) return;
    try {
      await load();
    } on LegacyMigrationPending {
      if (recordsAccessible) {
        _blockRecords(
            'These records need owner approval. Reopen Neura to review the migration.');
      }
    } catch (_) {
      if (recordsAccessible) {
        _blockRecords(
            'These records are unavailable. Reopen this view to try again.');
      }
    }
  }

  // A bottom sheet lives on its own route and does not rebuild when the
  // parent stops showing records. Give that route the same revocation guard.
  Future<R?> showRecordSheet<R>({
    required BuildContext context,
    required WidgetBuilder builder,
  }) async {
    if (!recordsAccessible) return null;
    final result = await showModalBottomSheet<R>(
      context: context,
      builder: (_) => _RecordSheet(
        allowed: () => recordsAccessible,
        builder: builder,
      ),
    );
    return recordsAccessible ? result : null;
  }

  Widget recordsUnavailableView(String title, {bool inline = false}) {
    final message = Padding(
      padding: const EdgeInsets.all(16),
      child: Text(_issue ?? _unavailable, textAlign: TextAlign.center),
    );
    if (inline) return Card(child: message);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Center(child: message),
    );
  }
}

class _RecordSheet extends StatefulWidget {
  const _RecordSheet({required this.allowed, required this.builder});
  final bool Function() allowed;
  final WidgetBuilder builder;

  @override
  State<_RecordSheet> createState() => _RecordSheetState();
}

class _RecordSheetState extends State<_RecordSheet>
    with OwnerRecordView<_RecordSheet> {
  @override
  Widget build(BuildContext context) {
    if (!recordsAccessible || !widget.allowed()) {
      return recordsUnavailableView('History', inline: true);
    }
    return widget.builder(context);
  }
}
