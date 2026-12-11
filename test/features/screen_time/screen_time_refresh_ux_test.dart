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

  int refreshCalls = 0;

  @override
  // ignore: must_call_super
  void onInit() {
    // Skip network load in widget tests; state is seeded directly.
  }

  @override
  Future<void> refresh() async {
    refreshCalls += 1;
  }
}

const _expectedHelper =
    "Usage is uploaded from your child's phone approximately every 60 minutes in the background. Refresh screen time reloads the latest usage data already received by HAVEN.";

_TestScreenTimeController _seedController({required DateTime? uploadedAt}) {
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
    payload: const PolicyPayload(dailyScreenTimeLimitMinutes: 75),
    createdAt: today,
    status: PolicyEnforcementStatus.unsupported,
    acknowledgedAt: today,
  );
  controller.lastUpload.value = uploadedAt;
  if (uploadedAt != null) {
    controller.entries.assignAll([
      UsageDaily(
        deviceId: 'device-1',
        day: today,
        packageName: 'com.android.settings',
        appLabel: 'Settings',
        totalMs: 8 * 60 * 1000,
        lastUsedAt: uploadedAt,
        uploadedAt: uploadedAt,
      ),
    ]);
  }
  return controller;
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
    'ScreenTimePage shows upload cadence helper for Recent, Stale, and No upload states and preserves Refresh callback',
    (WidgetTester tester) async {
      // 1. Recent upload state
      final recentController = _seedController(
        uploadedAt: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      Get.put<ScreenTimeController>(recentController);

      await tester.pumpWidget(const GetMaterialApp(home: ScreenTimePage()));
      await tester.pumpAndSettle();

      expect(find.text('Last usage upload'), findsOneWidget);
      expect(find.text('Recent'), findsOneWidget);
      expect(find.text(_expectedHelper), findsOneWidget);
      expect(find.text(recentController.lastUploadText), findsOneWidget);
      expect(find.text('8m'), findsWidgets);

      await tester.tap(find.byTooltip('Refresh screen time'));
      await tester.pumpAndSettle();
      expect(recentController.refreshCalls, 1);

      // 2. Stale upload state (> 24h)
      Get.reset();
      final staleController = _seedController(
        uploadedAt: DateTime.now().subtract(const Duration(hours: 30)),
      );
      Get.put<ScreenTimeController>(staleController);

      await tester.pumpWidget(const GetMaterialApp(home: ScreenTimePage()));
      await tester.pumpAndSettle();

      expect(find.text('Stale'), findsOneWidget);
      expect(find.text(_expectedHelper), findsOneWidget);
      expect(find.text('Usage data is older than 24 hours'), findsOneWidget);
      expect(find.text(staleController.lastUploadText), findsOneWidget);

      // 3. No upload state
      Get.reset();
      final noUploadController = _seedController(uploadedAt: null);
      Get.put<ScreenTimeController>(noUploadController);

      await tester.pumpWidget(const GetMaterialApp(home: ScreenTimePage()));
      await tester.pumpAndSettle();

      expect(find.text('No upload'), findsOneWidget);
      expect(find.text(_expectedHelper), findsOneWidget);
      expect(find.text('No usage upload has been reported yet.'), findsOneWidget);
    },
  );
}
