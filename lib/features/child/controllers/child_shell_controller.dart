import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/config/env.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/child/models/child_enforcement.dart';
import 'package:parent_control/features/child/services/child_preferences.dart';
import 'package:parent_control/features/remote_assistance/remote_session_controller.dart';
import 'package:parent_control/features/remote_assistance/remote_session_registry.dart';

/// Outcome of attempting to confirm a child-initiated stop on the server.
enum _ChildStopServerOutcome { confirmedTerminal, parentOnlyPolicy, retryLater }

/// Drives the child shell: linked family, this device's registration, the
/// latest downloaded policy and the visible background services.
///
/// Server rows and native DevicePolicyManager results are shown separately; a
/// configured rule is never described as enforced until Android confirms it.
class ChildShellController extends GetxController {
  ChildShellController({
    required this._familyRepository,
    required this._pairingRepository,
    required this._deviceRepository,
    required this._remoteSessionRepository,
    required this._policyRepository,
    required this._authRepository,
    required this._session,
    required this._localSettings,
    required this._connectivity,
    required this._deviceAdmin,
    required this._preferences,
    RemoteConsentRepository? remoteConsentRepository,
    Future<bool> Function(String sessionId)? childStopSharingHandler,
    Future<void> Function(RemoteSession session)? foregroundSessionStartHandler,
    this.linkedPollInterval = const Duration(seconds: 20),
  }) : _remoteConsentRepository =
           remoteConsentRepository ??
           (Get.isRegistered<RemoteConsentRepository>()
               ? Get.find<RemoteConsentRepository>()
               : null),
       // ignore: prefer_initializing_formals
       _childStopSharingHandler = childStopSharingHandler,
       // ignore: prefer_initializing_formals
       _foregroundSessionStartHandler = foregroundSessionStartHandler;

  final FamilyRepository _familyRepository;
  final PairingRepository _pairingRepository;
  final DeviceRepository _deviceRepository;
  final RemoteSessionRepository _remoteSessionRepository;
  final RemoteConsentRepository? _remoteConsentRepository;
  final Future<bool> Function(String sessionId)? _childStopSharingHandler;
  final Future<void> Function(RemoteSession session)?
  _foregroundSessionStartHandler;
  final PolicyRepository _policyRepository;
  final AuthRepository _authRepository;
  final SessionService _session;
  final LocalSettingsService _localSettings;
  final ConnectivityService _connectivity;
  final DeviceAdminService _deviceAdmin;
  final ChildPreferences _preferences;

  /// `null` disables the linked-state poll (used by controller tests).
  final Duration? linkedPollInterval;

  final RxBool isLoading = true.obs;
  final RxBool isRefreshing = false.obs;
  final Rxn<AppException> error = Rxn<AppException>();
  final Rxn<AppException> actionError = Rxn<AppException>();
  final RxnString actionMessage = RxnString();
  final RxnString syncWarning = RxnString();
  final RxnString locationWarning = RxnString();
  final Rxn<Family> family = Rxn<Family>();
  final Rxn<Device> device = Rxn<Device>();
  final Rxn<DevicePolicy> policy = Rxn<DevicePolicy>();
  final Rxn<AppException> policyError = Rxn<AppException>();
  final Rxn<DeviceCapabilities> capabilities = Rxn<DeviceCapabilities>();
  final Rxn<GuardianServiceStatus> guardian = Rxn<GuardianServiceStatus>();
  final RxList<PairingRequest> pendingPairings = <PairingRequest>[].obs;

  /// The newest accepted/active assistance session for this phone, or null.
  ///
  /// The session list carries server state only: it never claims that media is
  /// connected. The live session controller owns capture.
  final Rxn<RemoteSession> activeSession = Rxn<RemoteSession>();
  final RxBool isStoppingActiveSession = false.obs;
  static const int tabCount = 4;
  final RxInt tabIndex = 0.obs;
  final Rxn<AppException> pendingError = Rxn<AppException>();
  final RxBool locationSharingEnabled = false.obs;
  final RxBool isStartingGuardian = false.obs;
  final RxBool isUpdatingLocation = false.obs;
  final RxBool isUnlinking = false.obs;
  final RxBool isSigningOut = false.obs;
  final RxBool isVerifyingEnforcement = false.obs;
  final Rxn<AppException> verificationError = Rxn<AppException>();
  final Rxn<AppException> backgroundError = Rxn<AppException>();
  final RxnString backgroundMessage = RxnString();
  final RxList<ChildEnforcedApp> verifiedApps = <ChildEnforcedApp>[].obs;
  final Rxn<DateTime> lastLoadedAt = Rxn<DateTime>();
  final Rx<DeviceRemoteConsents> remoteConsents =
      DeviceRemoteConsents.unconfigured().obs;
  final Rxn<AppException> consentError = Rxn<AppException>();
  final RxBool isUpdatingAudioConsent = false.obs;
  final RxBool isUpdatingVideoConsent = false.obs;
  final RxnString pendingChildStopSessionId = RxnString();

  StreamSubscription<Map<String, dynamic>>? _eventSubscription;
  StreamSubscription<List<RemoteSession>>? _familySessionsSubscription;
  Timer? _linkedPollTimer;
  final Set<String> _handledAssistanceEventKeys = <String>{};
  final Set<String> _childStoppedSessionIds = <String>{};
  final Set<String> _terminalSessionIds = <String>{};
  final Set<String> _autoStartedSessionIds = <String>{};
  int _highestNativeGeneration = 0;
  Future<void>? _childStopInFlight;
  bool _syncConfigured = false;
  bool _verificationRan = false;
  bool _loadInFlight = false;
  bool _activeSessionInFlight = false;
  bool _pendingRequestsInFlight = false;
  bool _deviceRowInFlight = false;

  bool get isEnrolled => family.value != null && device.value != null;
  bool get hasActiveSession => activeSession.value != null;
  bool get hasFamily => family.value != null;
  bool get hasDevice => device.value != null;
  bool get needsEnrollment => family.value == null;
  bool get isOnline => _connectivity.isOnline.value;
  bool get isManaged => capabilities.value?.isFullyManaged ?? false;
  bool get canVerifySuspension => isManaged;
  bool get guardianRunning => guardian.value?.running ?? false;
  int get pendingCount => pendingPairings.length;

  String get displayName => _session.displayName;
  String get email => _session.email.value;
  String get familyName => family.value?.name ?? 'No family linked';
  String get deviceName => device.value?.displayName ?? 'This Android device';

  String get guardianStatusLabel {
    if (!_deviceAdmin.isAvailable) return 'Unavailable on this platform';
    if (guardianRunning) return 'Running with a visible notification';
    final lastError = guardian.value?.lastError;
    if (lastError != null && lastError.trim().isNotEmpty) {
      return 'Not running — $lastError';
    }
    return 'Not running';
  }

  String get enforcementLabel {
    final caps = capabilities.value;
    if (caps == null) return 'Checking this phone…';
    if (!caps.available) return 'Unavailable on this platform';
    if (caps.isDeviceOwner) return 'Managed by Device Owner';
    if (caps.isAdminActive) {
      return 'Device admin only — app blocking is not available';
    }
    return 'Not managed — app blocking is not available';
  }

  String get lastLoadedLabel {
    final value = lastLoadedAt.value;
    if (value == null) return 'Not loaded yet';
    return 'Updated ${value.toLocal()}';
  }

  bool get showPendingWarning =>
      pendingError.value != null || pendingPairings.isNotEmpty;

  void selectTab(int index) {
    if (index < 0 || index >= tabCount) return;
    tabIndex.value = index;
  }

  @override
  void onInit() {
    super.onInit();
    _listenToNativeEvents();
    unawaited(load());
  }

  Future<void> load({bool showLoading = true}) async {
    if (_loadInFlight) return;
    _loadInFlight = true;
    final firstLoad = lastLoadedAt.value == null;
    if (showLoading && firstLoad) {
      isLoading.value = true;
    } else {
      isRefreshing.value = true;
    }
    error.value = null;
    try {
      if (!_connectivity.isOnline.value) {
        if (firstLoad) {
          error.value = AppException.network();
        } else {
          actionError.value = AppException.network();
        }
        return;
      }
      await _loadMembershipAndDevice();
      await reconcileAssistanceLifecycle();
      await _loadPendingRequests();
      await _loadActiveSession();
      _ensureFamilySessionWatch();
      _syncLinkedPollTimer();
      await _loadLocationPreference();
      lastLoadedAt.value = DateTime.now();
    } catch (caught) {
      final mapped = AppException.from(caught);
      if (firstLoad || (family.value == null && device.value == null)) {
        error.value = mapped;
      } else {
        actionError.value = mapped;
      }
    } finally {
      _loadInFlight = false;
      isLoading.value = false;
      isRefreshing.value = false;
    }
  }

  @override
  Future<void> refresh() => load(showLoading: false);

  Future<void> _loadMembershipAndDevice() async {
    final member = await _familyRepository.fetchMyMembership();
    if (member == null ||
        !member.isActive ||
        member.role != FamilyMemberRole.child) {
      await _clearLinkedState(stopServices: true);
      capabilities.value = await _readCapabilities();
      guardian.value = await _readGuardianStatus();
      policy.value = null;
      return;
    }
    final loadedFamily = await _familyRepository.fetchFamily(member.familyId);
    if (loadedFamily == null) {
      throw const AppException(
        AppErrorCodes.notFound,
        'Your family is no longer available to this account. Ask your guardian '
        'to link this phone again.',
      );
    }
    family.value = loadedFamily;
    _session.setActiveFamily(loadedFamily);
    await _localSettings.setActiveFamilyId(loadedFamily.id);

    final loadedDevice = await _deviceRepository.fetchMyDevice();
    if (loadedDevice != null &&
        loadedDevice.familyId.isNotEmpty &&
        loadedDevice.familyId != loadedFamily.id) {
      throw const AppException(
        AppErrorCodes.conflict,
        'This account has a device in another family. This screen will not '
        'present it as linked to the family above.',
      );
    }
    device.value = loadedDevice;
    _session.setActiveDevice(loadedDevice);
    capabilities.value = await _readCapabilities();
    guardian.value = await _readGuardianStatus();

    if (loadedDevice == null) {
      policy.value = null;
      await _stopNativeServices(clearPreference: false);
      return;
    }

    await _ensureIdentityAndSync(loadedDevice, loadedFamily);
    await _loadPolicy(loadedDevice);
    await _loadRemoteConsents(loadedDevice.id);
    guardian.value = await _readGuardianStatus();
    await _loadLocationPreference();
    await _resumeBackgroundWork();
    guardian.value = await _readGuardianStatus();
  }

  Future<void> _clearLinkedState({required bool stopServices}) async {
    family.value = null;
    device.value = null;
    policy.value = null;
    remoteConsents.value = DeviceRemoteConsents.unconfigured();
    consentError.value = null;
    pendingPairings.clear();
    activeSession.value = null;
    _stopFamilySessionWatch();
    _stopLinkedPollTimer();
    _session.setActiveFamily(null);
    _session.setActiveDevice(null);
    _session.setDeviceIdentity(null);
    try {
      await _localSettings.setActiveFamilyId(null);
    } catch (_) {
      // The server state still decides access; a stale local label is harmless.
    }
    if (stopServices) {
      await _stopNativeServices(clearPreference: true);
    }
  }

  Future<void> _stopNativeServices({
    required bool clearPreference,
    bool stopMicrophone = true,
  }) async {
    if (clearPreference) {
      locationSharingEnabled.value = false;
      try {
        await _preferences.setLocationSharingEnabled(false);
      } catch (_) {
        // The service is stopped below regardless of the preference write.
      }
    }
    if (!_deviceAdmin.isAvailable) return;
    if (stopMicrophone) {
      await _stopAssistanceServices();
    }
    try {
      await _deviceAdmin.stopLocationTracking();
    } catch (_) {
      // Reported through the service status or the next visible action.
    }
    try {
      await _deviceAdmin.stopGuardianService();
    } catch (_) {
      // Reported through the service status or the next visible action.
    }
  }

  /// Stops visible Audio and Video assistance foreground services.
  Future<void> _stopAssistanceServices({
    String? sessionId,
    SessionKind? kind,
  }) async {
    if (!_deviceAdmin.isAvailable) return;
    try {
      await _deviceAdmin.stopAssistanceService(
        sessionId: sessionId,
        kind: kind,
      );
      return;
    } catch (_) {
      // Fall back to legacy audio stop for test doubles that stub only
      // stopAudioAssistanceService.
    }
    try {
      await _deviceAdmin.stopAudioAssistanceService();
    } catch (_) {
      // Best effort: the next load reports what Android still runs.
    }
  }

  Future<void> _loadActiveSession() async {
    final currentFamily = family.value;
    final currentDevice = device.value;
    if (currentFamily == null || currentDevice == null) {
      activeSession.value = null;
      return;
    }
    if (_activeSessionInFlight) return;
    _activeSessionInFlight = true;
    try {
      final sessions = await _remoteSessionRepository.fetchForFamily(
        currentFamily.id,
        limit: 10,
      );
      await _processObservedSessions(sessions);
    } catch (_) {
      // Keep the previous value; a transient read cannot prove the session is
      // over, and it is not something the child must act on here.
    } finally {
      _activeSessionInFlight = false;
    }
  }

  void _ensureFamilySessionWatch() {
    final currentFamily = family.value;
    final currentDevice = device.value;
    if (currentFamily == null || currentDevice == null) {
      _stopFamilySessionWatch();
      return;
    }
    if (_familySessionsSubscription != null) return;
    try {
      _familySessionsSubscription = _remoteSessionRepository
          .watchFamilySessions(currentFamily.id)
          .listen(
            (rows) => unawaited(_processObservedSessions(rows)),
            onError: (_) {
              // Polling remains the backup; realtime errors are non-fatal here.
            },
          );
    } catch (_) {
      // Keep polling active if realtime watch is unstubbed/unavailable.
    }
  }

  void _stopFamilySessionWatch() {
    unawaited(_familySessionsSubscription?.cancel());
    _familySessionsSubscription = null;
  }

  Future<void> _processObservedSessions(List<RemoteSession> sessions) async {
    final currentDevice = device.value;
    if (currentDevice == null) {
      activeSession.value = null;
      return;
    }
    final userId = _session.userId.value;
    final currentRegistry = Get.isRegistered<RemoteSessionRegistry>()
        ? Get.find<RemoteSessionRegistry>()
        : null;
    RemoteSession? newest;
    for (final entry in sessions) {
      if (entry.deviceId != currentDevice.id) continue;
      if (userId.isNotEmpty && entry.childUserId != userId) continue;
      if (entry.status.isTerminal) {
        _terminalSessionIds.add(entry.id);
        if (currentRegistry != null && currentRegistry.sessionId == entry.id) {
          await _releaseSessionRegistry(sessionId: entry.id);
        }
        continue;
      }
      // Never auto-start or display legacy un-migrated `requested` sessions
      // as open child sessions (OD-AV-02.19-01).
      if (entry.status != RemoteSessionStatus.active &&
          entry.status != RemoteSessionStatus.accepted) {
        continue;
      }
      if (entry.isExpired) continue;
      if (_childStoppedSessionIds.contains(entry.id) ||
          _terminalSessionIds.contains(entry.id) ||
          pendingChildStopSessionId.value == entry.id) {
        continue;
      }
      if (newest == null ||
          _sessionStamp(entry).isAfter(_sessionStamp(newest))) {
        newest = entry;
      }
    }
    activeSession.value = newest;
    if (newest != null && newest.status == RemoteSessionStatus.accepted) {
      await _maybeAutoStartForegroundSession(newest);
    }
  }

  Future<void> _maybeAutoStartForegroundSession(RemoteSession target) async {
    if (!isEnrolled || !_connectivity.isOnline.value) return;
    if (target.status != RemoteSessionStatus.accepted || target.isExpired) {
      return;
    }
    if (_terminalSessionIds.contains(target.id) ||
        _childStoppedSessionIds.contains(target.id) ||
        pendingChildStopSessionId.value == target.id ||
        _autoStartedSessionIds.contains(target.id)) {
      return;
    }
    final consents = remoteConsents.value;
    if (!consents.isConsented(target.kind)) {
      return;
    }
    final handler = _foregroundSessionStartHandler;
    if (handler != null) {
      _autoStartedSessionIds.add(target.id);
      try {
        await handler(target);
      } catch (caught) {
        actionError.value = AppException.from(caught);
      }
      return;
    }
    if (!_deviceAdmin.isAvailable) return;
    if (!Get.isRegistered<RemoteSessionRegistry>()) return;
    final registry = Get.find<RemoteSessionRegistry>();
    if (registry.sessionId != null && registry.sessionId != target.id) {
      return;
    }
    if (registry.sessionId == target.id &&
        (registry.active?.isCaptureActive == true ||
            registry.active?.isJoining.value == true)) {
      return;
    }
    await refreshCapabilities();
    final caps = capabilities.value ?? DeviceCapabilities.empty();
    var notificationsEnabled = caps.notificationsGranted;
    if (notificationsEnabled) {
      try {
        notificationsEnabled = await _deviceAdmin.areNotificationsGranted();
      } catch (_) {}
    }
    final preflight = evaluateModalityConsentPreflight(
      kind: target.kind,
      isEnrolled: isEnrolled,
      isOnline: _connectivity.isOnline.value,
      nativeAvailable: _deviceAdmin.isAvailable,
      microphoneGranted: caps.microphoneGranted,
      cameraGranted: caps.cameraGranted,
      notificationsEnabled: notificationsEnabled,
    );
    if (!preflight.isAllowed) {
      actionError.value = AppException(
        preflight.errorCode!,
        preflight.errorMessage!,
      );
      return;
    }
    _autoStartedSessionIds.add(target.id);
    final controller = registry.acquire(
      sessionId: target.id,
      role: 'child',
      create: () => RemoteSessionController(
        remoteSessionRepository: _remoteSessionRepository,
        remoteConsentRepository: _remoteConsentRepository,
        session: _session,
        deviceAdmin: _deviceAdmin,
        sessionId: target.id,
        role: 'child',
      ),
    );
    await controller.load();
    final loaded = controller.session.value;
    if (loaded == null ||
        loaded.status.isTerminal ||
        loaded.status != RemoteSessionStatus.accepted ||
        loaded.isExpired ||
        _childStoppedSessionIds.contains(target.id)) {
      return;
    }
    await controller.join();
  }

  static DateTime _sessionStamp(RemoteSession session) =>
      session.acceptedAt ?? session.requestedAt;

  /// Refreshes this device's presence row.
  ///
  /// The shell derives "Online" from `last_seen_at`, which the guardian service
  /// only updates on its five-minute heartbeat. Without a fresh read the label
  /// ages out to "Offline" while this app is open and heartbeats are still
  /// arriving.
  Future<void> _refreshDeviceRow() async {
    if (_deviceRowInFlight) return;
    _deviceRowInFlight = true;
    try {
      final loaded = await _deviceRepository.fetchMyDevice();
      if (loaded != null &&
          loaded.id == device.value?.id &&
          loaded.isActive) {
        device.value = loaded;
        _session.setActiveDevice(loaded);
      }
    } catch (_) {
      // Presence is cosmetic; the next tick retries and the request/session
      // polls above still run.
    } finally {
      _deviceRowInFlight = false;
    }
  }

  /// Starts (or keeps) the 20-second linked-state poll only while this phone is
  /// linked, and never creates a second timer. The same tick refreshes pending
  /// pairing requests as well as the active session, so a guardian's invite
  /// reaches an already-open child app without a manual refresh.
  void _syncLinkedPollTimer() {
    if (!isEnrolled) {
      _stopLinkedPollTimer();
      return;
    }
    final interval = linkedPollInterval;
    if (interval == null) return;
    _linkedPollTimer ??= Timer.periodic(interval, (_) {
      if (!_connectivity.isOnline.value) return;
      unawaited(_loadPendingRequests());
      unawaited(_loadActiveSession());
      unawaited(_refreshDeviceRow());
    });
  }

  void _stopLinkedPollTimer() {
    _linkedPollTimer?.cancel();
    _linkedPollTimer = null;
  }

  /// Opens the live session screen for the session shown on the home card.
  /// Leaving that screen does not end the session.
  Future<void> openActiveSession() async {
    final current = activeSession.value;
    if (current == null) return;
    await Get.toNamed(
      AppRoutes.childSession,
      arguments: {'sessionId': current.id, 'role': 'child'},
    );
    await _loadActiveSession();
  }

  /// Child Stop sharing: stops local capture immediately, marks the session
  /// non-revivable locally, and respects FN-06.05 Parent-only session
  /// termination authority without treating 403 `parent_only` as a network error.
  Future<void> stopActiveSession() async {
    final current = activeSession.value;
    if (current == null || isStoppingActiveSession.value) return;
    isStoppingActiveSession.value = true;
    actionError.value = null;
    actionMessage.value = null;
    _childStoppedSessionIds.add(current.id);
    pendingChildStopSessionId.value = current.id;
    try {
      await _stopAssistanceServices(sessionId: current.id, kind: current.kind);
      await _releaseSessionRegistry(sessionId: current.id);
      final outcome = await _confirmChildStopOnServer(current.id);
      switch (outcome) {
        case _ChildStopServerOutcome.confirmedTerminal:
          _terminalSessionIds.add(current.id);
          try {
            if (_deviceAdmin.isAvailable) {
              await _deviceAdmin.acknowledgeChildStop(
                sessionId: current.id,
                generation: _highestNativeGeneration,
              );
            }
          } catch (_) {}
          if (pendingChildStopSessionId.value == current.id) {
            pendingChildStopSessionId.value = null;
          }
          activeSession.value = null;
          actionMessage.value = 'Sharing stopped. Assistance session ended.';
          break;
        case _ChildStopServerOutcome.parentOnlyPolicy:
          // FN-06.05: Parent owns ending the server session. Clear the native
          // retry marker so it does not spin forever, never mark the session
          // terminal locally, and report the actual policy outcome honestly.
          try {
            if (_deviceAdmin.isAvailable) {
              await _deviceAdmin.acknowledgeChildStop(
                sessionId: current.id,
                generation: _highestNativeGeneration,
              );
            }
          } catch (_) {}
          if (pendingChildStopSessionId.value == current.id) {
            pendingChildStopSessionId.value = null;
          }
          actionMessage.value =
              'Sharing stopped on this phone. Only your guardian can end the '
              'session.';
          break;
        case _ChildStopServerOutcome.retryLater:
          actionError.value = const AppException(
            AppErrorCodes.network,
            'Sharing stopped on this phone, but the server could not yet '
            'confirm ending the session.',
          );
          break;
      }
    } finally {
      isStoppingActiveSession.value = false;
    }
    await _loadActiveSession();
  }

  Future<void> _stopMatchingActiveModality(
    SessionKind kind, {
    required bool otherConsentEnabled,
  }) async {
    if (Get.isRegistered<RemoteSessionRegistry>()) {
      final reg = Get.find<RemoteSessionRegistry>();
      final activeCtrl = reg.active;
      final activeSessionKind = activeCtrl?.session.value?.kind;
      if (activeCtrl != null &&
          (activeSessionKind == kind ||
              activeSessionKind == SessionKind.video)) {
        await activeCtrl.revokeModalityConsent(kind);
        if (activeSessionKind == SessionKind.video &&
            otherConsentEnabled &&
            !activeCtrl.sharingStopped.value) {
          return;
        }
      }
    }
    final active = activeSession.value;
    String? matchingSessionId;
    if (active != null && active.kind == kind) {
      matchingSessionId = active.id;
    } else if (Get.isRegistered<RemoteSessionRegistry>()) {
      final reg = Get.find<RemoteSessionRegistry>();
      if (reg.active?.session.value?.kind == kind) {
        matchingSessionId = reg.sessionId;
      }
    }
    if (matchingSessionId != null) {
      await _stopAssistanceServices(sessionId: matchingSessionId, kind: kind);
      await _releaseSessionRegistry(sessionId: matchingSessionId);
      if (activeSession.value?.id == matchingSessionId) {
        activeSession.value = null;
      }
    }
  }

  /// Best effort: drops the app-scoped session controller so no capture engine
  /// outlives the link or the account.
  Future<void> _releaseSessionRegistry({String? sessionId}) async {
    if (!Get.isRegistered<RemoteSessionRegistry>()) return;
    try {
      final registry = Get.find<RemoteSessionRegistry>();
      if (sessionId != null && registry.sessionId != sessionId) return;
      await registry.releaseAll();
    } catch (_) {
      // Teardown is best effort; local services were already stopped.
    }
  }

  Future<DeviceCapabilities> _readCapabilities() async {
    try {
      return await _deviceAdmin.getCapabilities();
    } catch (_) {
      syncWarning.value =
          'Android settings could not be read on this phone. Capabilities and '
          'permission states are unknown.';
      return DeviceCapabilities.empty();
    }
  }

  Future<GuardianServiceStatus?> _readGuardianStatus() async {
    if (!_deviceAdmin.isAvailable) return null;
    try {
      return await _deviceAdmin.getGuardianServiceStatus();
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadPolicy(Device loadedDevice) async {
    try {
      policy.value = await _policyRepository.fetchLatestPolicy(loadedDevice.id);
      policyError.value = null;
      verifiedApps.clear();
      verificationError.value = null;
      _verificationRan = false;
    } catch (caught) {
      policyError.value = AppException.from(caught);
    }
  }

  Future<void> ensureVerification() async {
    if (_verificationRan || policy.value == null) return;
    _verificationRan = true;
    await verifyEnforcement();
  }

  Future<void> retryVerification() async {
    _verificationRan = true;
    await verifyEnforcement();
  }

  /// Asks Android, package by package, whether the configured blocks are
  /// actually suspended. Without Device Owner control the result stays
  /// "not verified" instead of claiming enforcement.
  Future<void> verifyEnforcement() async {
    final current = policy.value;
    if (current == null || isVerifyingEnforcement.value) return;
    isVerifyingEnforcement.value = true;
    verificationError.value = null;
    try {
      final rules = <String, AppRule>{};
      for (final rule in current.payload.appRules.where(
        (item) => item.blocked,
      )) {
        rules[rule.packageName] = rule;
      }
      for (final packageName in current.payload.blockedPackages) {
        rules.putIfAbsent(
          packageName,
          () => AppRule(
            packageName: packageName,
            label: packageName,
            blocked: true,
          ),
        );
      }
      if (rules.isEmpty) {
        verifiedApps.clear();
        return;
      }
      Map<String, String> labels = const {};
      final managed = capabilities.value?.isFullyManaged ?? false;
      if (managed) {
        try {
          final installed = await _deviceAdmin.getInstalledApps();
          labels = {for (final app in installed) app.packageName: app.label};
        } catch (_) {
          // Labels are cosmetic; the suspension check below is what matters.
        }
      }
      final results = <ChildEnforcedApp>[];
      for (final entry in rules.entries) {
        bool? suspended;
        if (managed) {
          try {
            suspended = await _deviceAdmin.isPackageSuspended(entry.key);
          } catch (_) {
            suspended = null;
          }
        }
        results.add(
          ChildEnforcedApp(
            packageName: entry.key,
            label: labels[entry.key] ?? entry.value.label,
            isScheduleRule: entry.value.windows.isNotEmpty,
            rule: entry.value,
            suspended: suspended,
          ),
        );
      }
      results.sort(
        (left, right) =>
            left.label.toLowerCase().compareTo(right.label.toLowerCase()),
      );
      verifiedApps.assignAll(results);
    } catch (caught) {
      verificationError.value = AppException.from(caught);
    } finally {
      isVerifyingEnforcement.value = false;
    }
  }

  Future<void> _ensureIdentityAndSync(
    Device loadedDevice,
    Family loadedFamily,
  ) async {
    if (!_deviceAdmin.isAvailable) {
      syncWarning.value =
          'Background protection is available only in the Android app.';
      return;
    }
    DeviceIdentity identity;
    try {
      final nativeIdentity = await _deviceAdmin.getIdentity();
      identity = nativeIdentity.copyWith(serverDeviceId: loadedDevice.id);
      _session.setDeviceIdentity(identity);
    } catch (caught) {
      syncWarning.value = AppException.from(caught).message;
      return;
    }
    final uri = Uri.tryParse(Env.supabaseUrl);
    if (!Env.isBackendConfigured ||
        uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty) {
      syncWarning.value =
          'Background sync needs an HTTPS backend URL and a publishable key '
          'compiled into this build. It is not configured here.';
      return;
    }
    try {
      final configured = await _deviceAdmin.configureBackgroundSync(
        supabaseUrl: Env.supabaseUrl,
        publishableKey: Env.supabaseAnonKey,
        deviceId: loadedDevice.id,
        deviceSecret: identity.secret,
        familyId: loadedFamily.id,
      );
      _syncConfigured = configured;
      if (!configured) {
        syncWarning.value =
            'Android could not save the background sync configuration.';
      }
    } catch (caught) {
      _syncConfigured = false;
      syncWarning.value = AppException.from(caught).message;
    }
  }

  Future<void> _resumeBackgroundWork() async {
    final caps = capabilities.value;
    if (caps == null || !caps.available) return;
    final notifications = caps.notificationsGranted;
    if (_syncConfigured) {
      if (!notifications) {
        syncWarning.value ??=
            'Notifications are blocked, so Android will not run the visible '
            'background guardian service. Allow notifications in Rules & '
            'permissions.';
      } else {
        try {
          final started = await _deviceAdmin.startGuardianService();
          if (!started) {
            syncWarning.value ??=
                'The background guardian service did not start. Android may '
                'have blocked it or the sync configuration is incomplete.';
          }
        } catch (caught) {
          syncWarning.value ??= AppException.from(caught).message;
        }
      }
    }
    if (locationSharingEnabled.value) {
      if (!caps.fineLocationGranted || !caps.notificationsGranted) {
        locationWarning.value =
            'Location sharing is on in this app, but Android location or '
            'notification permission is missing. The location service is not '
            'running.';
      } else {
        try {
          final started = await _deviceAdmin.startLocationTracking(
            intervalSeconds: 60,
          );
          if (!started) {
            locationWarning.value =
                'Android did not start the visible location service.';
          }
        } catch (caught) {
          locationWarning.value = AppException.from(caught).message;
        }
      }
    } else {
      try {
        await _deviceAdmin.stopLocationTracking();
      } catch (_) {
        // Stopping is best effort when sharing is already off.
      }
    }
  }

  Future<void> _loadPendingRequests() async {
    if (_pendingRequestsInFlight) return;
    _pendingRequestsInFlight = true;
    try {
      final requests = await _pairingRepository.fetchPendingForChild();
      pendingPairings.assignAll(
        requests.where((request) => request.isPending),
      );
      pendingError.value = null;
    } catch (caught) {
      pendingError.value = AppException.from(caught);
    } finally {
      _pendingRequestsInFlight = false;
    }
  }

  Future<void> _loadLocationPreference() async {
    try {
      locationSharingEnabled.value = await _preferences
          .locationSharingEnabled();
    } catch (_) {
      locationSharingEnabled.value = false;
      locationWarning.value =
          'The local location-sharing preference could not be read, so it is '
          'treated as off.';
    }
  }

  void _listenToNativeEvents() {
    if (!_deviceAdmin.isAvailable) return;
    _eventSubscription = _deviceAdmin.events.listen((event) {
      final type = event['type'];
      if (type == 'service_status') {
        final previous = guardian.value;
        guardian.value = GuardianServiceStatus(
          running: event['running'] == true,
          lastError: event['lastError']?.toString(),
          lastPollAt: previous?.lastPollAt,
          queuedCommands: previous?.queuedCommands ?? 0,
        );
        return;
      }
      if (type == 'command') {
        final commandType = event['commandType']?.toString();
        final status = event['status']?.toString();
        if (status == 'succeeded' &&
            (commandType == 'apply_policy' || commandType == 'sync_policy')) {
          unawaited(refreshPolicy());
        }
        return;
      }

      final parsed = AssistanceNativeEvent.tryParse(event);
      if (parsed == null) return;
      if (parsed.generation > 0 && parsed.generation < _highestNativeGeneration) {
        return;
      }
      if (parsed.generation > _highestNativeGeneration) {
        _highestNativeGeneration = parsed.generation;
      }
      final dedupeKey =
          '${parsed.type.name}:${parsed.kind.wireName}:${parsed.generation}:${parsed.sessionId ?? ''}:${parsed.reason ?? ''}';
      if (!_handledAssistanceEventKeys.add(dedupeKey)) return;

      if (parsed.type == AssistanceNativeEventType.stopped &&
          parsed.requiresServerTermination &&
          parsed.sessionId != null) {
        unawaited(_enqueueChildStopHandling(parsed));
      }
    });
  }

  Future<void> _enqueueChildStopHandling(AssistanceNativeEvent event) async {
    final prior = _childStopInFlight;
    final future = () async {
      if (prior != null) await prior;
      await _handleAppLifetimeChildStop(event);
    }();
    _childStopInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_childStopInFlight, future)) {
        _childStopInFlight = null;
      }
    }
  }

  /// App-lifetime Child Stop handler independent of route-mounted session UI.
  Future<void> _handleAppLifetimeChildStop(AssistanceNativeEvent event) async {
    final sid = event.sessionId;
    if (sid == null || sid.isEmpty) return;
    _childStoppedSessionIds.add(sid);
    pendingChildStopSessionId.value = sid;
    await _releaseSessionRegistry(sessionId: sid);
    await _stopAssistanceServices(sessionId: sid, kind: event.kind);
    await _reconcilePendingChildStop(
      sessionId: sid,
      generation: event.generation,
    );
  }

  Future<void> reconcileAssistanceLifecycle() async {
    if (!_deviceAdmin.isAvailable) return;
    AssistanceServiceStatus? status;
    try {
      status = await _deviceAdmin.getAssistanceStatus();
    } catch (_) {
      status = null;
    }
    if (status == null) return;
    if (status.hasPendingChildStop) {
      pendingChildStopSessionId.value = status.pendingChildStopSessionId;
      await _reconcilePendingChildStop(
        sessionId: status.pendingChildStopSessionId!,
        generation: status.pendingChildStopGeneration,
      );
    }
    if (!status.isRunning && Get.isRegistered<RemoteSessionRegistry>()) {
      final registry = Get.find<RemoteSessionRegistry>();
      if (registry.role == 'child' && registry.active != null) {
        await registry.releaseActive();
      }
    }
  }

  Future<_ChildStopServerOutcome> _confirmChildStopOnServer(
    String sessionId,
  ) async {
    final handler = _childStopSharingHandler;
    if (handler != null) {
      try {
        return (await handler(sessionId))
            ? _ChildStopServerOutcome.confirmedTerminal
            : _ChildStopServerOutcome.retryLater;
      } catch (_) {
        return _ChildStopServerOutcome.retryLater;
      }
    }
    bool sawParentOnlyPolicy = false;
    try {
      final stopped = await _remoteSessionRepository.childStopSharing(
        sessionId: sessionId,
      );
      if (stopped.status.isTerminal) {
        return _ChildStopServerOutcome.confirmedTerminal;
      }
    } catch (caught) {
      final failure = AppException.from(caught);
      if (failure.code == 'parent_only' ||
          failure.code == AppErrorCodes.forbidden) {
        sawParentOnlyPolicy = true;
      }
    }
    try {
      final serverRow = await _remoteSessionRepository.fetchById(sessionId);
      if (serverRow != null && serverRow.status.isTerminal) {
        return _ChildStopServerOutcome.confirmedTerminal;
      }
    } catch (_) {}
    return sawParentOnlyPolicy
        ? _ChildStopServerOutcome.parentOnlyPolicy
        : _ChildStopServerOutcome.retryLater;
  }

  Future<void> _reconcilePendingChildStop({
    required String sessionId,
    required int generation,
  }) async {
    _childStoppedSessionIds.add(sessionId);
    final outcome = await _confirmChildStopOnServer(sessionId);
    if (outcome == _ChildStopServerOutcome.retryLater) {
      // Fail closed: keep pendingChildStop intact until server confirms or lease expires.
      return;
    }
    if (outcome == _ChildStopServerOutcome.confirmedTerminal) {
      _terminalSessionIds.add(sessionId);
    }
    try {
      await _deviceAdmin.acknowledgeChildStop(
        sessionId: sessionId,
        generation: generation,
      );
    } catch (_) {
      // Best effort acknowledgement.
    }
    if (pendingChildStopSessionId.value == sessionId) {
      pendingChildStopSessionId.value = null;
    }
    await _loadActiveSession();
  }

  Future<void> refreshPolicy() async {
    final current = device.value;
    if (current == null) return;
    await _loadPolicy(current);
  }

  void clearNotices() {
    actionError.value = null;
    actionMessage.value = null;
    backgroundError.value = null;
    backgroundMessage.value = null;
  }

  Future<void> refreshCapabilities() async {
    capabilities.value = await _readCapabilities();
    guardian.value = await _readGuardianStatus();
  }

  Future<void> requestPermissions({
    bool camera = false,
    bool microphone = false,
    bool location = false,
    bool backgroundLocation = false,
    bool notifications = false,
  }) async {
    actionError.value = null;
    actionMessage.value = null;
    // Microphone access is a product feature of a linked phone: it is never
    // offered to, or granted from, an unlinked device.
    if (microphone && !isEnrolled) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'Link this phone to a parent before enabling microphone access.',
      );
      return;
    }
    if (!_deviceAdmin.isAvailable) {
      actionError.value = const AppException(
        AppErrorCodes.unsupported,
        'Android permissions can only be requested from the Android app.',
      );
      return;
    }
    try {
      await _deviceAdmin.requestPermissions(
        camera: camera,
        microphone: microphone,
        location: location,
        backgroundLocation: backgroundLocation,
        notifications: notifications,
      );
      await refreshCapabilities();
    } catch (caught) {
      actionError.value = AppException.from(caught);
    }
  }

  Future<void> openUsageAccessSettings() async {
    actionError.value = null;
    actionMessage.value = null;
    try {
      final opened = await _deviceAdmin.openUsageAccessSettings();
      if (!opened) {
        actionError.value = const AppException(
          AppErrorCodes.unsupported,
          'Android did not open the Usage Access screen on this phone.',
        );
      }
    } catch (caught) {
      actionError.value = AppException.from(caught);
    }
  }

  Future<void> openBackgroundLocationSettings() async {
    actionError.value = null;
    actionMessage.value = null;
    try {
      final opened = await _deviceAdmin.openBackgroundLocationSettings();
      if (!opened) {
        actionError.value = const AppException(
          AppErrorCodes.unsupported,
          'Android did not open the background location screen on this phone.',
        );
      }
    } catch (caught) {
      actionError.value = AppException.from(caught);
    }
  }

  Future<void> openBatteryOptimizationSettings() async {
    actionError.value = null;
    actionMessage.value = null;
    try {
      final opened = await _deviceAdmin.openBatteryOptimizationSettings();
      if (!opened) {
        actionError.value = const AppException(
          AppErrorCodes.unsupported,
          'Android did not open battery optimization settings on this phone.',
        );
      }
    } catch (caught) {
      actionError.value = AppException.from(caught);
    }
  }

  Future<void> openOemBackgroundSettings() async {
    actionError.value = null;
    actionMessage.value = null;
    try {
      final opened = await _deviceAdmin.openOemBackgroundSettings();
      if (!opened) {
        actionError.value = const AppException(
          AppErrorCodes.unsupported,
          'Android did not open background/auto-start settings on this phone.',
        );
      }
    } catch (caught) {
      actionError.value = AppException.from(caught);
    }
  }

  String get batteryOptimizationLabel {
    final ignored = capabilities.value?.batteryOptimizationIgnored;
    if (ignored == true) return 'Unrestricted';
    if (ignored == false) return 'Optimized (may freeze when closed)';
    return 'Unknown';
  }

  bool get isOemColorOsOrRealme {
    final mfr = (capabilities.value?.manufacturer ?? '').toLowerCase();
    return mfr.contains('realme') ||
        mfr.contains('oppo') ||
        mfr.contains('oneplus');
  }

  Future<void> requestDeviceAdmin() async {
    actionError.value = null;
    actionMessage.value = null;
    try {
      await _deviceAdmin.requestDeviceAdmin();
      await refreshCapabilities();
    } catch (caught) {
      actionError.value = AppException.from(caught);
    }
  }

  Future<void> _loadRemoteConsents(String deviceId) async {
    final repo = _remoteConsentRepository;
    if (repo == null) {
      remoteConsents.value = DeviceRemoteConsents.error(
        message: 'Consent service is unavailable; both options stay off.',
        deviceId: deviceId,
      );
      consentError.value = null;
      return;
    }
    try {
      final fetched = await repo.fetchForDevice(deviceId);
      remoteConsents.value = fetched;
      consentError.value = fetched.error == null
          ? null
          : AppException('consent_error', fetched.error!);
    } catch (caught) {
      final failure = AppException.from(caught);
      remoteConsents.value = DeviceRemoteConsents.error(
        message: failure.message,
        deviceId: deviceId,
      );
      consentError.value = failure;
    }
  }

  /// Updates persistent [kind] consent independently on behalf of the Child.
  ///
  int _audioConsentGeneration = 0;
  int _videoConsentGeneration = 0;

  /// Fails closed when offline, unlinked, missing required OS/notification
  /// permissions, or when the backend consent service is unavailable.
  Future<bool> setAssistanceConsent({
    required SessionKind kind,
    required bool enabled,
  }) async {
    final busy = kind == SessionKind.audio
        ? isUpdatingAudioConsent
        : isUpdatingVideoConsent;
    if (busy.value) return false;
    final generation = kind == SessionKind.audio
        ? ++_audioConsentGeneration
        : ++_videoConsentGeneration;
    actionError.value = null;
    actionMessage.value = null;
    consentError.value = null;
    final currentDevice = device.value;
    if (currentDevice == null || !isEnrolled) {
      const failure = AppException(
        AppErrorCodes.validation,
        'Link and register this phone before changing assistance consent.',
      );
      consentError.value = failure;
      actionError.value = failure;
      return false;
    }
    final repo = _remoteConsentRepository;
    if (repo == null) {
      const failure = AppException(
        AppErrorCodes.unsupported,
        'Assistance consent service is not available yet; access stays off.',
      );
      consentError.value = failure;
      actionError.value = failure;
      return false;
    }
    busy.value = true;
    try {
      if (!_connectivity.isOnline.value) {
        final offline = AppException.network();
        consentError.value = offline;
        actionError.value = offline;
        return false;
      }
      if (!enabled) {
        final otherEnabled = kind == SessionKind.audio
            ? remoteConsents.value.videoConsented
            : remoteConsents.value.audioConsented;
        await _stopMatchingActiveModality(
          kind,
          otherConsentEnabled: otherEnabled,
        );
      }
      if (enabled) {
        if (_deviceAdmin.isAvailable && _connectivity.isOnline.value) {
          await _deviceAdmin.requestPermissions(
            microphone: true,
            camera: kind == SessionKind.video,
            notifications: true,
          );
          await refreshCapabilities();
        }
        final caps = capabilities.value ?? DeviceCapabilities.empty();
        var notificationsEnabled = caps.notificationsGranted;
        if (notificationsEnabled && _deviceAdmin.isAvailable) {
          try {
            notificationsEnabled = await _deviceAdmin.areNotificationsGranted();
          } catch (_) {
            // Fall back to capabilities snapshot if method unavailable.
          }
        }
        final preflight = evaluateModalityConsentPreflight(
          kind: kind,
          isEnrolled: isEnrolled,
          isOnline: _connectivity.isOnline.value,
          nativeAvailable: _deviceAdmin.isAvailable,
          microphoneGranted: caps.microphoneGranted,
          cameraGranted: caps.cameraGranted,
          notificationsEnabled: notificationsEnabled,
        );
        if (!preflight.isAllowed) {
          final failure = AppException(
            preflight.errorCode!,
            preflight.errorMessage!,
          );
          consentError.value = failure;
          actionError.value = failure;
          return false;
        }
      }

      final updated = await repo.setModalityConsent(
        deviceId: currentDevice.id,
        kind: kind,
        enabled: enabled,
      );
      final latestGen = kind == SessionKind.audio
          ? _audioConsentGeneration
          : _videoConsentGeneration;
      if (generation != latestGen) return false;
      remoteConsents.value = updated;
      if (updated.error != null) {
        final failure = AppException('consent_error', updated.error!);
        consentError.value = failure;
        actionError.value = failure;
        return false;
      }
      actionMessage.value = enabled
          ? '${kind.label} consent turned on.'
          : '${kind.label} consent turned off.';
      return true;
    } catch (caught, stack) {
      debugPrint('setAssistanceConsent($kind, $enabled) failed: $caught\n$stack');
      final failure = AppException.from(caught);
      consentError.value = failure;
      actionError.value = failure;
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<void> retryBackgroundSync() async {
    if (isStartingGuardian.value) return;
    actionError.value = null;
    actionMessage.value = null;
    backgroundError.value = null;
    backgroundMessage.value = null;
    if (!_connectivity.isOnline.value) {
      final err = AppException.network();
      actionError.value = err;
      backgroundError.value = err;
      return;
    }
    final currentDevice = device.value;
    final currentFamily = family.value;
    if (currentDevice == null || currentFamily == null) {
      const err = AppException(
        AppErrorCodes.validation,
        'Link this phone before starting background protection.',
      );
      actionError.value = err;
      backgroundError.value = err;
      return;
    }
    if (!_deviceAdmin.isAvailable) {
      const err = AppException(
        AppErrorCodes.unsupported,
        'Background protection is available only in the Android app.',
      );
      actionError.value = err;
      backgroundError.value = err;
      return;
    }
    isStartingGuardian.value = true;
    try {
      var caps = await _readCapabilities();
      if (!caps.notificationsGranted) {
        await _deviceAdmin.requestPermissions(notifications: true);
        caps = await _readCapabilities();
      }
      capabilities.value = caps;
      if (!caps.notificationsGranted) {
        const err = AppException(
          'permission_denied',
          'Android needs notification permission for the visible background '
              'service. Allow notifications, then try again.',
        );
        actionError.value = err;
        backgroundError.value = err;
        return;
      }
      if (!_syncConfigured) {
        await _ensureIdentityAndSync(currentDevice, currentFamily);
      }
      if (!_syncConfigured) {
        final err = AppException(
          AppErrorCodes.nativeError,
          syncWarning.value ??
              'The background sync configuration is incomplete on this phone.',
        );
        actionError.value = err;
        backgroundError.value = err;
        return;
      }
      final started = await _deviceAdmin.startGuardianService();
      guardian.value = await _readGuardianStatus();
      if (!started) {
        const err = AppException(
          AppErrorCodes.nativeError,
          'Android did not start the guardian service. Check battery '
          'restrictions and notifications for this app.',
        );
        actionError.value = err;
        backgroundError.value = err;
        return;
      }
      const msg =
          'Background protection started. Android shows a persistent '
          'notification while it runs.';
      actionMessage.value = msg;
      backgroundMessage.value = msg;
    } catch (caught) {
      final err = AppException.from(caught);
      actionError.value = err;
      backgroundError.value = err;
    } finally {
      isStartingGuardian.value = false;
    }
  }

  Future<void> setLocationSharing(bool enabled) async {
    if (isUpdatingLocation.value) return;
    actionError.value = null;
    actionMessage.value = null;
    if (locationSharingEnabled.value == enabled) return;
    if (!enabled) {
      await _disableLocationSharing();
      return;
    }
    if (!_deviceAdmin.isAvailable) {
      actionError.value = const AppException(
        AppErrorCodes.unsupported,
        'Location sharing is available only in the Android app.',
      );
      return;
    }
    if (device.value == null) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'Link this phone before turning on location sharing.',
      );
      return;
    }
    isUpdatingLocation.value = true;
    try {
      await _deviceAdmin.requestPermissions(
        location: true,
        notifications: true,
      );
      final caps = await _readCapabilities();
      capabilities.value = caps;
      if (!caps.fineLocationGranted) {
        actionError.value = const AppException(
          'permission_denied',
          'Precise location permission is required. Nothing is being shared. '
              'Grant location access, then try again.',
        );
        return;
      }
      if (!caps.notificationsGranted) {
        actionError.value = const AppException(
          'permission_denied',
          'Android requires a visible notification for the location service. '
              'Allow notifications, then try again.',
        );
        return;
      }
      await _preferences.setLocationSharingEnabled(true);
      locationSharingEnabled.value = true;
      final started = await _deviceAdmin.startLocationTracking(
        intervalSeconds: 60,
      );
      if (!started) {
        await _preferences.setLocationSharingEnabled(false);
        locationSharingEnabled.value = false;
        actionError.value = const AppException(
          AppErrorCodes.nativeError,
          'Android did not start the location service, so location sharing is '
          'still off.',
        );
        return;
      }
      locationWarning.value = caps.backgroundLocationGranted
          ? null
          : 'Allow background location in Android settings if you want updates '
                'while this app is not on screen. The visible location '
                'notification stays on whenever sharing is active.';
      actionMessage.value =
          'Location sharing is on. A visible notification appears while the '
          'location service runs. You can turn it off here at any time.';
    } catch (caught) {
      actionError.value = AppException.from(caught);
    } finally {
      isUpdatingLocation.value = false;
    }
  }

  Future<void> _disableLocationSharing() async {
    isUpdatingLocation.value = true;
    try {
      if (_deviceAdmin.isAvailable) {
        final stopped = await _deviceAdmin.stopLocationTracking();
        if (!stopped) {
          actionError.value = const AppException(
            AppErrorCodes.nativeError,
            'Android did not confirm that the location service stopped, so the '
            'switch remains on.',
          );
          return;
        }
      }
      await _preferences.setLocationSharingEnabled(false);
      locationSharingEnabled.value = false;
      locationWarning.value = null;
      actionMessage.value = 'Location sharing is off.';
    } catch (caught) {
      actionError.value = AppException.from(caught);
    } finally {
      isUpdatingLocation.value = false;
    }
  }

  Future<bool> unlink() async {
    final currentFamily = family.value;
    final userId = _session.userId.value;
    if (currentFamily == null || userId.isEmpty) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'There is no linked family to remove from this account.',
      );
      return false;
    }
    if (!_connectivity.isOnline.value) {
      actionError.value = AppException.network();
      return false;
    }
    if (isUnlinking.value) return false;
    isUnlinking.value = true;
    actionError.value = null;
    actionMessage.value = null;
    try {
      // Stop capture before the link is removed. Ending the server session is
      // the server's job: unlink_child ends it with member_unlinked, and a
      // child is not authorized to end a parent's session.
      await _stopAssistanceServices();
      await _releaseSessionRegistry();
      await _pairingRepository.unlink(
        familyId: currentFamily.id,
        childUserId: userId,
      );
      await _stopNativeServices(clearPreference: true, stopMicrophone: false);
      try {
        await _deviceAdmin.clearBackgroundSync();
      } catch (_) {
        // The visible services are already stopped; this also restores tracked
        // suspensions when Android accepts the request.
      }
      _syncConfigured = false;
      try {
        await _preferences.clear();
      } catch (_) {
        // Preference cleanup is not security-relevant; services are stopped.
      }
      await _clearLinkedState(stopServices: false);
      locationSharingEnabled.value = false;
      policyError.value = null;
      guardian.value = await _readGuardianStatus();
      await _loadPendingRequests();
      lastLoadedAt.value = DateTime.now();
      actionMessage.value =
          'This phone is no longer linked. Background protection and location '
          'sharing were stopped on this device.';
      return true;
    } catch (caught) {
      actionError.value = AppException.from(caught);
      return false;
    } finally {
      isUnlinking.value = false;
    }
  }

  Future<void> signOut() async {
    if (isSigningOut.value) return;
    isSigningOut.value = true;
    actionError.value = null;
    // Stop local capture before the credentials are cleared. The server session
    // stays open (only the parent ends it); the guardian sees the media stop.
    await _stopAssistanceServices();
    await _releaseSessionRegistry();
    try {
      await _authRepository.signOut();
    } catch (caught) {
      actionError.value = AppException.from(caught);
      isSigningOut.value = false;
      return;
    }
    String? warning;
    try {
      await _stopNativeServices(clearPreference: true, stopMicrophone: false);
      if (_deviceAdmin.isAvailable) {
        await _deviceAdmin.clearBackgroundSync();
      }
    } catch (_) {
      warning = 'Some background services could not be stopped on this phone.';
    }
    _syncConfigured = false;
    try {
      await _preferences.clear();
    } catch (_) {
      warning ??= 'The local location preference could not be cleared.';
    }
    _session.clear();
    try {
      await _localSettings.clearOnSignOut();
    } catch (_) {
      warning ??= 'Some local preferences could not be cleared.';
    }
    isSigningOut.value = false;
    Get.offAllNamed(AppRoutes.roleSelection);
    if (warning != null) {
      Get.snackbar('Signed out', warning);
    }
  }

  @override
  void onClose() {
    _stopFamilySessionWatch();
    _stopLinkedPollTimer();
    unawaited(_eventSubscription?.cancel());
    _eventSubscription = null;
    super.onClose();
  }
}
