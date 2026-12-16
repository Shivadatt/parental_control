import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/telemetry.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/safety_alerts/parent_alerts_tab.dart';

class _MockAlertRepository extends Mock implements AlertRepository {}

void main() {
  late _MockAlertRepository alertRepository;
  late SessionService session;

  setUp(() {
    Get.testMode = true;
    Get.reset();
    alertRepository = _MockAlertRepository();
    session = SessionService();
    session.setActiveFamily(
      const Family(
        id: 'family-1',
        name: 'Test Family',
        ownerId: 'owner-1',
        settings: FamilySettings(),
      ),
    );
    when(
      () => alertRepository.fetchAlerts(
        familyId: any(named: 'familyId'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer((_) async => <SafetyAlert>[]);
    when(() => alertRepository.watchAlerts(any()))
        .thenAnswer((_) => const Stream<List<SafetyAlert>>.empty());

    Get.put<SessionService>(session);
    Get.put<AlertRepository>(alertRepository);
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'applies SafeArea top inset once so Alerts title and Refresh sit below status bar and supports empty state and refresh',
    (WidgetTester tester) async {
      const statusBarHeight = 48.0;

      await tester.pumpWidget(
        const GetMaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: statusBarHeight, bottom: 34),
            ),
            child: Scaffold(
              body: ParentAlertsTab(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final safeArea = tester.widget<SafeArea>(find.byType(SafeArea));
      expect(safeArea.top, isTrue);
      expect(safeArea.bottom, isFalse);

      final alertsTitle = find.text('Alerts');
      final refreshButton = find.byTooltip('Refresh');
      expect(alertsTitle, findsOneWidget);
      expect(refreshButton, findsOneWidget);
      expect(find.text('No safety alerts'), findsOneWidget);

      final titleTop = tester.getTopLeft(alertsTitle).dy;
      final refreshTop = tester.getTopLeft(refreshButton).dy;
      // Top inset (48) + ListView top padding (8) = 56, confirming single inset.
      expect(titleTop, greaterThanOrEqualTo(statusBarHeight));
      expect(titleTop, lessThan(statusBarHeight * 2));
      expect(refreshTop, greaterThanOrEqualTo(statusBarHeight));
      expect(refreshTop, lessThan(statusBarHeight * 2));

      await tester.tap(refreshButton);
      await tester.pumpAndSettle();

      verify(
        () => alertRepository.fetchAlerts(
          familyId: 'family-1',
          limit: any(named: 'limit'),
        ),
      ).called(2);
    },
  );

  testWidgets(
    'applies SafeArea top inset when no active family is selected',
    (WidgetTester tester) async {
      const statusBarHeight = 48.0;
      session.setActiveFamily(null);

      await tester.pumpWidget(
        const GetMaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: statusBarHeight),
            ),
            child: Scaffold(
              body: ParentAlertsTab(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final safeArea = tester.widget<SafeArea>(find.byType(SafeArea));
      expect(safeArea.top, isTrue);
      expect(safeArea.bottom, isFalse);
      expect(find.text('No active family'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('No active family')).dy,
        greaterThanOrEqualTo(statusBarHeight),
      );
    },
  );
}
