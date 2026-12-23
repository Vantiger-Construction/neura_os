import '../persona/models/neura_audience.dart';
import '../persona/services/neura_audience_service.dart';
import '../profiles/local_profile_service.dart';

/// Whether crisis support should be worded for a child or teen.
///
/// An open local profile session decides by that profile's age group.
/// Otherwise the app-wide audience setting decides. Errs toward youth: any
/// audience other than adult counts.
bool neuraSupportIsYoung() {
  final profiles = LocalProfileService.instance;
  final profile = profiles.active;
  if (profiles.canUseSession && profile != null) {
    return profile.audience != NeuraAudience.adult;
  }
  return NeuraAudienceService.instance.currentAudience != NeuraAudience.adult;
}
