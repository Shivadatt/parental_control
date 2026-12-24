import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/features/remote_assistance/remote_session_controller.dart';
import 'package:parent_control/features/remote_assistance/remote_session_page.dart';

class _FakeRemoteSessionController extends GetxController
    with Mock
    implements RemoteSessionController {
  @override
  final RxBool isLoading = false.obs;

  @override
  final Rxn<AppException> error = Rxn<AppException>();

  @override
  final Rxn<RemoteSession> session = Rxn<RemoteSession>();

  @override
  final RxBool hasActivePeer = false.obs;

  @override
  final RxBool isJoining = false.obs;

  @override
  final RxBool isConnected = false.obs;

  @override
  final RxBool isMediaFlowing = false.obs;

  @override
  final RxBool isAudioFlowing = false.obs;

  @override
  final RxBool isVideoFlowing = false.obs;

  @override
  final RxBool isRemoteVideoActive = false.obs;

  @override
  final RxBool hasFirstVideoFrame = false.obs;

  @override
  final RxBool isLeaseUnconfirmed = false.obs;

  @override
  final RxBool microphoneRevokedInSession = false.obs;

  @override
  final RxBool cameraRevokedInSession = false.obs;

  @override
  final RxBool sharingStopped = false.obs;

  @override
  final Rxn<AppException> realtimeError = Rxn<AppException>();

  @override
  final Rxn<AppException> iceError = Rxn<AppException>();

  @override
  final Rxn<AppException> actionError = Rxn<AppException>();

  @override
  final Rxn<MediaStatsSnapshot> mediaStats = Rxn<MediaStatsSnapshot>();

  @override
  final RxBool permissionDenied = false.obs;

  @override
  final RxnString leaseWarning = RxnString();

  @override
  final RxnString connectionWarning = RxnString();

  @override
  final Rx<MediaDomainHealth> parentViewerHealth =
      const MediaDomainHealth().obs;

  bool fakeIsViewOnly = false;
  bool fakeCanJoin = true;
  bool fakeCanEnd = true;
  bool fakeAudioUnavailable = false;
  bool fakeIsCheckingAudio = false;
  String? fakeTurnWarning;
  String? fakeEndError;
  String fakeStatusLabel = 'Accepted';
  String fakeDurationLabel = '2 min';
  String fakeElapsedLabel = '0:12';

  @override
  bool get isViewOnly => fakeIsViewOnly;

  @override
  bool get canJoin => fakeCanJoin;

  @override
  bool get canEnd => fakeCanEnd;

  @override
  bool get audioUnavailable => fakeAudioUnavailable;

  @override
  bool get isCheckingAudio => fakeIsCheckingAudio;

  @override
  String? get turnWarning => fakeTurnWarning;

  @override
  String? get endError => fakeEndError;

  @override
  String get statusLabel => fakeStatusLabel;

  @override
  String get sessionDurationLabel => fakeDurationLabel;

  @override
  String get elapsedLabel => fakeElapsedLabel;

  @override
  Future<void> load({bool showLoading = true}) async {}

  @override
  Future<void> join() async {}

  @override
  Future<bool> endSession() async => true;
}

RemoteSession _makeSession({
  required RemoteSessionStatus status,
  SessionKind kind = SessionKind.audio,
  DateTime? requestedAt,
  DateTime? expiresAt,
  DateTime? acceptedAt,
}) {
  return RemoteSession(
    id: 'session-1',
    familyId: 'family-1',
    deviceId: 'device-1',
    parentUserId: 'parent-1',
    childUserId: 'child-1',
    kind: kind,
    status: status,
    requestedAt: requestedAt ?? DateTime.now().subtract(const Duration(seconds: 30)),
    expiresAt: expiresAt,
    acceptedAt: acceptedAt,
    consentRecorded: true,
    deviceName: 'QA Child Phone',
    childDisplayName: 'QA Child',
  );
}

void main() {
  late _FakeRemoteSessionController controller;

  setUp(() {
    Get.testMode = true;
    Get.reset();
    controller = _FakeRemoteSessionController();
    Get.put<RemoteSessionController>(controller);
  });

  tearDown(() {
    Get.reset();
  });

  Future<void> pumpSessionPage(
    WidgetTester tester, {
    double bottomInset = 34.0,
    double height = 920.0,
  }) async {
    tester.view.physicalSize = Size(390, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      GetMaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: Size(390, height),
            padding: EdgeInsets.only(top: 40, bottom: bottomInset),
          ),
          child: const RemoteSessionPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'applies SafeArea(top: false) so ListView and DEBUG RTP stay above bottom gesture inset',
    (tester) async {
      const bottomInset = 34.0;
      const viewportHeight = 920.0;

      controller.session.value = _makeSession(
        status: RemoteSessionStatus.active,
        kind: SessionKind.audio,
      );
      controller.hasActivePeer.value = true;
      controller.isConnected.value = true;
      controller.isAudioFlowing.value = true;
      controller.isMediaFlowing.value = true;
      controller.fakeStatusLabel = 'Session active';
      controller.mediaStats.value = MediaStatsSnapshot(
        sampledAt: DateTime.now(),
        packetsReceived: 42,
        bytesReceived: 1680,
      );

      await pumpSessionPage(
        tester,
        bottomInset: bottomInset,
        height: viewportHeight,
      );

      expect(find.byType(RTCVideoView), findsNothing);

      final safeArea = tester.widget<SafeArea>(
        find
            .ancestor(
              of: find.byType(ListView),
              matching: find.byType(SafeArea),
            )
            .first,
      );
      expect(safeArea.top, isFalse);
      expect(safeArea.bottom, isTrue);

      final listRect = tester.getRect(find.byType(ListView));
      expect(listRect.bottom, lessThanOrEqualTo(viewportHeight - bottomInset));

      final debugRtp = find.textContaining('DEBUG RTP: audio in 42 pkts');
      expect(debugRtp, findsOneWidget);
      final rtpBottom = tester.getBottomLeft(debugRtp).dy;
      expect(rtpBottom, lessThanOrEqualTo(viewportHeight - bottomInset));
    },
  );

  testWidgets(
    'renders Relay not configured once below the pre-join viewer card',
    (tester) async {
      controller.session.value = _makeSession(
        status: RemoteSessionStatus.accepted,
        kind: SessionKind.audio,
        acceptedAt: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(minutes: 2)),
      );
      controller.hasActivePeer.value = false;
      controller.fakeIsViewOnly = false;
      controller.fakeTurnWarning =
          'No TURN relay is configured. Connections across networks may fail.';

      await pumpSessionPage(tester, height: 1200.0);

      expect(find.byType(RTCVideoView), findsNothing);
      final relayFinder = find.text('Relay not configured');
      final viewerCardFinder = find.text('Parent viewer');
      final listenButtonFinder = find.text('Listen to audio');

      expect(relayFinder, findsOneWidget);
      expect(viewerCardFinder, findsOneWidget);
      expect(listenButtonFinder, findsOneWidget);

      final buttonBottom = tester.getBottomLeft(listenButtonFinder).dy;
      final relayTop = tester.getTopLeft(relayFinder).dy;
      expect(relayTop, greaterThan(buttonBottom));
    },
  );

  testWidgets(
    'renders Start window timed out exactly once for timed-out accepted session',
    (tester) async {
      controller.session.value = _makeSession(
        status: RemoteSessionStatus.accepted,
        kind: SessionKind.video,
        acceptedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        expiresAt: DateTime.now().subtract(const Duration(minutes: 3)),
      );
      controller.hasActivePeer.value = false;
      controller.fakeCanJoin = false;
      controller.fakeStatusLabel = 'Accepted';

      await pumpSessionPage(tester, height: 1200.0);

      expect(find.byType(RTCVideoView), findsNothing);
      expect(find.text('Start window timed out'), findsOneWidget);
      expect(find.text('Request expired'), findsNothing);
    },
  );

  testWidgets(
    'renders Request expired exactly once for expired requested session',
    (tester) async {
      controller.session.value = _makeSession(
        status: RemoteSessionStatus.requested,
        kind: SessionKind.audio,
        requestedAt: DateTime.now().subtract(const Duration(minutes: 10)),
        expiresAt: DateTime.now().subtract(const Duration(minutes: 5)),
      );
      controller.hasActivePeer.value = false;
      controller.fakeCanJoin = false;
      controller.fakeStatusLabel = 'Waiting for consent';

      await pumpSessionPage(tester, height: 1200.0);

      expect(find.byType(RTCVideoView), findsNothing);
      expect(find.text('Request expired'), findsOneWidget);
      expect(find.text('Start window timed out'), findsNothing);
    },
  );
}
