import 'dart:async';
import 'dart:convert';

import 'package:get/get.dart';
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
import 'package:parent_control/features/child/services/child_preferences.dart';

/// Shows this child's stable Child ID, answers guardian pairing requests and
/// registers this Android phone.
///
/// The Child ID is a stable identifier assigned by the server. Knowing it only
/// lets a guardian open a pairing request; nothing is linked and no data is
/// shared until the child approves on this device. Device registration only
/// happens after the server confirms the child membership.
class ChildEnrollmentController extends GetxController {
  ChildEnrollmentController({
    required FamilyRepository familyRepository,
    required PairingRepository pairingRepository,
    required DeviceRepository deviceRepository,
    required this._session,
    required this._settings,
    required this._connectivity,
    required this._deviceAdmin,
    RemoteConsentRepository? remoteConsentRepository,
    ChildPreferences? preferences,
  }) : _families = familyRepository,
       _pairing = pairingRepository,
       _devices = deviceRepository,
       _remoteConsents =
           remoteConsentRepository ??
           (Get.isRegistered<RemoteConsentRepository>()
               ? Get.find<RemoteConsentRepository>()
               : null),
       _preferences = preferences ?? ChildPreferences();

  final FamilyRepository _families;
  final PairingRepository _pairing;
  final DeviceRepository _devices;
  final RemoteConsentRepository? _remoteConsents;
  final SessionService _session;
  final LocalSettingsService _settings;
  final ConnectivityService _connectivity;
  final DeviceAdminService _deviceAdmin;
  final ChildPreferences _preferences;

  static const Duration pollInterval = Duration(seconds: 15);

  final RxBool isLoading = true.obs;
  final RxBool isCheckingRequests = false.obs;
  final RxBool isResponding = false.obs;
  final RxBool isRegistering = false.obs;
  final Rxn<AppException> error = Rxn<AppException>();
  final Rxn<AppException> actionError = Rxn<AppException>();
  final RxnString actionMessage = RxnString();
  final Rxn<ChildContactId> contactId = Rxn<ChildContactId>();
  final RxBool isLoadingContactId = false.obs;
  final Rxn<AppException> contactError = Rxn<AppException>();
  final RxList<PairingRequest> pendingRequests = <PairingRequest>[].obs;
  final Rxn<Family> family = Rxn<Family>();
  final Rxn<Device> device = Rxn<Device>();
  final Rxn<DeviceCapabilities> capabilities = Rxn<DeviceCapabilities>();
  final RxString displayName = 'This Android phone'.obs;
  final Rxn<DateTime> lastCheckedAt = Rxn<DateTime>();
  final Rx<DeviceRemoteConsents> consents =
      DeviceRemoteConsents.unconfigured().obs;
  final RxBool isLoadingConsents = false.obs;
  final RxBool isSavingAudioConsent = false.obs;
  final RxBool isSavingVideoConsent = false.obs;
  final Rxn<AppException> consentError = Rxn<AppException>();
  final RxBool consentSetupDismissed = false.obs;

  Timer? _pollTimer;
  String? _contactIdUserId;

  bool get isOnline => _connectivity.isOnline.value;
  bool get isLinked => family.value != null;
  bool get hasDevice => device.value != null;
  bool get isReady => isLinked && hasDevice;
  bool get needsDeviceRegistration => isLinked && !hasDevice;
  bool get isNativeAvailable => _deviceAdmin.isAvailable;

  @override
  void onInit() {
    super.onInit();
    _pollTimer = Timer.periodic(pollInterval, (_) {
      if (_connectivity.isOnline.value && !isLoading.value) {
        unawaited(checkRequests(silent: true));
      }
    });
    unawaited(load());
  }

  Future<void> load({bool showLoading = true}) async {
    if (!showLoading && isLoading.value) return;
    if (showLoading) isLoading.value = true;
    error.value = null;
    await _restoreCachedContactId();
    if (!_connectivity.isOnline.value) {
      error.value = AppException.network();
      isLoading.value = false;
      return;
    }
    try {
      final membership = await _families.fetchMyMembership();
      if (membership != null &&
          membership.isActive &&
          membership.role == FamilyMemberRole.child) {
        final loadedFamily = await _families.fetchFamily(membership.familyId);
        family.value = loadedFamily;
        if (loadedFamily != null) {
          _session.setActiveFamily(loadedFamily);
          await _settings.setActiveFamilyId(loadedFamily.id);
        }
      } else {
        family.value = null;
      }
      final loadedDevice = await _devices.fetchMyDevice();
      device.value = loadedDevice;
      _session.setActiveDevice(loadedDevice);
      capabilities.value = await _readCapabilities();
      final suggested = loadedDevice?.displayName.trim() ?? '';
      if (suggested.isNotEmpty) {
        displayName.value = suggested;
      } else {
        final label = capabilities.value?.deviceLabel ?? '';
        if (label.trim().isNotEmpty) displayName.value = label.trim();
      }
      await _loadPending();
      unawaited(refreshContactId(silent: contactId.value != null));
      if (loadedDevice != null) {
        await _loadConsentSetupState(loadedDevice.id);
      } else {
        consents.value = DeviceRemoteConsents.unconfigured();
        consentError.value = null;
      }
      lastCheckedAt.value = DateTime.now();
    } catch (caught) {
      error.value = AppException.from(caught);
    } finally {
      isLoading.value = false;
    }
  }

  Future<DeviceCapabilities> _readCapabilities() async {
    try {
      return await _deviceAdmin.getCapabilities();
    } catch (_) {
      return DeviceCapabilities.empty();
    }
  }

  Future<void> _loadPending() async {
    pendingRequests.assignAll(await _pairing.fetchPendingForChild());
  }

  Future<void> refreshContactId({bool silent = false}) async {
    if (isLoadingContactId.value) return;
    final userId = _session.userId.value;
    if (userId.isEmpty) return;
    contactError.value = null;
    if (!_connectivity.isOnline.value) {
      if (!silent) contactError.value = AppException.network();
      return;
    }
    isLoadingContactId.value = true;
    try {
      final contact = await _pairing.fetchChildContactId();
      contactId.value = contact;
      _contactIdUserId = userId;
      await _settings.setCachedChildContactId(
        userId,
        jsonEncode({
          'contact_id': contact.id,
          'contact_id_canonical': contact.canonicalId,
          'qr_payload': contact.qrPayload,
          'created_at': contact.assignedAt?.toUtc().toIso8601String(),
        }),
      );
    } catch (caught) {
      final failure = AppException.from(caught);
      contactError.value = failure;
      if (failure.isAuth ||
          failure.code == AppErrorCodes.forbidden ||
          failure.code == AppErrorCodes.notFound) {
        await _settings.clearCachedChildContactId(userId);
        contactId.value = null;
      }
    } finally {
      isLoadingContactId.value = false;
    }
  }

  Future<void> _restoreCachedContactId() async {
    final userId = _session.userId.value;
    if (userId != _contactIdUserId) {
      contactId.value = null;
      contactError.value = null;
      _contactIdUserId = userId;
    }
    if (userId.isEmpty) {
      contactId.value = null;
      return;
    }
    final cached = _settings.cachedChildContactId(userId);
    if (cached == null || cached.isEmpty) return;
    try {
      final decoded = jsonDecode(cached);
      if (decoded is Map<String, dynamic>) {
        final contact = ChildContactId.fromJson(decoded);
        if (contact.isUsable) {
          contactId.value = contact;
          return;
        }
      }
      await _settings.clearCachedChildContactId(userId);
    } catch (_) {
      await _settings.clearCachedChildContactId(userId);
    }
  }

  Future<void> checkRequests({bool silent = false}) async {
    if (isCheckingRequests.value) return;
    if (!_connectivity.isOnline.value) {
      if (!silent) actionError.value = AppException.network();
      return;
    }
    if (!silent) {
      actionError.value = null;
      actionMessage.value = null;
    }
    isCheckingRequests.value = true;
    try {
      await _loadPending().timeout(const Duration(seconds: 12));
      lastCheckedAt.value = DateTime.now();
      if (!isLinked &&
          pendingRequests.isNotEmpty &&
          silent &&
          actionMessage.value == null) {
        actionMessage.value =
            'A guardian is waiting for approval. Review the request below.';
      } else if (!silent) {
        actionMessage.value = pendingRequests.isEmpty
            ? 'No pending guardian requests found.'
            : 'Found ${pendingRequests.length} pending guardian '
                'request${pendingRequests.length == 1 ? '' : 's'} below.';
      }
    } on TimeoutException {
      if (!silent) {
        actionError.value = const AppException(
          AppErrorCodes.network,
          'Checking for requests timed out. Please try again.',
        );
      }
    } catch (caught) {
      if (!silent) actionError.value = AppException.from(caught);
    } finally {
      isCheckingRequests.value = false;
    }
  }

  Future<bool> respondTo(PairingRequest request, {required bool approve}) async {
    if (isResponding.value) return false;
    actionError.value = null;
    actionMessage.value = null;
    if (!request.isPending) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'This request has already been answered or has expired.',
      );
      return false;
    }
    if (!_connectivity.isOnline.value) {
      actionError.value = AppException.network();
      return false;
    }
    isResponding.value = true;
    try {
      await _pairing.respond(requestId: request.id, approve: approve);
      actionMessage.value = approve
          ? 'Family linked. Finish registering this phone below.'
          : 'Request declined. No family was linked.';
      await load(showLoading: false);
      return true;
    } catch (caught) {
      actionError.value = AppException.from(caught);
      return false;
    } finally {
      isResponding.value = false;
    }
  }

  Future<bool> registerDevice() async {
    if (isRegistering.value) return false;
    actionError.value = null;
    actionMessage.value = null;
    final currentFamily = family.value;
    if (currentFamily == null) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'Link a family before registering this phone.',
      );
      return false;
    }
    if (device.value != null) {
      actionMessage.value = 'This phone is already registered.';
      return true;
    }
    final name = displayName.value.trim();
    if (name.isEmpty) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'Enter a name for this phone.',
      );
      return false;
    }
    if (!_deviceAdmin.isAvailable) {
      actionError.value = const AppException(
        AppErrorCodes.unsupported,
        'Device registration is available only in the Android app.',
      );
      return false;
    }
    if (!_connectivity.isOnline.value) {
      actionError.value = AppException.network();
      return false;
    }
    isRegistering.value = true;
    try {
      capabilities.value = await _readCapabilities();
      final identity = await _deviceAdmin.getIdentity();
      final registered = await _devices.registerDevice(
        familyId: currentFamily.id,
        identity: identity,
        displayName: name,
        androidVersion: capabilities.value?.androidVersion,
        appVersion: capabilities.value?.appVersion,
      );
      device.value = registered;
      _session.setActiveDevice(registered);
      _session.setDeviceIdentity(
        identity.copyWith(serverDeviceId: registered.id),
      );
      await _loadConsentSetupState(registered.id);
      actionMessage.value =
          'This phone is registered. Open My phone to review rules, '
          'permissions and requests.';
      return true;
    } catch (caught) {
      actionError.value = AppException.from(caught);
      return false;
    } finally {
      isRegistering.value = false;
    }
  }

  void clearNotices() {
    actionError.value = null;
    actionMessage.value = null;
    consentError.value = null;
  }

  Future<void> _loadConsentSetupState(String deviceId) async {
    try {
      consentSetupDismissed.value =
          await _preferences.hasDismissedConsentSetup();
    } catch (_) {
      consentSetupDismissed.value = false;
    }
    await loadConsents(deviceId: deviceId);
  }

  Future<void> loadConsents({String? deviceId}) async {
    final targetId = deviceId ?? device.value?.id;
    if (targetId == null || targetId.isEmpty) {
      consents.value = DeviceRemoteConsents.unconfigured();
      return;
    }
    final repo = _remoteConsents;
    if (repo == null) {
      consents.value = DeviceRemoteConsents.error(
        message: 'Consent service is unavailable; both modalities remain off.',
        deviceId: targetId,
      );
      return;
    }
    isLoadingConsents.value = true;
    try {
      consents.value = await repo.fetchForDevice(targetId);
      consentError.value = consents.value.error == null
          ? null
          : AppException('consent_error', consents.value.error!);
    } catch (caught) {
      final failure = AppException.from(caught);
      consents.value = DeviceRemoteConsents.error(
        message: failure.message,
        deviceId: targetId,
      );
      consentError.value = failure;
    } finally {
      isLoadingConsents.value = false;
    }
  }

  /// Saves independent persistent [kind] consent after verifying OS preflight
  /// for that modality only. Fails closed on backend or permission errors.
  Future<bool> setModalityConsent({
    required SessionKind kind,
    required bool enabled,
  }) async {
    final busy = kind == SessionKind.audio
        ? isSavingAudioConsent
        : isSavingVideoConsent;
    if (busy.value) return false;
    consentError.value = null;
    final targetDevice = device.value;
    if (targetDevice == null) {
      consentError.value = const AppException(
        AppErrorCodes.validation,
        'Register this phone before changing assistance consent.',
      );
      return false;
    }
    final repo = _remoteConsents;
    if (repo == null) {
      consentError.value = const AppException(
        AppErrorCodes.unsupported,
        'Assistance consent service is not configured yet. Both options stay off.',
      );
      return false;
    }
    busy.value = true;
    try {
      if (enabled) {
        if (_deviceAdmin.isAvailable && _connectivity.isOnline.value) {
          await _deviceAdmin.requestPermissions(
            microphone: true,
            camera: kind == SessionKind.video,
            notifications: true,
          );
          capabilities.value = await _readCapabilities();
        }
        final caps = capabilities.value ?? DeviceCapabilities.empty();
        var notificationsEnabled = caps.notificationsGranted;
        if (notificationsEnabled && _deviceAdmin.isAvailable) {
          try {
            notificationsEnabled = await _deviceAdmin.areNotificationsGranted();
          } catch (_) {
            // Keep capabilities fallback if channel method unsupported.
          }
        }
        final preflight = evaluateModalityConsentPreflight(
          kind: kind,
          isEnrolled: isReady,
          isOnline: _connectivity.isOnline.value,
          nativeAvailable: _deviceAdmin.isAvailable,
          microphoneGranted: caps.microphoneGranted,
          cameraGranted: caps.cameraGranted,
          notificationsEnabled: notificationsEnabled,
        );
        if (!preflight.isAllowed) {
          consentError.value = AppException(
            preflight.errorCode!,
            preflight.errorMessage!,
          );
          return false;
        }
      } else if (!_connectivity.isOnline.value) {
        consentError.value = AppException.network();
        return false;
      }

      consents.value = await repo.setModalityConsent(
        deviceId: targetDevice.id,
        kind: kind,
        enabled: enabled,
      );
      if (consents.value.error != null) {
        consentError.value = AppException(
          'consent_error',
          consents.value.error!,
        );
        return false;
      }
      return true;
    } catch (caught) {
      consentError.value = AppException.from(caught);
      return false;
    } finally {
      busy.value = false;
    }
  }

  Future<void> skipConsentSetup() async {
    consentSetupDismissed.value = true;
    try {
      await _preferences.setConsentSetupDismissed(true);
    } catch (_) {
      // Non-authoritative UI flag only.
    }
  }

  @override
  void onClose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    super.onClose();
  }
}
