import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/edge_api.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/settings/parent_settings_tab.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockDeviceAdminService extends GetxService
    with Mock
    implements DeviceAdminService {}

class _FakeSupabaseService extends GetxService
    with Mock
    implements SupabaseService {
  @override
  bool get isConfigured => false;

  @override
  bool get isReady => false;

  @override
  AppException? get initError => null;
}

class _MockEdgeApi extends GetxService with Mock implements EdgeApi {}

void main() {
  late _MockAuthRepository authRepo;
  late _MockDeviceAdminService deviceAdmin;
  late _FakeSupabaseService supabase;
  late _MockEdgeApi edgeApi;
  late SessionService session;
  late LocalSettingsService localSettings;

  setUpAll(() {
    registerFallbackValue(Duration.zero);
  });

  setUp(() async {
    Get.testMode = true;
    Get.reset();
    SharedPreferences.setMockInitialValues({
      'cached_role': 'parent',
      'notifications_enabled': true,
      'location_sharing_enabled': true,
    });

    authRepo = _MockAuthRepository();
    deviceAdmin = _MockDeviceAdminService();
    supabase = _FakeSupabaseService();
    edgeApi = _MockEdgeApi();
    session = SessionService();
    session.setAuthenticated(
      id: 'parent-1',
      address: 'parent@example.com',
      verified: true,
    );
    session.setProfile(
      Profile(
        id: 'parent-1',
        role: ProfileRole.parent,
        displayName: 'QA Parent',
        createdAt: DateTime.utc(2026, 12, 14),
      ),
    );
    session.setActiveFamily(
      const Family(
        id: 'family-1',
        name: 'QA Family',
        ownerId: 'parent-1',
        settings: FamilySettings(),
      ),
    );
    localSettings = await LocalSettingsService().init();

    when(() => deviceAdmin.isAvailable).thenReturn(false);
    when(
      () => edgeApi.invokeMap(
        any(),
        action: any(named: 'action'),
        body: any(named: 'body'),
        headers: any(named: 'headers'),
        timeout: any(named: 'timeout'),
      ),
    ).thenAnswer(
      (_) async => <String, dynamic>{
        'scope': 'family',
        'families': <Map<String, dynamic>>[
          <String, dynamic>{
            'family_id': 'family-1',
            'name': 'QA Family',
            'location_retention_days': 30,
            'usage_retention_days': 90,
          },
        ],
      },
    );

    Get.put<AuthRepository>(authRepo);
    Get.put<SessionService>(session);
    Get.put<LocalSettingsService>(localSettings);
    Get.put<DeviceAdminService>(deviceAdmin);
    Get.put<SupabaseService>(supabase);
    Get.put<EdgeApi>(edgeApi);
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'AppBar respects top status-bar inset, Account sits below AppBar, and Refresh calls controller.refresh()',
    (tester) async {
      const statusBarHeight = 48.0;

      await tester.pumpWidget(
        const GetMaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: statusBarHeight, bottom: 34),
            ),
            child: ParentSettingsTab(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final settingsTitle = find.text('Settings');
      final refreshButton = find.byTooltip('Refresh');
      final accountHeading = find.text('Account');
      final appBar = find.byType(AppBar);

      expect(appBar, findsOneWidget);
      expect(settingsTitle, findsOneWidget);
      expect(refreshButton, findsOneWidget);
      expect(accountHeading, findsOneWidget);

      final appBarRect = tester.getRect(appBar);
      final titleTop = tester.getTopLeft(settingsTitle).dy;
      final refreshTop = tester.getTopLeft(refreshButton).dy;
      final accountTop = tester.getTopLeft(accountHeading).dy;

      // AppBar consumes status bar inset so title/action sit strictly below it.
      expect(titleTop, greaterThanOrEqualTo(statusBarHeight));
      expect(refreshTop, greaterThanOrEqualTo(statusBarHeight));
      // Account heading sits cleanly below the AppBar with zero overlap.
      expect(accountTop, greaterThanOrEqualTo(appBarRect.bottom));

      // Initial onInit() called retention report once.
      verify(
        () => edgeApi.invokeMap(
          'account',
          action: 'retention_report',
          body: any(named: 'body'),
          headers: any(named: 'headers'),
          timeout: any(named: 'timeout'),
        ),
      ).called(1);

      await tester.tap(refreshButton);
      await tester.pumpAndSettle();

      verify(
        () => edgeApi.invokeMap(
          'account',
          action: 'retention_report',
          body: any(named: 'body'),
          headers: any(named: 'headers'),
          timeout: any(named: 'timeout'),
        ),
      ).called(1);
    },
  );
}
