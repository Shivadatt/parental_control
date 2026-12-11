import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/policy_enforcement.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/app_restrictions/app_restrictions_controller.dart';
import 'package:parent_control/features/app_restrictions/app_restrictions_page.dart';

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

class _MockConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;
}

AppRestrictionsController _makeController({
  required QuotaReport? quota,
  DateTime Function()? nowProvider,
}) {
  final controller = AppRestrictionsController(
    deviceId: 'device-1',
    deviceRepository: _MockDeviceRepository(),
    policyRepository: _MockPolicyRepository(),
    connectivity: _MockConnectivityService(),
    nowProvider: nowProvider ?? () => DateTime(2026, 12, 11, 10, 30),
  );
  controller.device.value = Device(
    id: 'device-1',
    familyId: 'family-1',
    childUserId: 'child-1',
    displayName: 'realme RMX2161',
    status: DeviceStatus.active,
    platform: 'android',
    androidVersion: '12',
    appVersion: '1.0.0',
    lastSeenAt: DateTime(2026, 12, 11, 10, 25),
    enforcementMode: 'none',
    policyVersion: 1,
  );
  controller.latestPolicy.value = DevicePolicy(
    id: 'policy-1',
    deviceId: 'device-1',
    version: 1,
    payload: const PolicyPayload(
      enforceAppBlocks: true,
      dailyScreenTimeLimitMinutes: 75,
    ),
    createdAt: DateTime(2026, 12, 9, 17, 6),
    status: PolicyEnforcementStatus.unsupported,
    acknowledgedAt: DateTime(2026, 12, 9, 17, 6),
  );
  controller.enforcementEvidence.value = PolicyEnforcementEvidence(
    commandId: 'cmd-1',
    expectedPolicyId: 'policy-1',
    reportedPolicyId: 'policy-1',
    reportedVersion: 1,
    correlation: PolicyReportCorrelation.matched,
    ackedAt: DateTime(2026, 12, 9, 17, 6),
    report: PolicyEnforcementReport(
      desiredCount: 0,
      appliedCount: 0,
      failedCount: 0,
      enforcementSupported: false,
      enforcementMode: 'none',
      quota: quota,
    ),
  );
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

  test('current-day valid snapshot preserves usage, remaining, and limit status', () {
    final controller = _makeController(
      quota: const QuotaReport(
        configured: true,
        usageAvailable: true,
        usageMinutes: 12,
        limitMinutes: 75,
        dayBucket: '2026-12-11',
        limitReached: false,
        action: 'none',
        enforcementMode: 'none',
      ),
    );

    expect(controller.isQuotaSnapshotCurrentDay, isTrue);
    expect(controller.isQuotaSnapshotStale, isFalse);
    expect(controller.isQuotaSnapshotInvalid, isFalse);
    expect(controller.quotaUsageText, '12 min (2026-12-11)');
    expect(controller.quotaRemainingText, '1h 3m');
    expect(controller.quotaLimitReachedText, 'Not reached');
  });

  testWidgets(
    'previous-day snapshot renders stale state with source date and never shows 0 min or Reached as today',
    (WidgetTester tester) async {
      final controller = _makeController(
        quota: const QuotaReport(
          configured: true,
          usageAvailable: true,
          usageMinutes: 857,
          limitMinutes: 75,
          dayBucket: '2026-12-09',
          limitReached: true,
          action: 'advisory',
          enforcementMode: 'none',
          reason: 'advisory_limit_reached',
        ),
      );
      Get.put<AppRestrictionsController>(controller);

      expect(controller.isQuotaSnapshotStale, isTrue);
      expect(controller.isQuotaSnapshotCurrentDay, isFalse);
      expect(controller.quotaUsageText, 'Stale snapshot (2026-12-09: 14h 17m)');
      expect(
        controller.quotaRemainingText,
        'Unavailable — snapshot is from 2026-12-09; see Screen time for today',
      );
      expect(controller.quotaLimitReachedText, 'Stale (from 2026-12-09)');
      expect(controller.quotaActionText, 'Advisory only — apps are not blocked');

      await tester.pumpWidget(
        const GetMaterialApp(home: AppRestrictionsPage()),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Stale device quota snapshot (2026-12-09)'),
        300,
      );

      expect(
        find.text('Stale device quota snapshot (2026-12-09)'),
        findsOneWidget,
      );
      expect(
        find.text(
          'This snapshot is from a previous device day and does not reflect today. Open Screen time for current-day usage.',
        ),
        findsOneWidget,
      );
      expect(find.text('Stale snapshot (2026-12-09: 14h 17m)'), findsOneWidget);
      expect(find.text('Stale (from 2026-12-09)'), findsOneWidget);
      expect(find.text('0 min'), findsNothing);
      expect(find.text('Reached'), findsNothing);
      expect(find.text('Advisory only — apps are not blocked'), findsOneWidget);
      expect(controller.policyStateText, contains('acknowledged'));
      expect(find.text(controller.policyStateText), findsOneWidget);
    },
  );

  test('null quota and usageKnown == false display unavailable states', () {
    final nullQuota = _makeController(quota: null);
    expect(nullQuota.quotaUsageText, 'Not reported by the device');
    expect(
      nullQuota.quotaRemainingText,
      'Unknown — the device reported no limit or no usage',
    );
    expect(nullQuota.quotaLimitReachedText, 'Not reported');

    final unknownUsage = _makeController(
      quota: const QuotaReport(
        configured: true,
        usageAvailable: false,
        usageMinutes: null,
        limitMinutes: 75,
        dayBucket: '2026-12-11',
      ),
    );
    expect(unknownUsage.quotaUsageText, 'Usage unavailable on the device');
    expect(
      unknownUsage.quotaRemainingText,
      'Unknown — the device reported no limit or no usage',
    );
    expect(
      unknownUsage.quotaLimitReachedText,
      'Unavailable — the device has not reported current usage',
    );
  });

  test('malformed and future day buckets are handled safely as invalid', () {
    for (final badBucket in ['bad-date', '2026-02-30', '2026-12-12', null]) {
      final controller = _makeController(
        quota: QuotaReport(
          configured: true,
          usageAvailable: true,
          usageMinutes: 857,
          limitMinutes: 75,
          dayBucket: badBucket,
          limitReached: true,
        ),
      );
      expect(controller.isQuotaSnapshotInvalid, isTrue);
      expect(controller.isQuotaSnapshotCurrentDay, isFalse);
      expect(controller.isQuotaSnapshotStale, isFalse);
      expect(
        controller.quotaUsageText,
        'Unavailable — invalid or future device-day (${badBucket ?? 'missing'})',
      );
      expect(
        controller.quotaRemainingText,
        'Unavailable — invalid snapshot date',
      );
      expect(
        controller.quotaLimitReachedText,
        'Unavailable — invalid snapshot date',
      );
    }
  });
}
