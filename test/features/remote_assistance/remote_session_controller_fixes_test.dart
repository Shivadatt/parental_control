import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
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

class _MockRTCPeerConnection extends Mock implements RTCPeerConnection {}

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
  Future<void> removeTrack(MediaStreamTrack track, {bool removeFromNative = true}) async {
    _audioTracks.remove(track);
    _videoTracks.remove(track);
  }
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
  Future<void> removeTrack(MediaStreamTrack track, {bool removeFromNative = true}) async {
    _audioTracks.remove(track);
    _videoTracks.remove(track);
  }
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
      when(() => deviceAdmin.probeAudioAssistanceServiceRunning())
          .thenAnswer((_) async => true);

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
      when(() => deviceAdmin.probeAudioAssistanceServiceRunning())
          .thenAnswer((_) async => true);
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
      when(() => deviceAdmin.probeAudioAssistanceServiceRunning())
          .thenAnswer((_) async => true);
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
      when(() => consentRepo.fetchForDevice('dev-1'))
          .thenThrow(Exception('network timeout'));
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
}
