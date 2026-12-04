import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/remote_assistance/remote_session_controller.dart';

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _FakeRtpSender extends Fake implements RTCRtpSender {}

class _FakeRTCVideoRenderer extends Fake implements RTCVideoRenderer {
  @override
  Function? onFirstFrameRendered;

  @override
  MediaStream? srcObject;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> dispose() async {}
}

class _FakeMediaStreamTrack extends Fake implements MediaStreamTrack {
  bool stopped = false;
  @override
  bool enabled = true;
  @override
  bool? muted = false;

  @override
  Future<void> stop() async {
    stopped = true;
  }
}

class _FakeMediaStream extends Fake implements MediaStream {
  _FakeMediaStream({
    this.audioTracks = const [],
    this.videoTracks = const [],
  });
  final List<MediaStreamTrack> audioTracks;
  final List<MediaStreamTrack> videoTracks;

  @override
  List<MediaStreamTrack> getAudioTracks() => audioTracks;

  @override
  List<MediaStreamTrack> getVideoTracks() => videoTracks;

  @override
  List<MediaStreamTrack> getTracks() => [...audioTracks, ...videoTracks];

  @override
  Future<void> dispose() async {}
}

class _FakePeerConnection extends Fake implements RTCPeerConnection {
  @override
  void Function(RTCTrackEvent)? onTrack;

  @override
  void Function(RTCIceCandidate)? onIceCandidate;

  @override
  void Function(RTCPeerConnectionState)? onConnectionState;

  @override
  void Function(RTCIceConnectionState)? onIceConnectionState;

  final List<MediaStreamTrack> addedTracks = [];
  Map<String, dynamic>? createOfferConstraints;
  bool closed = false;
  bool disposed = false;
  int restartIceCount = 0;

  @override
  Future<void> restartIce() async {
    restartIceCount += 1;
  }

  @override
  Future<RTCSessionDescription> createOffer([
    Map<String, dynamic>? constraints,
  ]) async {
    createOfferConstraints = constraints;
    return RTCSessionDescription('dummy-sdp-offer', 'offer');
  }

  @override
  Future<RTCSessionDescription> createAnswer([
    Map<String, dynamic>? constraints,
  ]) async {
    return RTCSessionDescription('dummy-sdp-answer', 'answer');
  }

  @override
  Future<void> setLocalDescription(RTCSessionDescription description) async {}

  @override
  Future<void> setRemoteDescription(RTCSessionDescription description) async {}

  @override
  Future<RTCRtpSender> addTrack(
    MediaStreamTrack track, [
    MediaStream? stream,
  ]) async {
    addedTracks.add(track);
    return _FakeRtpSender();
  }

  @override
  List<MediaStream> getRemoteStreams() => [];

  @override
  Future<void> close() async {
    closed = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  Future<List<StatsReport>> getStats([MediaStreamTrack? track]) async {
    return [
      StatsReport('audio-inbound', 'inbound-rtp', 12345.0, {
        'jitter': '0.015',
        'packetsLost': '0',
        'roundTripTime': '0.045',
      }),
    ];
  }
}

class _RtpPeerConnection extends _FakePeerConnection {
  int packetsSent = 0;
  int packetsReceived = 0;
  int videoPacketsSent = 0;
  int videoPacketsReceived = 0;
  int videoFramesSent = 0;
  int videoFramesDecoded = 0;

  @override
  Future<List<StatsReport>> getStats([MediaStreamTrack? track]) async {
    return [
      StatsReport('audio-outbound', 'outbound-rtp', 1000.0, {
        'kind': 'audio',
        'packetsSent': '$packetsSent',
        'bytesSent': '${packetsSent * 100}',
      }),
      StatsReport('audio-inbound', 'inbound-rtp', 2000.0, {
        'kind': 'audio',
        'packetsReceived': '$packetsReceived',
        'bytesReceived': '${packetsReceived * 100}',
      }),
      StatsReport('video-outbound', 'outbound-rtp', 2500.0, {
        'kind': 'video',
        'packetsSent': '$videoPacketsSent',
        'framesSent': '$videoFramesSent',
      }),
      StatsReport('video-inbound', 'inbound-rtp', 3000.0, {
        'kind': 'video',
        'packetsReceived': '$videoPacketsReceived',
        'bytesReceived': '${videoPacketsReceived * 100}',
        'framesDecoded': '$videoFramesDecoded',
      }),
      StatsReport('transport', 'candidate-pair', 4000.0, {
        'state': 'succeeded',
        'packetsSent': '999999',
      }),
    ];
  }
}

class _FakeDeviceAdminService extends DeviceAdminService {
  _FakeDeviceAdminService({
    this.permissions = const {'camera': true, 'microphone': true},
  });

  final Map<String, bool> permissions;
  final bool notificationsGranted = true;
  final bool oneTimeMicrophoneGrant = false;
  final bool audioServiceStartResult = true;
  final bool emitStartedEvent = true;
  int requestCount = 0;
  final StreamController<Map<String, dynamic>> _eventController =
      StreamController<Map<String, dynamic>>.broadcast();

  @override
  Stream<Map<String, dynamic>> get events => _eventController.stream;

  void emitNativeEvent(Map<String, dynamic> event) {
    _eventController.add(event);
  }

  void dispose() {
    _eventController.close();
  }

  // New native contract methods. They are invoked dynamically by the
  // controller while the Android agent lands the typed bridge.
  // ignore: annotate_overrides
  Future<bool> areNotificationsGranted() async => notificationsGranted;

  // ignore: annotate_overrides
  Future<bool> isMicrophoneOneTimeGrant() async => oneTimeMicrophoneGrant;

  bool audioServiceStarted = false;
  String? audioServiceSessionId;
  bool audioServiceStopped = false;
  int serviceStartCount = 0;
  int serviceStopCount = 0;
  int heartbeatCount = 0;
  int invalidationCount = 0;
  final List<Map<String, dynamic>> heartbeatPayloads = [];
  bool? probeRunning = true;

  @override
  Future<bool> startAudioAssistanceService({required String sessionId}) async {
    serviceStartCount += 1;
    audioServiceStarted = true;
    audioServiceSessionId = sessionId;
    audioServiceStopped = false;
    if (!audioServiceStartResult) return false;
    if (emitStartedEvent) {
      scheduleMicrotask(() {
        if (_eventController.isClosed) return;
        _eventController.add({
          'type': 'audio_assistance_started',
          'sessionId': sessionId,
        });
      });
    }
    return true;
  }

  @override
  Future<bool> stopAudioAssistanceService() async {
    serviceStopCount += 1;
    audioServiceStopped = true;
    return true;
  }

  @override
  Future<bool> isAudioAssistanceServiceRunning() async =>
      audioServiceStarted && !audioServiceStopped;

  @override
  Future<bool?> probeAudioAssistanceServiceRunning() async => probeRunning;

  @override
  Future<String?> getActiveAudioSessionId() async =>
      audioServiceStarted && !audioServiceStopped ? audioServiceSessionId : null;

  @override
  Future<bool> notifyAudioCaptureHeartbeat({required String sessionId}) async {
    heartbeatCount += 1;
    return audioServiceStarted && !audioServiceStopped;
  }

  @override
  Future<bool> startAssistanceService({
    required String sessionId,
    required SessionKind kind,
  }) async {
    serviceStartCount += 1;
    audioServiceStarted = true;
    audioServiceSessionId = sessionId;
    audioServiceStopped = false;
    if (!audioServiceStartResult) return false;
    if (emitStartedEvent) {
      scheduleMicrotask(() {
        if (_eventController.isClosed) return;
        _eventController.add({
          'type': 'assistance_started',
          'kind': kind.wireName,
          'sessionId': sessionId,
          'generation': 1,
        });
      });
    }
    return true;
  }

  @override
  Future<bool> stopAssistanceService({SessionKind? kind, String? sessionId}) =>
      stopAudioAssistanceService();

  @override
  Future<bool> notifyCaptureHeartbeat({
    required String sessionId,
    required SessionKind kind,
    required int generation,
    int? sequence,
    bool? audioTrackLive,
    bool? videoTrackLive,
    bool invalidate = false,
  }) async {
    heartbeatPayloads.add({
      'sessionId': sessionId,
      'kind': kind.wireName,
      'generation': generation,
      'sequence': sequence,
      'audioTrackLive': audioTrackLive,
      'videoTrackLive': videoTrackLive,
      'invalidate': invalidate,
    });
    if (invalidate ||
        audioTrackLive == false ||
        (kind == SessionKind.video && videoTrackLive == false)) {
      invalidationCount += 1;
      return false;
    }
    return notifyAudioCaptureHeartbeat(sessionId: sessionId);
  }

  @override
  Future<bool> invalidateCaptureHeartbeat({
    required String sessionId,
    required SessionKind kind,
    required int generation,
    required int sequence,
    required bool audioTrackLive,
    bool? videoTrackLive,
  }) async {
    heartbeatPayloads.add({
      'sessionId': sessionId,
      'kind': kind.wireName,
      'generation': generation,
      'sequence': sequence,
      'audioTrackLive': audioTrackLive,
      'videoTrackLive': videoTrackLive,
      'invalidate': true,
    });
    invalidationCount += 1;
    return false;
  }

  @override
  Future<Map<String, bool>> requestPermissions({
    bool camera = false,
    bool microphone = false,
    bool location = false,
    bool backgroundLocation = false,
    bool notifications = false,
  }) async {
    requestCount += 1;
    return permissions;
  }
}

RemoteSession _session({
  required RemoteSessionStatus status,
  DateTime? expiresAt,
  SessionKind kind = SessionKind.audio,
}) => RemoteSession(
  id: 'session-1',
  familyId: 'family-1',
  deviceId: 'device-1',
  parentUserId: 'parent-1',
  childUserId: 'child-1',
  kind: kind,
  status: status,
  requestedAt: DateTime.now().subtract(const Duration(minutes: 2)),
  expiresAt: expiresAt,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _MockRemoteSessionRepository repository;
  late _FakeDeviceAdminService deviceAdmin;
  late RemoteSessionController controller;

  setUpAll(() {
    registerFallbackValue(SignalKind.offer);
    registerFallbackValue(SessionKind.audio);
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(RTCSessionDescription('', 'offer'));
  });

  setUp(() {
    repository = _MockRemoteSessionRepository();
    deviceAdmin = _FakeDeviceAdminService();
    when(
      () => repository.watchSession('session-1'),
    ).thenAnswer((_) => const Stream<RemoteSession>.empty());
    when(
      () => repository.watchSignals('session-1'),
    ).thenAnswer((_) => const Stream<List<WebRtcSignal>>.empty());
    when(() => repository.fetchIceConfig('session-1')).thenAnswer(
      (_) async => const IceConfig(
        iceServers: [
          IceServerConfig(urls: ['stun:stun.l.google.com:19302']),
        ],
      ),
    );
    when(() => repository.end(sessionId: 'session-1'))
        .thenAnswer((_) async {});
    when(() => repository.childStopSharing(sessionId: 'session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.ended,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      ),
    );
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
    );
  });

  tearDown(() => controller.onClose());

  test('does not fetch ICE or send signals before the child accepts', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.requested,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      ),
    );

    await controller.load();
    expect(controller.canJoin, isFalse);

    await controller.join();

    expect(controller.actionError.value?.code, 'consent_required');
    expect(
      controller.actionError.value?.message,
      contains('not activated on the server yet'),
    );
    verifyNever(() => repository.fetchIceConfig('session-1'));
    verifyNever(
      () => repository.sendSignal(
        sessionId: any(named: 'sessionId'),
        kind: any(named: 'kind'),
        payload: any(named: 'payload'),
      ),
    );
  });

  test('shows a declined session as declined and never opens media', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.declined,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      ),
    );

    await controller.load();

    expect(controller.statusLabel, 'Declined');
    expect(controller.canJoin, isFalse);
    expect(controller.canEnd, isFalse);

    await controller.join();

    expect(controller.actionError.value?.code, 'session_terminal');
    verifyNever(() => repository.fetchIceConfig('session-1'));
  });

  test(
    'an accepted session past the 2-minute startup deadline cannot join and '
    'stops waiting without ending server state',
    () async {
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.accepted,
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
        ),
      );
      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
      );

      await controller.load();

      expect(controller.statusLabel, 'Timed out');
      expect(controller.isAcceptedTimedOut, isTrue);
      expect(controller.canJoin, isFalse);
      expect(controller.isExpired, isTrue);
      verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));

      await controller.join();

      expect(controller.actionError.value?.code, 'session_timed_out');
      expect(controller.hasActivePeer.value, isFalse);
      verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
      verifyNever(() => repository.fetchIceConfig('session-1'));
    },
  );

  test('stops local media even when the server end call fails', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      ),
    );
    when(() => repository.end(sessionId: 'session-1'))
        .thenThrow(const AppException('network_error', 'The network is offline.'));

    await controller.load();
    controller.hasActivePeer.value = true;
    await controller.endSession();

    expect(controller.hasActivePeer.value, isFalse);
    expect(controller.isConnected.value, isFalse);
    expect(controller.isEnding.value, isFalse);
    expect(controller.actionError.value, isNotNull);
    expect(controller.session.value?.status, RemoteSessionStatus.accepted);
  });

  test('child asks Android for camera and microphone before opening media',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.video,
      ),
    );
    deviceAdmin = _FakeDeviceAdminService(
      permissions: const {'camera': false, 'microphone': true},
    );
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
    );

    await controller.load();
    await controller.join();

    expect(deviceAdmin.requestCount, 1);
    expect(controller.permissionDenied.value, isTrue);
    expect(controller.hasActivePeer.value, isFalse);
    expect(controller.isJoining.value, isFalse);
    verifyNever(
      () => repository.sendSignal(
        sessionId: any(named: 'sessionId'),
        kind: any(named: 'kind'),
        payload: any(named: 'payload'),
      ),
    );
  });

  test(
      'parent joins without microphone capture or permission requests and does not publish audio',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(
      () => repository.sendSignal(
        sessionId: 'session-1',
        kind: SignalKind.offer,
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});

    deviceAdmin = _FakeDeviceAdminService(
      permissions: const {'camera': false, 'microphone': false},
    );
    final fakePeer = _FakePeerConnection();
    bool userMediaCalled = false;
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
      peerConnectionFactory: (config) async => fakePeer,
      userMediaCapture: (constraints) async {
        userMediaCalled = true;
        return _FakeMediaStream();
      },
    );

    await controller.load();
    await controller.join();

    // 1. Parent never requested mic permission from the OS:
    expect(deviceAdmin.requestCount, 0);
    expect(controller.permissionDenied.value, isFalse);

    // 2. Parent never called getUserMedia for local audio:
    expect(userMediaCalled, isFalse);

    // 3. Parent never published an outgoing track:
    expect(fakePeer.addedTracks, isEmpty);

    // 4. Parent creates receive-only offer and sends offer signal:
    expect(fakePeer.createOfferConstraints, isNotNull);
    final constraints = fakePeer.createOfferConstraints!;
    expect(constraints['mandatory']['OfferToReceiveAudio'], isTrue);
    expect(constraints['mandatory']['OfferToReceiveVideo'], isFalse);

    verify(
      () => repository.sendSignal(
        sessionId: 'session-1',
        kind: SignalKind.offer,
        payload: any(named: 'payload'),
      ),
    ).called(1);
    expect(controller.hasActivePeer.value, isTrue);
  });

  test(
      'parent incoming audio attachment routes to loudspeaker and teardown restores route',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(
      () => repository.sendSignal(
        sessionId: 'session-1',
        kind: SignalKind.offer,
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});

    final fakePeer = _FakePeerConnection();
    final speakerphoneCalls = <bool>[];
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
      peerConnectionFactory: (config) async => fakePeer,
      speakerphoneHandler: (enable) async {
        speakerphoneCalls.add(enable);
      },
    );

    await controller.load();
    await controller.join();

    // Verify onTrack callback is registered
    expect(fakePeer.onTrack, isNotNull);

    // Simulate incoming child stream with an audio track
    final audioTrack = _FakeMediaStreamTrack();
    final incomingStream = _FakeMediaStream(audioTracks: [audioTrack]);

    fakePeer.onTrack!(
      RTCTrackEvent(
        streams: [incomingStream],
        track: audioTrack,
      ),
    );
    await pumpEventQueue();

    // Loudspeaker must be turned on upon receiving child audio:
    expect(speakerphoneCalls, contains(true));

    // Teardown restores the prior audio route:
    await controller.endSession();
    expect(speakerphoneCalls.last, isFalse);
    expect(fakePeer.closed, isTrue);
  });

  test(
      'child audio session starts AudioAssistanceService on join and stops it when sharing is withdrawn',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );

    final fakePeer = _FakePeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      peerConnectionFactory: (config) async => fakePeer,
      userMediaCapture: (constraints) async => _FakeMediaStream(
        audioTracks: [_FakeMediaStreamTrack()],
      ),
    );

    await controller.load();
    await controller.join();
    await pumpEventQueue();

    expect(deviceAdmin.audioServiceStarted, isTrue);
    expect(deviceAdmin.audioServiceSessionId, 'session-1');

    expect(await controller.withdrawConsent(), isTrue);
    expect(deviceAdmin.audioServiceStopped, isTrue);
    expect(controller.session.value?.status, RemoteSessionStatus.ended);
    expect(controller.sharingStopped.value, isTrue);
    verify(() => repository.childStopSharing(sessionId: 'session-1')).called(1);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test(
      'withdrawing consent when server childStopSharing is offline keeps stop control available fail-closed',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(() => repository.childStopSharing(sessionId: 'session-1')).thenThrow(
      const AppException('network_error', 'Offline'),
    );

    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
    );

    await controller.load();

    expect(controller.hasActivePeer.value, isFalse);
    expect(controller.canStopSharing, isTrue);
    expect(await controller.withdrawConsent(), isFalse);
    expect(controller.sharingStopped.value, isTrue);
    expect(controller.actionError.value?.code, 'network_error');
    expect(controller.canStopSharing, isTrue);
    expect(controller.session.value?.status, RemoteSessionStatus.active);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test(
      'native audio_assistance_stopped event stops child capture without ending the server session',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );

    final fakePeer = _FakePeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      peerConnectionFactory: (config) async => fakePeer,
      userMediaCapture: (constraints) async => _FakeMediaStream(
        audioTracks: [_FakeMediaStreamTrack()],
      ),
    );

    controller.onInit();
    await pumpEventQueue();
    await controller.join();
    expect(controller.hasActivePeer.value, isTrue);

    // Child taps "Stop" on ongoing foreground service notification
    deviceAdmin.emitNativeEvent({
      'type': 'audio_assistance_stopped',
      'reason': 'child_stopped',
    });
    await pumpEventQueue(times: 20);

    expect(controller.session.value?.status, RemoteSessionStatus.active);
    expect(controller.session.value?.endedReason, isNull);
    expect(controller.hasActivePeer.value, isFalse);
    expect(controller.sharingStopped.value, isTrue);
    expect(controller.isMediaLive, isFalse);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test(
      'ICE connection state transitions update isConnected and connectionWarning accurately',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(
      () => repository.sendSignal(
        sessionId: 'session-1',
        kind: SignalKind.offer,
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});

    final fakePeer = _FakePeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
      peerConnectionFactory: (config) async => fakePeer,
    );

    await controller.load();
    await controller.join();

    expect(fakePeer.onIceConnectionState, isNotNull);

    // Connected
    fakePeer.onIceConnectionState!(
        RTCIceConnectionState.RTCIceConnectionStateConnected);
    expect(controller.isConnected.value, isTrue);
    expect(controller.connectionWarning.value, isNull);

    // Disconnected
    fakePeer.onIceConnectionState!(
        RTCIceConnectionState.RTCIceConnectionStateDisconnected);
    expect(controller.isConnected.value, isFalse);
    expect(controller.connectionWarning.value, contains('interrupted'));

    // Failed
    fakePeer.onIceConnectionState!(
        RTCIceConnectionState.RTCIceConnectionStateFailed);
    expect(controller.isConnected.value, isFalse);
    expect(controller.connectionWarning.value, contains('failed'));
  });

  test('getMediaStats queries WebRTC telemetry reports', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(
      () => repository.sendSignal(
        sessionId: 'session-1',
        kind: SignalKind.offer,
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});

    final fakePeer = _FakePeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
      peerConnectionFactory: (config) async => fakePeer,
    );

    await controller.load();
    await controller.join();

    final stats = await controller.getMediaStats();
    expect(stats, isNotEmpty);
    expect(stats.containsKey('timestamp'), isTrue);
    expect(stats.containsKey('audio-inbound'), isTrue);
  });

  // ---------------------------------------------------------------------
  // Native "UI detached" events never terminate a live child session.
  // ---------------------------------------------------------------------

  /// Joins a live child audio session (capture + confirmed microphone service)
  /// so the detached-UI events are handled on a session that is actually live.
  Future<RemoteSessionController> joinLiveChildSession() async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );

    final fakePeer = _FakePeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      peerConnectionFactory: (config) async => fakePeer,
      userMediaCapture: (constraints) async => _FakeMediaStream(
        audioTracks: [_FakeMediaStreamTrack()],
      ),
    );

    controller.onInit();
    await pumpEventQueue();
    await controller.join();
    expect(controller.hasActivePeer.value, isTrue);
    expect(controller.isMediaLive, isTrue);
    return controller;
  }

  test(
      'audio_assistance_detached keeps the live child session and capture running',
      () async {
    await joinLiveChildSession();

    deviceAdmin.emitNativeEvent({
      'type': 'audio_assistance_detached',
      'reason': 'task_removed_active',
      'sessionId': 'session-1',
    });
    await pumpEventQueue(times: 20);

    // The child UI is gone, but this is not a termination signal.
    expect(controller.childUiDetached.value, isTrue);
    expect(controller.hasActivePeer.value, isTrue);
    expect(controller.isMediaLive, isTrue);
    expect(controller.isConnected.value, isFalse);
    expect(controller.session.value?.status, isNot(RemoteSessionStatus.ended));
    expect(controller.session.value?.endedReason, isNull);
    expect(controller.isEnding.value, isFalse);
    expect(controller.endError, isNull);
    expect(deviceAdmin.audioServiceStopped, isFalse);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test('audio_assistance_detached for another session is ignored', () async {
    await joinLiveChildSession();

    deviceAdmin.emitNativeEvent({
      'type': 'audio_assistance_detached',
      'reason': 'task_removed_active',
      'sessionId': 'session-other',
    });
    await pumpEventQueue(times: 20);

    expect(controller.childUiDetached.value, isFalse);
    expect(controller.hasActivePeer.value, isTrue);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test('audio_assistance_stopped with task_removed only marks the UI detached',
      () async {
    await joinLiveChildSession();

    // An older APK reports a Recents swipe as a service stop even though the
    // microphone foreground service keeps running.
    deviceAdmin.emitNativeEvent({
      'type': 'audio_assistance_stopped',
      'reason': 'task_removed',
      'sessionId': 'session-1',
    });
    await pumpEventQueue(times: 20);

    expect(controller.childUiDetached.value, isTrue);
    expect(controller.hasActivePeer.value, isTrue);
    expect(controller.isMediaLive, isTrue);
    expect(controller.session.value?.status, isNot(RemoteSessionStatus.ended));
    expect(controller.isEnding.value, isFalse);
    expect(deviceAdmin.audioServiceStopped, isFalse);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test('audio_assistance_stopped with permission_revoked stops capture without '
      'ending the server session', () async {
    await joinLiveChildSession();

    deviceAdmin.emitNativeEvent({
      'type': 'audio_assistance_stopped',
      'reason': 'permission_revoked',
      'sessionId': 'session-1',
    });
    await pumpEventQueue(times: 20);

    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
    expect(controller.session.value?.status, RemoteSessionStatus.active);
    expect(controller.session.value?.endedReason, isNull);
    expect(controller.hasActivePeer.value, isFalse);
    expect(controller.isMediaLive, isFalse);
    expect(controller.sharingStopped.value, isTrue);
    expect(controller.permissionDenied.value, isTrue);
    expect(controller.actionError.value?.code, 'permission_revoked');
    expect(deviceAdmin.audioServiceStopped, isTrue);
    expect(controller.childUiDetached.value, isFalse);
  });

  test('audio_assistance_stopped with service_destroyed stops capture without '
      'ending the server session', () async {
    await joinLiveChildSession();

    deviceAdmin.emitNativeEvent({
      'type': 'audio_assistance_stopped',
      'reason': 'service_destroyed',
      'sessionId': 'session-1',
    });
    await pumpEventQueue(times: 20);

    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
    expect(controller.session.value?.status, RemoteSessionStatus.active);
    expect(controller.session.value?.endedReason, isNull);
    expect(controller.hasActivePeer.value, isFalse);
    expect(controller.isMediaLive, isFalse);
    expect(controller.sharingStopped.value, isTrue);
    expect(controller.childUiDetached.value, isFalse);
  });

  // ---------------------------------------------------------------------
  // Stage 5: background survival, recreation and truthful media status.
  // ---------------------------------------------------------------------

  Future<
      ({
        RemoteSessionController controller,
        _RtpPeerConnection peer,
        _FakeMediaStreamTrack track,
      })> joinRtpChild({
    Duration statsSampleInterval = const Duration(milliseconds: 20),
    Duration captureHeartbeatInterval = const Duration(seconds: 10),
  }) async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );

    final peer = _RtpPeerConnection();
    final track = _FakeMediaStreamTrack();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      statsSampleInterval: statsSampleInterval,
      captureHeartbeatInterval: captureHeartbeatInterval,
      peerConnectionFactory: (config) async => peer,
      userMediaCapture: (constraints) async =>
          _FakeMediaStream(audioTracks: [track]),
    );
    controller.onInit();
    await pumpEventQueue();
    await controller.join();
    return (controller: controller, peer: peer, track: track);
  }

  test('onClose detaches without stopping capture, the service or the session',
      () async {
    final live = await joinRtpChild();
    expect(live.controller.isMediaLive, isTrue);

    live.controller.onClose();
    await pumpEventQueue(times: 20);

    // Controller disposal is a UI event, not a consent withdrawal.
    expect(live.track.stopped, isFalse);
    expect(live.peer.closed, isFalse);
    expect(live.peer.disposed, isFalse);
    expect(deviceAdmin.serviceStopCount, 0);
    expect(deviceAdmin.audioServiceStopped, isFalse);
    expect(live.controller.hasActivePeer.value, isTrue);
    expect(live.controller.session.value?.status.isOpen, isTrue);
    expect(live.controller.session.value?.endedReason, isNull);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test('rejoining a live session does not create a second peer, capture or '
      'service instance', () async {
    var peerCreates = 0;
    var captureCalls = 0;
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );

    final peer = _RtpPeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      peerConnectionFactory: (config) async {
        peerCreates += 1;
        return peer;
      },
      userMediaCapture: (constraints) async {
        captureCalls += 1;
        return _FakeMediaStream(audioTracks: [_FakeMediaStreamTrack()]);
      },
    );
    controller.onInit();
    await pumpEventQueue();
    await controller.join();

    // An Activity/route recreation asks for the same session again.
    await controller.join();
    await controller.join();

    expect(peerCreates, 1);
    expect(captureCalls, 1);
    expect(deviceAdmin.serviceStartCount, 1);
    expect(peer.addedTracks.length, 1);
  });

  test('reconcileAfterResume restores the existing session and never re-opens '
      'the microphone', () async {
    final live = await joinRtpChild();
    expect(live.controller.hasActivePeer.value, isTrue);

    deviceAdmin.probeRunning = true;
    await live.controller.reconcileAfterResume();
    await pumpEventQueue();

    // A running service means the authorized session is simply kept.
    expect(live.controller.hasActivePeer.value, isTrue);
    expect(live.controller.session.value?.status, RemoteSessionStatus.active);
    expect(live.track.stopped, isFalse);
    expect(deviceAdmin.serviceStopCount, 0);

    // After process/media loss the service is gone: report honestly, release
    // capture, and stay in the same server session.
    deviceAdmin.probeRunning = false;
    await live.controller.reconcileAfterResume();
    await pumpEventQueue(times: 20);

    expect(live.controller.hasActivePeer.value, isFalse);
    expect(live.controller.sharingStopped.value, isTrue);
    expect(live.controller.actionError.value?.code, 'microphone_service_failed');
    expect(live.controller.session.value?.status, RemoteSessionStatus.active);
    expect(live.controller.session.value?.endedReason, isNull);
    expect(live.track.stopped, isTrue);
    expect(deviceAdmin.serviceStopCount, 1);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test('child confirms live capture with periodic heartbeats and stops them '
      'when sharing is withdrawn', () async {
    final live = await joinRtpChild(
      captureHeartbeatInterval: const Duration(milliseconds: 20),
    );

    expect(deviceAdmin.heartbeatCount, greaterThanOrEqualTo(1));
    await Future<void>.delayed(const Duration(milliseconds: 90));
    final beforeStop = deviceAdmin.heartbeatCount;
    expect(beforeStop, greaterThanOrEqualTo(2));

    expect(await live.controller.withdrawConsent(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(deviceAdmin.heartbeatCount, beforeStop);
    expect(live.controller.isMediaLive, isFalse);
  });

  test('the parent never reports live audio from ICE, video or transport '
      'counters alone', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(
      () => repository.sendSignal(
        sessionId: 'session-1',
        kind: SignalKind.offer,
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});

    final peer = _RtpPeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
      statsSampleInterval: const Duration(milliseconds: 20),
      audioFlowGrace: const Duration(milliseconds: 40),
      audioIdleTimeout: const Duration(milliseconds: 50),
      peerConnectionFactory: (config) async => peer,
    );
    await controller.load();
    await controller.join();

    expect(controller.isMediaFlowing.value, isFalse);
    expect(controller.hasActivePeer.value, isTrue);

    peer.onIceConnectionState!(
      RTCIceConnectionState.RTCIceConnectionStateConnected,
    );
    await pumpEventQueue();
    await Future<void>.delayed(const Duration(milliseconds: 10));

    expect(controller.isConnected.value, isTrue);
    expect(controller.isMediaFlowing.value, isFalse);
    expect(controller.isCheckingAudio, isTrue);
    expect(controller.statusLabel, 'Checking audio…');

    // Still no audio RTP after the grace period.
    await Future<void>.delayed(const Duration(milliseconds: 90));
    controller.now.value = DateTime.now();
    expect(controller.isMediaFlowing.value, isFalse);
    expect(controller.audioUnavailable, isTrue);
    expect(controller.statusLabel, 'Audio unavailable');

    // Only inbound audio packets count; a video counter is not media evidence.
    peer.videoPacketsReceived += 5000;
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(controller.isMediaFlowing.value, isFalse);

    peer.packetsReceived += 25;
    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(controller.isMediaFlowing.value, isTrue);
    expect(controller.statusLabel, 'Active');
    expect(
      controller.mediaStatsSnapshot?.packetsReceived,
      greaterThanOrEqualTo(25),
    );

    // Audio stops: the UI must stop claiming live media.
    await Future<void>.delayed(const Duration(milliseconds: 160));
    expect(controller.isMediaFlowing.value, isFalse);
    expect(controller.statusLabel, 'Audio unavailable');
    expect(controller.session.value?.status, RemoteSessionStatus.active);
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
  });

  test('parent end closes local media and is the only session-ending action',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );

    final peer = _RtpPeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
      peerConnectionFactory: (config) async => peer,
    );
    await controller.load();
    await controller.join();
    peer.onIceConnectionState!(
      RTCIceConnectionState.RTCIceConnectionStateConnected,
    );

    final ended = await controller.endSession();

    expect(ended, isTrue);
    expect(controller.session.value?.status, RemoteSessionStatus.ended);
    expect(controller.hasActivePeer.value, isFalse);
    expect(controller.isMediaFlowing.value, isFalse);
    expect(peer.closed, isTrue);
    expect(peer.disposed, isTrue);
    verify(() => repository.end(sessionId: 'session-1')).called(1);
  });

  test('ignores stale native generation events for child controller', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    await controller.load();

    // Advance generation to 5 on start.
    deviceAdmin.emitNativeEvent({
      'type': 'assistance_started',
      'sessionId': 'session-1',
      'kind': 'audio',
      'generation': 5,
      'requiresServerTermination': false,
    });
    await pumpEventQueue();

    // Lower generation (2 < 5) must be ignored without flagging detachment or error.
    deviceAdmin.emitNativeEvent({
      'type': 'assistance_detached',
      'sessionId': 'session-1',
      'kind': 'audio',
      'reason': 'task_removed_active',
      'generation': 2,
      'requiresServerTermination': false,
    });
    await pumpEventQueue();
    expect(controller.childUiDetached.value, isFalse);
  });

  test('parent active-lease renew failure flips active status to unconfirmed', () async {
    final active = _session(
      status: RemoteSessionStatus.active,
      expiresAt: DateTime.now().add(const Duration(minutes: 10)),
      kind: SessionKind.audio,
    );
    when(() => repository.fetchById('session-1')).thenAnswer((_) async => active);
    when(() => repository.renew(sessionId: 'session-1'))
        .thenThrow(const AppException(AppErrorCodes.notFound, 'renew not deployed'));

    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
    );
    await controller.load();
    expect(controller.statusLabel, 'Session active');

    final ok = await controller.renewLease();
    expect(ok, isFalse);
    expect(controller.isLeaseUnconfirmed.value, isTrue);
    expect(controller.statusLabel, 'Lease unconfirmed');

    when(() => repository.renew(sessionId: 'session-1')).thenAnswer((_) async => active);
    final recovered = await controller.renewLease();
    expect(recovered, isTrue);
    expect(controller.isLeaseUnconfirmed.value, isFalse);
    expect(controller.statusLabel, 'Session active');
  });

  test('P4-02: video session withholds native heartbeat when video track is disabled or muted', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.video,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.video,
      ),
    );
    final audioTrack = _FakeMediaStreamTrack();
    final videoTrack = _FakeMediaStreamTrack();
    final peer = _RtpPeerConnection();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      captureHeartbeatInterval: const Duration(milliseconds: 20),
      peerConnectionFactory: (config) async => peer,
      userMediaCapture: (constraints) async => _FakeMediaStream(
        audioTracks: [audioTrack],
        videoTracks: [videoTrack],
      ),
    );
    await controller.load();
    await controller.join();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final countWithBothLive = deviceAdmin.heartbeatCount;
    expect(countWithBothLive, greaterThanOrEqualTo(1));

    // Disable only the video track while audio stays enabled: heartbeat MUST halt!
    videoTrack.enabled = false;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(controller.canSendCaptureHeartbeat, isFalse);
    expect(deviceAdmin.heartbeatCount, countWithBothLive);
  });

  test('parent video viewer health requires inbound video RTP and first frame rendered', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.video,
      ),
    );
    when(
      () => repository.sendSignal(
        sessionId: 'session-1',
        kind: SignalKind.offer,
        payload: any(named: 'payload'),
      ),
    ).thenAnswer((_) async {});
    final peer = _RtpPeerConnection();
    final renderer = _FakeRTCVideoRenderer();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'parent',
      remoteRenderer: renderer,
      statsSampleInterval: const Duration(milliseconds: 20),
      audioIdleTimeout: const Duration(milliseconds: 50),
      peerConnectionFactory: (config) async => peer,
    );
    await controller.load();
    await controller.join();
    final videoTrack = _FakeMediaStreamTrack();
    peer.onTrack!(
      RTCTrackEvent(
        streams: [_FakeMediaStream(videoTracks: [videoTrack])],
        track: videoTrack,
      ),
    );
    peer.onIceConnectionState!(
      RTCIceConnectionState.RTCIceConnectionStateConnected,
    );
    await pumpEventQueue();

    peer.videoPacketsReceived += 10;
    peer.videoFramesDecoded += 4;
    await Future<void>.delayed(const Duration(milliseconds: 45));
    // Without first rendered frame, Video viewer health must NOT report flowing yet.
    expect(controller.hasFirstVideoFrame.value, isFalse);
    expect(controller.isVideoFlowing.value, isFalse);

    // Simulate renderer first frame callback firing.
    controller.remoteRenderer.onFirstFrameRendered?.call();
    peer.videoPacketsReceived += 10;
    await Future<void>.delayed(const Duration(milliseconds: 45));
    expect(controller.hasFirstVideoFrame.value, isTrue);
    expect(controller.isVideoFlowing.value, isTrue);
    expect(controller.parentViewerHealth.value.video, TrackHealthStatus.healthy);

    // Video stalls beyond monotonic idle timeout -> marks video stale independently.
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(controller.isVideoFlowing.value, isFalse);
    expect(controller.parentViewerHealth.value.video, TrackHealthStatus.stale);
  });

  test('P4-03: server child_heartbeat stays disabled when gated off and fails closed when enabled', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      ),
    );
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      enableServerChildHeartbeat: false,
      peerConnectionFactory: (config) async => _RtpPeerConnection(),
      userMediaCapture: (constraints) async => _FakeMediaStream(
        audioTracks: [_FakeMediaStreamTrack()],
      ),
    );
    await controller.load();
    await controller.join();
    expect(await controller.sendGatedServerChildHeartbeat(), isFalse);
    verifyNever(
      () => repository.sendChildHeartbeat(
        sessionId: any(named: 'sessionId'),
        sequence: any(named: 'sequence'),
        generation: any(named: 'generation'),
        kind: any(named: 'kind'),
        audioHealthy: any(named: 'audioHealthy'),
        videoHealthy: any(named: 'videoHealthy'),
      ),
    );

    // Now test gated-on fail-closed failure path.
    controller.onClose();
    when(
      () => repository.sendChildHeartbeat(
        sessionId: any(named: 'sessionId'),
        sequence: any(named: 'sequence'),
        generation: any(named: 'generation'),
        kind: any(named: 'kind'),
        audioHealthy: any(named: 'audioHealthy'),
        videoHealthy: any(named: 'videoHealthy'),
      ),
    ).thenThrow(const AppException(AppErrorCodes.notFound, 'not deployed'));
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      enableServerChildHeartbeat: true,
      peerConnectionFactory: (config) async => _RtpPeerConnection(),
      userMediaCapture: (constraints) async => _FakeMediaStream(
        audioTracks: [_FakeMediaStreamTrack()],
      ),
    );
    await controller.load();
    await controller.join();
    expect(await controller.sendGatedServerChildHeartbeat(), isFalse);
    expect(controller.isServerChildHeartbeatUnconfirmed.value, isTrue);
  });

  test('P4B: native capture heartbeat sends strictly increasing sequence and explicit invalidation on track loss', () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.video,
      ),
    );
    when(() => repository.markActive('session-1')).thenAnswer(
      (_) async => _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.video,
      ),
    );
    final audioTrack = _FakeMediaStreamTrack();
    final videoTrack = _FakeMediaStreamTrack();
    controller.onClose();
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: deviceAdmin,
      sessionId: 'session-1',
      role: 'child',
      enableServerChildHeartbeat: false,
      captureHeartbeatInterval: const Duration(milliseconds: 20),
      peerConnectionFactory: (config) async => _RtpPeerConnection(),
      userMediaCapture: (constraints) async => _FakeMediaStream(
        audioTracks: [audioTrack],
        videoTracks: [videoTrack],
      ),
    );
    await controller.load();
    await controller.join();
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final healthyPayloads = deviceAdmin.heartbeatPayloads
        .where((p) => p['invalidate'] == false)
        .toList();
    expect(healthyPayloads.length, greaterThanOrEqualTo(2));
    expect(healthyPayloads[0]['sequence'], 1);
    expect(healthyPayloads[1]['sequence'], 2);
    expect(healthyPayloads[0]['audioTrackLive'], isTrue);
    expect(healthyPayloads[0]['videoTrackLive'], isTrue);
    expect(controller.serverChildHeartbeatSeq.value, 0);

    // Disable video track -> immediate explicit invalidation with strictly higher sequence.
    videoTrack.enabled = false;
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(deviceAdmin.invalidationCount, 1);
    final invalidation = deviceAdmin.heartbeatPayloads.last;
    expect(invalidation['invalidate'], isTrue);
    expect(invalidation['audioTrackLive'], isTrue);
    expect(invalidation['videoTrackLive'], isFalse);
    expect(
      invalidation['sequence'],
      greaterThan(healthyPayloads.last['sequence'] as int),
    );
  });

  group('AV-02.71 Parent network restoration recovery', () {
    RemoteSessionController buildParentController({
      required StreamController<List<ConnectivityResult>> connectivity,
      required AppLifecycleState? Function() lifecycle,
      required Future<RTCPeerConnection> Function(Map<String, dynamic>) peerFactory,
      Duration debounce = const Duration(milliseconds: 20),
      int maxAttempts = 3,
    }) {
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      return RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
        connectivityStream: connectivity.stream,
        lifecycleStateProvider: lifecycle,
        networkRecoveryDebounce: debounce,
        maxNetworkRecoveryAttempts: maxAttempts,
        iceDisconnectGrace: const Duration(milliseconds: 10),
        iceRestartBackoff: const [
          Duration(milliseconds: 10),
          Duration(milliseconds: 10),
        ],
        iceRestartAttemptCap: const Duration(milliseconds: 30),
        peerConnectionFactory: peerFactory,
        remoteRenderer: _FakeRTCVideoRenderer(),
      );
    }

    test('network loss followed by restoration rejoins and clears iceError on connect', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      // Exhaust ICE recovery to tear down peer, then simulate network drop & restore.
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.hasActivePeer.value, isFalse);
      expect(controller.iceError.value, isNotNull);

      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(peerCount, 2);
      expect(controller.hasActivePeer.value, isTrue);
      // Warning clears only after actual media connectivity is confirmed.
      expect(controller.connectionWarning.value, isNotNull);

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateConnected);
      expect(controller.iceError.value, isNull);
      expect(controller.connectionWarning.value, isNull);
      expect(controller.isConnected.value, isTrue);
      await connectivity.close();
    });

    test('parent backgrounded or unknown lifecycle during restoration fails closed', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      var peerCount = 0;
      AppLifecycleState? currentState = AppLifecycleState.paused;
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(status: RemoteSessionStatus.active),
      );
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => currentState,
        peerFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
      );
      await controller.load();

      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peerCount, 0);

      currentState = null;
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peerCount, 0);
      await connectivity.close();
    });

    test('parent foregrounded after restoration resumes via reconcileAfterResume', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      var peerCount = 0;
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(status: RemoteSessionStatus.active),
      );
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.paused,
        peerFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
      );
      await controller.load();
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peerCount, 0);

      await controller.reconcileAfterResume();
      expect(peerCount, 1);
      await connectivity.close();
    });

    test('terminal, expired, or missing session stops recovery without joining', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      var peerCount = 0;
      var serverSession = _session(status: RemoteSessionStatus.active);
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => serverSession);
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
      );
      await controller.load();

      serverSession = _session(status: RemoteSessionStatus.ended);
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peerCount, 0);

      // Expired accepted session on a fresh controller.
      controller.onClose();
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.accepted,
          expiresAt: DateTime.now().subtract(const Duration(seconds: 5)),
        ),
      );
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
      );
      await controller.load();
      await controller.recoverAfterNetworkRestore();
      expect(peerCount, 0);

      // Missing session (null) on fetch.
      controller.onClose();
      var calls = 0;
      when(() => repository.fetchById('session-1')).thenAnswer((_) async {
        calls += 1;
        return calls == 1 ? _session(status: RemoteSessionStatus.active) : null;
      });
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
      );
      await controller.load();
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peerCount, 0);
      await connectivity.close();
    });

    test('connectivity flapping and duplicate events are debounced and deduplicated', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      var peerCount = 0;
      var fetchCount = 0;
      when(() => repository.fetchById('session-1')).thenAnswer((_) async {
        fetchCount += 1;
        return _session(status: RemoteSessionStatus.active);
      });
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        debounce: const Duration(milliseconds: 40),
        peerFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
      );
      await controller.load();
      fetchCount = 0;

      // Duplicate wifi events without preceding none -> ignored.
      connectivity.add([ConnectivityResult.wifi]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(fetchCount, 0);

      // Rapid flap -> cancelled by second none, then single recovery on final wifi.
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(fetchCount, 1);
      expect(peerCount, 1);
      await connectivity.close();
    });

    test('concurrent recovery calls are single-flight', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final fetchCompleter = Completer<RemoteSession?>();
      var fetchCount = 0;
      when(() => repository.fetchById('session-1')).thenAnswer((_) {
        fetchCount += 1;
        if (fetchCount == 1) return Future.value(_session(status: RemoteSessionStatus.active));
        return fetchCompleter.future;
      });
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async => _FakePeerConnection(),
      );
      await controller.load();

      final f1 = controller.recoverAfterNetworkRestore();
      final f2 = controller.recoverAfterNetworkRestore();
      fetchCompleter.complete(_session(status: RemoteSessionStatus.active));
      await Future.wait([f1, f2]);
      expect(fetchCount, 2); // 1 initial load + 1 single-flight recovery load
      await connectivity.close();
    });

    test('child role does not initiate recovery on connectivity restoration', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      var peerCount = 0;
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(status: RemoteSessionStatus.active),
      );
      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'child',
        connectivityStream: connectivity.stream,
        lifecycleStateProvider: () => AppLifecycleState.resumed,
        networkRecoveryDebounce: const Duration(milliseconds: 10),
        peerConnectionFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
        userMediaCapture: (_) async => _FakeMediaStream(
          audioTracks: [_FakeMediaStreamTrack()],
        ),
      );
      await controller.load();
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(peerCount, 0);
      await connectivity.close();
    });

    test('controller close during pending recovery cancels timer and skips join', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      var peerCount = 0;
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(status: RemoteSessionStatus.active),
      );
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        debounce: const Duration(milliseconds: 50),
        peerFactory: (_) async {
          peerCount += 1;
          return _FakePeerConnection();
        },
      );
      await controller.load();
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      controller.onClose();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(peerCount, 0);
      await connectivity.close();
    });

    test('recovery budget exhaustion stops attempts and media connect resets budget', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      late _FakePeerConnection latestPeer;
      var fetchCount = 0;
      when(() => repository.fetchById('session-1')).thenAnswer((_) async {
        fetchCount += 1;
        return _session(status: RemoteSessionStatus.active);
      });
      controller.onClose();
      controller = buildParentController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        maxAttempts: 2,
        peerFactory: (_) async {
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      fetchCount = 0;

      // Attempt 1 & 2 (without connecting media).
      await controller.recoverAfterNetworkRestore();
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await controller.recoverAfterNetworkRestore();
      expect(fetchCount, 2);

      // Attempt 3 blocked by budget exhaustion.
      await controller.recoverAfterNetworkRestore();
      expect(fetchCount, 2);

      // Media connect resets attempt budget.
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateConnected);
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await controller.recoverAfterNetworkRestore();
      expect(fetchCount, 3);
      await connectivity.close();
    });
  });

  group('AV-02.73 Child network restoration recovery', () {
    RemoteSessionController buildChildController({
      required StreamController<List<ConnectivityResult>> connectivity,
      required AppLifecycleState? Function() lifecycle,
      required Future<RTCPeerConnection> Function(Map<String, dynamic>) peerFactory,
      Duration debounce = const Duration(milliseconds: 20),
      int maxAttempts = 3,
    }) {
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      return RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'child',
        enableServerChildHeartbeat: false,
        connectivityStream: connectivity.stream,
        lifecycleStateProvider: lifecycle,
        networkRecoveryDebounce: debounce,
        maxNetworkRecoveryAttempts: maxAttempts,
        iceDisconnectGrace: const Duration(milliseconds: 10),
        iceRestartBackoff: const [
          Duration(milliseconds: 10),
          Duration(milliseconds: 10),
        ],
        iceRestartAttemptCap: const Duration(milliseconds: 30),
        peerConnectionFactory: peerFactory,
        userMediaCapture: (_) async => _FakeMediaStream(
          audioTracks: [_FakeMediaStreamTrack()],
        ),
        remoteRenderer: _FakeRTCVideoRenderer(),
      );
    }

    WebRtcSignal parentOffer(String id, {int gen = 2}) => WebRtcSignal(
          id: id,
          sessionId: 'session-1',
          fromUserId: 'parent-user-1',
          kind: SignalKind.offer,
          payload: {
            'sdp': 'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n',
            'type': 'offer',
            'gen': gen,
          },
          sequence: gen,
          createdAt: DateTime.now(),
        );

    test('foreground child rebuilds peer and answers when fresh parent offer arrives after ICE exhaustion', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.hasActivePeer.value, isFalse);
      expect(controller.pausedForConnectionLoss.value, isTrue);
      expect(controller.sharingStopped.value, isFalse);

      signalController.add([parentOffer('offer-after-outage')]);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(peerCount, 2);
      expect(controller.hasActivePeer.value, isTrue);
      expect(controller.pausedForConnectionLoss.value, isFalse);
      verify(
        () => repository.sendSignal(
          sessionId: 'session-1',
          kind: SignalKind.answer,
          payload: any(named: 'payload'),
        ),
      ).called(1);

      await signalController.close();
      await connectivity.close();
    });

    test('backgrounded child caches offer without starting FGS and rebuilds on reconcileAfterResume', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      var lifecycle = AppLifecycleState.resumed;
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => lifecycle,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.pausedForConnectionLoss.value, isTrue);

      lifecycle = AppLifecycleState.paused;
      signalController.add([parentOffer('offer-while-bg')]);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(peerCount, 1);

      lifecycle = AppLifecycleState.resumed;
      await controller.reconcileAfterResume();
      expect(peerCount, 2);
      expect(controller.hasActivePeer.value, isTrue);
      verify(
        () => repository.sendSignal(
          sessionId: 'session-1',
          kind: SignalKind.answer,
          payload: any(named: 'payload'),
        ),
      ).called(1);

      await signalController.close();
      await connectivity.close();
    });

    test('child connectivity restoration rebuilds peer when paused for connection loss', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.pausedForConnectionLoss.value, isTrue);

      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(peerCount, 2);
      expect(controller.hasActivePeer.value, isTrue);
      await connectivity.close();
    });

    test('withdrawConsent prevents child recovery on incoming offer, resume, and network restore', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      when(() => repository.childStopSharing(sessionId: 'session-1')).thenAnswer(
        (_) async => _session(status: RemoteSessionStatus.ended),
      );
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.pausedForConnectionLoss.value, isTrue);

      await controller.withdrawConsent();
      expect(controller.pausedForConnectionLoss.value, isFalse);
      expect(controller.sharingStopped.value, isTrue);

      signalController.add([parentOffer('offer-after-withdraw')]);
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await controller.reconcileAfterResume();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(peerCount, 1);
      await signalController.close();
      await connectivity.close();
    });

    test('terminal or expired session blocks child recovery on incoming offer and network restore', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      var serverSession = _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 25)),
      );
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => serverSession);
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.pausedForConnectionLoss.value, isTrue);

      serverSession = _session(status: RemoteSessionStatus.ended);
      signalController.add([parentOffer('offer-after-end')]);
      connectivity.add([ConnectivityResult.none]);
      connectivity.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(peerCount, 1);
      await signalController.close();
      await connectivity.close();
    });

    test('offer arriving while teardown is in flight awaits teardown before starting new FGS and peer', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );

      final events = <String>[];
      final closeCompleter = Completer<void>();
      var peerCount = 0;
      late _FakePeerConnection firstPeer;
      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'child',
        enableServerChildHeartbeat: false,
        connectivityStream: connectivity.stream,
        lifecycleStateProvider: () => AppLifecycleState.resumed,
        iceDisconnectGrace: const Duration(milliseconds: 10),
        iceRestartBackoff: const [
          Duration(milliseconds: 10),
          Duration(milliseconds: 10),
        ],
        iceRestartAttemptCap: const Duration(milliseconds: 30),
        peerConnectionFactory: (_) async {
          peerCount += 1;
          events.add('peer:$peerCount');
          if (peerCount == 1) {
            firstPeer = _DelayedClosePeerConnection(closeCompleter.future, () {
              events.add('peer1_closed');
            });
            return firstPeer;
          }
          return _FakePeerConnection();
        },
        userMediaCapture: (_) async => _FakeMediaStream(
          audioTracks: [_FakeMediaStreamTrack()],
        ),
        remoteRenderer: _FakeRTCVideoRenderer(),
      );

      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      firstPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      // Teardown is now blocked on closeCompleter.future; send fresh offer mid-teardown.
      signalController.add([parentOffer('offer-mid-teardown')]);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(peerCount, 1);

      closeCompleter.complete();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(peerCount, 2);
      expect(controller.hasActivePeer.value, isTrue);
      expect(events.indexOf('peer1_closed'), lessThan(events.indexOf('peer:2')));
      await signalController.close();
      await connectivity.close();
    });

    test('stale offer older than signal horizon is ignored while paused for connection loss', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.pausedForConnectionLoss.value, isTrue);

      signalController.add([
        WebRtcSignal(
          id: 'stale-offer',
          sessionId: 'session-1',
          fromUserId: 'parent-user-1',
          kind: SignalKind.offer,
          payload: const {'sdp': 'v=0\r\n', 'type': 'offer', 'gen': 9},
          sequence: 9,
          createdAt: DateTime.now().subtract(const Duration(minutes: 2)),
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(peerCount, 1);
      await signalController.close();
      await connectivity.close();
    });

    test('offer recovery budget exhaustion blocks further offer joins until media connects', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        maxAttempts: 1,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();
      expect(peerCount, 1);

      // Exhaust ICE #1 -> recover via offer #1 (uses the 1-attempt budget).
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      signalController.add([parentOffer('offer-budget-1', gen: 2)]);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(peerCount, 2);

      // Exhaust ICE #2 without connecting -> offer #2 is blocked by budget.
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      signalController.add([parentOffer('offer-budget-2', gen: 3)]);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(peerCount, 2);

      // Manual join + media connect resets the offer recovery budget.
      await controller.join();
      expect(peerCount, 3);
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateConnected);
      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      signalController.add([parentOffer('offer-budget-3', gen: 4)]);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(peerCount, 4);

      await signalController.close();
      await connectivity.close();
    });

    test('transient fetchIceConfig failure during recovery preserves pausedForConnectionLoss for retry', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(
        () => repository.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(controller.pausedForConnectionLoss.value, isTrue);

      controller.iceConfig.value = null;
      when(() => repository.fetchIceConfig('session-1')).thenThrow(Exception('offline'));
      signalController.add([parentOffer('offer-transient-fail', gen: 2)]);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(peerCount, 1);
      expect(controller.pausedForConnectionLoss.value, isTrue);

      when(() => repository.fetchIceConfig('session-1')).thenAnswer(
        (_) async => const IceConfig(
          iceServers: [
            IceServerConfig(urls: ['stun:stun.l.google.com:19302']),
          ],
        ),
      );
      signalController.add([parentOffer('offer-transient-retry', gen: 3)]);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(peerCount, 2);
      expect(controller.hasActivePeer.value, isTrue);

      await signalController.close();
      await connectivity.close();
    });

    test('controller close during pending offer recovery aborts without creating peer', () async {
      final connectivity = StreamController<List<ConnectivityResult>>.broadcast();
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      final fetchCompleter = Completer<RemoteSession>();
      var firstLoad = true;
      when(() => repository.fetchById('session-1')).thenAnswer((_) {
        if (firstLoad) {
          firstLoad = false;
          return Future.value(
            _session(
              status: RemoteSessionStatus.active,
              expiresAt: DateTime.now().add(const Duration(minutes: 25)),
            ),
          );
        }
        return fetchCompleter.future;
      });
      var peerCount = 0;
      late _FakePeerConnection latestPeer;
      controller.onClose();
      controller = buildChildController(
        connectivity: connectivity,
        lifecycle: () => AppLifecycleState.resumed,
        peerFactory: (_) async {
          peerCount += 1;
          latestPeer = _FakePeerConnection();
          return latestPeer;
        },
      );
      await controller.load();
      await controller.join();

      latestPeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 120));

      signalController.add([parentOffer('offer-before-close', gen: 2)]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.onClose();
      fetchCompleter.complete(
        _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 25)),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(peerCount, 1);
      await signalController.close();
      await connectivity.close();
    });
  });

  group('AV-04.02-G Parent lease-renewal suppression hook', () {
    test('normal active Parent renewal calls repository.renew when hook is disabled', () async {
      final active = _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => active);
      when(() => repository.renew(sessionId: 'session-1')).thenAnswer((_) async => active);

      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
      );
      await controller.load();

      final ok = await controller.renewLease();
      expect(ok, isTrue);
      expect(controller.suppressedLeaseRenewCount.value, 0);
      expect(controller.isLeaseUnconfirmed.value, isFalse);
      verify(() => repository.renew(sessionId: 'session-1')).called(1);
    });

    test('suppressed active Parent renewal skips repository.renew without warning or terminal state', () async {
      final active = _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => active);

      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
        suppressParentLeaseRenewForTest: true,
      );
      await controller.load();

      final ok = await controller.renewLease();
      expect(ok, isFalse);
      expect(controller.suppressedLeaseRenewCount.value, 1);
      expect(controller.isLeaseUnconfirmed.value, isFalse);
      expect(controller.leaseWarning.value, isNull);
      expect(controller.session.value?.status, RemoteSessionStatus.active);
      verifyNever(() => repository.renew(sessionId: any(named: 'sessionId')));
    });

    test('periodic lease timer ticks under suppression and stops on endSession', () async {
      final active = _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => active);
      when(() => repository.end(sessionId: 'session-1', reason: any(named: 'reason')))
          .thenAnswer((_) async {});

      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
        leaseRenewInterval: const Duration(milliseconds: 25),
        suppressParentLeaseRenewForTest: true,
      );
      await controller.load();
      await Future<void>.delayed(const Duration(milliseconds: 90));

      final ticksBeforeEnd = controller.suppressedLeaseRenewCount.value;
      expect(ticksBeforeEnd, greaterThanOrEqualTo(2));
      verifyNever(() => repository.renew(sessionId: any(named: 'sessionId')));

      final ended = await controller.endSession();
      expect(ended, isTrue);
      final countAtEnd = controller.suppressedLeaseRenewCount.value;
      await Future<void>.delayed(const Duration(milliseconds: 70));
      expect(controller.suppressedLeaseRenewCount.value, countAtEnd);
    });

    test('guard ordering prevents child, inactive, terminal, and closed controllers from suppressing', () async {
      final accepted = _session(
        status: RemoteSessionStatus.accepted,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );
      final ended = _session(
        status: RemoteSessionStatus.ended,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );

      // Child controller
      when(() => repository.fetchById('session-1')).thenAnswer(
        (_) async => _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        ),
      );
      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'child',
        suppressParentLeaseRenewForTest: true,
      );
      await controller.load();
      expect(await controller.renewLease(), isFalse);
      expect(controller.suppressedLeaseRenewCount.value, 0);

      // Inactive (accepted) Parent controller
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => accepted);
      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
        suppressParentLeaseRenewForTest: true,
      );
      await controller.load();
      expect(await controller.renewLease(), isFalse);
      expect(controller.suppressedLeaseRenewCount.value, 0);

      // Terminal (ended) Parent controller
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => ended);
      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
        suppressParentLeaseRenewForTest: true,
      );
      await controller.load();
      expect(await controller.renewLease(), isFalse);
      expect(controller.suppressedLeaseRenewCount.value, 0);

      // Closed Parent controller
      controller.onClose();
      expect(await controller.renewLease(), isFalse);
      expect(controller.suppressedLeaseRenewCount.value, 0);
    });

    test('endSession, ICE fetch, and signal watching remain operational while renewal is suppressed', () async {
      final active = _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );
      final signalController = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => active);
      when(() => repository.watchSignals('session-1')).thenAnswer((_) => signalController.stream);
      when(() => repository.fetchIceConfig('session-1')).thenAnswer(
        (_) async => const IceConfig(
          iceServers: [
            IceServerConfig(urls: ['stun:stun.l.google.com:19302']),
          ],
          turnConfigured: true,
        ),
      );
      when(() => repository.end(sessionId: 'session-1', reason: any(named: 'reason')))
          .thenAnswer((_) async {});

      final fakePeer = _FakePeerConnection();
      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
        peerConnectionFactory: (_) async => fakePeer,
        speakerphoneHandler: (_) async {},
        iceDisconnectGrace: const Duration(milliseconds: 10),
        iceRestartBackoff: const [Duration(milliseconds: 10)],
        suppressParentLeaseRenewForTest: true,
      );
      await controller.load();
      await controller.join();

      expect(await controller.renewLease(), isFalse);
      expect(controller.suppressedLeaseRenewCount.value, 1);

      fakePeer.onIceConnectionState?.call(RTCIceConnectionState.RTCIceConnectionStateFailed);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      verify(() => repository.fetchIceConfig('session-1')).called(greaterThanOrEqualTo(2));
      verify(() => repository.watchSignals('session-1')).called(1);

      final ended = await controller.endSession();
      expect(ended, isTrue);
      verify(() => repository.end(sessionId: 'session-1', reason: any(named: 'reason'))).called(1);
      verifyNever(() => repository.renew(sessionId: any(named: 'sessionId')));
      await signalController.close();
    });

    test('in-flight renewal guard rejects overlapping renewLease without duplicate call or suppression', () async {
      final active = _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );
      final renewCompleter = Completer<RemoteSession>();
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => active);
      when(() => repository.renew(sessionId: 'session-1'))
          .thenAnswer((_) => renewCompleter.future);

      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
      );
      await controller.load();

      final firstFuture = controller.renewLease();
      await pumpEventQueue();
      verify(() => repository.renew(sessionId: 'session-1')).called(1);

      final secondResult = await controller.renewLease();
      expect(secondResult, isFalse);
      verifyNever(() => repository.renew(sessionId: any(named: 'sessionId')));
      expect(controller.suppressedLeaseRenewCount.value, 0);

      renewCompleter.complete(active);
      expect(await firstFuture, isTrue);

      when(() => repository.renew(sessionId: 'session-1')).thenAnswer((_) async => active);
      expect(await controller.renewLease(), isTrue);
      verify(() => repository.renew(sessionId: 'session-1')).called(1);
      expect(controller.suppressedLeaseRenewCount.value, 0);
    });

    testWidgets('onClose stops periodic lease timer on active Parent controller under suppression', (tester) async {
      final active = _session(
        status: RemoteSessionStatus.active,
        expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        kind: SessionKind.audio,
      );
      when(() => repository.fetchById('session-1')).thenAnswer((_) async => active);

      controller.onClose();
      controller = RemoteSessionController(
        remoteSessionRepository: repository,
        session: SessionService(),
        deviceAdmin: deviceAdmin,
        sessionId: 'session-1',
        role: 'parent',
        suppressParentLeaseRenewForTest: true,
      );
      unawaited(controller.load());
      await tester.pump();

      await tester.pump(const Duration(seconds: 35));
      final countBeforeClose = controller.suppressedLeaseRenewCount.value;
      expect(countBeforeClose, 1);

      controller.onClose();
      await tester.pump(const Duration(minutes: 3));

      expect(controller.suppressedLeaseRenewCount.value, countBeforeClose);
      verifyNever(() => repository.renew(sessionId: any(named: 'sessionId')));
    });
  });
}

class _DelayedClosePeerConnection extends _FakePeerConnection {
  _DelayedClosePeerConnection(this._closeFuture, this._onClosed);

  final Future<void> _closeFuture;
  final VoidCallback _onClosed;

  @override
  Future<void> close() async {
    await _closeFuture;
    _onClosed();
    closed = true;
  }
}
