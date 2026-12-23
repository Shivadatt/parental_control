import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/services/child_preferences.dart';

class _MockFamilyRepo extends Mock implements FamilyRepository {}

class _MockPairingRepo extends Mock implements PairingRepository {}

class _MockDeviceRepo extends Mock implements DeviceRepository {}

class _MockRemoteSessionRepo extends Mock implements RemoteSessionRepository {}

class _MockPolicyRepo extends Mock implements PolicyRepository {}

class _MockAuthRepo extends Mock implements AuthRepository {}

class _MockLocalSettings extends Mock implements LocalSettingsService {}

class _MockDeviceAdmin extends Mock implements DeviceAdminService {}

class _MockChildPrefs extends Mock implements ChildPreferences {}

class _FakeConnectivity extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;
}

void main() {
  late _MockDeviceAdmin deviceAdmin;
  late _MockRemoteSessionRepo remoteSessionRepo;
  late _MockFamilyRepo familyRepo;
  late _MockDeviceRepo deviceRepo;
  late ChildShellController controller;

  setUp(() {
    Get.testMode = true;
    Get.reset();
    deviceAdmin = _MockDeviceAdmin();
    remoteSessionRepo = _MockRemoteSessionRepo();
    familyRepo = _MockFamilyRepo();
    deviceRepo = _MockDeviceRepo();

    when(() => deviceAdmin.isAvailable).thenReturn(true);
    when(() => deviceAdmin.events).thenAnswer((_) => const Stream.empty());
    when(
      () => deviceAdmin.stopAssistanceService(
        sessionId: any(named: 'sessionId'),
        kind: any(named: 'kind'),
      ),
    ).thenAnswer((_) async => true);
    when(
      () => deviceAdmin.acknowledgeChildStop(
        sessionId: any(named: 'sessionId'),
        generation: any(named: 'generation'),
      ),
    ).thenAnswer((_) async => true);
    when(() => deviceAdmin.openBatteryOptimizationSettings())
        .thenAnswer((_) async => true);
    when(() => deviceAdmin.openOemBackgroundSettings())
        .thenAnswer((_) async => true);

    controller = ChildShellController(
      familyRepository: familyRepo,
      pairingRepository: _MockPairingRepo(),
      deviceRepository: deviceRepo,
      remoteSessionRepository: remoteSessionRepo,
      policyRepository: _MockPolicyRepo(),
      authRepository: _MockAuthRepo(),
      session: SessionService(),
      localSettings: _MockLocalSettings(),
      connectivity: _FakeConnectivity(),
      deviceAdmin: deviceAdmin,
      preferences: _MockChildPrefs(),
      linkedPollInterval: null,
    );
  });

  tearDown(Get.reset);

  test('RC-02 batteryOptimizationLabel is truthful for true/false/null', () {
    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      batteryOptimizationIgnored: true,
    );
    expect(controller.batteryOptimizationLabel, 'Unrestricted');

    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      batteryOptimizationIgnored: false,
    );
    expect(
      controller.batteryOptimizationLabel,
      contains('Optimized'),
    );

    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      batteryOptimizationIgnored: null,
    );
    expect(controller.batteryOptimizationLabel, 'Unknown');
  });

  test('RC-02 detects realme/OPPO/OnePlus OEM guidance correctly', () {
    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      manufacturer: 'realme',
    );
    expect(controller.isOemColorOsOrRealme, isTrue);

    controller.capabilities.value = const DeviceCapabilities(
      available: true,
      manufacturer: 'Google',
    );
    expect(controller.isOemColorOsOrRealme, isFalse);
  });

  test('RC-02 user-triggered settings openers delegate cleanly', () async {
    await controller.openBatteryOptimizationSettings();
    verify(() => deviceAdmin.openBatteryOptimizationSettings()).called(1);

    await controller.openOemBackgroundSettings();
    verify(() => deviceAdmin.openOemBackgroundSettings()).called(1);
  });

  test('RC-07 stopActiveSession handles 403 parent_only truthfully without retry loop',
      () async {
    final openSession = RemoteSession(
      id: 'sess-1',
      familyId: 'fam-1',
      deviceId: 'dev-1',
      parentUserId: 'parent-1',
      childUserId: 'child-1',
      kind: SessionKind.video,
      status: RemoteSessionStatus.active,
      requestedAt: DateTime.now().subtract(const Duration(minutes: 1)),
    );
    controller.activeSession.value = openSession;

    when(() => remoteSessionRepo.childStopSharing(sessionId: 'sess-1'))
        .thenThrow(
      const AppException(
        'parent_only',
        'Only the parent can stop or end remote assistance.',
      ),
    );
    when(() => remoteSessionRepo.fetchById('sess-1'))
        .thenAnswer((_) async => openSession);

    await controller.stopActiveSession();

    // Must acknowledge native marker so retry does not loop forever.
    verify(
      () => deviceAdmin.acknowledgeChildStop(
        sessionId: 'sess-1',
        generation: any(named: 'generation'),
      ),
    ).called(1);
    expect(controller.pendingChildStopSessionId.value, isNull);
    expect(controller.actionError.value, isNull);
    expect(
      controller.actionMessage.value,
      contains('Only your guardian can end the session'),
    );
  });
}
