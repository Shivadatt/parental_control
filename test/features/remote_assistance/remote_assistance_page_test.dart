import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/remote_assistance/remote_assistance_controller.dart';
import 'package:parent_control/features/remote_assistance/remote_assistance_page.dart';

import '../auth/fakes.dart';

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _MockRemoteConsentRepository extends Mock
    implements RemoteConsentRepository {}

class _MockDeviceRepository extends Mock implements DeviceRepository {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockRemoteSessionRepository sessionRepo;
  late _MockRemoteConsentRepository consentRepo;
  late _MockDeviceRepository deviceRepo;
  late ConnectivityService connectivity;
  late SessionService session;

  setUp(() {
    Get.testMode = true;
    sessionRepo = _MockRemoteSessionRepository();
    consentRepo = _MockRemoteConsentRepository();
    deviceRepo = _MockDeviceRepository();
    connectivity = ConnectivityService();
    session = SessionService()..setActiveFamily(testFamily());

    when(() => sessionRepo.fetchForFamily('family-1'))
        .thenAnswer((_) async => const <RemoteSession>[]);
    Get.put<ConnectivityService>(connectivity);
  });

  tearDown(Get.reset);

  testWidgets(
      'displays read-only consent with no switches, enables permitted modality, and blocks unconsented modality',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    when(() => consentRepo.fetchForDevice('device-1')).thenAnswer(
      (_) async => const DeviceRemoteConsents(
        deviceId: 'device-1',
        audio: ModalityConsent(
          kind: SessionKind.audio,
          status: ModalityConsentStatus.enabled,
          enabled: true,
          version: 1,
        ),
        video: ModalityConsent.unconfigured(SessionKind.video),
        isServerConfirmed: true,
      ),
    );
    when(() => deviceRepo.fetchDevice('device-1')).thenAnswer(
      (_) async => Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'Mia phone',
        status: DeviceStatus.active,
        lastSeenAt: DateTime.now().subtract(const Duration(minutes: 2)),
        microphoneGranted: true,
        cameraGranted: false,
        notificationsGranted: true,
      ),
    );

    final controller = RemoteAssistanceController(
      remoteSessionRepository: sessionRepo,
      remoteConsentRepository: consentRepo,
      deviceRepository: deviceRepo,
      session: session,
      deviceId: 'device-1',
    );
    Get.put<RemoteAssistanceController>(controller);

    await tester.pumpWidget(
      const GetMaterialApp(home: RemoteAssistancePage()),
    );
    await tester.pumpAndSettle();

    // Zero interactive toggles on Parent side (read-only consent access).
    expect(find.byType(Switch), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('Allowed by child'), findsOneWidget);
    expect(find.text('Off by child'), findsOneWidget);

    final audioBtn = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('Start audio'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    expect(find.text('Start video'), findsNothing);
    expect(find.textContaining('Video: '), findsNothing);
    expect(audioBtn.onPressed, isNotNull);
  });

  testWidgets(
      'stale telemetry shows unverified warning and never claims permissions are currently granted',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    when(() => consentRepo.fetchForDevice('device-1')).thenAnswer(
      (_) async => const DeviceRemoteConsents(
        deviceId: 'device-1',
        audio: ModalityConsent(
          kind: SessionKind.audio,
          status: ModalityConsentStatus.enabled,
          enabled: true,
          version: 1,
        ),
        video: ModalityConsent.unconfigured(SessionKind.video),
        isServerConfirmed: true,
      ),
    );
    when(() => deviceRepo.fetchDevice('device-1')).thenAnswer(
      (_) async => Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'Mia phone',
        status: DeviceStatus.active,
        lastSeenAt: DateTime.now().subtract(const Duration(minutes: 30)),
        microphoneGranted: true,
        notificationsGranted: true,
      ),
    );

    final controller = RemoteAssistanceController(
      remoteSessionRepository: sessionRepo,
      remoteConsentRepository: consentRepo,
      deviceRepository: deviceRepo,
      session: session,
      deviceId: 'device-1',
    );
    Get.put<RemoteAssistanceController>(controller);

    await tester.pumpWidget(
      const GetMaterialApp(home: RemoteAssistancePage()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Telemetry status unverified'), findsOneWidget);
    expect(find.textContaining('Last reported On (stale)'), findsOneWidget);
  });

  testWidgets(
      'audio blocked status remains visible when both audio and video are blocked',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    when(() => consentRepo.fetchForDevice('device-1')).thenAnswer(
      (_) async => const DeviceRemoteConsents(
        deviceId: 'device-1',
        audio: ModalityConsent.unconfigured(SessionKind.audio),
        video: ModalityConsent.unconfigured(SessionKind.video),
        isServerConfirmed: true,
      ),
    );

    final controller = RemoteAssistanceController(
      remoteSessionRepository: sessionRepo,
      remoteConsentRepository: consentRepo,
      deviceRepository: deviceRepo,
      session: session,
      deviceId: 'device-1',
    );
    Get.put<RemoteAssistanceController>(controller);

    await tester.pumpWidget(
      const GetMaterialApp(home: RemoteAssistancePage()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Start video'), findsNothing);
    expect(find.textContaining('Video: '), findsNothing);
    expect(find.text('Start audio'), findsOneWidget);
    expect(find.textContaining('Audio: '), findsOneWidget);

    final audioBtn = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('Start audio'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    expect(audioBtn.onPressed, isNull);
  });
}
