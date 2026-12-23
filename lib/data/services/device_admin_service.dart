import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/errors/app_exception.dart';
import '../../core/utils/json_utils.dart';
import '../models/device.dart';
import '../models/remote_session.dart';
import '../models/telemetry.dart';

enum AssistanceNativeEventType { started, startFailed, stopped, detached }

/// Validated native assistance event matching the D07/D08 contract.
class AssistanceNativeEvent {
  const AssistanceNativeEvent({
    required this.type,
    required this.kind,
    required this.generation,
    required this.requiresServerTermination,
    this.sessionId,
    this.reason,
  });

  final AssistanceNativeEventType type;
  final SessionKind kind;
  final int generation;
  final bool requiresServerTermination;
  final String? sessionId;
  final String? reason;

  static AssistanceNativeEvent? tryParse(Map<String, dynamic> raw) {
    final rawType = jsonString(raw['type']) ?? '';
    final bool isLegacyAudio = rawType.startsWith('audio_assistance_');
    final AssistanceNativeEventType? type = switch (rawType) {
      'assistance_started' ||
      'audio_assistance_started' => AssistanceNativeEventType.started,
      'assistance_start_failed' ||
      'audio_assistance_start_failed' => AssistanceNativeEventType.startFailed,
      'assistance_stopped' ||
      'audio_assistance_stopped' => AssistanceNativeEventType.stopped,
      'assistance_detached' ||
      'audio_assistance_detached' => AssistanceNativeEventType.detached,
      _ => null,
    };
    if (type == null) return null;

    final rawKind = jsonString(raw['kind'])?.trim().toLowerCase();
    final SessionKind? kind = switch (rawKind) {
      'audio' => SessionKind.audio,
      'video' => SessionKind.video,
      null || '' => isLegacyAudio ? SessionKind.audio : null,
      _ => null,
    };
    if (kind == null) return null;

    final sessionId = jsonString(raw['sessionId'])?.trim();
    final reason = jsonString(raw['reason'])?.trim();
    final generation = jsonIntOr(raw['generation'], 0);
    if (generation < 0) return null;

    final requiresServerTermination = raw['requiresServerTermination'] is bool
        ? raw['requiresServerTermination'] as bool
        : (type == AssistanceNativeEventType.stopped &&
              reason == 'child_stopped');

    // Canonical Stop requiring server termination must always name a sessionId.
    if (requiresServerTermination && (sessionId == null || sessionId.isEmpty)) {
      return null;
    }

    return AssistanceNativeEvent(
      type: type,
      kind: kind,
      generation: generation,
      requiresServerTermination: requiresServerTermination,
      sessionId: (sessionId == null || sessionId.isEmpty) ? null : sessionId,
      reason: (reason == null || reason.isEmpty) ? null : reason,
    );
  }
}

class AssistanceServiceStatus {
  const AssistanceServiceStatus({
    required this.isRunning,
    this.activeSessionId,
    this.activeKind,
    this.generation = 0,
    this.lastError,
    this.captureHealthy = false,
    this.captureHeartbeatAgeMs,
    this.pendingChildStopSessionId,
    this.pendingChildStopKind,
    this.pendingChildStopGeneration = 0,
  });

  final bool isRunning;
  final String? activeSessionId;
  final SessionKind? activeKind;
  final int generation;
  final String? lastError;
  final bool captureHealthy;
  final int? captureHeartbeatAgeMs;
  final String? pendingChildStopSessionId;
  final SessionKind? pendingChildStopKind;
  final int pendingChildStopGeneration;

  bool get hasPendingChildStop =>
      pendingChildStopSessionId != null &&
      pendingChildStopSessionId!.isNotEmpty;

  factory AssistanceServiceStatus.fromJson(Map<String, dynamic> map) {
    final activeKindRaw = jsonString(map['activeKind'])?.toLowerCase();
    final pendingKindRaw = jsonString(
      map['pendingChildStopKind'],
    )?.toLowerCase();
    return AssistanceServiceStatus(
      isRunning: jsonBoolOr(map['isRunning']),
      activeSessionId: _nonEmptyOrNull(jsonString(map['activeSessionId'])),
      activeKind: switch (activeKindRaw) {
        'audio' => SessionKind.audio,
        'video' => SessionKind.video,
        _ => null,
      },
      generation: jsonIntOr(map['generation'], 0),
      lastError: _nonEmptyOrNull(jsonString(map['lastError'])),
      captureHealthy: jsonBoolOr(map['captureHealthy']),
      captureHeartbeatAgeMs: jsonInt(map['captureHeartbeatAgeMs']),
      pendingChildStopSessionId: _nonEmptyOrNull(
        jsonString(map['pendingChildStopSessionId']),
      ),
      pendingChildStopKind: switch (pendingKindRaw) {
        'audio' => SessionKind.audio,
        'video' => SessionKind.video,
        _ => null,
      },
      pendingChildStopGeneration: jsonIntOr(
        map['pendingChildStopGeneration'],
        0,
      ),
    );
  }

  static String? _nonEmptyOrNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }
}

/// Typed wrapper around the Android platform channel.
///
/// Every method reports honestly when the bridge is unavailable or a native
/// operation is unsupported; no method fabricates a successful enforcement.
class DeviceAdminService extends GetxService {
  static const MethodChannel _channel = MethodChannel(
    'com.parentcontrol/native',
  );
  static const EventChannel _events = EventChannel(
    'com.parentcontrol/native_events',
  );

  /// One native subscription shared by every listener.
  ///
  /// `receiveBroadcastStream()` opens a platform `listen` each time it is
  /// called, while the native side keeps a single event sink. A second caller
  /// (the child shell after the session screen) replaced the sink, and the
  /// first caller's cancellation then detached the sink for both, silently
  /// dropping service state events for the live assistance session.
  Stream<Map<String, dynamic>>? _eventStream;

  bool get isAvailable => Platform.isAndroid;

  Stream<Map<String, dynamic>> get events {
    if (!isAvailable) return const Stream<Map<String, dynamic>>.empty();
    return _eventStream ??= _events.receiveBroadcastStream().map(
      (event) => jsonMap(event),
    );
  }

  Stream<AssistanceNativeEvent> get assistanceEvents => events
      .map(AssistanceNativeEvent.tryParse)
      .where((event) => event != null)
      .cast<AssistanceNativeEvent>();

  Future<DeviceCapabilities> getCapabilities() async {
    final result = await _invokeMap('getCapabilities');
    if (result == null) return DeviceCapabilities.empty();
    return DeviceCapabilities.fromJson(result);
  }

  Future<DeviceIdentity> getIdentity() async {
    final result = await _invokeMap('getDeviceIdentity');
    if (result == null) {
      throw AppException(
        AppErrorCodes.unsupported,
        'This build cannot create a device identity. Run the Android app on a physical device.',
      );
    }
    final identity = DeviceIdentity(
      installationId: jsonStringOr(result['installationId']),
      secret: jsonStringOr(result['secret']),
      secretHash: jsonStringOr(result['secretHash']),
    );
    if (identity.installationId.isEmpty ||
        identity.secret.isEmpty ||
        identity.secretHash.isEmpty) {
      throw AppException(
        AppErrorCodes.nativeError,
        'The device identity is incomplete. Reinstall the app and try again.',
      );
    }
    return identity;
  }

  Future<BatteryStatus> getBatteryStatus() async {
    final result = await _invokeMap('getBatteryStatus');
    return result == null
        ? BatteryStatus.unknown()
        : BatteryStatus.fromJson(result);
  }

  Future<List<InstalledApp>> getInstalledApps() async {
    final result = await _invokeList('getInstalledApps');
    if (result == null) return const [];
    return result
        .map((value) => InstalledApp.fromJson(jsonMap(value)))
        .toList(growable: false);
  }

  Future<bool> isPackageSuspended(String packageName) async {
    final result = await _invoke<bool>('isPackageSuspended', {
      'packageName': packageName,
    });
    return result ?? false;
  }

  Future<NativePolicyApplyResult> applyPolicy(PolicyPayload policy) async {
    final result = await _invoke<dynamic>('applyPolicy', {
      'policy': policy.toJson(),
    });
    if (result is! Map) {
      throw AppException(
        AppErrorCodes.unsupported,
        'Policy enforcement is unavailable on this device.',
      );
    }
    return NativePolicyApplyResult.fromJson(jsonMap(result));
  }

  Future<GuardianServiceStatus> getGuardianServiceStatus() async {
    final result = await _invokeMap('getGuardianServiceStatus');
    return result == null
        ? const GuardianServiceStatus()
        : GuardianServiceStatus.fromJson(result);
  }

  Future<bool> startGuardianService() async =>
      await _invoke<bool>('startGuardianService') ?? false;

  Future<bool> stopGuardianService() async =>
      await _invoke<bool>('stopGuardianService') ?? false;

  Future<bool> startAssistanceService({
    required String sessionId,
    required SessionKind kind,
  }) async {
    if (!isAvailable) {
      if (kind == SessionKind.audio) {
        return startAudioAssistanceService(sessionId: sessionId);
      }
      return false;
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'startAssistanceService',
        {'sessionId': sessionId, 'kind': kind.wireName},
      );
      return result ?? false;
    } on MissingPluginException {
      if (kind == SessionKind.audio) {
        return startAudioAssistanceService(sessionId: sessionId);
      }
      return false;
    } on PlatformException catch (error) {
      if (error.code == 'background_restricted') {
        throw AppException(
          'background_restricted',
          error.message ??
              'Child app must be in the foreground to start camera/microphone.',
          cause: error,
        );
      }
      throw AppException.native(
        error.message ?? 'The device could not complete this operation.',
        error,
      );
    }
  }

  Future<bool> stopAssistanceService({
    String? sessionId,
    SessionKind? kind,
  }) async {
    if (!isAvailable) {
      return stopAudioAssistanceService();
    }
    try {
      final result = await _channel.invokeMethod<bool>(
        'stopAssistanceService',
        {'sessionId': ?sessionId, 'kind': ?kind?.wireName},
      );
      return result ?? false;
    } on MissingPluginException {
      return stopAudioAssistanceService();
    } on PlatformException catch (error) {
      if (error.code == 'background_restricted') {
        throw AppException(
          'background_restricted',
          error.message ??
              'Child app must be in the foreground to start camera/microphone.',
          cause: error,
        );
      }
      throw AppException.native(
        error.message ?? 'The device could not complete this operation.',
        error,
      );
    }
  }

  Future<bool> notifyCaptureHeartbeat({
    required String sessionId,
    required SessionKind kind,
    required int generation,
    int? sequence,
    bool? audioTrackLive,
    bool? videoTrackLive,
    bool invalidate = false,
  }) async {
    if (!isAvailable) {
      if (kind == SessionKind.audio) {
        return notifyAudioCaptureHeartbeat(sessionId: sessionId);
      }
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('notifyCaptureHeartbeat', {
            'sessionId': sessionId,
            'kind': kind.wireName,
            'generation': generation,
            'sequence': ?sequence,
            'audioTrackLive': ?audioTrackLive,
            'videoTrackLive': ?videoTrackLive,
            'invalidate': invalidate,
          }) ??
          false;
    } on MissingPluginException {
      if (kind == SessionKind.audio) {
        return notifyAudioCaptureHeartbeat(sessionId: sessionId);
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Immediately invalidates native capture heartbeat eligibility on explicit
  /// required-track loss so Android stops the foreground service with
  /// `REASON_CAPTURE_LOST` without waiting for the 45s watchdog.
  Future<bool> invalidateCaptureHeartbeat({
    required String sessionId,
    required SessionKind kind,
    required int generation,
    required int sequence,
    required bool audioTrackLive,
    bool? videoTrackLive,
  }) async {
    if (!isAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('notifyCaptureHeartbeat', {
            'sessionId': sessionId,
            'kind': kind.wireName,
            'generation': generation,
            'sequence': sequence,
            'audioTrackLive': audioTrackLive,
            'videoTrackLive': ?videoTrackLive,
            'invalidate': true,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<AssistanceServiceStatus?> getAssistanceStatus() async {
    final map = await _invokeMap('getAssistanceStatus');
    if (map == null) return null;
    return AssistanceServiceStatus.fromJson(map);
  }

  Future<bool> acknowledgeChildStop({
    required String sessionId,
    required int generation,
  }) async =>
      await _invoke<bool>('acknowledgeChildStop', {
        'sessionId': sessionId,
        'generation': generation,
      }) ??
      false;

  Future<bool> startAudioAssistanceService({required String sessionId}) async =>
      await _invoke<bool>('startAudioAssistanceService', {
        'sessionId': sessionId,
      }) ??
      false;

  Future<bool> stopAudioAssistanceService() async =>
      await _invoke<bool>('stopAudioAssistanceService') ?? false;

  Future<bool> isAudioAssistanceServiceRunning() async =>
      await probeAudioAssistanceServiceRunning() ?? false;

  /// Tri-state probe of the native microphone foreground service.
  ///
  /// Returns `true`/`false` only when the native bridge answered, and `null`
  /// when the platform channel is unavailable or the answer is malformed.
  /// Callers must not treat `null` as "stopped": a failed probe is not proof
  /// that capture ended.
  Future<bool?> probeAudioAssistanceServiceRunning() async {
    final map = await _invokeMap('getAudioAssistanceStatus');
    if (map == null) return null;
    final value = map['isRunning'];
    return value is bool ? value : null;
  }

  /// Confirms to the native foreground service that the Dart isolate still
  /// owns a live microphone track. Returns false when the confirmation was
  /// not accepted; failures are never thrown into the media path.
  Future<bool> notifyAudioCaptureHeartbeat({required String sessionId}) async {
    if (!isAvailable) return false;
    try {
      return await _channel.invokeMethod<bool>('notifyAudioCaptureHeartbeat', {
            'sessionId': sessionId,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Session id the native service reports as active, or null when the service
  /// is not running or the bridge is unavailable.
  ///
  /// This is the only authoritative source for the native session id; the
  /// `audio_assistance_started` event carries the same value.
  Future<String?> getActiveAudioSessionId() async {
    final map = await _invokeMap('getAudioAssistanceStatus');
    final value = jsonStringOr(map?['activeSessionId']);
    return value.isEmpty ? null : value;
  }

  /// Whether the OS will display notifications (always true below Android 13).
  ///
  /// The microphone foreground service must be able to show its ongoing
  /// notification, so this is checked before asking the service to start.
  Future<bool> areNotificationsGranted() async =>
      await _invoke<bool>('areNotificationsGranted') ?? false;

  /// True only when RECORD_AUDIO is currently granted on a one-time basis.
  ///
  /// Android exposes no public API for the one-time flag, so the native side
  /// reports `oneTime: false`; this method therefore returns false whenever the
  /// grant cannot be proven temporary. Treat it as a hint only: always rely on
  /// the live permission check before starting the service.
  Future<bool> isMicrophoneOneTimeGrant() async {
    final map = await _invokeMap('isMicrophoneOneTimeGrant');
    if (map == null) return false;
    return jsonBoolOr(map['granted']) && jsonBoolOr(map['oneTime']);
  }

  Future<bool> configureBackgroundSync({
    required String supabaseUrl,
    required String publishableKey,
    required String deviceId,
    required String deviceSecret,
    required String familyId,
  }) async {
    return await _invoke<bool>('configureBackgroundSync', {
          'supabaseUrl': supabaseUrl,
          'publishableKey': publishableKey,
          'deviceId': deviceId,
          'deviceSecret': deviceSecret,
          'familyId': familyId,
        }) ??
        false;
  }

  Future<void> clearBackgroundSync() async {
    await _invoke<bool>('clearBackgroundSync');
  }

  Future<bool> requestDeviceAdmin() async =>
      await _invoke<bool>('requestDeviceAdmin') ?? false;

  Future<bool> openUsageAccessSettings() async =>
      await _invoke<bool>('openUsageAccessSettings') ?? false;

  Future<bool> openBackgroundLocationSettings() async =>
      await _invoke<bool>('openBackgroundLocationSettings') ?? false;

  /// Tri-state battery optimization check (`true` = unrestricted,
  /// `false` = optimized/restricted, `null` = unavailable/unknown).
  Future<bool?> isIgnoringBatteryOptimizations() async {
    final result = await _invoke<dynamic>('isIgnoringBatteryOptimizations');
    return result is bool ? result : null;
  }

  Future<bool> openBatteryOptimizationSettings() async =>
      await _invoke<bool>('openBatteryOptimizationSettings') ?? false;

  Future<bool> openOemBackgroundSettings() async =>
      await _invoke<bool>('openOemBackgroundSettings') ?? false;

  Future<Map<String, bool>> requestPermissions({
    bool camera = false,
    bool microphone = false,
    bool location = false,
    bool backgroundLocation = false,
    bool notifications = false,
  }) async {
    final result = await _invokeMap('requestPermissions', {
      'camera': camera,
      'microphone': microphone,
      'location': location,
      'backgroundLocation': backgroundLocation,
      'notifications': notifications,
    });
    if (result == null) return const {};
    return result.map((key, value) => MapEntry(key, jsonBoolOr(value)));
  }

  Future<LocationFix?> getLastKnownLocation() async {
    final result = await _invokeMap('getLastKnownLocation');
    if (result == null) return null;
    if (jsonBoolOr(result['available']) == false) return null;
    return LocationFix.fromJson(result);
  }

  Future<bool> startLocationTracking({int intervalSeconds = 60}) async =>
      await _invoke<bool>('startLocationTracking', {
        'intervalSeconds': intervalSeconds,
      }) ??
      false;

  Future<bool> stopLocationTracking() async =>
      await _invoke<bool>('stopLocationTracking') ?? false;

  Future<List<UsageDaily>> queryDailyUsage({
    required String deviceId,
    required DateTime from,
    required DateTime to,
  }) async {
    final result = await _invokeList('getDailyUsage', {
      'startMillis': from.millisecondsSinceEpoch,
      'endMillis': to.millisecondsSinceEpoch,
    });
    if (result == null) return const [];
    return result
        .map((value) {
          final map = jsonMap(value);
          return UsageDaily(
            deviceId: deviceId,
            day: jsonDateOr(map['day'], DateTime.now()),
            packageName: jsonStringOr(
              map['packageName'] ?? map['package_name'],
            ),
            appLabel: jsonStringOr(
              map['label'] ?? map['appLabel'],
              jsonStringOr(map['packageName']),
            ),
            totalMs: jsonIntOr(map['totalMs'] ?? map['total_ms']),
            lastUsedAt: jsonDateFromMillis(map['lastUsedAtMillis']),
          );
        })
        .toList(growable: false);
  }

  Future<Map<String, dynamic>?> _invokeMap(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    final result = await _invoke<dynamic>(method, arguments);
    if (result is Map) return jsonMap(result);
    return null;
  }

  Future<List<dynamic>?> _invokeList(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    final result = await _invoke<dynamic>(method, arguments);
    if (result is List) return result;
    return null;
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    if (!isAvailable) return null;
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      if (error.code == 'background_restricted') {
        throw AppException(
          'background_restricted',
          error.message ??
              'Child app must be in the foreground to start camera/microphone.',
          cause: error,
        );
      }
      throw AppException.native(
        error.message ?? 'The device could not complete this operation.',
        error,
      );
    }
  }
}
