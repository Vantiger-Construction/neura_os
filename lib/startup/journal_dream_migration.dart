import '../core/memory/record_migration_authority.dart';
import '../services/local_journal_store.dart';
import '../dreams/services/dream_service.dart';
import '../dreams/services/dream_theme_service.dart';

Future<void> migrateJournalAndDreamRecords(RecordMigrationGrant grant) async {
  grant.beginAttempt(); // one invocation only; concurrent reuse rejected
  try {
    grant.requireCurrentFor(LocalJournalStore.storageKey);
    await LocalJournalStore.migrateLegacy(grant);
    grant.requireCurrentFor(LocalJournalStore.storageKey);
    grant.requireCurrentFor(DreamService.storageKey);
    await DreamService.instance.migrateLegacy(grant);
    grant.requireCurrentFor(DreamService.storageKey);
    grant.requireCurrentFor(DreamThemeService.storageKey);
    await DreamThemeService.instance.migrateLegacy(grant);
    grant.requireCurrentFor(DreamThemeService.storageKey);
  } finally {
    grant.close(); // never reusable, even on a partial attempt
  }
}
