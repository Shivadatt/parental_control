import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/controllers/reset_password_controller.dart';
import 'package:parent_control/features/auth/reset_password_page.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockFamilyRepository extends Mock implements FamilyRepository {}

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
}

User _fakeUser(String id) => User(
      id: id,
      appMetadata: const {},
      userMetadata: const {},
      aud: 'authenticated',
      createdAt: '2026-12-14T00:00:00Z',
      email: 'child@example.com',
      emailConfirmedAt: '2026-12-14T00:01:00Z',
    );

void main() {
  late _MockAuthRepository authRepo;
  late _MockFamilyRepository familyRepo;
  late _FakeConnectivityService connectivity;
  late SessionService session;
  late LocalSettingsService settings;

  setUp(() async {
    Get.testMode = true;
    Get.reset();
    SharedPreferences.setMockInitialValues({'cached_role': 'child'});
    authRepo = _MockAuthRepository();
    familyRepo = _MockFamilyRepository();
    connectivity = _FakeConnectivityService();
    session = SessionService();
    settings = await LocalSettingsService().init();

    when(() => authRepo.authChanges)
        .thenAnswer((_) => const Stream<void>.empty());
    when(() => authRepo.signOut()).thenAnswer((_) async {});
    when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => const []);

    Get.put<ConnectivityService>(connectivity);
    Get.put<SessionService>(session);
    Get.put<LocalSettingsService>(settings);
    Get.put<AuthRepository>(authRepo);
    Get.put<FamilyRepository>(familyRepo);
  });

  tearDown(() {
    Get.reset();
  });

  void wireSupabase(SupabaseService supabase) {
    Get.put<SupabaseService>(supabase);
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
        .thenAnswer((_) => supabase.currentUser?.id);
    when(() => authRepo.currentEmail)
        .thenAnswer((_) => supabase.currentUser?.email);
  }

  Widget buildResetApp() {
    return GetMaterialApp(
      initialRoute: AppRoutes.resetPassword,
      getPages: [
        GetPage(
          name: AppRoutes.resetPassword,
          page: () => const ResetPasswordPage(),
        ),
        GetPage(
          name: AppRoutes.childShell,
          page: () => const Scaffold(body: Text('ChildShell')),
        ),
      ],
    );
  }

  testWidgets(
    'Cancel and return to app is hidden for cold-start recovery (canCancelToApp == false)',
    (tester) async {
      final supabase = _FakeSupabaseService()
        ..fakeUser = _fakeUser('u-child')
        ..fakePreRecoveryUserId = null
        ..fakeCanDismiss = false
        ..isPasswordRecovery.value = true;
      wireSupabase(supabase);

      final controller = ResetPasswordController(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      Get.put<ResetPasswordController>(controller);

      await tester.pumpWidget(buildResetApp());
      await tester.pumpAndSettle();

      expect(controller.canCancelToApp, isFalse);
      expect(find.text('Cancel and return to app'), findsNothing);
      expect(find.text('Back to Sign in'), findsOneWidget);
    },
  );

  testWidgets(
    'Cross-user recovery hides Cancel and return to app button',
    (tester) async {
      final supabase = _FakeSupabaseService()
        ..fakeUser = _fakeUser('u-other')
        ..fakePreRecoveryUserId = 'u-child'
        ..fakeCanDismiss = true
        ..isPasswordRecovery.value = true;
      wireSupabase(supabase);

      final controller = ResetPasswordController(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      Get.put<ResetPasswordController>(controller);

      await tester.pumpWidget(buildResetApp());
      await tester.pumpAndSettle();

      expect(controller.canCancelToApp, isFalse);
      expect(find.text('Cancel and return to app'), findsNothing);
    },
  );

  testWidgets(
    'Selecting Stay here in ConfirmDialog keeps user on ResetPasswordPage without clearing recovery',
    (tester) async {
      final supabase = _FakeSupabaseService()
        ..fakeUser = _fakeUser('u-child')
        ..fakePreRecoveryUserId = 'u-child'
        ..fakeCanDismiss = true
        ..isPasswordRecovery.value = true;
      wireSupabase(supabase);

      final controller = ResetPasswordController(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      Get.put<ResetPasswordController>(controller);

      await tester.pumpWidget(buildResetApp());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel and return to app'));
      await tester.pumpAndSettle();
      expect(find.text('Return without changing password?'), findsOneWidget);

      await tester.tap(find.text('Stay here'));
      await tester.pumpAndSettle();

      expect(Get.currentRoute, AppRoutes.resetPassword);
      expect(supabase.isPasswordRecovery.value, isTrue);
      verifyNever(() => authRepo.clearPasswordRecovery());
      verifyNever(() => authRepo.signOut());
    },
  );

  testWidgets(
    'Real uninitialized SupabaseService handles deterministic recovery events and resets form validation',
    (tester) async {
      // Uninitialized real SupabaseService: zero live client, zero credentials.
      final realSupabase = SupabaseService();
      Get.put<SupabaseService>(realSupabase);

      when(() => authRepo.isPasswordRecovery)
          .thenAnswer((_) => realSupabase.isPasswordRecovery.value);
      when(() => authRepo.canDismissRecoverySafely)
          .thenAnswer((_) => realSupabase.canDismissRecoverySafely);
      when(() => authRepo.preRecoveryUserId)
          .thenAnswer((_) => realSupabase.preRecoveryUserId);
      when(() => authRepo.recoveryEventVersion)
          .thenAnswer((_) => realSupabase.recoveryEventVersion.value);
      when(() => authRepo.clearPasswordRecovery())
          .thenAnswer((_) => realSupabase.clearPasswordRecovery());
      when(() => authRepo.clearAuthCallbackError())
          .thenAnswer((_) => realSupabase.clearAuthCallbackError());
      when(() => authRepo.currentUserId).thenReturn('u-child');
      when(() => authRepo.currentEmail).thenReturn('child@example.com');

      realSupabase.handleAuthChangeEvent(
        AuthChangeEvent.passwordRecovery,
        userId: 'u-child',
      );
      realSupabase.handleAuthChangeEvent(
        AuthChangeEvent.signedIn,
        userId: 'u-child',
      );
      expect(realSupabase.isPasswordRecovery.value, isTrue);
      expect(realSupabase.preRecoveryUserId, isNull);
      expect(realSupabase.canDismissRecoverySafely, isFalse);

      final controller = ResetPasswordController(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      Get.put<ResetPasswordController>(controller);

      await tester.pumpWidget(buildResetApp());
      await tester.pumpAndSettle();

      // Cold-start recovery exposes no same-user dismissal button.
      expect(find.text('Cancel and return to app'), findsNothing);

      // Submit empty to trigger validation errors.
      await tester.tap(find.widgetWithText(FilledButton, 'Update password'));
      await tester.pump();
      expect(find.text('Password is required'), findsOneWidget);

      // Second genuine passwordRecovery event increments version and resets form.
      realSupabase.handleAuthChangeEvent(
        AuthChangeEvent.passwordRecovery,
        userId: 'u-child',
      );
      await tester.pumpAndSettle();
      expect(realSupabase.recoveryEventVersion.value, 2);
      expect(find.text('Password is required'), findsNothing);

      // Existing W4 behavior unchanged: handleAuthStateError clears flag and sets error.
      realSupabase.handleAuthStateError(Exception('otp_expired'));
      expect(realSupabase.isPasswordRecovery.value, isFalse);
      expect(realSupabase.authCallbackError.value, isNotNull);
    },
  );
}
