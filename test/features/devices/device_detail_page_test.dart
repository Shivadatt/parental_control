import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/devices/device_detail_controller.dart';
import 'package:parent_control/features/devices/device_detail_page.dart';

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

void main() {
  late _MockDeviceRepository deviceRepository;
  late _MockPolicyRepository policyRepository;
  late ConnectivityService connectivity;
  late DeviceDetailController controller;

  Device buildDevice({required String enforcementMode}) => Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'realme RMX2161',
        status: DeviceStatus.active,
        lastSeenAt: DateTime.now(),
        enforcementMode: enforcementMode,
        policyVersion: 1,
      );

  DevicePolicy buildEnforcedPolicy() => DevicePolicy(
        id: 'policy-1',
        deviceId: 'device-1',
        version: 1,
        payload: const PolicyPayload(blockedPackages: []),
        createdAt: DateTime(2026, 12, 8, 10, 40),
        status: PolicyEnforcementStatus.enforced,
        acknowledgedAt: DateTime(2026, 12, 8, 10, 45),
      );

  setUp(() {
    deviceRepository = _MockDeviceRepository();
    policyRepository = _MockPolicyRepository();
    connectivity = ConnectivityService();
    controller = DeviceDetailController(
      deviceId: 'device-1',
      deviceRepository: deviceRepository,
      policyRepository: policyRepository,
      connectivity: connectivity,
    );
    addTearDown(controller.onClose);
    when(() => policyRepository.fetchRecentCommands('device-1', limit: 10))
        .thenAnswer((_) async => const <DeviceCommand>[]);
  });

  tearDown(Get.reset);

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Get.put(controller);
    await tester.pumpWidget(
      const GetMaterialApp(home: DeviceDetailPage()),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
      'unmanaged device policy card shows Acknowledged by device instead of Enforced on device',
      (tester) async {
    when(() => deviceRepository.fetchDevice('device-1'))
        .thenAnswer((_) async => buildDevice(enforcementMode: 'none'));
    when(() => policyRepository.fetchLatestPolicy('device-1'))
        .thenAnswer((_) async => buildEnforcedPolicy());

    await pumpPage(tester);

    expect(find.text('App suspension is not supported here'), findsOneWidget);
    expect(find.text('Acknowledged by device'), findsNWidgets(2));
    expect(find.text('Enforced on device'), findsNothing);
  });

  testWidgets(
      'device_owner device policy card shows Enforced on device',
      (tester) async {
    when(() => deviceRepository.fetchDevice('device-1'))
        .thenAnswer((_) async => buildDevice(enforcementMode: 'device_owner'));
    when(() => policyRepository.fetchLatestPolicy('device-1'))
        .thenAnswer((_) async => buildEnforcedPolicy());

    await pumpPage(tester);

    expect(find.text('App suspension is not supported here'), findsNothing);
    expect(find.text('Enforced on device'), findsNWidgets(2));
  });
}
