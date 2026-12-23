import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/devices/device_presentation.dart';
import 'package:parent_control/features/remote_assistance/remote_assistance_controller.dart';
import 'package:parent_control/features/remote_assistance/remote_session_controller.dart';
import 'package:parent_control/core/widgets/widgets.dart';

class _MockRemoteSessionRepo extends Mock implements RemoteSessionRepository {}

class _MockRemoteConsentRepo extends Mock implements RemoteConsentRepository {}

class _MockDeviceRepo extends Mock implements DeviceRepository {}

Device _deviceAt(DateTime? lastSeenAt) => Device(
      id: 'dev-1',
      familyId: 'fam-1',
      childUserId: 'child-1',
      displayName: 'realme RMX2161',
      status: DeviceStatus.active,
      lastSeenAt: lastSeenAt,
      microphoneGranted: true,
      cameraGranted: true,
      notificationsGranted: true,
    );

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
  });

  tearDown(Get.reset);

  group('RC-01 Device presence windows and labels', () {
    test('uses 3-minute online window and 10-minute stalled window', () {
      expect(Device.onlineWindow, const Duration(minutes: 3));
      expect(Device.stalledWindow, const Duration(minutes: 10));
      expect(
        RemoteAssistanceController.telemetryStaleThreshold,
        const Duration(minutes: 3),
      );
    });

    test('fresh heartbeat (< 3m) reads healthy Online with success tone', () {
      final dev = _deviceAt(
        DateTime.now().subtract(const Duration(seconds: 90)),
      );
      expect(dev.syncHealth, DeviceSyncHealth.healthy);
      expect(dev.isOnline, isTrue);
      expect(dev.statusLabel, 'Online');
      expect(presenceTone(dev), StatusTone.success);
    });

    test('stale heartbeat (3m..10m) reads Heartbeat stale, never Online', () {
      final dev = _deviceAt(
        DateTime.now().subtract(const Duration(minutes: 4)),
      );
      expect(dev.syncHealth, DeviceSyncHealth.stalled);
      expect(dev.isOnline, isFalse);
      expect(dev.isSyncStalled, isTrue);
      expect(dev.statusLabel, 'Heartbeat stale');
      expect(presenceTone(dev), StatusTone.warning);
    });

    test('offline heartbeat (>= 10m) reads Offline with warning tone', () {
      final dev = _deviceAt(
        DateTime.now().subtract(const Duration(minutes: 11)),
      );
      expect(dev.syncHealth, DeviceSyncHealth.offline);
      expect(dev.isOnline, isFalse);
      expect(dev.statusLabel, 'Offline');
      expect(presenceTone(dev), StatusTone.warning);
    });

    test('never synced (null lastSeenAt) reads Never synced and offline', () {
      final dev = _deviceAt(null);
      expect(dev.syncHealth, DeviceSyncHealth.offline);
      expect(dev.isOnline, isFalse);
      expect(dev.statusLabel, 'Never synced');
      expect(dev.lastSeenAgeLabel, 'never synced');
    });

    test('RemoteAssistanceController warns on stale and unreachable device',
        () {
      final ctrl = RemoteAssistanceController(
        remoteSessionRepository: _MockRemoteSessionRepo(),
        session: SessionService(),
        deviceId: 'dev-1',
        remoteConsentRepository: _MockRemoteConsentRepo(),
        deviceRepository: _MockDeviceRepo(),
      );
      ctrl.childConsents.value = DeviceRemoteConsents.unconfigured();

      ctrl.targetDevice.value = _deviceAt(
        DateTime.now().subtract(const Duration(minutes: 5)),
      );
      expect(ctrl.hasStaleOrUnavailableTelemetry, isTrue);
      expect(ctrl.telemetryWarningLabel, contains('Heartbeat stale'));

      ctrl.targetDevice.value = _deviceAt(
        DateTime.now().subtract(const Duration(minutes: 15)),
      );
      expect(ctrl.telemetryWarningLabel, contains('Device unreachable'));
    });
  });

  group('RC-02 DeviceCapabilities tri-state battery optimization', () {
    test('preserves true, false, and null without fabricating state', () {
      expect(
        DeviceCapabilities.fromJson({'batteryOptimizationIgnored': true})
            .batteryOptimizationIgnored,
        isTrue,
      );
      expect(
        DeviceCapabilities.fromJson({'batteryOptimizationIgnored': false})
            .batteryOptimizationIgnored,
        isFalse,
      );
      expect(
        DeviceCapabilities.fromJson({}).batteryOptimizationIgnored,
        isNull,
      );
    });
  });

  group('RC-03 Truthful BackgroundAvailabilityState resolver', () {
    BackgroundAvailabilityState resolve({
      SessionKind kind = SessionKind.audio,
      bool hasActivePeer = false,
      bool isConnected = false,
      bool isAudioFlowing = false,
      bool isVideoFlowing = false,
      bool hasFirstVideoFrame = false,
      bool isLeaseUnconfirmed = false,
      bool permissionDenied = false,
      bool permissionRevoked = false,
      bool serviceError = false,
      bool userActionRequired = false,
      bool backgroundRestricted = false,
      bool sessionRequestPending = false,
      bool isChildForeground = true,
      bool isHeartbeatStale = false,
      bool isDeviceUnreachable = false,
    }) =>
        resolveBackgroundAvailabilityState(
          kind: kind,
          hasActivePeer: hasActivePeer,
          isConnected: isConnected,
          isAudioFlowing: isAudioFlowing,
          isVideoFlowing: isVideoFlowing,
          hasFirstVideoFrame: hasFirstVideoFrame,
          isLeaseUnconfirmed: isLeaseUnconfirmed,
          permissionDenied: permissionDenied,
          permissionRevoked: permissionRevoked,
          serviceError: serviceError,
          userActionRequired: userActionRequired,
          backgroundRestricted: backgroundRestricted,
          sessionRequestPending: sessionRequestPending,
          isChildForeground: isChildForeground,
          isHeartbeatStale: isHeartbeatStale,
          isDeviceUnreachable: isDeviceUnreachable,
        );

    test('separates pending, starting, live, interrupted, and failure states',
        () {
      expect(
        resolve(sessionRequestPending: true),
        BackgroundAvailabilityState.sessionRequestPending,
      );
      expect(
        resolve(hasActivePeer: true, isConnected: true, isAudioFlowing: false),
        BackgroundAvailabilityState.audioStarting,
      );
      expect(
        resolve(hasActivePeer: true, isConnected: true, isAudioFlowing: true),
        BackgroundAvailabilityState.audioLive,
      );
      // Video must never report videoLive without first rendered frame.
      expect(
        resolve(
          kind: SessionKind.video,
          hasActivePeer: true,
          isConnected: true,
          isVideoFlowing: true,
          hasFirstVideoFrame: false,
        ),
        BackgroundAvailabilityState.videoStarting,
      );
      expect(
        resolve(
          kind: SessionKind.video,
          hasActivePeer: true,
          isConnected: true,
          isVideoFlowing: true,
          hasFirstVideoFrame: true,
        ),
        BackgroundAvailabilityState.videoLive,
      );
      expect(
        resolve(hasActivePeer: true, isConnected: false, isAudioFlowing: true),
        BackgroundAvailabilityState.mediaInterrupted,
      );
      expect(
        resolve(hasActivePeer: true, isConnected: true, isLeaseUnconfirmed: true),
        BackgroundAvailabilityState.mediaInterrupted,
      );
      expect(
        resolve(userActionRequired: true),
        BackgroundAvailabilityState.userActionRequired,
      );
      expect(
        resolve(permissionRevoked: true),
        BackgroundAvailabilityState.permissionRevoked,
      );
      expect(
        resolve(permissionDenied: true),
        BackgroundAvailabilityState.permissionDenied,
      );
      expect(
        resolve(serviceError: true),
        BackgroundAvailabilityState.serviceError,
      );
      expect(
        resolve(isDeviceUnreachable: true),
        BackgroundAvailabilityState.deviceUnreachable,
      );
      expect(
        resolve(isHeartbeatStale: true),
        BackgroundAvailabilityState.heartbeatStale,
      );
      expect(
        resolve(backgroundRestricted: true),
        BackgroundAvailabilityState.backgroundRestricted,
      );
      expect(
        resolve(isChildForeground: false),
        BackgroundAvailabilityState.onlineBackground,
      );
      expect(
        resolve(isChildForeground: true),
        BackgroundAvailabilityState.onlineActive,
      );
    });
  });
}
