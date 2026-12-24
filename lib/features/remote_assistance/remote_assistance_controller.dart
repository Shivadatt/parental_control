import 'package:get/get.dart';

import '../../core/errors/app_exception.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/device.dart';
import '../../data/models/remote_consent.dart';
import '../../data/models/remote_session.dart';
import '../../data/repositories/repository_contracts.dart';
import '../../data/services/session_service.dart';

class RemoteAssistanceController extends GetxController {
  RemoteAssistanceController({
    required this._remoteSessionRepository,
    required this._session,
    required this.deviceId,
    RemoteConsentRepository? remoteConsentRepository,
    DeviceRepository? deviceRepository,
  }) : _remoteConsentRepository =
           remoteConsentRepository ??
           (Get.isRegistered<RemoteConsentRepository>()
               ? Get.find<RemoteConsentRepository>()
               : null),
       _deviceRepository =
           deviceRepository ??
           (Get.isRegistered<DeviceRepository>()
               ? Get.find<DeviceRepository>()
               : null);

  final RemoteSessionRepository _remoteSessionRepository;
  final RemoteConsentRepository? _remoteConsentRepository;
  final DeviceRepository? _deviceRepository;
  final SessionService _session;
  final String deviceId;

  final RxList<RemoteSession> sessions = <RemoteSession>[].obs;
  final RxBool isLoading = true.obs;
  final RxBool isRefreshing = false.obs;
  final Rxn<SessionKind> requestingKind = Rxn<SessionKind>();
  final Rxn<AppException> error = Rxn<AppException>();
  final Rxn<AppException> actionError = Rxn<AppException>();
  final Rxn<Device> targetDevice = Rxn<Device>();
  final Rx<DeviceRemoteConsents> childConsents =
      DeviceRemoteConsents.unconfigured().obs;
  final Rxn<AppException> consentError = Rxn<AppException>();

  static const Duration telemetryStaleThreshold = Duration(minutes: 3);

  bool get audioAllowedByChild => childConsents.value.audioConsented;
  bool get videoAllowedByChild => childConsents.value.videoConsented;

  String consentStatusLabel(SessionKind kind) =>
      childConsents.value.statusLabel(kind);

  RemoteSession? get openSessionForDevice {
    for (final entry in sessions) {
      if (entry.deviceId == deviceId &&
          entry.status.isOpen &&
          !entry.isExpired) {
        return entry;
      }
    }
    return null;
  }

  bool get hasStaleOrUnavailableTelemetry {
    final dev = targetDevice.value;
    if (dev == null || dev.lastSeenAt == null) return true;
    return DateTime.now().difference(dev.lastSeenAt!) > telemetryStaleThreshold;
  }

  bool hasExplicitPermissionDenial(SessionKind kind) {
    final dev = targetDevice.value;
    if (dev == null) return false;
    if (dev.microphoneGranted == false || dev.notificationsGranted == false) {
      return true;
    }
    if (kind == SessionKind.video && dev.cameraGranted == false) {
      return true;
    }
    return false;
  }

  bool hasMissingPermissionTelemetry(SessionKind kind) {
    final dev = targetDevice.value;
    if (dev == null || dev.lastSeenAt == null) return true;
    if (dev.microphoneGranted == null || dev.notificationsGranted == null) {
      return true;
    }
    if (kind == SessionKind.video && dev.cameraGranted == null) {
      return true;
    }
    return false;
  }

  String? get telemetryWarningLabel {
    final dev = targetDevice.value;
    if (dev == null || dev.lastSeenAt == null) {
      return 'Child OS permission telemetry is unavailable. Permissions are '
          'verified on the child phone before capture starts.';
    }
    if (dev.syncHealth == DeviceSyncHealth.offline) {
      return 'Device unreachable (${dev.lastSeenAgeLabel}). The child app may '
          'be closed, offline, or frozen by battery optimization.';
    }
    if (dev.syncHealth == DeviceSyncHealth.stalled ||
        hasStaleOrUnavailableTelemetry ||
        hasMissingPermissionTelemetry(SessionKind.video)) {
      return 'Heartbeat stale (${dev.lastSeenAgeLabel}). The child phone may '
          'not respond until the app is opened or connectivity returns.';
    }
    return null;
  }

  String? initiationBlockReason(SessionKind kind) {
    if (isRequesting) {
      return 'An assistance request is already in progress.';
    }
    if (!childConsents.value.isServerConfirmed) {
      return 'Child consent state is unavailable on the server.';
    }
    final allowed =
        kind == SessionKind.audio ? audioAllowedByChild : videoAllowedByChild;
    if (!allowed) {
      return 'Child has ${kind.label.toLowerCase()} consent turned off.';
    }
    final dev = targetDevice.value;
    if (dev != null) {
      if (dev.microphoneGranted == false) {
        return 'Microphone permission is denied on the child phone.';
      }
      if (dev.notificationsGranted == false) {
        return 'Notification permission is denied on the child phone.';
      }
      if (kind == SessionKind.video && dev.cameraGranted == false) {
        return 'Camera permission is denied on the child phone.';
      }
    }
    final open = openSessionForDevice;
    if (open != null) {
      return 'An open ${open.kind.label.toLowerCase()} session already exists.';
    }
    return null;
  }

  bool canRequestKind(SessionKind kind) => initiationBlockReason(kind) == null;

  String get telemetryFreshnessLabel {
    final dev = targetDevice.value;
    if (dev == null || dev.lastSeenAt == null) {
      return 'No device telemetry yet';
    }
    if (hasStaleOrUnavailableTelemetry) {
      return 'Stale (${dev.lastSeenAgeLabel})';
    }
    final ageLabel = dev.lastSeenAgeLabel;
    if (ageLabel.startsWith('synced ')) {
      return 'Synced ${ageLabel.substring('synced '.length)}';
    }
    return ageLabel;
  }

  String get familyId => _session.activeFamily.value?.id ?? '';
  bool get hasDevice => deviceId.isNotEmpty;
  bool get hasFamily => familyId.isNotEmpty;
  bool get isRequesting => requestingKind.value != null;

  @override
  void onInit() {
    super.onInit();
    load();
  }

  Future<void> load({bool refresh = false}) async {
    if (!hasFamily || !hasDevice) {
      isLoading.value = false;
      isRefreshing.value = false;
      error.value = const AppException(
        AppErrorCodes.validation,
        'Open this screen from a device in your family to request assistance.',
      );
      return;
    }
    if (refresh) {
      isRefreshing.value = true;
    } else {
      isLoading.value = true;
    }
    error.value = null;
    try {
      final rows = await _remoteSessionRepository.fetchForFamily(familyId);
      sessions.assignAll(rows);
      await _loadReadOnlyConsentAndDevice();
    } catch (caught) {
      error.value = AppException.from(caught);
    } finally {
      if (refresh) {
        isRefreshing.value = false;
      } else {
        isLoading.value = false;
      }
    }
  }

  Future<void> _loadReadOnlyConsentAndDevice() async {
    final devRepo = _deviceRepository;
    if (devRepo != null) {
      try {
        targetDevice.value = await devRepo.fetchDevice(deviceId);
      } catch (_) {
        // Keep last loaded device snapshot; never fabricate telemetry.
      }
    }
    final consentRepo = _remoteConsentRepository;
    if (consentRepo == null) {
      childConsents.value = DeviceRemoteConsents.error(
        message: 'Consent visibility service is unavailable.',
        deviceId: deviceId,
      );
      consentError.value = null;
      return;
    }
    try {
      final loaded = await consentRepo.fetchForDevice(deviceId);
      childConsents.value = loaded;
      consentError.value = loaded.error == null
          ? null
          : AppException('consent_error', loaded.error!);
    } catch (caught) {
      final failure = AppException.from(caught);
      childConsents.value = DeviceRemoteConsents.error(
        message: failure.message,
        deviceId: deviceId,
      );
      consentError.value = failure;
    }
  }

  Future<RemoteSession?> requestSession(SessionKind kind) async {
    actionError.value = null;
    final blockReason = initiationBlockReason(kind);
    if (blockReason != null) {
      actionError.value = AppException(AppErrorCodes.validation, blockReason);
      return null;
    }
    requestingKind.value = kind;
    try {
      final created = await _remoteSessionRepository.request(
        deviceId: deviceId,
        kind: kind,
      );
      sessions.removeWhere((session) => session.id == created.id);
      sessions.insert(0, created);
      return created;
    } catch (caught) {
      actionError.value = AppException.from(caught);
      return null;
    } finally {
      requestingKind.value = null;
    }
  }

  /// Client-side display helpers only: never mutates server state.
  String statusLabel(RemoteSession session) {
    if (session.status == RemoteSessionStatus.requested && session.isExpired) {
      return 'Request expired';
    }
    if (session.status == RemoteSessionStatus.accepted &&
        session.isAcceptedTimedOut) {
      return 'Timed out';
    }
    return session.status.label;
  }

  /// Lifetime wording for the list.
  String expiryLabel(RemoteSession session) {
    if (session.status == RemoteSessionStatus.requested) {
      final deadline = session.expiresAt;
      if (session.isExpired || deadline == null) return 'Expired';
      return relativeTime(deadline);
    }
    if (session.status == RemoteSessionStatus.accepted) {
      if (session.isAcceptedTimedOut) return 'Timed out (2 min)';
      final deadline = session.acceptedDeadline;
      if (deadline == null) return '2 min start window';
      return 'Start window ${relativeTime(deadline)}';
    }
    if (session.status == RemoteSessionStatus.active) {
      return 'Until you end it';
    }
    return '—';
  }
}
