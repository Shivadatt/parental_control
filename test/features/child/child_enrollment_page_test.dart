import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/widgets/app_button.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/child/child_enrollment_page.dart';
import 'package:parent_control/features/child/controllers/child_enrollment_controller.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../auth/fakes.dart';

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockDeviceAdminService extends Mock implements DeviceAdminService {}

class _MockRemoteConsentRepository extends Mock
    implements RemoteConsentRepository {}

void main() {
  setUpAll(() {
    registerRepositoryFallbacks();
    registerFallbackValue(SessionKind.audio);
    registerFallbackValue(
      const DeviceIdentity(
        installationId: 'install-1',
        secret: 'secret-1',
        secretHash: 'hash-1',
      ),
    );
  });

  late MockFamilyRepository families;
  late MockPairingRepository pairing;
  late _MockDeviceRepository devices;
  late MockLocalSettingsService settings;
  late SessionService session;
  late ConnectivityService connectivity;
  late ChildEnrollmentController controller;
  late _MockDeviceAdminService deviceAdmin;

  setUp(() {
    families = MockFamilyRepository();
    pairing = MockPairingRepository();
    devices = _MockDeviceRepository();
    settings = MockLocalSettingsService();
    session = SessionService()
      ..setAuthenticated(
        id: 'child-1',
        address: 'mia@example.com',
        verified: true,
      );
    connectivity = ConnectivityService();
    deviceAdmin = _MockDeviceAdminService();

    when(() => settings.setActiveFamilyId(any())).thenAnswer((_) async {});
    when(() => settings.cachedChildContactId(any())).thenReturn(null);
    when(() => settings.setCachedChildContactId(any(), any()))
        .thenAnswer((_) async {});
    when(() => settings.clearCachedChildContactId(any()))
        .thenAnswer((_) async {});
    when(() => families.fetchMyMembership()).thenAnswer((_) async => null);
    when(() => devices.fetchMyDevice()).thenAnswer((_) async => null);
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => const <PairingRequest>[]);

    controller = ChildEnrollmentController(
      familyRepository: families,
      pairingRepository: pairing,
      deviceRepository: devices,
      session: session,
      settings: settings,
      connectivity: connectivity,
      deviceAdmin: deviceAdmin,
    );
  });

  tearDown(Get.reset);

  Future<void> pumpPage(WidgetTester tester) async {
    Get.put(connectivity);
    Get.put(controller);
    await tester.pumpWidget(const GetMaterialApp(home: ChildEnrollmentPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> disposePage(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    // The controller polls every 15s; stop it before the test ends so the
    // framework does not report a pending timer.
    controller.onClose();
  }

  testWidgets('shows the permanent Child ID and the status line', (
    tester,
  ) async {
    when(() => pairing.fetchChildContactId())
        .thenAnswer((_) async => testChildContactId());

    await pumpPage(tester);

    expect(find.text('Your Child ID'), findsOneWidget);
    expect(find.text('PC-7K4M2QRX'), findsOneWidget);
    expect(find.text('Status: Not linked to a parent'), findsOneWidget);
    expect(find.text('Copy ID'), findsOneWidget);
    expect(find.text('Show QR'), findsOneWidget);
    expect(find.text('Check for requests'), findsOneWidget);
    expect(find.text('Create linking code'), findsNothing);

    await disposePage(tester);
  });

  testWidgets('Show QR renders the server payload and can be hidden', (
    tester,
  ) async {
    when(() => pairing.fetchChildContactId())
        .thenAnswer((_) async => testChildContactId());

    await pumpPage(tester);
    expect(find.byType(QrImageView), findsNothing);

    await tester.tap(find.text('Show QR'));
    await tester.pump();

    final qr = tester.widget<QrImageView>(find.byType(QrImageView));
    expect(qr.size, 196);
    expect(find.text('Hide QR'), findsOneWidget);

    await tester.tap(find.text('Hide QR'));
    await tester.pump();
    expect(find.byType(QrImageView), findsNothing);

    await disposePage(tester);
  });

  testWidgets('offline with no cached ID offers a retry, not a generated code', (
    tester,
  ) async {
    connectivity.isOnline.value = false;

    await pumpPage(tester);

    expect(find.text('Create linking code'), findsNothing);
    expect(find.textContaining('network is unavailable'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    await disposePage(tester);
  });

  testWidgets('ready phone shows optional default-OFF consent card with Skip', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    when(() => families.fetchMyMembership()).thenAnswer(
      (_) async => testMember(
        role: FamilyMemberRole.child,
        userId: 'child-1',
        displayName: 'Mia',
      ),
    );
    when(() => families.fetchFamily('family-1'))
        .thenAnswer((_) async => testFamily());
    when(() => devices.fetchMyDevice()).thenAnswer(
      (_) async => Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'Mia phone',
        status: DeviceStatus.active,
      ),
    );
    when(() => pairing.fetchChildContactId())
        .thenAnswer((_) async => testChildContactId());

    await pumpPage(tester);

    expect(find.text('Open My phone'), findsOneWidget);
    expect(find.text('Assistance consent (optional)'), findsOneWidget);
    expect(find.text('Allow Audio assistance'), findsOneWidget);
    expect(find.text('Allow Video assistance'), findsNothing);
    expect(find.text('Skip consent setup'), findsOneWidget);

    final switches = tester
        .widgetList<SwitchListTile>(find.byType(SwitchListTile))
        .toList();
    expect(switches, hasLength(1));
    expect(switches[0].value, isFalse);

    await tester.tap(find.text('Skip consent setup'));
    await tester.pump();
    expect(find.text('Assistance consent (optional)'), findsNothing);
    expect(find.text('Open My phone'), findsOneWidget);

    await disposePage(tester);
  });

  void stubLinkedUnregisteredPhone() {
    when(() => families.fetchMyMembership()).thenAnswer(
      (_) async => testMember(
        role: FamilyMemberRole.child,
        userId: 'child-1',
        displayName: 'Mia',
      ),
    );
    when(() => families.fetchFamily('family-1'))
        .thenAnswer((_) async => testFamily());
    when(() => pairing.fetchChildContactId())
        .thenAnswer((_) async => testChildContactId());
    when(() => devices.fetchMyDevice()).thenAnswer((_) async => null);
    when(() => deviceAdmin.isAvailable).thenReturn(true);
    when(() => deviceAdmin.getCapabilities()).thenAnswer(
      (_) async => const DeviceCapabilities(
        available: true,
        manufacturer: 'Pixel',
        model: '8',
        androidVersion: '31',
        appVersion: '1.2.0',
      ),
    );
    when(() => deviceAdmin.getIdentity()).thenAnswer(
      (_) async => const DeviceIdentity(
        installationId: 'install-1',
        secret: 'secret-1',
        secretHash: 'hash-1',
      ),
    );
  }

  testWidgets('TC-01: Register this phone submits and renders registered state',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    stubLinkedUnregisteredPhone();
    when(
      () => devices.registerDevice(
        familyId: 'family-1',
        identity: any(named: 'identity'),
        displayName: 'Mia Pixel',
        androidVersion: '31',
        appVersion: '1.2.0',
      ),
    ).thenAnswer(
      (_) async => Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'Mia Pixel',
        status: DeviceStatus.active,
      ),
    );

    await pumpPage(tester);
    await tester.enterText(find.byType(TextField), 'Mia Pixel');
    await tester.tap(find.widgetWithText(AppButton, 'Register this phone'));
    await tester.pumpAndSettle();

    final captured = verify(
      () => devices.registerDevice(
        familyId: 'family-1',
        identity: captureAny(named: 'identity'),
        displayName: 'Mia Pixel',
        androidVersion: '31',
        appVersion: '1.2.0',
      ),
    ).captured;
    expect(captured, hasLength(1));
    expect((captured.single as DeviceIdentity).installationId, 'install-1');

    expect(find.text('This phone is set up'), findsOneWidget);
    expect(find.text('Registered'), findsOneWidget);
    expect(find.text('Open My phone'), findsOneWidget);
    expect(
      find.textContaining('Rules and requests are available from My phone.'),
      findsOneWidget,
    );

    await disposePage(tester);
  });

  testWidgets('TC-02: Register this phone shows Action failed on error',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    stubLinkedUnregisteredPhone();
    when(
      () => devices.registerDevice(
        familyId: 'family-1',
        identity: any(named: 'identity'),
        displayName: 'Mia Pixel',
        androidVersion: '31',
        appVersion: '1.2.0',
      ),
    ).thenThrow(
      const AppException('network', 'Registration failed on server'),
    );

    await pumpPage(tester);
    await tester.enterText(find.byType(TextField), 'Mia Pixel');
    await tester.tap(find.widgetWithText(AppButton, 'Register this phone'));
    await tester.pumpAndSettle();

    expect(find.text('Action failed'), findsOneWidget);
    expect(find.text('Registration failed on server'), findsOneWidget);
    expect(find.text('This phone is set up'), findsNothing);
    expect(
      find.widgetWithText(AppButton, 'Register this phone'),
      findsOneWidget,
    );

    await disposePage(tester);
  });

  testWidgets(
      'TC-03/TC-04: Allow Audio assistance toggle wires Audio consent without '
      'invoking Video behavior', (tester) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final consentRepo = _MockRemoteConsentRepository();
    final consentController = ChildEnrollmentController(
      familyRepository: families,
      pairingRepository: pairing,
      deviceRepository: devices,
      remoteConsentRepository: consentRepo,
      session: session,
      settings: settings,
      connectivity: connectivity,
      deviceAdmin: deviceAdmin,
    );

    when(() => families.fetchMyMembership()).thenAnswer(
      (_) async => testMember(
        role: FamilyMemberRole.child,
        userId: 'child-1',
        displayName: 'Mia',
      ),
    );
    when(() => families.fetchFamily('family-1'))
        .thenAnswer((_) async => testFamily());
    when(() => devices.fetchMyDevice()).thenAnswer(
      (_) async => Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'Mia phone',
        status: DeviceStatus.active,
      ),
    );
    when(() => pairing.fetchChildContactId())
        .thenAnswer((_) async => testChildContactId());
    when(() => deviceAdmin.isAvailable).thenReturn(true);
    when(
      () => deviceAdmin.requestPermissions(
        camera: false,
        microphone: true,
        location: false,
        backgroundLocation: false,
        notifications: true,
      ),
    ).thenAnswer((_) async => {'microphone': true, 'notifications': true});
    when(() => deviceAdmin.getCapabilities()).thenAnswer(
      (_) async => const DeviceCapabilities(
        available: true,
        microphoneGranted: true,
        cameraGranted: false,
        notificationsGranted: true,
      ),
    );
    when(() => deviceAdmin.areNotificationsGranted())
        .thenAnswer((_) async => true);
    when(
      () => consentRepo.setModalityConsent(
        deviceId: 'device-1',
        kind: SessionKind.audio,
        enabled: true,
      ),
    ).thenAnswer(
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

    Get.put(connectivity);
    Get.put(consentController);
    await tester.pumpWidget(const GetMaterialApp(home: ChildEnrollmentPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Allow Audio assistance'));
    await tester.pumpAndSettle();

    verify(
      () => consentRepo.setModalityConsent(
        deviceId: 'device-1',
        kind: SessionKind.audio,
        enabled: true,
      ),
    ).called(1);
    verifyNever(
      () => consentRepo.setModalityConsent(
        deviceId: any(named: 'deviceId'),
        kind: SessionKind.video,
        enabled: any(named: 'enabled'),
      ),
    );
    verify(
      () => deviceAdmin.requestPermissions(
        camera: false,
        microphone: true,
        location: false,
        backgroundLocation: false,
        notifications: true,
      ),
    ).called(1);
    verifyNever(
      () => deviceAdmin.requestPermissions(
        camera: true,
        microphone: any(named: 'microphone'),
        location: any(named: 'location'),
        backgroundLocation: any(named: 'backgroundLocation'),
        notifications: any(named: 'notifications'),
      ),
    );

    final audioSwitch = tester.widget<SwitchListTile>(
      find.byType(SwitchListTile),
    );
    expect(audioSwitch.value, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    consentController.onClose();
  });

  testWidgets(
      'Check for requests exposes loading semantics, guards repeated taps, and reports completion',
      (tester) async {
    when(() => pairing.fetchChildContactId())
        .thenAnswer((_) async => testChildContactId());
    await pumpPage(tester);

    final pending = Completer<List<PairingRequest>>();
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) => pending.future);

    final checkBtn = find.text('Check for requests');
    await tester.ensureVisible(checkBtn);
    await tester.tap(checkBtn);
    await tester.pump();

    expect(
      find.bySemanticsLabel('Check for requests, loading'),
      findsOneWidget,
    );

    // Repeated tap while loading is ignored.
    await tester.tap(find.byType(AppButton).at(2));
    await tester.pump();
    verify(() => pairing.fetchPendingForChild()).called(2); // 1 initial + 1 tap

    pending.complete(const <PairingRequest>[]);
    await tester.pumpAndSettle();

    expect(find.text('No pending guardian requests found.'), findsOneWidget);
    expect(find.text('Check for requests'), findsOneWidget);

    await disposePage(tester);
  });
}
