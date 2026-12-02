import 'package:flutter_test/flutter_test.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';

void main() {
  group('DeviceRemoteConsents fail-closed parsing', () {
    test('unconfigured and null wire payloads fail closed to OFF', () {
      final unconfigured = DeviceRemoteConsents.unconfigured(deviceId: 'dev-1');
      expect(unconfigured.audioConsented, isFalse);
      expect(unconfigured.videoConsented, isFalse);
      expect(unconfigured.statusLabel(SessionKind.audio), 'Unavailable');

      final fromNull = DeviceRemoteConsents.fromWire(
        null,
        fallbackDeviceId: 'dev-1',
      );
      expect(fromNull.audioConsented, isFalse);
      expect(fromNull.videoConsented, isFalse);
      expect(fromNull.isServerConfirmed, isFalse);
    });

    test('version zero with enabled=true fails closed as malformed', () {
      final parsed = DeviceRemoteConsents.fromWire({
        'device_id': 'dev-1',
        'audio': {'enabled': true, 'version': 0},
        'video': {'enabled': false, 'version': 1},
      });

      expect(parsed.audio.isMalformed, isTrue);
      expect(parsed.audioConsented, isFalse);
      expect(parsed.videoConsented, isFalse);
      expect(parsed.statusLabel(SessionKind.audio), 'Unavailable');
    });

    test('non-bool enabled or non-map payload fails closed', () {
      final badEnabled = DeviceRemoteConsents.fromWire({
        'device_id': 'dev-1',
        'audio': {'enabled': 'true', 'version': 2},
        'video': {'enabled': true, 'version': 2},
      });
      expect(badEnabled.audioConsented, isFalse);
      expect(badEnabled.videoConsented, isFalse);
      expect(badEnabled.error, isNotNull);

      final nonMap = DeviceRemoteConsents.fromWire('invalid');
      expect(nonMap.audioConsented, isFalse);
      expect(nonMap.videoConsented, isFalse);
    });

    test('parses independent Audio and Video row lists cleanly', () {
      final parsed = DeviceRemoteConsents.fromWire([
        {
          'device_id': 'dev-1',
          'kind': 'audio',
          'enabled': true,
          'version': 2,
          'updated_at': '2026-12-01T10:00:00Z',
        },
        {
          'device_id': 'dev-1',
          'kind': 'video',
          'enabled': false,
          'version': 1,
        },
      ]);

      expect(parsed.isServerConfirmed, isTrue);
      expect(parsed.audioConsented, isTrue);
      expect(parsed.videoConsented, isFalse);
      expect(parsed.statusLabel(SessionKind.audio), 'Allowed by child');
      expect(parsed.statusLabel(SessionKind.video), 'Off by child');
    });

    test('duplicate or conflicting rows fail closed', () {
      final duplicate = DeviceRemoteConsents.fromWire([
        {'device_id': 'dev-1', 'kind': 'audio', 'enabled': true, 'version': 1},
        {'device_id': 'dev-1', 'kind': 'audio', 'enabled': false, 'version': 2},
      ]);
      expect(duplicate.audioConsented, isFalse);
      expect(duplicate.isServerConfirmed, isFalse);
    });
  });

  group('evaluateModalityConsentPreflight', () {
    test('audio requires microphone and notifications, not camera', () {
      final allowed = evaluateModalityConsentPreflight(
        kind: SessionKind.audio,
        isEnrolled: true,
        isOnline: true,
        nativeAvailable: true,
        microphoneGranted: true,
        cameraGranted: false,
        notificationsEnabled: true,
      );
      expect(allowed.isAllowed, isTrue);
    });

    test('video requires both camera and microphone plus notifications', () {
      final noCam = evaluateModalityConsentPreflight(
        kind: SessionKind.video,
        isEnrolled: true,
        isOnline: true,
        nativeAvailable: true,
        microphoneGranted: true,
        cameraGranted: false,
        notificationsEnabled: true,
      );
      expect(noCam.isAllowed, isFalse);
      expect(noCam.errorCode, 'permission_denied');

      final noNotif = evaluateModalityConsentPreflight(
        kind: SessionKind.video,
        isEnrolled: true,
        isOnline: true,
        nativeAvailable: true,
        microphoneGranted: true,
        cameraGranted: true,
        notificationsEnabled: false,
      );
      expect(noNotif.isAllowed, isFalse);
      expect(noNotif.errorCode, 'notification_permission_required');
    });
  });
}
