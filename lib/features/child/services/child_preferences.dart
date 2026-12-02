import 'package:shared_preferences/shared_preferences.dart';

/// Non-sensitive preferences for the child experience.
///
/// Location sharing is off by default and only changes when the child turns it
/// on from a visible screen. [consentSetupDismissedKey] remembers only whether
/// the optional onboarding consent card was skipped; it never stores or grants
/// persistent Audio or Video assistance consent.
class ChildPreferences {
  static const String locationSharingKey = 'child_location_sharing_enabled';
  static const String consentSetupDismissedKey =
      'child_consent_setup_dismissed';

  Future<SharedPreferences> get _store => SharedPreferences.getInstance();

  Future<bool> locationSharingEnabled() async {
    final prefs = await _store;
    return prefs.getBool(locationSharingKey) ?? false;
  }

  Future<void> setLocationSharingEnabled(bool value) async {
    final prefs = await _store;
    await prefs.setBool(locationSharingKey, value);
  }

  Future<bool> hasDismissedConsentSetup() async {
    final prefs = await _store;
    return prefs.getBool(consentSetupDismissedKey) ?? false;
  }

  Future<void> setConsentSetupDismissed(bool value) async {
    final prefs = await _store;
    await prefs.setBool(consentSetupDismissedKey, value);
  }

  Future<void> clear() async {
    final prefs = await _store;
    await prefs.remove(locationSharingKey);
    await prefs.remove(consentSetupDismissedKey);
  }
}
