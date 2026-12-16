import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/utils/json_utils.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/telemetry.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/screen_time/screen_time_controller.dart';

class _MockUsageRepository extends Mock implements UsageRepository {}

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

class _FakeConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;
}

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
  });

  tearDown(() {
    Get.reset();
  });

  group('RISK-FN04-07: UsageDaily & jsonDate timezone parsing', () {
    test('parses date-only day values as local calendar dates without shifting',
        () {
      final usage = UsageDaily.fromJson({
        'device_id': 'dev-1',
        'day': '2026-12-16',
        'package_name': 'com.example.app',
        'app_label': 'Example',
        'total_ms': 1800000,
      });

      expect(usage.day.isUtc, isFalse);
      expect(usage.day.year, 2026);
      expect(usage.day.month, 12);
      expect(usage.day.day, 16);
      expect(usage.day.hour, 0);
      expect(usage.day.minute, 0);
      expect(usage.toJson()['day'], '2026-12-16');
      expect(usage.toUploadJson()['day'], '2026-12-16');
    });

    test('converts UTC midnight and explicit positive/negative offsets to local',
        () {
      const utcMidnight = '2026-12-16T00:00:00Z';
      const positiveOffset = '2026-12-16T01:30:00+05:30';
      const negativeOffset = '2026-12-16T23:30:00-05:00';

      final parsedUtc = jsonDate(utcMidnight)!;
      final parsedPos = jsonDate(positiveOffset)!;
      final parsedNeg = jsonDate(negativeOffset)!;

      expect(parsedUtc.isUtc, isFalse);
      expect(parsedUtc, DateTime.parse(utcMidnight).toLocal());
      expect(parsedPos.isUtc, isFalse);
      expect(parsedPos, DateTime.parse(positiveOffset).toLocal());
      expect(parsedNeg.isUtc, isFalse);
      expect(parsedNeg, DateTime.parse(negativeOffset).toLocal());

      final usage = UsageDaily.fromJson({
        'device_id': 'dev-1',
        'day': '2026-12-16',
        'package_name': 'com.example.app',
        'total_ms': 60000,
        'last_used_at': negativeOffset,
        'uploaded_at': positiveOffset,
      });

      expect(usage.lastUsedAt, DateTime.parse(negativeOffset).toLocal());
      expect(usage.uploadedAt, DateTime.parse(positiveOffset).toLocal());
    });

    test('ScreenTimeController respects local day boundaries for today and 7-day range',
        () async {
      final usageRepo = _MockUsageRepository();
      final deviceRepo = _MockDeviceRepository();
      final policyRepo = _MockPolicyRepository();
      final connectivity = _FakeConnectivityService();

      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day);
      final todayLate = DateTime(now.year, now.month, now.day, 23, 59, 59);
      final yesterday = todayStart.subtract(const Duration(days: 1));
      final sixDaysAgo = todayStart.subtract(const Duration(days: 6));
      final sevenDaysAgo = todayStart.subtract(const Duration(days: 7));

      when(() => deviceRepo.fetchDevice('dev-1')).thenAnswer(
        (_) async => const Device(
          id: 'dev-1',
          familyId: 'fam-1',
          childUserId: 'child-1',
          displayName: 'Child Phone',
          status: DeviceStatus.active,
          usageAccessGranted: true,
        ),
      );
      when(() => policyRepo.fetchLatestPolicy('dev-1'))
          .thenAnswer((_) async => null);
      when(() => usageRepo.fetchLastUpload('dev-1'))
          .thenAnswer((_) async => now);
      when(
        () => usageRepo.fetchUsage(
          deviceId: 'dev-1',
          from: any(named: 'from'),
          to: any(named: 'to'),
        ),
      ).thenAnswer(
        (_) async => [
          UsageDaily(
            deviceId: 'dev-1',
            day: todayStart,
            packageName: 'app.today.start',
            appLabel: 'Start',
            totalMs: 600000,
          ),
          UsageDaily(
            deviceId: 'dev-1',
            day: todayLate,
            packageName: 'app.today.late',
            appLabel: 'Late',
            totalMs: 300000,
          ),
          UsageDaily(
            deviceId: 'dev-1',
            day: yesterday,
            packageName: 'app.yesterday',
            appLabel: 'Yesterday',
            totalMs: 900000,
          ),
          UsageDaily(
            deviceId: 'dev-1',
            day: sixDaysAgo,
            packageName: 'app.six.days',
            appLabel: 'SixDays',
            totalMs: 1200000,
          ),
          UsageDaily(
            deviceId: 'dev-1',
            day: sevenDaysAgo,
            packageName: 'app.seven.days',
            appLabel: 'SevenDays',
            totalMs: 5000000,
          ),
        ],
      );

      final controller = ScreenTimeController(
        deviceId: 'dev-1',
        usageRepository: usageRepo,
        deviceRepository: deviceRepo,
        policyRepository: policyRepo,
        connectivity: connectivity,
      );

      await controller.load();

      // Today includes both 00:00:00 and 23:59:59 local entries, excluding yesterday.
      expect(controller.todayTotalMs, 900000);
      expect(controller.todayTotalMinutes, 15);

      // 7-day range includes today .. 6 days ago, excluding 7 days ago.
      controller.setRangeDays(7);
      expect(controller.rangeTotalMs, 600000 + 300000 + 900000 + 1200000);
      expect(controller.weekTotalMs, 600000 + 300000 + 900000 + 1200000);

      // 1-day range includes only today.
      controller.setRangeDays(1);
      expect(controller.rangeTotalMs, 900000);

      controller.onClose();
    });
  });
}
