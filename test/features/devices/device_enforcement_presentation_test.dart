import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/widgets/widgets.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/features/devices/device_detail_controller.dart';
import 'package:parent_control/features/devices/device_detail_page.dart';
import 'package:parent_control/features/devices/device_presentation.dart';

class _MockDeviceDetailController extends GetxController
    with Mock
    implements DeviceDetailController {
  @override
  final RxBool isLoading = false.obs;

  @override
  final Rxn<AppException> error = Rxn<AppException>();

  @override
  final Rxn<Device> device = Rxn<Device>();

  @override
  final Rxn<DevicePolicy> latestPolicy = Rxn<DevicePolicy>();

  @override
  final RxList<DeviceCommand> recentCommands = <DeviceCommand>[].obs;

  @override
  final Rxn<AppException> policyError = Rxn<AppException>();

  @override
  final Rxn<AppException> commandsError = Rxn<AppException>();

  @override
  final RxBool isRevoking = false.obs;

  @override
  final Rxn<AppException> revokeError = Rxn<AppException>();

  @override
  final RxBool isRecovering = false.obs;

  @override
  final Rxn<AppException> recoveryError = Rxn<AppException>();

  @override
  final RxBool recoveryStarted = false.obs;

  @override
  final RxBool isOffline = false.obs;

  @override
  bool get suspensionUnsupported =>
      device.value != null && appSuspensionUnsupported(device.value!);

  @override
  bool get awaitingAcknowledgement =>
      latestPolicy.value?.status == PolicyEnforcementStatus.pending;

  @override
  bool get isDeviceOffline =>
      device.value != null &&
      device.value!.syncHealth == DeviceSyncHealth.offline;

  @override
  String get enforcementLabel =>
      enforcementModeLabel(device.value?.enforcementMode);

  @override
  String get policySummaryText {
    final current = device.value;
    return policySummary(
      devicePolicyVersion: current?.policyVersion,
      policy: latestPolicy.value,
      enforcementAvailable:
          current != null && !appSuspensionUnsupported(current),
    );
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> refreshPolicy() async {}
}

Device _device({
  String? enforcementMode = 'none',
  int? policyVersion = 1,
}) =>
    Device(
      id: 'dev-1',
      familyId: 'fam-1',
      childUserId: 'child-1',
      displayName: 'realme RMX2161',
      status: DeviceStatus.active,
      androidVersion: '12',
      appVersion: '1.0.0',
      lastSeenAt: DateTime.now(),
      batteryLevel: 100,
      isCharging: true,
      enforcementMode: enforcementMode,
      policyVersion: policyVersion,
    );

DevicePolicy _policy({
  required PolicyEnforcementStatus status,
  DateTime? acknowledgedAt,
  String? lastError,
  int version = 1,
}) =>
    DevicePolicy(
      id: 'pol-1',
      deviceId: 'dev-1',
      version: version,
      payload: const PolicyPayload(
        enforceAppBlocks: false,
        blockAllExceptAllowed: false,
        blockedPackages: [],
        allowedPackages: [],
        appRules: [],
      ),
      createdAt: DateTime(2026, 12, 14, 12, 22),
      status: status,
      acknowledgedAt: acknowledgedAt,
      lastError: lastError,
    );

void main() {
  group('FN02.06 Parent enforcement presentation helpers', () {
    test('enforcementModeLabel and appSuspensionUnsupported map all modes safely',
        () {
      expect(
        enforcementModeLabel('device_owner'),
        'Fully managed (Device Owner)',
      );
      expect(enforcementModeLabel('device_admin'), 'Device admin only');
      expect(enforcementModeLabel('none'), 'Not enforced');
      expect(enforcementModeLabel(null), 'Not reported');
      expect(enforcementModeLabel('unexpected'), 'Not reported');

      expect(appSuspensionUnsupported(_device(enforcementMode: 'none')), isTrue);
      expect(appSuspensionUnsupported(_device(enforcementMode: null)), isTrue);
      expect(
        appSuspensionUnsupported(_device(enforcementMode: 'device_admin')),
        isTrue,
      );
      expect(
        appSuspensionUnsupported(_device(enforcementMode: 'device_owner')),
        isFalse,
      );
    });

    test(
        'policyStatusLabel and policyStatusTone distinguish acknowledged vs enforced',
        () {
      expect(
        policyStatusLabel(
          PolicyEnforcementStatus.enforced,
          enforcementAvailable: true,
        ),
        'Enforced on device',
      );
      expect(
        policyStatusTone(
          PolicyEnforcementStatus.enforced,
          enforcementAvailable: true,
        ),
        StatusTone.success,
      );

      expect(
        policyStatusLabel(
          PolicyEnforcementStatus.enforced,
          enforcementAvailable: false,
        ),
        'Acknowledged by device',
      );
      expect(
        policyStatusTone(
          PolicyEnforcementStatus.enforced,
          enforcementAvailable: false,
        ),
        StatusTone.info,
      );

      expect(
        policyStatusLabel(
          PolicyEnforcementStatus.unsupported,
          enforcementAvailable: false,
        ),
        'Advisory on this device',
      );
      expect(
        policyStatusLabel(
          PolicyEnforcementStatus.failed,
          enforcementAvailable: false,
        ),
        'Enforcement failed',
      );
      expect(
        policyStatusLabel(
          PolicyEnforcementStatus.pending,
          enforcementAvailable: false,
        ),
        'Waiting for device',
      );
      expect(
        policyStatusLabel(
          PolicyEnforcementStatus.fromWire('unknown_wire_value'),
          enforcementAvailable: false,
        ),
        'Waiting for device',
      );
    });

    test('policySummary formats dashboard summary without false enforcement claims',
        () {
      expect(
        policySummary(devicePolicyVersion: 0, policy: null),
        'No policy applied yet',
      );

      final ackedOnUnmanaged = _policy(
        status: PolicyEnforcementStatus.enforced,
        acknowledgedAt: DateTime(2026, 12, 14, 12, 22),
      );
      final unmanagedSummary = policySummary(
        devicePolicyVersion: 1,
        policy: ackedOnUnmanaged,
        enforcementAvailable: false,
      );
      expect(unmanagedSummary, 'Policy v1 · Acknowledged by device');
      expect(unmanagedSummary, isNot(contains('Enforced on device')));

      final unsupportedSummary = policySummary(
        devicePolicyVersion: 1,
        policy: _policy(status: PolicyEnforcementStatus.unsupported),
        enforcementAvailable: false,
      );
      expect(unsupportedSummary, 'Policy v1 · Advisory (Unmanaged)');

      final managedSummary = policySummary(
        devicePolicyVersion: 1,
        policy: ackedOnUnmanaged,
        enforcementAvailable: true,
      );
      expect(managedSummary, 'Policy v1 · Enforced on device');

      expect(
        policySummary(
          devicePolicyVersion: 1,
          policy: _policy(status: PolicyEnforcementStatus.failed),
          enforcementAvailable: false,
        ),
        'Policy v1 · Enforcement failed',
      );
      expect(
        policySummary(
          devicePolicyVersion: 1,
          policy: _policy(status: PolicyEnforcementStatus.pending),
          enforcementAvailable: false,
        ),
        'Policy v1 · Waiting for device',
      );
    });
  });

  group('FN02.06 Parent DeviceDetailPage presentation', () {
    late _MockDeviceDetailController controller;

    setUp(() {
      Get.testMode = true;
      Get.reset();
      controller = _MockDeviceDetailController();
      Get.put<DeviceDetailController>(controller);
    });

    tearDown(Get.reset);

    testWidgets(
        'unmanaged device with acknowledged empty Policy v1 shows Acknowledged by device and Not enforced',
        (tester) async {
      controller.device.value = _device(enforcementMode: 'none');
      controller.latestPolicy.value = _policy(
        status: PolicyEnforcementStatus.enforced,
        acknowledgedAt: DateTime(2026, 12, 14, 12, 22),
      );

      await tester.pumpWidget(const MaterialApp(home: DeviceDetailPage()));
      await tester.pump();

      expect(find.text('Not enforced'), findsOneWidget);
      expect(find.text('App suspension is not supported here'), findsOneWidget);
      expect(find.text('Acknowledged by device'), findsWidgets);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);
    });

    testWidgets(
        'unsupported policy on unmanaged device shows Advisory on this device',
        (tester) async {
      controller.device.value = _device(enforcementMode: 'none');
      controller.latestPolicy.value = _policy(
        status: PolicyEnforcementStatus.unsupported,
        acknowledgedAt: DateTime(2026, 12, 14, 12, 22),
        lastError: 'device_owner_required',
      );

      await tester.pumpWidget(const MaterialApp(home: DeviceDetailPage()));
      await tester.pump();

      expect(find.text('Not enforced'), findsOneWidget);
      expect(find.text('Advisory on this device'), findsWidgets);
      expect(find.text('Enforced on device'), findsNothing);
    });

    testWidgets(
        'failed and pending policies with null acknowledgement never show enforced',
        (tester) async {
      controller.device.value = _device(enforcementMode: 'none');
      controller.latestPolicy.value = _policy(
        status: PolicyEnforcementStatus.failed,
        acknowledgedAt: null,
        lastError: 'suspended 0 of 1',
      );

      await tester.pumpWidget(const MaterialApp(home: DeviceDetailPage()));
      await tester.pump();

      expect(find.text('Enforcement failed'), findsWidgets);
      expect(find.text('Not yet acknowledged'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);

      controller.latestPolicy.value = _policy(
        status: PolicyEnforcementStatus.pending,
        acknowledgedAt: null,
      );
      await tester.pump();

      expect(find.text('Waiting for device'), findsWidgets);
      expect(find.text('Not yet acknowledged'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);
    });
  });
}
