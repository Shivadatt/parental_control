import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/telemetry.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/screen_time/screen_time_controller.dart';
import 'package:parent_control/features/screen_time/screen_time_page.dart';

class _MockUsageRepository extends Mock implements UsageRepository {}

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

class _MockConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;
}

class _TestScreenTimeController extends ScreenTimeController {
  _TestScreenTimeController()
      : super(
          deviceId: 'device-1',
          usageRepository: _MockUsageRepository(),
          deviceRepository: _MockDeviceRepository(),
          policyRepository: _MockPolicyRepository(),
          connectivity: _MockConnectivityService(),
        );

  @override
  // ignore: must_call_super
  void onInit() {
    // Skip network load in widget tests; state is seeded directly.
  }
}

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'adds bottom MediaQuery padding once so final content scrolls completely above gesture navigation pill',
    (WidgetTester tester) async {
      const screenHeight = 640.0;
      const bottomInset = 34.0;

      final controller = _TestScreenTimeController();
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      controller.device.value = Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'realme RMX2161',
        status: DeviceStatus.active,
        usageAccessGranted: true,
        enforcementMode: 'none',
        policyVersion: 1,
      );
      controller.latestPolicy.value = DevicePolicy(
        id: 'policy-1',
        deviceId: 'device-1',
        version: 1,
        payload: const PolicyPayload(),
        createdAt: today,
        status: PolicyEnforcementStatus.unsupported,
        acknowledgedAt: today,
      );
      controller.lastUpload.value = now.subtract(const Duration(minutes: 5));
      controller.entries.assignAll([
        UsageDaily(
          deviceId: 'device-1',
          day: today,
          packageName: 'com.android.settings',
          appLabel: 'Settings',
          totalMs: 8 * 60 * 1000,
          lastUsedAt: now,
          uploadedAt: now,
        ),
      ]);
      Get.put<ScreenTimeController>(controller);

      await tester.pumpWidget(
        const GetMaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(390, screenHeight),
              padding: EdgeInsets.only(top: 24, bottom: bottomInset),
            ),
            child: ScreenTimePage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final listView = tester.widget<ListView>(find.byType(ListView));
      expect(
        listView.padding,
        const EdgeInsets.fromLTRB(16, 8, 16, 24 + bottomInset),
      );

      final scrollable = tester.state<ScrollableState>(find.byType(Scrollable));
      scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
      await tester.pumpAndSettle();

      final noDailyLimitFinder = find.text('No daily limit');
      final disclaimerFinder =
          find.textContaining('A saved limit is not enforcement.');

      expect(noDailyLimitFinder, findsOneWidget);
      expect(disclaimerFinder, findsOneWidget);

      const gesturePillTop = screenHeight - bottomInset;
      expect(
        tester.getBottomLeft(noDailyLimitFinder).dy,
        lessThanOrEqualTo(gesturePillTop),
      );
      expect(
        tester.getBottomLeft(disclaimerFinder).dy,
        lessThanOrEqualTo(gesturePillTop),
      );
    },
  );
}
