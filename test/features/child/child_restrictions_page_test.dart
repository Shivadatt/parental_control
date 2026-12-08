import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/child/child_restrictions_page.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/services/child_preferences.dart';

import '../auth/fakes.dart';

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _MockDeviceAdminService extends Mock implements DeviceAdminService {}

class _MockChildPreferences extends Mock implements ChildPreferences {}

class _StubShellController extends ChildShellController {
  _StubShellController({
    required MockFamilyRepository families,
    required MockPairingRepository pairing,
    required _MockDeviceRepository devices,
    required _MockRemoteSessionRepository sessions,
    required _MockPolicyRepository policies,
    required MockAuthRepository auth,
    required super.session,
    required MockLocalSettingsService localSettings,
    required super.connectivity,
    required _MockDeviceAdminService deviceAdmin,
    required _MockChildPreferences preferences,
  }) : super(
          familyRepository: families,
          pairingRepository: pairing,
          deviceRepository: devices,
          remoteSessionRepository: sessions,
          policyRepository: policies,
          authRepository: auth,
          localSettings: localSettings,
          deviceAdmin: deviceAdmin,
          preferences: preferences,
        );

  @override
  // ignore: must_call_super
  void onInit() {}
}

void main() {
  setUpAll(registerRepositoryFallbacks);

  late _StubShellController controller;

  setUp(() {
    Get.testMode = true;
    final session = SessionService();
    final connectivity = ConnectivityService();
    connectivity.isOnline.value = true;
    controller = _StubShellController(
      families: MockFamilyRepository(),
      pairing: MockPairingRepository(),
      devices: _MockDeviceRepository(),
      sessions: _MockRemoteSessionRepository(),
      policies: _MockPolicyRepository(),
      auth: MockAuthRepository(),
      session: session,
      localSettings: MockLocalSettingsService(),
      connectivity: connectivity,
      deviceAdmin: _MockDeviceAdminService(),
      preferences: _MockChildPreferences(),
    );
    Get.put<ChildShellController>(controller);
  });

  tearDown(Get.reset);

  DevicePolicy buildEnforcedPolicy() => DevicePolicy(
        id: 'pol-1',
        deviceId: 'dev-1',
        version: 1,
        payload: const PolicyPayload(blockedPackages: <String>[]),
        createdAt: DateTime(2026, 12, 8, 10, 44),
        status: PolicyEnforcementStatus.enforced,
      );

  Future<void> pumpRestrictions(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const GetMaterialApp(home: ChildRestrictionsPage()),
    );
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('Server status'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
  }

  testWidgets(
      'unmanaged child device shows Acknowledged by device instead of Enforced on device',
      (tester) async {
    controller.lastLoadedAt.value = DateTime.now();
    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      isAdminActive: false,
      isDeviceOwner: false,
      usageAccessGranted: false,
      fineLocationGranted: false,
      backgroundLocationGranted: false,
      cameraGranted: false,
      microphoneGranted: true,
      notificationsGranted: true,
    );
    controller.policy.value = buildEnforcedPolicy();

    await pumpRestrictions(tester);

    expect(find.text('Not provisioned'), findsOneWidget);
    expect(find.text('Acknowledged by device'), findsNWidgets(2));
    expect(find.text('Enforced on device'), findsNothing);
  });

  testWidgets('device_owner child device shows Enforced on device',
      (tester) async {
    controller.lastLoadedAt.value = DateTime.now();
    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      isAdminActive: true,
      isDeviceOwner: true,
      usageAccessGranted: true,
      fineLocationGranted: false,
      backgroundLocationGranted: false,
      cameraGranted: false,
      microphoneGranted: true,
      notificationsGranted: true,
    );
    controller.policy.value = buildEnforcedPolicy();

    await pumpRestrictions(tester);

    expect(find.text('Provisioned'), findsOneWidget);
    expect(find.text('Enforced on device'), findsOneWidget);
  });
}
