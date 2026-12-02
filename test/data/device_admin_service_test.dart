import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/services/device_admin_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AssistanceNativeEvent.tryParse validation', () {
    test('parses canonical Video stop event requiring server termination', () {
      final event = AssistanceNativeEvent.tryParse({
        'type': 'assistance_stopped',
        'sessionId': 's-1',
        'kind': 'video',
        'reason': 'child_stopped',
        'generation': 5,
        'requiresServerTermination': true,
      });

      expect(event, isNotNull);
      expect(event!.type, AssistanceNativeEventType.stopped);
      expect(event.kind, SessionKind.video);
      expect(event.sessionId, 's-1');
      expect(event.reason, 'child_stopped');
      expect(event.generation, 5);
      expect(event.requiresServerTermination, isTrue);
    });

    test('rejects canonical events missing kind, unknown type, or negative gen', () {
      expect(
        AssistanceNativeEvent.tryParse({
          'type': 'assistance_started',
          'sessionId': 's-1',
          'generation': 1,
        }),
        isNull,
      );
      expect(
        AssistanceNativeEvent.tryParse({
          'type': 'unknown_event',
          'sessionId': 's-1',
          'kind': 'audio',
        }),
        isNull,
      );
      expect(
        AssistanceNativeEvent.tryParse({
          'type': 'assistance_stopped',
          'kind': 'audio',
          'reason': 'child_stopped',
          'requiresServerTermination': true,
        }),
        isNull,
      );
      expect(
        AssistanceNativeEvent.tryParse({
          'type': 'assistance_started',
          'sessionId': 's-1',
          'kind': 'audio',
          'generation': -1,
        }),
        isNull,
      );
    });

    test('parses legacy audio_assistance_* events cleanly', () {
      final legacy = AssistanceNativeEvent.tryParse({
        'type': 'audio_assistance_detached',
        'reason': 'task_removed_active',
        'sessionId': 's-9',
      });
      expect(legacy, isNotNull);
      expect(legacy!.type, AssistanceNativeEventType.detached);
      expect(legacy.kind, SessionKind.audio);
      expect(legacy.requiresServerTermination, isFalse);
    });
  });

  group('AssistanceServiceStatus.fromJson', () {
    test('parses active and pendingChildStop fields', () {
      final status = AssistanceServiceStatus.fromJson({
        'isRunning': false,
        'activeSessionId': null,
        'activeKind': null,
        'generation': 4,
        'pendingChildStopSessionId': 's-pending',
        'pendingChildStopKind': 'video',
        'pendingChildStopGeneration': 4,
      });

      expect(status.isRunning, isFalse);
      expect(status.hasPendingChildStop, isTrue);
      expect(status.pendingChildStopSessionId, 's-pending');
      expect(status.pendingChildStopKind, SessionKind.video);
      expect(status.pendingChildStopGeneration, 4);
    });
  });

  group('DeviceAdminService channel contract', () {
    const channel = MethodChannel('com.parentcontrol/native');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('sends typed arguments for Package 2 methods', () async {
      final recorded = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recorded.add(call);
            if (call.method == 'getAssistanceStatus') {
              return <String, dynamic>{
                'isRunning': true,
                'activeSessionId': 's-7',
                'activeKind': 'video',
                'generation': 3,
              };
            }
            return true;
          });

      final service = _AndroidDeviceAdminService();
      expect(
        await service.startAssistanceService(
          sessionId: 's-7',
          kind: SessionKind.video,
        ),
        isTrue,
      );
      expect(
        await service.notifyCaptureHeartbeat(
          sessionId: 's-7',
          kind: SessionKind.video,
          generation: 3,
          sequence: 4,
          audioTrackLive: true,
          videoTrackLive: true,
          invalidate: false,
        ),
        isTrue,
      );
      expect(
        await service.invalidateCaptureHeartbeat(
          sessionId: 's-7',
          kind: SessionKind.video,
          generation: 3,
          sequence: 5,
          audioTrackLive: true,
          videoTrackLive: false,
        ),
        isTrue,
      );
      final status = await service.getAssistanceStatus();
      expect(status?.activeKind, SessionKind.video);
      expect(
        await service.acknowledgeChildStop(sessionId: 's-7', generation: 3),
        isTrue,
      );
      expect(
        await service.stopAssistanceService(
          sessionId: 's-7',
          kind: SessionKind.video,
        ),
        isTrue,
      );

      expect(
        recorded.map((c) => c.method).toList(),
        [
          'startAssistanceService',
          'notifyCaptureHeartbeat',
          'notifyCaptureHeartbeat',
          'getAssistanceStatus',
          'acknowledgeChildStop',
          'stopAssistanceService',
        ],
      );
      expect(recorded[1].arguments, {
        'sessionId': 's-7',
        'kind': 'video',
        'generation': 3,
        'sequence': 4,
        'audioTrackLive': true,
        'videoTrackLive': true,
        'invalidate': false,
      });
      expect(recorded[2].arguments, {
        'sessionId': 's-7',
        'kind': 'video',
        'generation': 3,
        'sequence': 5,
        'audioTrackLive': true,
        'videoTrackLive': false,
        'invalidate': true,
      });
    });
  });
}

class _AndroidDeviceAdminService extends DeviceAdminService {
  @override
  bool get isAvailable => true;
}
