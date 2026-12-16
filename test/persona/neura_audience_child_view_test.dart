import 'package:flutter_test/flutter_test.dart';
import 'package:neuro_companion/core/memory/record_migration_revocation.dart';
import 'package:neuro_companion/persona/models/neura_audience.dart';
import 'package:neuro_companion/persona/services/neura_audience_service.dart';
import 'package:neuro_companion/startup/neura_prefs_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final audience = NeuraAudienceService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'neura_audience': 'adult'});
    await NeuraPrefsCache.init();
    await NeuraPrefsCache.prefs.reload();
    audience.resetAfterDataWipe();
    await audience.load();
  });

  test('a child view never writes or restores the saved audience', () async {
    final leave = audience.enterChildView();
    expect(audience.currentAudience, NeuraAudience.child);
    expect(audience.migrationAdultResolved, isFalse);
    expect(RecordMigrationRevocation.restricted, isTrue);
    expect(NeuraPrefsCache.prefs.getString('neura_audience'), 'adult');

    // A newer choice made while the view is open wins when it closes.
    await audience.setAudience(NeuraAudience.teen);
    expect(audience.currentAudience, NeuraAudience.child);
    leave();
    expect(audience.currentAudience, NeuraAudience.teen);
    expect(NeuraPrefsCache.prefs.getString('neura_audience'), 'teen');
    expect(RecordMigrationRevocation.restricted, isFalse);
  });

  test('child views nest and closing one twice is harmless', () {
    final outer = audience.enterChildView();
    final inner = audience.enterChildView();
    inner();
    inner();
    expect(audience.currentAudience, NeuraAudience.child);
    expect(RecordMigrationRevocation.restricted, isTrue);
    outer();
    expect(audience.currentAudience, NeuraAudience.adult);
    expect(audience.migrationAdultResolved, isTrue);
    expect(RecordMigrationRevocation.restricted, isFalse);
  });
}
