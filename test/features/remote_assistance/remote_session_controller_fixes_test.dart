import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/remote_assistance/remote_assistance_page.dart';
import 'package:parent_control/features/remote_assistance/remote_session_controller.dart';

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _MockRemoteConsentRepository extends Mock
    implements RemoteConsentRepository {}

class _MockDeviceAdminService extends Mock implements DeviceAdminService {}

class _MockRTCVideoRenderer extends Mock implements RTCVideoRenderer {}

class _MockRTCPeerConnection extends Mock implements RTCPeerConnection {
  @override
  void Function(RTCIceConnectionState)? onIceConnectionState;
}

class _MockRTCRtpSender extends Mock implements RTCRtpSender {}

class _MockRTCRtpTransceiver extends Mock implements RTCRtpTransceiver {}

class _FakeRTCSessionDescription extends Fake
    implements RTCSessionDescription {}

class _FakeMediaStreamTrack extends Fake implements MediaStreamTrack {
  _FakeMediaStreamTrack(this.kind);
  @override
  final String kind;
  @override
  bool enabled = true;
  bool stopped = false;
  bool disposed = false;

  @override
  Future<void> stop() async {
    stopped = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _FakeMediaStream extends Fake implements MediaStream {
  _FakeMediaStream(this._audioTracks, this._videoTracks);
  final List<MediaStreamTrack> _audioTracks;
  final List<MediaStreamTrack> _videoTracks;

  @override
  List<MediaStreamTrack> getAudioTracks() => List.unmodifiable(_audioTracks);

  @override
  List<MediaStreamTrack> getVideoTracks() => List.unmodifiable(_videoTracks);

  @override
  List<MediaStreamTrack> getTracks() => [..._audioTracks, ..._videoTracks];

  @override
  Future<void> removeTrack(
    MediaStreamTrack track, {
    bool removeFromNative = true,
  }) async {
    _audioTracks.remove(track);
    _videoTracks.remove(track);
  }

  @override
  Future<void> dispose() async {}
}

class _LiveMutableMediaStream extends Fake implements MediaStream {
  _LiveMutableMediaStream(this._audioTracks, this._videoTracks);
  final List<MediaStreamTrack> _audioTracks;
  final List<MediaStreamTrack> _videoTracks;

  @override
  List<MediaStreamTrack> getAudioTracks() => _audioTracks;

  @override
  List<MediaStreamTrack> getVideoTracks() => _videoTracks;

  @override
  List<MediaStreamTrack> getTracks() => [..._audioTracks, ..._videoTracks];

  @override
  Future<void> removeTrack(
    MediaStreamTrack track, {
    bool removeFromNative = true,
  }) async {
    _audioTracks.remove(track);
    _videoTracks.remove(track);
  }

  @override
  Future<void> dispose() async {}
}

RemoteSession _videoSession({String status = 'active'}) {
  return RemoteSession(
    id: 'sess-1',
    familyId: 'fam-1',
    deviceId: 'dev-1',
    parentUserId: 'u-parent',
    childUserId: 'u-child',
    kind: SessionKind.video,
    status: RemoteSessionStatus.fromWire(status),
    requestedAt: DateTime.utc(2026, 12, 16, 11, 0),
    acceptedAt: DateTime.utc(2026, 12, 16, 11, 0),
    consentRecorded: true,
    expiresAt: DateTime.utc(2026, 12, 16, 12, 0),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    registerFallbackValue(SignalKind.offer);
    registerFallbackValue(SessionKind.audio);
    registerFallbackValue(RTCRtpMediaType.RTCRtpMediaTypeAudio);
    registerFallbackValue(RTCRtpTransceiverInit());
    registerFallbackValue(RTCDataChannelInit());
    registerFallbackValue(_FakeRTCSessionDescription());
    registerFallbackValue(_MockRTCRtpSender());
  });

  late _MockRemoteSessionRepository repo;
  late _MockDeviceAdminService deviceAdmin;
  late _MockRTCVideoRenderer renderer;
  late SessionService sessionService;

  setUp(() {
    Get.testMode = true;
    repo = _MockRemoteSessionRepository();
    deviceAdmin = _MockDeviceAdminService();
    renderer = _MockRTCVideoRenderer();
    sessionService = SessionService()..userId.value = 'u-parent';

    when(() => renderer.value).thenReturn(RTCVideoValue.empty);
    when(() => renderer.dispose()).thenAnswer((_) async {});
    when(() => deviceAdmin.events).thenAnswer((_) => const Stream.empty());
  });

  tearDown(() {
    Get.reset();
  });

  test('FN06-01: kVideoAssistanceEnabled is enabled', () {
    expect(kVideoAssistanceEnabled, isTrue);
  });

  test(
    'BUG-FN06-01: promotes hasFirstVideoFrame and isVideoFlowing when decoded frames advance without onFirstFrameRendered',
    () async {
      final peer = _MockRTCPeerConnection();
      var sampleCall = 0;
      when(() => peer.getStats()).thenAnswer((_) async {
        sampleCall++;
        return [
          StatsReport('audio-1', 'inbound-rtp', 0, {
            'kind': 'audio',
            'packetsReceived': sampleCall * 10,
            'bytesReceived': sampleCall * 500,
          }),
          StatsReport('video-1', 'inbound-rtp', 0, {
            'kind': 'video',
            'packetsReceived': sampleCall * 25,
            'bytesReceived': sampleCall * 2500,
            'framesDecoded': sampleCall * 12,
          }),
        ];
      });

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
      );

      controller.session.value = _videoSession();
      controller.isConnected.value = true;
      controller.isRemoteVideoActive.value = true;
      controller.hasFirstVideoFrame.value = false;

      // Sample 1 establishes baseline; sample 2 advances decoded frames.
      await controller.sampleMediaStatsForTest(peer);
      await controller.sampleMediaStatsForTest(peer);

      expect(controller.hasFirstVideoFrame.value, isTrue);
      expect(controller.isVideoFlowing.value, isTrue);
      expect(controller.mediaStats.value?.videoFramesDecoded, 24);
    },
  );

  test(
    'FN06.02-28..39: Partial permission revocation stops only the revoked track while revoking both terminates capture',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _FakeMediaStream([audioTrack], [videoTrack]);
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);

      // 1) Camera revoked only -> stops videoTrack, preserves audioTrack.
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: false,
        ),
      );
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();

      await controller.checkPermissionsForTest(localStream: stream);

      expect(controller.cameraRevokedInSession.value, isTrue);
      expect(controller.microphoneRevokedInSession.value, isFalse);
      expect(videoTrack.stopped, isTrue);
      expect(audioTrack.stopped, isFalse);
      expect(controller.hasLiveLocalCaptureTracks(), isTrue);
      expect(controller.sharingStopped.value, isFalse);

      // 2) Both revoked -> terminates capture and locks canJoin = false.
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: false,
          cameraGranted: false,
        ),
      );
      await controller.checkPermissionsForTest();
      await Future<void>.delayed(Duration.zero);

      expect(controller.sharingStopped.value, isTrue);
      expect(controller.canJoin, isFalse);
    },
  );

  test(
    'FN06.03-7.2: Microphone-only revocation stops audioTrack and preserves videoTrack',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _FakeMediaStream([audioTrack], [videoTrack]);
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: false,
          cameraGranted: true,
        ),
      );
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();

      await controller.checkPermissionsForTest(localStream: stream);

      expect(controller.microphoneRevokedInSession.value, isTrue);
      expect(controller.cameraRevokedInSession.value, isFalse);
      expect(audioTrack.stopped, isTrue);
      expect(videoTrack.stopped, isFalse);
      expect(controller.hasLiveLocalCaptureTracks(), isTrue);
      expect(controller.sharingStopped.value, isFalse);
    },
  );

  test(
    'FN06.04-IssueA: revokeModalityConsent(audio) handles live MediaStream track list mutation without ConcurrentModificationError',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await controller.revokeModalityConsent(SessionKind.audio);

      expect(controller.microphoneRevokedInSession.value, isTrue);
      expect(controller.cameraRevokedInSession.value, isFalse);
      expect(audioTrack.stopped, isTrue);
      expect(videoTrack.stopped, isFalse);
      expect(controller.hasLiveLocalCaptureTracks(), isTrue);
      expect(controller.sharingStopped.value, isFalse);
    },
  );

  test(
    'FN06.06-IssueA: Parent stays Active with Audio unavailable + Video live when Child revokes Audio consent',
    () async {
      final consentRepo = _MockRemoteConsentRepository();
      when(() => consentRepo.fetchForDevice('dev-1')).thenAnswer(
        (_) async => const DeviceRemoteConsents(
          deviceId: 'dev-1',
          audio: ModalityConsent(
            kind: SessionKind.audio,
            status: ModalityConsentStatus.disabled,
            enabled: false,
            version: 2,
          ),
          video: ModalityConsent(
            kind: SessionKind.video,
            status: ModalityConsentStatus.enabled,
            enabled: true,
            version: 2,
          ),
          isServerConfirmed: true,
        ),
      );
      final peer = _MockRTCPeerConnection();
      var sampleCall = 0;
      when(() => peer.getStats()).thenAnswer((_) async {
        sampleCall++;
        final audioPkts = sampleCall <= 2 ? sampleCall * 100 : 200;
        final audioBytes = sampleCall <= 2 ? sampleCall * 5000 : 10000;
        return [
          StatsReport('audio-1', 'inbound-rtp', 0, {
            'kind': 'audio',
            'packetsReceived': audioPkts,
            'bytesReceived': audioBytes,
          }),
          StatsReport('video-1', 'inbound-rtp', 0, {
            'kind': 'video',
            'packetsReceived': sampleCall * 100,
            'bytesReceived': sampleCall * 25000,
            'framesDecoded': sampleCall * 30,
          }),
        ];
      });
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        remoteConsentRepository: consentRepo,
        session: SessionService()..userId.value = 'u-parent',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        audioIdleTimeout: const Duration(milliseconds: 50),
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.isConnected.value = true;
      controller.isRemoteVideoActive.value = true;
      controller.hasFirstVideoFrame.value = true;

      await controller.sampleMediaStatsForTest(peer);
      await controller.sampleMediaStatsForTest(peer);
      expect(controller.isAudioFlowing.value, isTrue);
      expect(controller.isVideoFlowing.value, isTrue);
      expect(controller.isMediaFlowing.value, isTrue);
      expect(controller.statusLabel, 'Active');

      await Future<void>.delayed(const Duration(milliseconds: 70));
      await controller.sampleMediaStatsForTest(peer);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(controller.isAudioFlowing.value, isFalse);
      expect(controller.isVideoFlowing.value, isTrue);
      expect(controller.isMediaFlowing.value, isTrue);
      expect(controller.statusLabel, 'Active');
      expect(controller.microphoneRevokedInSession.value, isTrue);
      expect(controller.cameraRevokedInSession.value, isFalse);
      expect(controller.connectionWarning.value, isNull);
    },
  );

  test(
    'FN06.06-Network: Genuine network disconnect still transitions Parent to Reconnecting',
    () async {
      final consentRepo = _MockRemoteConsentRepository();
      when(() => consentRepo.fetchForDevice('dev-1')).thenAnswer(
        (_) async => const DeviceRemoteConsents(
          deviceId: 'dev-1',
          audio: ModalityConsent(
            kind: SessionKind.audio,
            status: ModalityConsentStatus.enabled,
            enabled: true,
            version: 2,
          ),
          video: ModalityConsent(
            kind: SessionKind.video,
            status: ModalityConsentStatus.enabled,
            enabled: true,
            version: 2,
          ),
          isServerConfirmed: true,
        ),
      );
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        remoteConsentRepository: consentRepo,
        session: SessionService()..userId.value = 'u-parent',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.isConnected.value = true;

      controller.onMediaDisconnectedForTest();
      await controller.reconcileDisconnectWithConsentForTest();

      expect(controller.isConnected.value, isFalse);
      expect(controller.statusLabel, 'Reconnecting');
      expect(
        controller.connectionWarning.value,
        'Network connection interrupted. Attempting to reconnect...',
      );
    },
  );

  test(
    'FN06.07-IssueB: Parent stays Active with Video unavailable + Audio live when Child revokes Video consent',
    () async {
      final consentRepo = _MockRemoteConsentRepository();
      when(() => consentRepo.fetchForDevice('dev-1')).thenAnswer(
        (_) async => const DeviceRemoteConsents(
          deviceId: 'dev-1',
          audio: ModalityConsent(
            kind: SessionKind.audio,
            status: ModalityConsentStatus.enabled,
            enabled: true,
            version: 2,
          ),
          video: ModalityConsent(
            kind: SessionKind.video,
            status: ModalityConsentStatus.disabled,
            enabled: false,
            version: 2,
          ),
          isServerConfirmed: true,
        ),
      );
      final peer = _MockRTCPeerConnection();
      var sampleCall = 0;
      when(() => peer.getStats()).thenAnswer((_) async {
        sampleCall++;
        final videoPkts = sampleCall <= 2 ? sampleCall * 100 : 200;
        final videoBytes = sampleCall <= 2 ? sampleCall * 25000 : 50000;
        final videoFrames = sampleCall <= 2 ? sampleCall * 30 : 60;
        return [
          StatsReport('audio-1', 'inbound-rtp', 0, {
            'kind': 'audio',
            'packetsReceived': sampleCall * 100,
            'bytesReceived': sampleCall * 5000,
          }),
          StatsReport('video-1', 'inbound-rtp', 0, {
            'kind': 'video',
            'packetsReceived': videoPkts,
            'bytesReceived': videoBytes,
            'framesDecoded': videoFrames,
          }),
        ];
      });
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        remoteConsentRepository: consentRepo,
        session: SessionService()..userId.value = 'u-parent',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        audioIdleTimeout: const Duration(milliseconds: 50),
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.isConnected.value = true;
      controller.isRemoteVideoActive.value = true;
      controller.hasFirstVideoFrame.value = true;

      await controller.sampleMediaStatsForTest(peer);
      await controller.sampleMediaStatsForTest(peer);
      expect(controller.isAudioFlowing.value, isTrue);
      expect(controller.isVideoFlowing.value, isTrue);
      expect(controller.statusLabel, 'Active');

      await Future<void>.delayed(const Duration(milliseconds: 70));
      await controller.sampleMediaStatsForTest(peer);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      expect(controller.isAudioFlowing.value, isTrue);
      expect(controller.isVideoFlowing.value, isFalse);
      expect(controller.isMediaFlowing.value, isTrue);
      expect(controller.statusLabel, 'Active');
      expect(controller.cameraRevokedInSession.value, isTrue);
      expect(controller.microphoneRevokedInSession.value, isFalse);
      expect(controller.connectionWarning.value, isNull);
    },
  );

  test(
    'FN06.07-ConsentRepoError: Consent repository error fails closed to Reconnecting on disconnect',
    () async {
      final consentRepo = _MockRemoteConsentRepository();
      when(
        () => consentRepo.fetchForDevice('dev-1'),
      ).thenThrow(Exception('network timeout'));
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        remoteConsentRepository: consentRepo,
        session: SessionService()..userId.value = 'u-parent',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.isConnected.value = true;

      controller.onMediaDisconnectedForTest();
      await controller.reconcileDisconnectWithConsentForTest();

      expect(controller.isConnected.value, isFalse);
      expect(controller.statusLabel, 'Reconnecting');
      expect(
        controller.connectionWarning.value,
        'Network connection interrupted. Attempting to reconnect...',
      );
    },
  );

  test(
    'FN06.12-ApproachA: Revoking Video during combined session stops only video track and leaves audio track live',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await controller.revokeModalityConsent(SessionKind.video);

      expect(controller.cameraRevokedInSession.value, isTrue);
      expect(controller.microphoneRevokedInSession.value, isFalse);
      expect(videoTrack.stopped, isTrue);
      expect(audioTrack.stopped, isFalse);
      expect(controller.hasLiveLocalCaptureTracks(), isTrue);
      expect(controller.sharingStopped.value, isFalse);

      // Revoking remaining Audio stops all media without duplicate errors.
      await controller.revokeModalityConsent(SessionKind.audio);
      expect(controller.sharingStopped.value, isTrue);
    },
  );

  test(
    'FN06.12-ServiceGuard: probeAudioAssistanceServiceRunning() == false does not terminate video after Audio consent revocation',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      var serviceRunning = true;
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => serviceRunning);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await controller.revokeModalityConsent(SessionKind.audio);
      serviceRunning = false;
      await controller.checkPermissionsForTest();

      expect(controller.microphoneRevokedInSession.value, isTrue);
      expect(controller.cameraRevokedInSession.value, isFalse);
      expect(videoTrack.stopped, isFalse);
      expect(controller.sharingStopped.value, isFalse);
    },
  );

  test(
    'FN06.13-1: Audio revocation initiates single renegotiate=true offer (revoked_kind=audio) and preserves video track',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      final videoSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => videoSender.track).thenReturn(videoTrack);
      when(
        () => peer.getSenders(),
      ).thenAnswer((_) async => [audioSender, videoSender]);
      when(() => peer.removeTrack(audioSender)).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer(
        (_) async => RTCSessionDescription(
          'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n',
          'offer',
        ),
      );
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await controller.revokeModalityConsentForTest(
        SessionKind.audio,
        peer: peer,
      );

      expect(controller.microphoneRevokedInSession.value, isTrue);
      expect(controller.cameraRevokedInSession.value, isFalse);
      expect(audioTrack.stopped, isTrue);
      expect(videoTrack.stopped, isFalse);
      expect(controller.sharingStopped.value, isFalse);
      expect(controller.negotiationGenerationForTest, 1);
      expect(controller.pendingOfferGenerationForTest, 1);
      expect(controller.localOfferPendingForTest, isTrue);

      final captured = verify(
        () => repo.sendSignal(
          sessionId: 'sess-1',
          kind: SignalKind.offer,
          payload: captureAny(named: 'payload'),
        ),
      ).captured;
      expect(captured, hasLength(1));
      final payload = Map<String, dynamic>.from(captured.single as Map);
      expect(payload['renegotiate'], isTrue);
      expect(payload['revoked_kind'], 'audio');
      expect(payload['gen'], 1);
      verify(() => peer.removeTrack(audioSender)).called(1);
      verifyNever(() => peer.removeTrack(videoSender));
    },
  );

  test(
    'FN06.13-2: Video revocation initiates single renegotiate=true offer (revoked_kind=video) and preserves audio track',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      final videoSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => videoSender.track).thenReturn(videoTrack);
      when(
        () => peer.getSenders(),
      ).thenAnswer((_) async => [audioSender, videoSender]);
      when(() => peer.removeTrack(videoSender)).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer(
        (_) async => RTCSessionDescription(
          'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n',
          'offer',
        ),
      );
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await controller.revokeModalityConsentForTest(
        SessionKind.video,
        peer: peer,
      );

      expect(controller.cameraRevokedInSession.value, isTrue);
      expect(controller.microphoneRevokedInSession.value, isFalse);
      expect(videoTrack.stopped, isTrue);
      expect(audioTrack.stopped, isFalse);
      expect(controller.sharingStopped.value, isFalse);
      expect(controller.negotiationGenerationForTest, 1);

      final captured = verify(
        () => repo.sendSignal(
          sessionId: 'sess-1',
          kind: SignalKind.offer,
          payload: captureAny(named: 'payload'),
        ),
      ).captured;
      expect(captured, hasLength(1));
      final payload = Map<String, dynamic>.from(captured.single as Map);
      expect(payload['renegotiate'], isTrue);
      expect(payload['revoked_kind'], 'video');
      expect(payload['gen'], 1);
      verify(() => peer.removeTrack(videoSender)).called(1);
      verifyNever(() => peer.removeTrack(audioSender));
    },
  );

  test(
    'FN06.13-3: Concurrent Audio + Video revocations serialize cleanly and terminate capture once both are revoked',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      final videoSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => videoSender.track).thenReturn(videoTrack);
      when(
        () => peer.getSenders(),
      ).thenAnswer((_) async => [audioSender, videoSender]);
      when(() => peer.removeTrack(any())).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return RTCSessionDescription(
          'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n',
          'offer',
        );
      });
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(() => peer.close()).thenAnswer((_) async {});
      when(() => peer.dispose()).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await Future.wait([
        controller.revokeModalityConsentForTest(SessionKind.audio, peer: peer),
        controller.revokeModalityConsentForTest(SessionKind.video, peer: peer),
      ]);

      expect(audioTrack.stopped, isTrue);
      expect(videoTrack.stopped, isTrue);
      expect(controller.sharingStopped.value, isTrue);
      expect(controller.canJoin, isFalse);
      expect(controller.isRenegotiating.value, isFalse);
      verifyNever(
        () => repo.sendSignal(
          sessionId: 'sess-1',
          kind: SignalKind.offer,
          payload: any(named: 'payload'),
        ),
      );
    },
  );

  test(
    'FN06.13-4: Rejects duplicate/stale offers (gen <= lastRemoteOfferGen) and stale answers (gen != pendingOfferGeneration)',
    () async {
      final peer = _MockRTCPeerConnection();
      when(() => peer.setRemoteDescription(any())).thenAnswer((_) async {});
      when(() => peer.createAnswer(any())).thenAnswer(
        (_) async => RTCSessionDescription('v=0\r\nanswer\r\n', 'answer'),
      );
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});

      final parentController = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
      );
      parentController.session.value = _videoSession();
      parentController.isConnected.value = true;

      // Apply gen=2 renegotiate offer -> accepted & answered.
      await parentController.applySignalForTest(
        peer,
        WebRtcSignal(
          id: 'sig-2',
          sessionId: 'sess-1',
          fromUserId: 'u-child',
          kind: SignalKind.offer,
          payload: {
            'sdp': 'v=0\r\noffer2\r\n',
            'type': 'offer',
            'renegotiate': true,
            'revoked_kind': 'audio',
            'gen': 2,
          },
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );
      // Duplicate gen=2 and stale gen=1 -> both ignored.
      await parentController.applySignalForTest(
        peer,
        WebRtcSignal(
          id: 'sig-2-dup',
          sessionId: 'sess-1',
          fromUserId: 'u-child',
          kind: SignalKind.offer,
          payload: {
            'sdp': 'v=0\r\noffer2\r\n',
            'type': 'offer',
            'renegotiate': true,
            'revoked_kind': 'audio',
            'gen': 2,
          },
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );
      await parentController.applySignalForTest(
        peer,
        WebRtcSignal(
          id: 'sig-1-stale',
          sessionId: 'sess-1',
          fromUserId: 'u-child',
          kind: SignalKind.offer,
          payload: {
            'sdp': 'v=0\r\noffer1\r\n',
            'type': 'offer',
            'renegotiate': true,
            'revoked_kind': 'video',
            'gen': 1,
          },
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );

      verify(
        () => repo.sendSignal(
          sessionId: 'sess-1',
          kind: SignalKind.answer,
          payload: any(named: 'payload'),
        ),
      ).called(1);
      expect(parentController.microphoneRevokedInSession.value, isTrue);
      expect(parentController.cameraRevokedInSession.value, isFalse);

      // Child side: stale answer with gen=0 while pendingOfferGeneration==1 is ignored.
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final childPeer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => childPeer.getSenders()).thenAnswer((_) async => [audioSender]);
      when(
        () => childPeer.removeTrack(audioSender),
      ).thenAnswer((_) async => true);
      when(() => childPeer.createOffer(any())).thenAnswer(
        (_) async => RTCSessionDescription('v=0\r\noffer\r\n', 'offer'),
      );
      when(() => childPeer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => childPeer.setRemoteDescription(any()),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final childController = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      childController.session.value = _videoSession();
      await childController.checkPermissionsForTest(localStream: stream);
      await childController.revokeModalityConsentForTest(
        SessionKind.audio,
        peer: childPeer,
      );
      expect(childController.pendingOfferGenerationForTest, 1);

      await childController.applySignalForTest(
        childPeer,
        WebRtcSignal(
          id: 'ans-stale',
          sessionId: 'sess-1',
          fromUserId: 'u-parent',
          kind: SignalKind.answer,
          payload: {'sdp': 'v=0\r\nans\r\n', 'type': 'answer', 'gen': 0},
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );
      verifyNever(() => childPeer.setRemoteDescription(any()));
      expect(childController.localOfferPendingForTest, isTrue);

      await childController.applySignalForTest(
        childPeer,
        WebRtcSignal(
          id: 'ans-1',
          sessionId: 'sess-1',
          fromUserId: 'u-parent',
          kind: SignalKind.answer,
          payload: {'sdp': 'v=0\r\nans\r\n', 'type': 'answer', 'gen': 1},
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );
      verify(() => childPeer.setRemoteDescription(any())).called(1);
      expect(childController.localOfferPendingForTest, isFalse);
    },
  );

  test(
    'FN06.13-5: Parent glare (localOfferPending=true when renegotiate=true arrives) rolls back and sends answer',
    () async {
      final peer = _MockRTCPeerConnection();
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(() => peer.setRemoteDescription(any())).thenAnswer((_) async {});
      when(() => peer.createAnswer(any())).thenAnswer(
        (_) async => RTCSessionDescription('v=0\r\nans-glare\r\n', 'answer'),
      );
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.isConnected.value = true;
      controller.setLocalOfferPendingForTest(true);

      await controller.applySignalForTest(
        peer,
        WebRtcSignal(
          id: 'sig-glare',
          sessionId: 'sess-1',
          fromUserId: 'u-child',
          kind: SignalKind.offer,
          payload: {
            'sdp': 'v=0\r\noffer-glare\r\n',
            'type': 'offer',
            'renegotiate': true,
            'revoked_kind': 'video',
            'gen': 1,
          },
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );

      expect(controller.localOfferPendingForTest, isFalse);
      expect(controller.cameraRevokedInSession.value, isTrue);
      final localDescs = verify(
        () => peer.setLocalDescription(captureAny()),
      ).captured;
      expect(
        localDescs.map((d) => (d as RTCSessionDescription).type),
        containsAll(['rollback', 'answer']),
      );
      verify(
        () => repo.sendSignal(
          sessionId: 'sess-1',
          kind: SignalKind.answer,
          payload: any(named: 'payload'),
        ),
      ).called(1);
    },
  );

  test(
    'FN06.13-6: Renegotiation failure sets renegotiationError and clears localOfferPending without throwing',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => peer.getSenders()).thenAnswer((_) async => [audioSender]);
      when(() => peer.removeTrack(audioSender)).thenAnswer((_) async => true);
      when(
        () => peer.createOffer(any()),
      ).thenThrow(Exception('SDP createOffer failed'));
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await controller.revokeModalityConsentForTest(
        SessionKind.audio,
        peer: peer,
      );

      expect(controller.renegotiationError.value, isNotNull);
      expect(controller.isRenegotiating.value, isFalse);
      expect(controller.localOfferPendingForTest, isFalse);
      expect(audioTrack.stopped, isTrue);
      expect(videoTrack.stopped, isFalse);
    },
  );

  test(
    'FN06.15-1: Replayed initial Parent offer does not clear Child pending renegotiation offer before answer arrives',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final childPeer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => childPeer.getSenders()).thenAnswer((_) async => [audioSender]);
      when(
        () => childPeer.removeTrack(audioSender),
      ).thenAnswer((_) async => true);
      when(() => childPeer.createOffer(any())).thenAnswer(
        (_) async => RTCSessionDescription('v=0\r\nreneg-offer\r\n', 'offer'),
      );
      when(() => childPeer.createAnswer(any())).thenAnswer(
        (_) async => RTCSessionDescription('v=0\r\ninit-answer\r\n', 'answer'),
      );
      when(() => childPeer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => childPeer.setRemoteDescription(any()),
      ).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final childController = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      childController.session.value = _videoSession();

      final initialOffer = WebRtcSignal(
        id: 'offer-init',
        sessionId: 'sess-1',
        fromUserId: 'u-parent',
        kind: SignalKind.offer,
        payload: {'sdp': 'v=0\r\ninit-offer\r\n', 'type': 'offer'},
        createdAt: DateTime.utc(2026, 12, 18),
      );
      await childController.applySignalForTest(childPeer, initialOffer);
      childController.isConnected.value = true;

      await childController.checkPermissionsForTest(localStream: stream);
      await childController.revokeModalityConsentForTest(
        SessionKind.audio,
        peer: childPeer,
      );
      expect(childController.localOfferPendingForTest, isTrue);
      expect(childController.pendingOfferGenerationForTest, 1);

      clearInteractions(childPeer);

      await childController.applySignalForTest(childPeer, initialOffer);
      expect(childController.localOfferPendingForTest, isTrue);
      verifyNever(() => childPeer.setRemoteDescription(any()));
      verifyNever(() => childPeer.createAnswer(any()));

      await childController.applySignalForTest(
        childPeer,
        WebRtcSignal(
          id: 'ans-1',
          sessionId: 'sess-1',
          fromUserId: 'u-parent',
          kind: SignalKind.answer,
          payload: {'sdp': 'v=0\r\nans-1\r\n', 'type': 'answer', 'gen': 1},
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );
      verify(() => childPeer.setRemoteDescription(any())).called(1);
      expect(childController.localOfferPendingForTest, isFalse);
    },
  );

  test(
    'FN06.15-2: Child glare (!isConnected, localOfferPending=true) rolls back local offer and answers Parent offer with inbound gen',
    () async {
      final peer = _MockRTCPeerConnection();
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(() => peer.setRemoteDescription(any())).thenAnswer((_) async {});
      when(() => peer.createAnswer(any())).thenAnswer(
        (_) async => RTCSessionDescription('v=0\r\nchild-ans\r\n', 'answer'),
      );
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});

      final childController = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      childController.session.value = _videoSession();
      childController.isConnected.value = false;
      childController.setLocalOfferPendingForTest(true);

      await childController.applySignalForTest(
        peer,
        WebRtcSignal(
          id: 'sig-parent-offer-glare',
          sessionId: 'sess-1',
          fromUserId: 'u-parent',
          kind: SignalKind.offer,
          payload: {
            'sdp': 'v=0\r\nparent-offer\r\n',
            'type': 'offer',
            'gen': 3,
          },
          createdAt: DateTime.utc(2026, 12, 18),
        ),
      );

      expect(childController.localOfferPendingForTest, isFalse);
      expect(childController.pendingOfferGenerationForTest, isNull);
      expect(childController.connectionWarning.value, isNull);
      final localDescs = verify(
        () => peer.setLocalDescription(captureAny()),
      ).captured;
      expect(
        localDescs.map((d) => (d as RTCSessionDescription).type).toList(),
        ['rollback', 'answer'],
      );
      verify(() => peer.setRemoteDescription(any())).called(1);
      final sentPayload =
          verify(
                () => repo.sendSignal(
                  sessionId: 'sess-1',
                  kind: SignalKind.answer,
                  payload: captureAny(named: 'payload'),
                ),
              ).captured.single
              as Map<String, dynamic>;
      expect(sentPayload['gen'], 3);
      expect(sentPayload['type'], 'answer');
    },
  );

  test(
    'FN06.15-3: OS camera permission revocation during combined video session stops video track and renegotiates with revoked_kind=video',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      final videoSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => videoSender.track).thenReturn(videoTrack);
      when(
        () => peer.getSenders(),
      ).thenAnswer((_) async => [audioSender, videoSender]);
      when(() => peer.removeTrack(videoSender)).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer(
        (_) async =>
            RTCSessionDescription('v=0\r\noffer-cam-revoked\r\n', 'offer'),
      );
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: false,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();

      await controller.checkPermissionsForTest(peer: peer, localStream: stream);

      expect(controller.cameraRevokedInSession.value, isTrue);
      expect(controller.microphoneRevokedInSession.value, isFalse);
      expect(controller.permissionDenied.value, isTrue);
      expect(controller.actionError.value?.code, 'permission_revoked');
      expect(controller.sharingStopped.value, isFalse);
      expect(videoTrack.stopped, isTrue);
      expect(audioTrack.stopped, isFalse);
      expect(controller.hasLiveLocalCaptureTracks(), isTrue);

      verify(() => peer.removeTrack(videoSender)).called(1);
      verifyNever(() => peer.removeTrack(audioSender));
      final payload =
          verify(
                () => repo.sendSignal(
                  sessionId: 'sess-1',
                  kind: SignalKind.offer,
                  payload: captureAny(named: 'payload'),
                ),
              ).captured.single
              as Map<String, dynamic>;
      expect(payload['renegotiate'], isTrue);
      expect(payload['revoked_kind'], 'video');
      expect(payload['gen'], 1);
    },
  );

  test(
    'FN06.15-4: OS microphone permission revocation during combined video session stops audio track and renegotiates with revoked_kind=audio',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      final videoSender = _MockRTCRtpSender();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => videoSender.track).thenReturn(videoTrack);
      when(
        () => peer.getSenders(),
      ).thenAnswer((_) async => [audioSender, videoSender]);
      when(() => peer.removeTrack(audioSender)).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer(
        (_) async =>
            RTCSessionDescription('v=0\r\noffer-mic-revoked\r\n', 'offer'),
      );
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: false,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();

      await controller.checkPermissionsForTest(peer: peer, localStream: stream);

      expect(controller.microphoneRevokedInSession.value, isTrue);
      expect(controller.cameraRevokedInSession.value, isFalse);
      expect(controller.permissionDenied.value, isTrue);
      expect(controller.actionError.value?.code, 'permission_revoked');
      expect(controller.sharingStopped.value, isFalse);
      expect(audioTrack.stopped, isTrue);
      expect(videoTrack.stopped, isFalse);
      expect(controller.hasLiveLocalCaptureTracks(), isTrue);

      verify(() => peer.removeTrack(audioSender)).called(1);
      verifyNever(() => peer.removeTrack(videoSender));
      final payload =
          verify(
                () => repo.sendSignal(
                  sessionId: 'sess-1',
                  kind: SignalKind.offer,
                  payload: captureAny(named: 'payload'),
                ),
              ).captured.single
              as Map<String, dynamic>;
      expect(payload['renegotiate'], isTrue);
      expect(payload['revoked_kind'], 'audio');
      expect(payload['gen'], 1);
    },
  );

  test(
    'FN06.15-5: _stopLocalTracksByKind continues remaining senders when both removeTrack and replaceTrack(null) throw',
    () async {
      final audioTrack1 = _FakeMediaStreamTrack('audio');
      final audioTrack2 = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream(
        [audioTrack1, audioTrack2],
        [videoTrack],
      );
      final peer = _MockRTCPeerConnection();
      final audioSender1 = _MockRTCRtpSender();
      final audioSender2 = _MockRTCRtpSender();
      when(() => audioSender1.track).thenReturn(audioTrack1);
      when(() => audioSender2.track).thenReturn(audioTrack2);
      when(
        () => peer.getSenders(),
      ).thenAnswer((_) async => [audioSender1, audioSender2]);
      when(
        () => peer.removeTrack(audioSender1),
      ).thenThrow(Exception('removeTrack failed'));
      when(
        () => audioSender1.replaceTrack(null),
      ).thenThrow(Exception('replaceTrack failed'));
      when(() => peer.removeTrack(audioSender2)).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer(
        (_) async => RTCSessionDescription(
          'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n',
          'offer',
        ),
      );
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      await controller.revokeModalityConsentForTest(
        SessionKind.audio,
        peer: peer,
      );

      verify(() => audioSender1.replaceTrack(null)).called(1);
      verify(() => peer.removeTrack(audioSender2)).called(1);
      expect(audioTrack1.stopped, isTrue);
      expect(audioTrack2.stopped, isTrue);
      expect(videoTrack.stopped, isFalse);
      expect(controller.isRenegotiating.value, isFalse);
    },
  );

  test(
    'FN06.15-6: Early return after createOffer when controller closes clears pending offer state',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      final offerCompleter = Completer<RTCSessionDescription>();
      final offerStarted = Completer<void>();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => peer.getSenders()).thenAnswer((_) async => [audioSender]);
      when(() => peer.removeTrack(audioSender)).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer((_) {
        if (!offerStarted.isCompleted) offerStarted.complete();
        return offerCompleter.future;
      });
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      final future = controller.revokeModalityConsentForTest(
        SessionKind.audio,
        peer: peer,
      );
      await offerStarted.future;
      expect(controller.localOfferPendingForTest, isTrue);
      expect(controller.pendingOfferGenerationForTest, isNotNull);

      controller.onClose();
      offerCompleter.complete(
        RTCSessionDescription('v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n', 'offer'),
      );
      await future;

      expect(controller.localOfferPendingForTest, isFalse);
      expect(controller.pendingOfferGenerationForTest, isNull);
      expect(controller.isRenegotiating.value, isFalse);
      verifyNever(() => peer.setLocalDescription(any()));
    },
  );

  test(
    'FN06.15-7: Early return after setLocalDescription when controller closes clears pending offer state',
    () async {
      final audioTrack = _FakeMediaStreamTrack('audio');
      final videoTrack = _FakeMediaStreamTrack('video');
      final stream = _LiveMutableMediaStream([audioTrack], [videoTrack]);
      final peer = _MockRTCPeerConnection();
      final audioSender = _MockRTCRtpSender();
      final setLocalCompleter = Completer<void>();
      final setLocalStarted = Completer<void>();
      when(() => audioSender.track).thenReturn(audioTrack);
      when(() => peer.getSenders()).thenAnswer((_) async => [audioSender]);
      when(() => peer.removeTrack(audioSender)).thenAnswer((_) async => true);
      when(() => peer.createOffer(any())).thenAnswer(
        (_) async => RTCSessionDescription(
          'v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n',
          'offer',
        ),
      );
      when(() => peer.setLocalDescription(any())).thenAnswer((_) {
        if (!setLocalStarted.isCompleted) setLocalStarted.complete();
        return setLocalCompleter.future;
      });
      when(
        () => deviceAdmin.probeAudioAssistanceServiceRunning(),
      ).thenAnswer((_) async => true);
      when(() => deviceAdmin.getCapabilities()).thenAnswer(
        (_) async => const DeviceCapabilities(
          available: true,
          microphoneGranted: true,
          cameraGranted: true,
        ),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      controller.session.value = _videoSession();
      await controller.checkPermissionsForTest(localStream: stream);

      final future = controller.revokeModalityConsentForTest(
        SessionKind.audio,
        peer: peer,
      );
      await setLocalStarted.future;
      expect(controller.localOfferPendingForTest, isTrue);
      expect(controller.pendingOfferGenerationForTest, isNotNull);

      controller.onClose();
      setLocalCompleter.complete();
      await future;

      expect(controller.localOfferPendingForTest, isFalse);
      expect(controller.pendingOfferGenerationForTest, isNull);
      expect(controller.isRenegotiating.value, isFalse);
      verifyNever(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      );
    },
  );

  test(
    'FN06.28-1: ICE connected with renderVideo=true but 0 decoded frames does NOT mark video media_ready',
    () async {
      final peer = _MockRTCPeerConnection();
      when(() => peer.getStats()).thenAnswer(
        (_) async => [
          StatsReport('video-1', 'inbound-rtp', 0, {
            'kind': 'video',
            'packetsReceived': 0,
            'bytesReceived': 0,
            'framesDecoded': 0,
          }),
        ],
      );
      when(() => renderer.value).thenReturn(
        const RTCVideoValue(width: 1280, height: 720, renderVideo: true),
      );

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.isConnected.value = true;
      controller.isRemoteVideoActive.value = true;

      await controller.sampleMediaStatsForTest(peer);
      await controller.sampleMediaStatsForTest(peer);

      expect(controller.hasFirstVideoFrame.value, isFalse);
      expect(controller.isVideoFlowing.value, isFalse);
      expect(controller.isMediaFlowing.value, isFalse);
      expect(
        controller.videoReadiness.value,
        isNot(MediaReadinessState.mediaReady),
      );
      expect(
        controller.mediaReadiness.value,
        isNot(MediaReadinessState.mediaReady),
      );
    },
  );

  test(
    'FN06.28-2: Independent audio/video readiness tracks audio ready while video blocked and vice versa',
    () async {
      final peer = _MockRTCPeerConnection();
      var sampleCall = 0;
      when(() => peer.getStats()).thenAnswer((_) async {
        sampleCall++;
        return [
          StatsReport('audio-1', 'inbound-rtp', 0, {
            'kind': 'audio',
            'packetsReceived': sampleCall * 20,
            'bytesReceived': sampleCall * 1000,
          }),
          StatsReport('video-1', 'inbound-rtp', 0, {
            'kind': 'video',
            'packetsReceived': 0,
            'bytesReceived': 0,
            'framesDecoded': 0,
          }),
        ];
      });

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.isConnected.value = true;
      controller.cameraRevokedInSession.value = true;

      await controller.sampleMediaStatsForTest(peer);
      await controller.sampleMediaStatsForTest(peer);

      expect(controller.audioReadiness.value, MediaReadinessState.mediaReady);
      expect(controller.videoReadiness.value, MediaReadinessState.blocked);
      expect(controller.mediaReadiness.value, MediaReadinessState.mediaReady);
    },
  );

  test(
    'FN06.28-3: Late peer/ICE callbacks after session ended cannot revive mediaReadiness or isConnected',
    () async {
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession(status: 'ended');
      controller.isConnected.value = false;
      controller.mediaReadiness.value = MediaReadinessState.ended;

      controller.onClose();
      controller.onMediaDisconnectedForTest();

      expect(controller.isConnected.value, isFalse);
      expect(controller.mediaReadiness.value, MediaReadinessState.ended);
    },
  );

  test(
    'FN06.28-4: Startup timer activates on ICE connect and cancels when media becomes ready',
    () async {
      final peer = _MockRTCPeerConnection();
      var sampleCall = 0;
      when(() => peer.getStats()).thenAnswer((_) async {
        sampleCall++;
        return [
          StatsReport('audio-1', 'inbound-rtp', 0, {
            'kind': 'audio',
            'packetsReceived': sampleCall * 25,
            'bytesReceived': sampleCall * 1200,
          }),
          StatsReport('video-1', 'inbound-rtp', 0, {
            'kind': 'video',
            'packetsReceived': sampleCall * 30,
            'bytesReceived': sampleCall * 15000,
            'framesDecoded': sampleCall * 10,
          }),
        ];
      });

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        mediaStartupTimeout: const Duration(milliseconds: 50),
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.isRemoteVideoActive.value = true;

      controller.onMediaConnectedForTest();
      expect(controller.isConnected.value, isTrue);
      expect(controller.hasMediaStartupTimerForTest, isTrue);
      expect(
        controller.mediaReadiness.value,
        MediaReadinessState.mediaInitializing,
      );

      await controller.sampleMediaStatsForTest(peer);
      await controller.sampleMediaStatsForTest(peer);

      expect(controller.isMediaFlowing.value, isTrue);
      expect(controller.mediaReadiness.value, MediaReadinessState.mediaReady);
      expect(controller.hasMediaStartupTimerForTest, isFalse);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(controller.mediaReadiness.value, MediaReadinessState.mediaReady);
      expect(controller.hasActivePeer.value, isTrue);
    },
  );

  test(
    'FN06.28-5: Startup timeout transitions mediaReadiness to unavailable and tears down when no media flows',
    () async {
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        audioFlowGrace: const Duration(milliseconds: 20),
        mediaStartupTimeout: const Duration(milliseconds: 40),
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;

      controller.onMediaConnectedForTest();
      expect(controller.isConnected.value, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(controller.isMediaFlowing.value, isFalse);
      expect(controller.mediaReadiness.value, MediaReadinessState.unavailable);
      expect(controller.hasActivePeer.value, isFalse);
      expect(controller.isConnected.value, isFalse);
    },
  );

  test(
    'FN06.28-6: Startup timeout does NOT override MediaReadinessState.blocked',
    () async {
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        audioFlowGrace: const Duration(milliseconds: 20),
        mediaStartupTimeout: const Duration(milliseconds: 40),
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;
      controller.permissionDenied.value = true;
      controller.microphoneRevokedInSession.value = true;
      controller.cameraRevokedInSession.value = true;
      controller.mediaReadiness.value = MediaReadinessState.blocked;

      controller.onMediaConnectedForTest();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(controller.mediaReadiness.value, MediaReadinessState.blocked);
    },
  );

  test(
    'FN06.28-7: Startup timer is cancelled on session end (onClose / teardown)',
    () async {
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        mediaStartupTimeout: const Duration(milliseconds: 40),
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;

      controller.onMediaConnectedForTest();
      expect(controller.hasMediaStartupTimerForTest, isTrue);

      controller.session.value = _videoSession(status: 'ended');
      controller.onClose();

      expect(controller.hasMediaStartupTimerForTest, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(
        controller.mediaReadiness.value,
        isNot(MediaReadinessState.unavailable),
      );
    },
  );

  test(
    'FN06.28-8: Late startup timer callback after session replacement is ignored',
    () async {
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        mediaStartupTimeout: const Duration(milliseconds: 40),
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;

      controller.onMediaConnectedForTest();
      expect(controller.hasMediaStartupTimerForTest, isTrue);

      await controller.releaseNativeResources();
      controller.hasActivePeer.value = true;
      controller.mediaReadiness.value = MediaReadinessState.mediaInitializing;

      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(controller.hasActivePeer.value, isTrue);
      expect(
        controller.mediaReadiness.value,
        MediaReadinessState.mediaInitializing,
      );
    },
  );

  test(
    'FN06.28-9: Independent audio/video timeout keeps audio mediaReady and marks video unavailable without teardown',
    () async {
      final peer = _MockRTCPeerConnection();
      var sampleCall = 0;
      when(() => peer.getStats()).thenAnswer((_) async {
        sampleCall++;
        return [
          StatsReport('audio-1', 'inbound-rtp', 0, {
            'kind': 'audio',
            'packetsReceived': sampleCall * 20,
            'bytesReceived': sampleCall * 1000,
          }),
          StatsReport('video-1', 'inbound-rtp', 0, {
            'kind': 'video',
            'packetsReceived': 0,
            'bytesReceived': 0,
            'framesDecoded': 0,
          }),
        ];
      });

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        audioFlowGrace: const Duration(milliseconds: 20),
        mediaStartupTimeout: const Duration(milliseconds: 40),
        suppressParentLeaseRenewForTest: true,
      );
      controller.session.value = _videoSession();
      controller.hasActivePeer.value = true;

      controller.onMediaConnectedForTest();
      await controller.sampleMediaStatsForTest(peer);
      await controller.sampleMediaStatsForTest(peer);

      await Future<void>.delayed(const Duration(milliseconds: 80));
      await controller.sampleMediaStatsForTest(peer);

      expect(controller.audioReadiness.value, MediaReadinessState.mediaReady);
      expect(controller.videoReadiness.value, MediaReadinessState.unavailable);
      expect(controller.mediaReadiness.value, MediaReadinessState.mediaReady);
      expect(controller.hasActivePeer.value, isTrue);
    },
  );

  test(
    'FN06.39-1: Child recoverAfterNetworkRestore and reconcileAfterResume announce ready without starting FGS/peer until Parent offer arrives',
    () async {
      final sessionStream = StreamController<RemoteSession>.broadcast();
      final signalStream = StreamController<List<WebRtcSignal>>.broadcast();
      var peerCreates = 0;

      when(() => repo.fetchById('sess-1'))
          .thenAnswer((_) async => _videoSession(status: 'active'));
      when(() => repo.watchSession('sess-1'))
          .thenAnswer((_) => sessionStream.stream);
      when(() => repo.watchSignals('sess-1'))
          .thenAnswer((_) => signalStream.stream);
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});
      when(
        () => deviceAdmin.startAssistanceService(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
        ),
      ).thenAnswer((_) async => true);

      final childSession = SessionService()..userId.value = 'u-child';
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: childSession,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
        lifecycleStateProvider: () => AppLifecycleState.resumed,
        peerConnectionFactory: (_) async {
          peerCreates += 1;
          return _MockRTCPeerConnection();
        },
      );
      addTearDown(() async {
        await controller.releaseNativeResources();
        await sessionStream.close();
        await signalStream.close();
      });

      controller.session.value = _videoSession(status: 'active');
      controller.pausedForConnectionLoss.value = true;

      await controller.recoverAfterNetworkRestore();
      expect(peerCreates, 0);
      expect(controller.hasActivePeer.value, isFalse);
      verifyNever(
        () => deviceAdmin.startAssistanceService(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
        ),
      );
      verify(
        () => repo.sendSignal(
          sessionId: 'sess-1',
          kind: SignalKind.offer,
          payload: const {'ready': true, 'sdp': '', 'type': 'offer'},
        ),
      ).called(1);

      // Reconcile on resume without a pending offer must also NOT start FGS/peer.
      await controller.reconcileAfterResume();
      expect(peerCreates, 0);
      expect(controller.hasActivePeer.value, isFalse);
    },
  );

  test(
    'FN06.39-2: Stale pre-teardown Parent offer replayed after native Closed teardown is ignored and does not trigger Child join',
    () async {
      final sessionStream = StreamController<RemoteSession>.broadcast();
      final signalStream = StreamController<List<WebRtcSignal>>.broadcast();
      var peerCreates = 0;
      final peer1 = _MockRTCPeerConnection();
      when(() => peer1.close()).thenAnswer((_) async {});
      when(() => peer1.dispose()).thenAnswer((_) async {});

      when(() => repo.fetchById('sess-1'))
          .thenAnswer((_) async => _videoSession(status: 'active'));
      when(() => repo.watchSession('sess-1'))
          .thenAnswer((_) => sessionStream.stream);
      when(() => repo.watchSignals('sess-1'))
          .thenAnswer((_) => signalStream.stream);
      when(() => repo.fetchIceConfig(any())).thenAnswer(
        (_) async => const IceConfig(
          iceServers: [
            IceServerConfig(urls: ['stun:stun.example.com:3478']),
          ],
        ),
      );
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});

      final childSession = SessionService()..userId.value = 'u-child';
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: childSession,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
        lifecycleStateProvider: () => AppLifecycleState.resumed,
        peerConnectionFactory: (_) async {
          peerCreates += 1;
          return peer1;
        },
      );
      addTearDown(() async {
        await controller.releaseNativeResources();
        await sessionStream.close();
        await signalStream.close();
      });

      controller.session.value = _videoSession(status: 'active');
      await controller.load(showLoading: false);

      // Deliver a current signal so _latestRemoteSignalAt is recorded, then
      // trigger native Closed -> _teardownMediaOnce() advances _signalHorizon.
      final preTeardownTime = DateTime.now();
      signalStream.add([
        WebRtcSignal(
          id: 'sig-ice-1',
          sessionId: 'sess-1',
          fromUserId: 'u-parent',
          kind: SignalKind.ice,
          payload: const {'candidate': 'c1', 'sdpMid': '0', 'sdpMLineIndex': 0},
          sequence: 1,
          createdAt: preTeardownTime,
        ),
      ]);
      await Future<void>.delayed(Duration.zero);

      controller.hasActivePeer.value = true;
      await controller.releaseNativeResources();
      controller.pausedForConnectionLoss.value = true;

      // Replay a pre-teardown offer from before _latestRemoteSignalAt.
      signalStream.add([
        WebRtcSignal(
          id: 'sig-dead-offer',
          sessionId: 'sess-1',
          fromUserId: 'u-parent',
          kind: SignalKind.offer,
          payload: const {'sdp': 'v=0dead', 'type': 'offer', 'gen': 2},
          sequence: 2,
          createdAt: preTeardownTime.subtract(const Duration(milliseconds: 50)),
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(peerCreates, 0);
      expect(controller.hasActivePeer.value, isFalse);
    },
  );

  test(
    'FN06.39-3: Parent _handleChildReady recreates PeerConnection and sends a fresh offer when hasActivePeer is false',
    () async {
      final sessionStream = StreamController<RemoteSession>.broadcast();
      final signalStream = StreamController<List<WebRtcSignal>>.broadcast();
      final newPeer = _MockRTCPeerConnection();
      when(() => newPeer.createOffer(any()))
          .thenAnswer((_) async => RTCSessionDescription('v=0fresh', 'offer'));
      when(() => newPeer.setLocalDescription(any())).thenAnswer((_) async {});
      when(() => newPeer.addTransceiver(
            kind: any(named: 'kind'),
            init: any(named: 'init'),
          )).thenAnswer((_) async => _MockRTCRtpTransceiver());
      when(() => newPeer.close()).thenAnswer((_) async {});
      when(() => newPeer.dispose()).thenAnswer((_) async {});

      when(() => repo.fetchById('sess-1'))
          .thenAnswer((_) async => _videoSession(status: 'active'));
      when(() => repo.watchSession('sess-1'))
          .thenAnswer((_) => sessionStream.stream);
      when(() => repo.watchSignals('sess-1'))
          .thenAnswer((_) => signalStream.stream);
      when(() => repo.fetchIceConfig(any())).thenAnswer(
        (_) async => const IceConfig(
          iceServers: [
            IceServerConfig(urls: ['stun:stun.example.com:3478']),
          ],
        ),
      );
      when(() => repo.renew(sessionId: any(named: 'sessionId')))
          .thenAnswer((_) async => _videoSession(status: 'active'));
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
        peerConnectionFactory: (_) async => newPeer,
      );
      addTearDown(() async {
        await controller.releaseNativeResources();
        await sessionStream.close();
        await signalStream.close();
      });

      controller.session.value = _videoSession(status: 'active');
      await controller.load(showLoading: false);
      expect(controller.hasActivePeer.value, isFalse);

      signalStream.add([
        WebRtcSignal(
          id: 'sig-child-ready',
          sessionId: 'sess-1',
          fromUserId: 'u-child',
          kind: SignalKind.offer,
          payload: const {'ready': true, 'sdp': '', 'type': 'offer'},
          sequence: 10,
          createdAt: DateTime.now(),
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(controller.hasActivePeer.value, isTrue);
      verify(
        () => repo.sendSignal(
          sessionId: 'sess-1',
          kind: SignalKind.offer,
          payload: any(
            named: 'payload',
            that: predicate<Map<String, dynamic>>(
              (p) => p['sdp'] == 'v=0fresh' && p['type'] == 'offer',
            ),
          ),
        ),
      ).called(1);
    },
  );

  test(
    'FN06.39-4: Native RTCIceConnectionStateClosed triggers teardown so closed PeerConnection is not reused',
    () async {
      final sessionStream = StreamController<RemoteSession>.broadcast();
      final signalStream = StreamController<List<WebRtcSignal>>.broadcast();
      final peer = _MockRTCPeerConnection();
      when(() => peer.createOffer(any()))
          .thenAnswer((_) async => RTCSessionDescription('v=0init', 'offer'));
      when(() => peer.setLocalDescription(any())).thenAnswer((_) async {});
      when(() => peer.addTransceiver(
            kind: any(named: 'kind'),
            init: any(named: 'init'),
          )).thenAnswer((_) async => _MockRTCRtpTransceiver());
      when(() => peer.close()).thenAnswer((_) async {});
      when(() => peer.dispose()).thenAnswer((_) async {});

      when(() => repo.fetchById('sess-1'))
          .thenAnswer((_) async => _videoSession(status: 'active'));
      when(() => repo.watchSession('sess-1'))
          .thenAnswer((_) => sessionStream.stream);
      when(() => repo.watchSignals('sess-1'))
          .thenAnswer((_) => signalStream.stream);
      when(() => repo.fetchIceConfig(any())).thenAnswer(
        (_) async => const IceConfig(
          iceServers: [
            IceServerConfig(urls: ['stun:stun.example.com:3478']),
          ],
        ),
      );
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});

      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: sessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'parent',
        remoteRenderer: renderer,
        suppressParentLeaseRenewForTest: true,
        peerConnectionFactory: (_) async => peer,
      );
      addTearDown(() async {
        await controller.releaseNativeResources();
        await sessionStream.close();
        await signalStream.close();
      });

      controller.session.value = _videoSession(status: 'active');
      await controller.join();
      expect(controller.hasActivePeer.value, isTrue);

      peer.onIceConnectionState?.call(
        RTCIceConnectionState.RTCIceConnectionStateClosed,
      );
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(controller.hasActivePeer.value, isFalse);
      expect(controller.isConnected.value, isFalse);
      verify(() => peer.close()).called(1);
    },
  );

  test(
    'FN06.43 RC-04: Connectivity restored while inactive defers recovery until resumed',
    () async {
      final sessionStream = StreamController<RemoteSession>.broadcast();
      final signalStream = StreamController<List<WebRtcSignal>>.broadcast();
      final connectivityStream =
          StreamController<List<ConnectivityResult>>.broadcast();
      var lifecycle = AppLifecycleState.inactive;
      var fetchCalls = 0;

      when(() => repo.fetchById('sess-1')).thenAnswer((_) async {
        fetchCalls += 1;
        return _videoSession(status: 'active');
      });
      when(() => repo.watchSession('sess-1'))
          .thenAnswer((_) => sessionStream.stream);
      when(() => repo.watchSignals('sess-1'))
          .thenAnswer((_) => signalStream.stream);
      when(() => repo.fetchIceConfig(any())).thenAnswer(
        (_) async => const IceConfig(
          iceServers: [
            IceServerConfig(urls: ['stun:stun.example.com:3478']),
          ],
        ),
      );
      when(
        () => repo.sendSignal(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
          payload: any(named: 'payload'),
        ),
      ).thenAnswer((_) async {});

      final childPeer = _MockRTCPeerConnection();
      when(() => childPeer.setRemoteDescription(any())).thenAnswer((_) async {});
      when(() => childPeer.createAnswer(any()))
          .thenAnswer((_) async => RTCSessionDescription('v=0ans', 'answer'));
      when(() => childPeer.setLocalDescription(any())).thenAnswer((_) async {});
      when(() => childPeer.close()).thenAnswer((_) async {});
      when(() => childPeer.dispose()).thenAnswer((_) async {});

      final childSessionService = SessionService()..userId.value = 'u-child';
      final controller = RemoteSessionController(
        remoteSessionRepository: repo,
        session: childSessionService,
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
        connectivityStream: connectivityStream.stream,
        lifecycleStateProvider: () => lifecycle,
        networkRecoveryDebounce: const Duration(milliseconds: 10),
        userMediaCapture: (_) async => _LiveMutableMediaStream(
          [_FakeMediaStreamTrack('audio')],
          [_FakeMediaStreamTrack('video')],
        ),
        peerConnectionFactory: (_) async => childPeer,
      );
      addTearDown(() async {
        await controller.releaseNativeResources();
        await sessionStream.close();
        await signalStream.close();
        await connectivityStream.close();
      });

      await controller.load(showLoading: false);
      controller.pausedForConnectionLoss.value = true;
      final baselineFetches = fetchCalls;

      // Simulate Wi-Fi OFF then restored while Quick Settings shade is open.
      connectivityStream.add([ConnectivityResult.none]);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      connectivityStream.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Must NOT run recovery while inactive.
      expect(fetchCalls, baselineFetches);

      // Now close Quick Settings (app resumes) -> deferred recovery executes!
      lifecycle = AppLifecycleState.resumed;
      await controller.reconcileAfterResume();
      expect(fetchCalls, greaterThan(baselineFetches));
    },
  );

  test(
    'FN06.43 RC-07: withdrawConsent handles 403 parent_only honestly without claiming ended',
    () async {
      final sessionStream = StreamController<RemoteSession>.broadcast();
      final signalStream = StreamController<List<WebRtcSignal>>.broadcast();
      when(() => repo.watchSession('sess-1'))
          .thenAnswer((_) => sessionStream.stream);
      when(() => repo.watchSignals('sess-1'))
          .thenAnswer((_) => signalStream.stream);
      when(() => repo.childStopSharing(sessionId: 'sess-1')).thenThrow(
        const AppException(
          'parent_only',
          'Only the parent can stop or end remote assistance.',
        ),
      );
      when(
        () => deviceAdmin.stopAssistanceService(
          sessionId: any(named: 'sessionId'),
          kind: any(named: 'kind'),
        ),
      ).thenAnswer((_) async => true);

      final childController = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      addTearDown(() async {
        await childController.releaseNativeResources();
        await sessionStream.close();
        await signalStream.close();
      });

      childController.session.value = _videoSession(status: 'active');
      final ended = await childController.withdrawConsent();

      expect(ended, isFalse);
      expect(childController.sharingStopped.value, isTrue);
      expect(childController.session.value?.status, RemoteSessionStatus.active);
      expect(
        childController.endErrorText.value,
        contains('Only your guardian can end this session'),
      );
      expect(childController.actionError.value?.code, 'parent_only');
    },
  );

  test(
    'FN06.43 RC-06: Video service failure uses camera and microphone copy, not microphone-only',
    () async {
      final sessionStream = StreamController<RemoteSession>.broadcast();
      final signalStream = StreamController<List<WebRtcSignal>>.broadcast();
      final nativeEvents = StreamController<Map<String, dynamic>>.broadcast();
      when(() => deviceAdmin.events).thenAnswer((_) => nativeEvents.stream);

      final childController = RemoteSessionController(
        remoteSessionRepository: repo,
        session: SessionService()..userId.value = 'u-child',
        deviceAdmin: deviceAdmin,
        sessionId: 'sess-1',
        role: 'child',
        remoteRenderer: renderer,
      );
      addTearDown(() async {
        await childController.releaseNativeResources();
        await sessionStream.close();
        await signalStream.close();
        await nativeEvents.close();
      });

      childController.session.value = _videoSession(status: 'active');
      childController.hasActivePeer.value = true;

      nativeEvents.add({
        'type': 'assistance_stopped',
        'kind': 'video',
        'sessionId': 'sess-1',
        'generation': 1,
        'reason': 'service_destroyed',
      });
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(childController.actionError.value?.code, 'video_service_failed');
      expect(
        childController.actionError.value?.message,
        contains('camera and microphone foreground service'),
      );
    },
  );
}
