import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/app.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/models/telemetry.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/edge_api.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/child/child_shell_page.dart';
import 'package:parent_control/features/parent_shell/parent_shell_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockFamilyRepository extends Mock implements FamilyRepository {}

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

class _MockAlertRepository extends Mock implements AlertRepository {}

class _MockPairingRepository extends Mock implements PairingRepository {}

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _MockEdgeApi extends GetxService with Mock implements EdgeApi {}

class _MockDeviceAdminService extends GetxService
    with Mock
    implements DeviceAdminService {}

class _FakeConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;

  @override
  Future<ConnectivityService> init() async => this;
}

class _FakeSupabaseService extends GetxService
    with Mock
    implements SupabaseService {
  @override
  final RxBool isPasswordRecovery = false.obs;

  @override
  final Rxn<AppException> authCallbackError = Rxn<AppException>();

  @override
  final RxInt recoveryEventVersion = 0.obs;

  User? fakeUser;
  String? fakePreRecoveryUserId;
  bool fakeCanDismiss = false;

  @override
  User? get currentUser => fakeUser;

  @override
  String? get preRecoveryUserId => fakePreRecoveryUserId;

  @override
  bool get canDismissRecoverySafely => fakeCanDismiss;

  @override
  bool get isConfigured => true;

  @override
  bool get isReady => true;

  @override
  AppException? get initError => null;

  @override
  void clearPasswordRecovery() {
    isPasswordRecovery.value = false;
    authCallbackError.value = null;
    fakePreRecoveryUserId = null;
    fakeCanDismiss = false;
  }

  @override
  void clearAuthCallbackError() {
    authCallbackError.value = null;
  }

  @override
  void handleAuthStateError(Object error) {
    isPasswordRecovery.value = false;
    authCallbackError.value = AppException.from(error);
  }
}

User _fakeUser(String id, {String email = 'user@example.com'}) => User(
      id: id,
      appMetadata: const {},
      userMetadata: const {},
      aud: 'authenticated',
      createdAt: '2026-12-14T00:00:00Z',
      email: email,
      emailConfirmedAt: '2026-12-14T00:01:00Z',
    );

void main() {
  late _MockAuthRepository authRepo;
  late _MockFamilyRepository familyRepo;
  late _MockDeviceRepository deviceRepo;
  late _MockPolicyRepository policyRepo;
  late _MockAlertRepository alertRepo;
  late _MockPairingRepository pairingRepo;
  late _MockRemoteSessionRepository remoteSessionRepo;
  late _MockEdgeApi edgeApi;
  late _MockDeviceAdminService deviceAdmin;
  late _FakeConnectivityService connectivity;
  late _FakeSupabaseService supabase;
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
    familyRepo = _MockFamilyRepository();
    deviceRepo = _MockDeviceRepository();
    policyRepo = _MockPolicyRepository();
    alertRepo = _MockAlertRepository();
    pairingRepo = _MockPairingRepository();
    remoteSessionRepo = _MockRemoteSessionRepository();
    edgeApi = _MockEdgeApi();
    deviceAdmin = _MockDeviceAdminService();
    connectivity = _FakeConnectivityService();
    supabase = _FakeSupabaseService();
    session = SessionService();
    localSettings = await LocalSettingsService().init();

    when(() => authRepo.authChanges)
        .thenAnswer((_) => const Stream<void>.empty());
    when(() => authRepo.isPasswordRecovery)
        .thenAnswer((_) => supabase.isPasswordRecovery.value);
    when(() => authRepo.canDismissRecoverySafely)
        .thenAnswer((_) => supabase.canDismissRecoverySafely);
    when(() => authRepo.preRecoveryUserId)
        .thenAnswer((_) => supabase.preRecoveryUserId);
    when(() => authRepo.recoveryEventVersion)
        .thenAnswer((_) => supabase.recoveryEventVersion.value);
    when(() => authRepo.clearPasswordRecovery())
        .thenAnswer((_) => supabase.clearPasswordRecovery());
    when(() => authRepo.clearAuthCallbackError())
        .thenAnswer((_) => supabase.clearAuthCallbackError());
    when(() => authRepo.currentUserId)
        .thenAnswer((_) => supabase.fakeUser?.id);
    when(() => authRepo.currentEmail)
        .thenAnswer((_) => supabase.fakeUser?.email);
    when(() => authRepo.isEmailVerified).thenReturn(true);
    when(() => authRepo.fetchProfile()).thenAnswer((_) async => null);
    when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => const []);
    when(() => familyRepo.fetchMembers(any()))
        .thenAnswer((_) async => const <FamilyMember>[]);
    when(() => familyRepo.fetchMyMembership()).thenAnswer((_) async => null);
    when(() => deviceRepo.fetchDevices(any()))
        .thenAnswer((_) async => const <Device>[]);
    when(() => deviceRepo.fetchMyDevice()).thenAnswer((_) async => null);
    when(
      () => policyRepo.fetchLatestPolicy(any()),
    ).thenAnswer((_) async => null);
    when(
      () => policyRepo.fetchRecentCommands(any(), limit: any(named: 'limit')),
    ).thenAnswer((_) async => const <DeviceCommand>[]);
    when(
      () => alertRepo.fetchAlerts(
        familyId: any(named: 'familyId'),
        limit: any(named: 'limit'),
      ),
    ).thenAnswer((_) async => const <SafetyAlert>[]);
    when(() => alertRepo.watchAlerts(any()))
        .thenAnswer((_) => const Stream<List<SafetyAlert>>.empty());
    when(() => pairingRepo.fetchPendingForChild())
        .thenAnswer((_) async => const <PairingRequest>[]);
    when(() => pairingRepo.fetchForFamily(any()))
        .thenAnswer((_) async => const <PairingRequest>[]);
    when(() => pairingRepo.fetchChildContactId()).thenAnswer(
      (_) async => const ChildContactId(
        id: 'PC-1234ABCD',
        canonicalId: 'PC1234ABCD',
        qrPayload: 'parentcontrol://pair?id=PC1234ABCD',
      ),
    );
    when(() => remoteSessionRepo.fetchForFamily(any(), limit: any(named: 'limit')))
        .thenAnswer((_) async => const <RemoteSession>[]);
    when(() => remoteSessionRepo.watchFamilySessions(any()))
        .thenAnswer((_) => const Stream<List<RemoteSession>>.empty());
    when(() => deviceAdmin.isAvailable).thenReturn(false);
    when(
      () => edgeApi.invokeMap(
        any(),
        action: any(named: 'action'),
        body: any(named: 'body'),
        headers: any(named: 'headers'),
        timeout: any(named: 'timeout'),
      ),
    ).thenAnswer((_) async => <String, dynamic>{'scope': 'family', 'families': <Map<String, dynamic>>[]});

    Get.put<ConnectivityService>(connectivity);
    Get.put<SupabaseService>(supabase);
    Get.put<SessionService>(session);
    Get.put<LocalSettingsService>(localSettings);
    Get.put<AuthRepository>(authRepo);
    Get.put<FamilyRepository>(familyRepo);
    Get.put<DeviceRepository>(deviceRepo);
    Get.put<PolicyRepository>(policyRepo);
    Get.put<AlertRepository>(alertRepo);
    Get.put<PairingRepository>(pairingRepo);
    Get.put<RemoteSessionRepository>(remoteSessionRepo);
    Get.put<EdgeApi>(edgeApi);
    Get.put<DeviceAdminService>(deviceAdmin);
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'Signed-out authCallbackError while ParentControlApp runs routes to ResetPasswordPage and retains error banner',
    (tester) async {
      supabase.fakeUser = null;
      await tester.pumpWidget(const ParentControlApp());
      Get.offAllNamed(AppRoutes.roleSelection);
      await tester.pumpAndSettle();

      supabase.handleAuthStateError(Exception('otp_expired'));
      await tester.pumpAndSettle();

      expect(Get.currentRoute, AppRoutes.resetPassword);
      expect(supabase.authCallbackError.value, isNotNull);
      expect(find.text('Reset link expired or invalid'), findsOneWidget);
    },
  );

  testWidgets(
    'Signed-in authCallbackError on ParentShellPage preserves shell route',
    (tester) async {
      supabase.fakeUser = _fakeUser('parent-1', email: 'parent@example.com');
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

      await tester.pumpWidget(const ParentControlApp());
      Get.offAllNamed(AppRoutes.parentShell);
      await tester.pumpAndSettle();

      expect(find.byType(ParentShellPage), findsOneWidget);
      supabase.authCallbackError.value =
          const AppException('expired', 'Link expired');
      await tester.pump();

      expect(Get.currentRoute, AppRoutes.parentShell);
      expect(find.byType(ParentShellPage), findsOneWidget);
      expect(supabase.authCallbackError.value, isNull);

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Signed-in authCallbackError on ChildShellPage preserves shell route',
    (tester) async {
      supabase.fakeUser = _fakeUser('child-1', email: 'child@example.com');
      session.setAuthenticated(
        id: 'child-1',
        address: 'child@example.com',
        verified: true,
      );
      session.setProfile(
        Profile(
          id: 'child-1',
          role: ProfileRole.child,
          displayName: 'QA Child',
          createdAt: DateTime.utc(2026, 12, 14),
        ),
      );

      await tester.pumpWidget(const ParentControlApp());
      Get.offAllNamed(AppRoutes.childShell);
      await tester.pumpAndSettle();

      expect(find.byType(ChildShellPage), findsOneWidget);
      supabase.authCallbackError.value =
          const AppException('expired', 'Link expired');
      await tester.pump();

      expect(Get.currentRoute, AppRoutes.childShell);
      expect(find.byType(ChildShellPage), findsOneWidget);
      expect(supabase.authCallbackError.value, isNull);

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'Duplicate signed-in authCallbackError events do not stack duplicate snackbars',
    (tester) async {
      supabase.fakeUser = _fakeUser('parent-1', email: 'parent@example.com');
      await tester.pumpWidget(const ParentControlApp());
      Get.offAllNamed(AppRoutes.roleSelection);
      await tester.pumpAndSettle();

      supabase.authCallbackError.value =
          const AppException('expired', 'First expired link');
      await tester.pump();
      supabase.authCallbackError.value =
          const AppException('expired', 'Second expired link');
      await tester.pump();

      expect(Get.currentRoute, AppRoutes.roleSelection);
      expect(supabase.authCallbackError.value, isNull);
      expect(find.text('Authentication link error'), findsOneWidget);
      expect(find.text('First expired link'), findsOneWidget);
      expect(find.text('Second expired link'), findsNothing);

      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    },
  );
}
