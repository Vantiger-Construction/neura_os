import '../services/local_journal_store.dart';
import '../dreams/services/dream_service.dart';
import '../dreams/services/dream_theme_service.dart';

/// Invoke after owner authorization and before enabling journal/dream routes.
/// Do not call from a child/guest/profile-only session or while wipe is pending.
Future<void> migrateJournalAndDreamRecords() async {
  await LocalJournalStore.migrateLegacy();
  await DreamService.instance.migrateLegacy();
  await DreamThemeService.instance.migrateLegacy();
}
