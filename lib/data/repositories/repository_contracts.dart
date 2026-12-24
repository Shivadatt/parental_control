import '../models/models.dart';
import '../models/remote_consent.dart';

abstract class AuthRepository {
  String? get currentUserId;
  String? get currentEmail;
  bool get isEmailVerified;
  bool get isPasswordRecovery => false;
  bool get canDismissRecoverySafely => false;
  int get recoveryEventVersion => 0;
  String? get preRecoveryUserId => null;
  Stream<void> get authChanges;

  Future<void> signIn({required String email, required String password});
  Future<void> signUp({
    required String email,
    required String password,
    String? displayName,
    ProfileRole? role,
  });
  Future<void> signOut();
  Future<void> requestPasswordReset({required String email}) async {}
  Future<void> updatePassword({required String newPassword}) async {}
  void clearPasswordRecovery() {}
  void clearAuthCallbackError() {}
  Future<void> resendVerificationEmail({String? email});
  Future<bool> refreshEmailVerification();
  Future<Profile?> fetchProfile();
  Future<Profile> setInitialRole({
    required ProfileRole role,
    String? displayName,
  });
}

abstract class FamilyRepository {
  Future<Family> createFamily(String name);
  Future<List<Family>> fetchMyFamilies();
  Future<Family?> fetchFamily(String familyId);
  Future<List<FamilyMember>> fetchMembers(String familyId);
  Future<FamilyMember?> fetchMyMembership();
  Future<void> updateSettings({
    required String familyId,
    required FamilySettings settings,
  });
}

abstract class PairingRepository {
  /// The signed-in child's stable Child ID. The server assigns and returns it;
  /// calling this repeatedly never regenerates an existing ID.
  Future<ChildContactId> fetchChildContactId();

  /// Asks the server to send a pairing request to the child that owns [childId].
  /// The child must still approve on their own device.
  Future<PairingRequest> inviteChild({
    required String childId,
    required String familyId,
  });

  /// Legacy 8-character link code, still supported so older child builds and
  /// already-issued codes keep working.
  Future<PairingCode> createLinkingCode();
  Future<PairingRequest> redeemLinkingCode({
    required String code,
    required String familyId,
  });
  Future<List<PairingRequest>> fetchPendingForChild();
  Future<List<PairingRequest>> fetchForFamily(String familyId);
  Future<void> respond({required String requestId, required bool approve});
  Future<void> cancel(String requestId);
  Future<void> unlink({
    required String familyId,
    required String childUserId,
  });
}

abstract class DeviceRepository {
  Future<List<Device>> fetchDevices(String familyId);
  Future<Device> fetchDevice(String deviceId);
  Future<Device?> fetchMyDevice();
  Future<Device> registerDevice({
    required String familyId,
    required DeviceIdentity identity,
    required String displayName,
    String platform = 'android',
    String? androidVersion,
    String? appVersion,
  });
  Future<void> revokeDevice(String deviceId);
  Future<void> recoverDevice(String deviceId);
  Future<List<InstalledApp>> fetchReportedApps(String deviceId);
  Future<int> uploadReportedApps({
    required DeviceIdentity identity,
    required String deviceId,
    required List<InstalledApp> apps,
  });
  Future<void> heartbeat({
    required DeviceIdentity identity,
    required BatteryStatus battery,
    required bool online,
    required DeviceCapabilities capabilities,
  });
}

abstract class PolicyRepository {
  Future<DevicePolicy?> fetchLatestPolicy(String deviceId);
  Future<PolicyUpdateResult> updatePolicy({
    required String deviceId,
    required PolicyPayload payload,
    required String idempotencyKey,
  });
  Future<List<DeviceCommand>> fetchRecentCommands(
    String deviceId, {
    int limit = 20,
  });
  Future<DeviceCommand> createCommand({
    required String deviceId,
    required DeviceCommandType type,
    required Map<String, dynamic> payload,
    required String idempotencyKey,
    int ttlSeconds = 300,
  });
  Future<DeviceCommand> acknowledgeCommand({
    required DeviceIdentity identity,
    required String commandId,
    required bool success,
    required Map<String, dynamic> result,
  });
}

abstract class UsageRepository {
  Future<List<UsageDaily>> fetchUsage({
    required String deviceId,
    required DateTime from,
    required DateTime to,
  });
  Future<DateTime?> fetchLastUpload(String deviceId);
  Future<int> uploadUsage({
    required DeviceIdentity identity,
    required String deviceId,
    required List<UsageDaily> entries,
  });
}

abstract class LocationRepository {
  Future<LocationEvent?> fetchLatestLocation(String deviceId);
  Future<List<LocationEvent>> fetchHistory({
    required String deviceId,
    required DateTime from,
    required DateTime to,
  });
  Future<void> uploadLocation({
    required DeviceIdentity identity,
    required String deviceId,
    required LocationFix fix,
  });
  Future<List<SafeZone>> fetchSafeZones(String familyId);
  Future<SafeZone> upsertSafeZone({
    required String familyId,
    required SafeZone zone,
  });
  Future<void> deleteSafeZone(String zoneId);
}

abstract class AlertRepository {
  Future<List<SafetyAlert>> fetchAlerts({
    required String familyId,
    int limit = 100,
  });
  Future<void> acknowledgeAlert(String alertId);
  Stream<List<SafetyAlert>> watchAlerts(String familyId);
}

abstract class RemoteSessionRepository {
  Future<RemoteSession> request({
    required String deviceId,
    required SessionKind kind,
  });
  @Deprecated('Legacy per-session approval inbox removed in Package 3.')
  Future<List<RemoteSession>> fetchPendingForChild();
  Future<RemoteSession?> fetchById(String sessionId);
  Future<List<RemoteSession>> fetchForFamily(String familyId, {int limit = 30});
  @Deprecated('Legacy per-session accept/decline removed in Package 3.')
  Future<RemoteSession> respond({
    required String sessionId,
    required bool accept,
  });
  Future<RemoteSession> markActive(String sessionId);

  /// Parent-side 90-second active lease renewal (Package 6 backend gated).
  Future<RemoteSession> renew({required String sessionId});

  /// Child-side Stop sharing termination (Package 6 backend gated).
  Future<RemoteSession> childStopSharing({required String sessionId});

  /// Dedicated Child capture-health heartbeat (gated until D06 addendum &
  /// Package 6 deployment).
  Future<RemoteSession> sendChildHeartbeat({
    required String sessionId,
    required int sequence,
    required int generation,
    required SessionKind kind,
    required bool audioHealthy,
    bool? videoHealthy,
  });

  Future<void> end({required String sessionId, String? reason});
  Future<IceConfig> fetchIceConfig(String sessionId);
  Future<void> sendSignal({
    required String sessionId,
    required SignalKind kind,
    required Map<String, dynamic> payload,
  });
  Stream<RemoteSession> watchSession(String sessionId);
  Stream<List<WebRtcSignal>> watchSignals(String sessionId);
  Stream<List<RemoteSession>> watchFamilySessions(String familyId);
}

/// Persistent Audio and Video remote-assistance consent contract.
///
/// Parent callers only invoke [fetchForDevice] (read-only); only the authenticated
/// Child account may mutate consent via [setModalityConsent].
abstract class RemoteConsentRepository {
  Future<DeviceRemoteConsents> fetchForDevice(String deviceId);
  Future<DeviceRemoteConsents> setModalityConsent({
    required String deviceId,
    required SessionKind kind,
    required bool enabled,
  });
}

abstract class AuditRepository {
  Future<List<AuditLogEntry>> fetchAuditLogs({
    required String familyId,
    int limit = 200,
  });
  Future<void> updateRetention({
    required String familyId,
    required int locationDays,
    required int usageDays,
  });
  Future<int> purgeOldData({
    required String familyId,
    required int olderThanDays,
  });
}
