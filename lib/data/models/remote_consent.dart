import '../../core/utils/json_utils.dart';
import 'remote_session.dart';

/// Persistent consent state for a single remote-assistance modality.
///
/// Stored and queried independently for [SessionKind.audio] and
/// [SessionKind.video]. Fails closed (`isConsented == false`) whenever missing,
/// malformed, disabled, or `version <= 0`.
enum ModalityConsentStatus {
  unconfigured,
  disabled,
  enabled,
  configurationError,
}

class ModalityConsent {
  const ModalityConsent({
    required this.kind,
    required this.status,
    required this.enabled,
    required this.version,
    this.updatedAt,
    this.errorMessage,
  });

  const ModalityConsent.unconfigured(this.kind)
    : status = ModalityConsentStatus.unconfigured,
      enabled = false,
      version = 0,
      updatedAt = null,
      errorMessage = null;

  const ModalityConsent.error(this.kind, this.errorMessage)
    : status = ModalityConsentStatus.configurationError,
      enabled = false,
      version = 0,
      updatedAt = null;

  final SessionKind kind;
  final ModalityConsentStatus status;
  final bool enabled;
  final int version;
  final DateTime? updatedAt;
  final String? errorMessage;

  /// Only explicitly enabled rows with `version >= 1` and no error count as
  /// consented.
  bool get isConsented =>
      status == ModalityConsentStatus.enabled && enabled && version >= 1;

  bool get isMalformed => status == ModalityConsentStatus.configurationError;

  String get label {
    switch (status) {
      case ModalityConsentStatus.enabled:
        return isConsented ? 'Allowed by child' : 'Off by child';
      case ModalityConsentStatus.disabled:
      case ModalityConsentStatus.unconfigured:
        return 'Off by child';
      case ModalityConsentStatus.configurationError:
        return 'Unavailable';
    }
  }

  /// Parses a single modality object or row strictly.
  ///
  /// Missing input resolves to [ModalityConsentStatus.unconfigured] (OFF).
  /// Non-map values, non-bool `enabled`, invalid `version`, or `enabled: true`
  /// paired with `version <= 0` fail closed as [configurationError] (`OFF`).
  factory ModalityConsent.fromJson(SessionKind kind, Object? raw) {
    if (raw == null) {
      return ModalityConsent.unconfigured(kind);
    }
    if (raw is! Map) {
      return ModalityConsent.error(
        kind,
        'Consent payload has an invalid format.',
      );
    }
    final map = Map<Object?, Object?>.from(raw);
    final rawEnabled = map['enabled'];
    if (rawEnabled is! bool) {
      return ModalityConsent.error(
        kind,
        'Consent enabled flag must be a boolean.',
      );
    }
    final rawVersion = map['version'];
    final int? parsedVersion = switch (rawVersion) {
      final int value => value,
      final num value when value == value.roundToDouble() => value.toInt(),
      _ => null,
    };
    if (parsedVersion == null || parsedVersion < 0) {
      return ModalityConsent.error(
        kind,
        'Consent version must be a non-negative integer.',
      );
    }
    if (rawEnabled && parsedVersion < 1) {
      return ModalityConsent.error(
        kind,
        'Enabled consent with version zero is invalid and treated as off.',
      );
    }
    final updatedAt = jsonDate(map['updated_at']);
    if (parsedVersion == 0) {
      return ModalityConsent(
        kind: kind,
        status: ModalityConsentStatus.unconfigured,
        enabled: false,
        version: 0,
        updatedAt: updatedAt,
      );
    }
    return ModalityConsent(
      kind: kind,
      status: rawEnabled
          ? ModalityConsentStatus.enabled
          : ModalityConsentStatus.disabled,
      enabled: rawEnabled,
      version: parsedVersion,
      updatedAt: updatedAt,
    );
  }
}

/// Fail-closed snapshot of persistent Audio & Video consent for one child device.
class DeviceRemoteConsents {
  const DeviceRemoteConsents({
    required this.deviceId,
    required this.audio,
    required this.video,
    required this.isServerConfirmed,
    this.fetchedAt,
    this.error,
  });

  factory DeviceRemoteConsents.unconfigured({
    String deviceId = '',
    DateTime? fetchedAt,
  }) => DeviceRemoteConsents(
    deviceId: deviceId,
    audio: const ModalityConsent.unconfigured(SessionKind.audio),
    video: const ModalityConsent.unconfigured(SessionKind.video),
    isServerConfirmed: false,
    fetchedAt: fetchedAt,
  );

  factory DeviceRemoteConsents.error({
    required String message,
    String deviceId = '',
    DateTime? fetchedAt,
  }) => DeviceRemoteConsents(
    deviceId: deviceId,
    audio: ModalityConsent.error(SessionKind.audio, message),
    video: ModalityConsent.error(SessionKind.video, message),
    isServerConfirmed: false,
    fetchedAt: fetchedAt,
    error: message,
  );

  final String deviceId;
  final ModalityConsent audio;
  final ModalityConsent video;
  final bool isServerConfirmed;
  final DateTime? fetchedAt;
  final String? error;

  bool get audioConsented =>
      isServerConfirmed && error == null && audio.isConsented;

  bool get videoConsented =>
      isServerConfirmed && error == null && video.isConsented;

  bool isConsented(SessionKind kind) =>
      kind == SessionKind.audio ? audioConsented : videoConsented;

  ModalityConsent forKind(SessionKind kind) =>
      kind == SessionKind.audio ? audio : video;

  String statusLabel(SessionKind kind) {
    if (!isServerConfirmed || error != null) return 'Unavailable';
    return forKind(kind).label;
  }

  /// Parses either a keyed consent envelope (`{ device_id, audio, video }`) or
  /// a list of modality rows (`[{ kind, enabled, version, updated_at }]`).
  ///
  /// Any malformed or conflicting structure fails closed (`audioConsented` and
  /// `videoConsented` both return `false`).
  factory DeviceRemoteConsents.fromWire(
    Object? raw, {
    String fallbackDeviceId = '',
    DateTime? fetchedAt,
  }) {
    final now = fetchedAt ?? DateTime.now();
    if (raw == null) {
      return DeviceRemoteConsents.unconfigured(
        deviceId: fallbackDeviceId,
        fetchedAt: now,
      );
    }
    if (raw is List) {
      return _fromRowList(
        raw,
        fallbackDeviceId: fallbackDeviceId,
        fetchedAt: now,
      );
    }
    if (raw is! Map) {
      return DeviceRemoteConsents.error(
        message: 'Consent response has an unexpected shape.',
        deviceId: fallbackDeviceId,
        fetchedAt: now,
      );
    }
    final map = Map<String, dynamic>.from(raw);
    if (map['consents'] is List) {
      return _fromRowList(
        map['consents'] as List,
        fallbackDeviceId: jsonString(map['device_id']) ?? fallbackDeviceId,
        fetchedAt: now,
      );
    }
    final deviceId = jsonString(map['device_id']) ?? fallbackDeviceId;
    final audio = ModalityConsent.fromJson(SessionKind.audio, map['audio']);
    final video = ModalityConsent.fromJson(SessionKind.video, map['video']);
    final errorMsg = audio.errorMessage ?? video.errorMessage;
    return DeviceRemoteConsents(
      deviceId: deviceId,
      audio: audio,
      video: video,
      isServerConfirmed: errorMsg == null,
      fetchedAt: now,
      error: errorMsg,
    );
  }

  static DeviceRemoteConsents _fromRowList(
    List<dynamic> rows, {
    required String fallbackDeviceId,
    required DateTime fetchedAt,
  }) {
    ModalityConsent? audio;
    ModalityConsent? video;
    var deviceId = fallbackDeviceId;
    for (final entry in rows) {
      if (entry is! Map) {
        return DeviceRemoteConsents.error(
          message: 'Consent row has an invalid format.',
          deviceId: deviceId,
          fetchedAt: fetchedAt,
        );
      }
      final row = Map<String, dynamic>.from(entry);
      final rowDeviceId = jsonString(row['device_id']);
      if (rowDeviceId != null && rowDeviceId.isNotEmpty) {
        if (deviceId.isNotEmpty && deviceId != rowDeviceId) {
          return DeviceRemoteConsents.error(
            message: 'Consent rows reference conflicting devices.',
            deviceId: deviceId,
            fetchedAt: fetchedAt,
          );
        }
        deviceId = rowDeviceId;
      }
      final rawKind = jsonString(row['kind']);
      if (rawKind == 'audio') {
        if (audio != null) {
          return DeviceRemoteConsents.error(
            message: 'Duplicate audio consent rows.',
            deviceId: deviceId,
            fetchedAt: fetchedAt,
          );
        }
        audio = ModalityConsent.fromJson(SessionKind.audio, row);
      } else if (rawKind == 'video') {
        if (video != null) {
          return DeviceRemoteConsents.error(
            message: 'Duplicate video consent rows.',
            deviceId: deviceId,
            fetchedAt: fetchedAt,
          );
        }
        video = ModalityConsent.fromJson(SessionKind.video, row);
      } else {
        return DeviceRemoteConsents.error(
          message: 'Consent row specifies an unknown modality.',
          deviceId: deviceId,
          fetchedAt: fetchedAt,
        );
      }
    }
    final resolvedAudio =
        audio ?? const ModalityConsent.unconfigured(SessionKind.audio);
    final resolvedVideo =
        video ?? const ModalityConsent.unconfigured(SessionKind.video);
    final errorMsg = resolvedAudio.errorMessage ?? resolvedVideo.errorMessage;
    return DeviceRemoteConsents(
      deviceId: deviceId,
      audio: resolvedAudio,
      video: resolvedVideo,
      isServerConfirmed: errorMsg == null,
      fetchedAt: fetchedAt,
      error: errorMsg,
    );
  }
}

/// Pure OS preflight evaluation before saving persistent Child consent ON.
class ConsentPreflightResult {
  const ConsentPreflightResult.allowed()
    : isAllowed = true,
      errorCode = null,
      errorMessage = null;

  const ConsentPreflightResult.blocked({
    required String this.errorCode,
    required String this.errorMessage,
  }) : isAllowed = false;

  final bool isAllowed;
  final String? errorCode;
  final String? errorMessage;
}

ConsentPreflightResult evaluateModalityConsentPreflight({
  required SessionKind kind,
  required bool isEnrolled,
  required bool isOnline,
  required bool nativeAvailable,
  required bool microphoneGranted,
  required bool cameraGranted,
  required bool notificationsEnabled,
}) {
  if (!isEnrolled) {
    return const ConsentPreflightResult.blocked(
      errorCode: 'validation',
      errorMessage: 'Link and register this phone before enabling assistance.',
    );
  }
  if (!nativeAvailable) {
    return const ConsentPreflightResult.blocked(
      errorCode: 'unsupported',
      errorMessage: 'Assistance permissions require the Android app.',
    );
  }
  if (!isOnline) {
    return const ConsentPreflightResult.blocked(
      errorCode: 'network',
      errorMessage: 'Connect to the internet before saving assistance consent.',
    );
  }
  if (!microphoneGranted) {
    return ConsentPreflightResult.blocked(
      errorCode: 'permission_denied',
      errorMessage: kind == SessionKind.video
          ? 'Microphone permission is required for video assistance.'
          : 'Microphone permission is required for audio assistance.',
    );
  }
  if (kind == SessionKind.video && !cameraGranted) {
    return const ConsentPreflightResult.blocked(
      errorCode: 'permission_denied',
      errorMessage: 'Camera permission is required for video assistance.',
    );
  }
  if (!notificationsEnabled) {
    return const ConsentPreflightResult.blocked(
      errorCode: 'notification_permission_required',
      errorMessage:
          'Notifications must remain enabled so Android can show the mandatory ongoing sharing indicator.',
    );
  }
  return const ConsentPreflightResult.allowed();
}
