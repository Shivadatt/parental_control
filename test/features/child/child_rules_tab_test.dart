import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/services/child_preferences.dart';
import 'package:parent_control/features/child/tabs/child_rules_tab.dart';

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

  Future<void> pumpRules(WidgetTester tester) async {
    await tester.pumpWidget(
      const GetMaterialApp(home: ChildRulesTab()),
    );
    await tester.pump();
  }

  testWidgets('unlinked with no rules hides misleading refresh timestamp',
      (tester) async {
    controller.device.value = null;
    controller.policy.value = null;
    controller.lastLoadedAt.value =
        DateTime.now().subtract(const Duration(hours: 1));

    await pumpRules(tester);

    expect(find.text('No rules have arrived yet'), findsOneWidget);
    expect(find.textContaining('Rules refreshed'), findsNothing);
  });

  testWidgets('unlinked with cached rules preserves policy and timestamp',
      (tester) async {
    controller.device.value = null;
    controller.policy.value = DevicePolicy(
      id: 'pol-1',
      deviceId: 'dev-1',
      version: 1,
      payload: const PolicyPayload(
        blockedPackages: <String>['com.example.game'],
      ),
      createdAt: DateTime(2026, 12, 7),
      status: PolicyEnforcementStatus.pending,
    );
    controller.lastLoadedAt.value =
        DateTime.now().subtract(const Duration(minutes: 10));

    await pumpRules(tester);

    await tester.scrollUntilVisible(
      find.textContaining('Rules refreshed'),
      200,
    );
    expect(find.textContaining('Rules refreshed'), findsOneWidget);
  });

  testWidgets('linked device shows refresh timestamp', (tester) async {
    controller.device.value = const Device(
      id: 'dev-1',
      familyId: 'fam-1',
      childUserId: 'child-1',
      displayName: 'Phone',
      status: DeviceStatus.active,
    );
    controller.policy.value = null;
    controller.lastLoadedAt.value = DateTime.now();

    await pumpRules(tester);

    await tester.scrollUntilVisible(
      find.textContaining('Rules refreshed'),
      200,
    );
    expect(find.textContaining('Rules refreshed'), findsOneWidget);
  });

  testWidgets(
      'BUG-002: acknowledged policy on non-Device Owner device shows Acknowledged by device',
      (tester) async {
    controller.isLoading.value = false;
    controller.lastLoadedAt.value = DateTime(2026, 12, 8);
    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      isDeviceOwner: false,
      canSuspendPackages: false,
    );
    controller.device.value = const Device(
      id: 'dev-1',
      familyId: 'fam-1',
      childUserId: 'child-1',
      displayName: 'realme RMX2161',
      status: DeviceStatus.active,
      enforcementMode: 'none',
    );
    controller.policy.value = DevicePolicy(
      id: 'pol-1',
      deviceId: 'dev-1',
      version: 1,
      payload: const PolicyPayload(dailyScreenTimeLimitMinutes: 105),
      createdAt: DateTime(2026, 12, 8),
      status: PolicyEnforcementStatus.enforced,
      acknowledgedAt: DateTime(2026, 12, 8),
    );

    await pumpRules(tester);

    expect(find.text('Not enforceable on this phone'), findsOneWidget);
    expect(find.text('Acknowledged by device'), findsOneWidget);
    expect(find.text('Enforced on device'), findsNothing);
  });

  testWidgets(
      'BUG-002: acknowledged policy on Device Owner device shows Enforced on device',
      (tester) async {
    controller.isLoading.value = false;
    controller.lastLoadedAt.value = DateTime(2026, 12, 8);
    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      isDeviceOwner: true,
      canSuspendPackages: true,
    );
    controller.device.value = const Device(
      id: 'dev-1',
      familyId: 'fam-1',
      childUserId: 'child-1',
      displayName: 'Managed Phone',
      status: DeviceStatus.active,
      enforcementMode: 'device_owner',
    );
    controller.policy.value = DevicePolicy(
      id: 'pol-1',
      deviceId: 'dev-1',
      version: 1,
      payload: const PolicyPayload(dailyScreenTimeLimitMinutes: 105),
      createdAt: DateTime(2026, 12, 8),
      status: PolicyEnforcementStatus.enforced,
      acknowledgedAt: DateTime(2026, 12, 8),
    );

    await pumpRules(tester);

    expect(find.text('Enforced on device'), findsOneWidget);
    expect(find.text('Acknowledged by device'), findsNothing);
  });
}
