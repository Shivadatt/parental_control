import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/tabs/child_home_tab.dart';
import 'package:parent_control/features/child/tabs/child_rules_tab.dart';
import 'package:parent_control/features/child/widgets/policy_summary_card.dart';

class _MockChildShellController extends GetxController
    with Mock
    implements ChildShellController {
  @override
  final RxBool isLoading = false.obs;

  @override
  final RxBool isRefreshing = false.obs;

  @override
  final Rxn<DateTime> lastLoadedAt = Rxn<DateTime>(DateTime.now());

  @override
  final Rxn<AppException> error = Rxn<AppException>();

  @override
  final Rxn<AppException> actionError = Rxn<AppException>();

  @override
  final RxnString actionMessage = RxnString();

  @override
  final Rxn<Family> family = Rxn<Family>();

  @override
  final Rxn<Device> device = Rxn<Device>();

  @override
  final Rxn<DevicePolicy> policy = Rxn<DevicePolicy>();

  @override
  final Rxn<AppException> policyError = Rxn<AppException>();

  @override
  final Rxn<DeviceCapabilities> capabilities = Rxn<DeviceCapabilities>();

  @override
  final Rxn<GuardianServiceStatus> guardian = Rxn<GuardianServiceStatus>();

  @override
  final RxList<PairingRequest> pendingPairings = <PairingRequest>[].obs;

  @override
  final Rxn<RemoteSession> activeSession = Rxn<RemoteSession>();

  @override
  final Rxn<AppException> pendingError = Rxn<AppException>();

  @override
  final RxBool locationSharingEnabled = false.obs;

  @override
  final RxBool isUpdatingLocation = false.obs;

  @override
  final RxBool isStartingGuardian = false.obs;

  @override
  final Rxn<AppException> backgroundError = Rxn<AppException>();

  @override
  final RxnString backgroundMessage = RxnString();

  @override
  final RxnString syncWarning = RxnString();

  @override
  final RxnString locationWarning = RxnString();

  @override
  bool isOnline = true;

  @override
  bool get hasFamily => family.value != null;

  @override
  bool get hasDevice => device.value != null;

  @override
  bool get isEnrolled => device.value != null;

  @override
  bool get isManaged => capabilities.value?.isDeviceOwner == true;

  @override
  String get familyName => family.value?.name ?? 'My phone';

  @override
  int get pendingCount => pendingPairings.length;

  @override
  String get displayName => 'QA Child 3';

  @override
  String get email => 'child3@yopmail.com';

  @override
  String get enforcementLabel =>
      isManaged
          ? 'Device Owner (app blocking available)'
          : 'Not managed — app blocking is not available';

  @override
  bool get guardianRunning => true;

  @override
  String get guardianStatusLabel => 'Running';

  @override
  Future<void> refresh() async {}

  @override
  Future<void> refreshPolicy() async {}
}

DevicePolicy _childPolicy({
  required PolicyEnforcementStatus status,
  DateTime? acknowledgedAt,
  String? lastError,
  bool enforceAppBlocks = false,
}) =>
    DevicePolicy(
      id: 'pol-1',
      deviceId: 'dev-1',
      version: 1,
      payload: PolicyPayload(
        enforceAppBlocks: enforceAppBlocks,
        blockAllExceptAllowed: false,
        blockedPackages: const [],
        allowedPackages: const [],
        appRules: const [],
      ),
      createdAt: DateTime(2026, 12, 14, 12, 22),
      status: status,
      acknowledgedAt: acknowledgedAt,
      lastError: lastError,
    );

void main() {
  group('FN02.06 ChildPolicySummaryCard presentation', () {
    testWidgets(
        'acknowledged empty Policy v1 on unmanaged device shows Acknowledged by device and Off in these rules',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChildPolicySummaryCard(
                policy: _childPolicy(
                  status: PolicyEnforcementStatus.enforced,
                  acknowledgedAt: DateTime(2026, 12, 14, 12, 22),
                ),
                enforcementAvailable: false,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Rules from your guardian'), findsOneWidget);
      expect(find.textContaining('Version 1 · received'), findsOneWidget);
      expect(find.text('Acknowledged by device'), findsOneWidget);
      expect(find.text('Off in these rules'), findsOneWidget);
      expect(find.text('None named'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);
    });

    testWidgets(
        'unsupported, failed, and pending states render accurate labels without claiming enforced',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChildPolicySummaryCard(
                policy: _childPolicy(
                  status: PolicyEnforcementStatus.unsupported,
                  acknowledgedAt: DateTime(2026, 12, 14, 12, 22),
                  lastError: 'device_owner_required',
                ),
                enforcementAvailable: false,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Advisory'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChildPolicySummaryCard(
                policy: _childPolicy(
                  status: PolicyEnforcementStatus.failed,
                  lastError: 'suspended 0 of 1',
                ),
                enforcementAvailable: false,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Enforcement failed'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChildPolicySummaryCard(
                policy: _childPolicy(
                  status: PolicyEnforcementStatus.pending,
                ),
                enforcementAvailable: false,
              ),
            ),
          ),
        ),
      );
      expect(find.text('Waiting for device'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);
    });
  });

  group('FN02.06 ChildHomeTab & ChildRulesTab presentation', () {
    late _MockChildShellController controller;

    setUp(() {
      Get.testMode = true;
      Get.reset();
      controller = _MockChildShellController();
      controller.family.value = Family(
        id: 'fam-1',
        name: 'FN02 QA Family - Parent3',
        ownerId: 'parent-1',
        settings: const FamilySettings(),
        createdAt: DateTime(2026, 12, 14, 11, 45),
      );
      controller.device.value = Device(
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
        enforcementMode: 'none',
        policyVersion: 1,
      );
      controller.policy.value = _childPolicy(
        status: PolicyEnforcementStatus.enforced,
        acknowledgedAt: DateTime(2026, 12, 14, 12, 22),
      );
      controller.capabilities.value = const DeviceCapabilities(
        available: true,
        isDeviceOwner: false,
        isAdminActive: false,
        usageAccessGranted: false,
        fineLocationGranted: false,
        backgroundLocationGranted: false,
        cameraGranted: false,
        microphoneGranted: false,
        notificationsGranted: true,
      );
      Get.put<ChildShellController>(controller);
    });

    tearDown(Get.reset);

    testWidgets(
        'ChildHomeTab displays Policy v1 and Not managed without claiming enforcement',
        (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: ChildHomeTab()));
      await tester.pump();

      expect(find.text('FN02 QA Family - Parent3'), findsWidgets);
      expect(find.text('v1'), findsOneWidget);
      expect(
        find.text('Not managed — app blocking is not available'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('App blocking is not enforced on this phone'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('App blocking is not enforced on this phone'),
        findsOneWidget,
      );
      expect(find.text('Enforced on device'), findsNothing);
    });

    testWidgets(
        'ChildRulesTab displays Not enforceable on this phone and Acknowledged by device',
        (tester) async {
      await tester.pumpWidget(const GetMaterialApp(home: ChildRulesTab()));
      await tester.pump();

      expect(find.text('Not enforceable on this phone'), findsOneWidget);
      expect(find.text('Acknowledged by device'), findsOneWidget);
      expect(find.text('Off in these rules'), findsOneWidget);
      expect(find.text('None named'), findsOneWidget);
      expect(find.text('Enforced on device'), findsNothing);
    });
  });
}
