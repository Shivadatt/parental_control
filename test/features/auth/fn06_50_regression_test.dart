import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/app.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/formatters.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/auth_session_flow.dart';
import 'package:parent_control/features/auth/controllers/login_controller.dart';
import 'package:parent_control/features/auth/controllers/reset_password_controller.dart';
import 'package:parent_control/features/auth/controllers/splash_controller.dart';
import 'package:parent_control/features/auth/reset_password_page.dart';
import 'package:parent_control/features/devices/device_presentation.dart';
import 'package:parent_control/features/remote_assistance/remote_assistance_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockFamilyRepository extends Mock implements FamilyRepository {}

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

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

Profile _childProfile(String id) => Profile(
      id: id,
      role: ProfileRole.child,
      displayName: 'QA Child',
      createdAt: DateTime.utc(2026, 12, 14),
    );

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
  late _FakeSupabaseService supabase;
  late SessionService session;
  late LocalSettingsService settings;

  setUp(() async {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({'cached_role': 'child'});
    authRepo = _MockAuthRepository();
    familyRepo = _MockFamilyRepository();
    connectivity = _FakeConnectivityService();
    supabase = _FakeSupabaseService();
    session = SessionService();
    settings = await LocalSettingsService().init();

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
    when(() => authRepo.signOut()).thenAnswer((_) async {});
    when(() => authRepo.currentUserId).thenAnswer((_) => supabase.fakeUser?.id);
    when(() => authRepo.currentEmail)
        .thenAnswer((_) => supabase.fakeUser?.email);
    when(() => authRepo.isEmailVerified).thenReturn(true);
    when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => const []);

    Get.put<ConnectivityService>(connectivity);
    Get.put<SupabaseService>(supabase);
    Get.put<SessionService>(session);
    Get.put<LocalSettingsService>(settings);
    Get.put<AuthRepository>(authRepo);
    Get.put<FamilyRepository>(familyRepo);
  });

  tearDown(() {
    Get.reset();
  });

  group('FN-06.50 Auth Recovery Lifecycle (SupabaseService)', () {
    test('RT-03: passwordRecovery followed by signedIn keeps recovery active', () {
      final real = SupabaseService();
      real.handleAuthChangeEvent(AuthChangeEvent.initialSession, userId: 'u-child');
      real.handleAuthChangeEvent(AuthChangeEvent.passwordRecovery, userId: 'u-child');
      expect(real.isPasswordRecovery.value, isTrue);
      expect(real.preRecoveryUserId, 'u-child');
      expect(real.recoveryEventVersion.value, 1);

      real.handleAuthChangeEvent(AuthChangeEvent.signedIn, userId: 'u-child');
      expect(real.isPasswordRecovery.value, isTrue);
      expect(real.preRecoveryUserId, 'u-child');
    });

    test('RT-04: deliberate signInWithPassword clears stale recovery flag', () {
      final real = SupabaseService();
      real.handleAuthChangeEvent(AuthChangeEvent.passwordRecovery, userId: 'u-old');
      expect(real.isPasswordRecovery.value, isTrue);

      real.beginExplicitPasswordSignIn();
      real.handleAuthChangeEvent(AuthChangeEvent.signedIn, userId: 'u-new');
      real.completeExplicitPasswordSignIn(succeeded: true, userId: 'u-new');

      expect(real.isPasswordRecovery.value, isFalse);
      expect(real.preRecoveryUserId, isNull);
    });

    test('RT-05: userUpdated and signedOut clear recovery state', () {
      final real = SupabaseService();
      real.handleAuthChangeEvent(AuthChangeEvent.passwordRecovery, userId: 'u-1');
      real.handleAuthChangeEvent(AuthChangeEvent.userUpdated, userId: 'u-1');
      expect(real.isPasswordRecovery.value, isFalse);
      expect(real.preRecoveryUserId, isNull);

      real.handleAuthChangeEvent(AuthChangeEvent.passwordRecovery, userId: 'u-1');
      real.handleAuthChangeEvent(AuthChangeEvent.signedOut);
      expect(real.isPasswordRecovery.value, isFalse);
      expect(real.preRecoveryUserId, isNull);
    });

    test('LoginController clears stale recovery flag after successful signIn', () async {
      supabase.isPasswordRecovery.value = true;
      supabase.fakeUser = _fakeUser('u-child');
      when(() => authRepo.signIn(email: 'child@example.com', password: 'Password1!'))
          .thenAnswer((_) async {});
      when(() => authRepo.fetchProfile())
          .thenAnswer((_) async => _childProfile('u-child'));

      final login = LoginController(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      final dest = await login.signIn(
        email: 'child@example.com',
        password: 'Password1!',
      );
      verify(() => authRepo.clearPasswordRecovery()).called(1);
      expect(dest, SignedInDestination.childShell);
    });
  });

  group('FN-06.50 Routing & Callback Error Isolation', () {
    testWidgets('RT-08: Unrelated callback error does NOT hijack signed-in session', (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      when(() => authRepo.fetchProfile())
          .thenAnswer((_) async => _childProfile('u-child'));

      final splash = SplashController(
        supabase: supabase,
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );

      await tester.pumpWidget(GetMaterialApp(
        initialRoute: AppRoutes.splash,
        getPages: [
          GetPage(name: AppRoutes.splash, page: () => const Scaffold(body: Text('Splash'))),
          GetPage(name: AppRoutes.childShell, page: () => const Scaffold(body: Text('ChildShell'))),
          GetPage(name: AppRoutes.resetPassword, page: () => const Scaffold(body: Text('ResetPassword'))),
        ],
      ));

      supabase.authCallbackError.value =
          const AppException('expired', 'Link expired');
      await splash.resolve();
      await tester.pumpAndSettle();

      expect(Get.currentRoute, AppRoutes.childShell);
      expect(find.text('ChildShell'), findsOneWidget);
      expect(supabase.authCallbackError.value, isNull);
      splash.onClose();
    });

    testWidgets('RT-07: Callback error while signed out routes to ResetPasswordPage', (tester) async {
      supabase.fakeUser = null;
      supabase.authCallbackError.value =
          const AppException('expired', 'Link expired');

      final splash = SplashController(
        supabase: supabase,
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );

      await tester.pumpWidget(GetMaterialApp(
        initialRoute: AppRoutes.splash,
        getPages: [
          GetPage(name: AppRoutes.splash, page: () => const Scaffold(body: Text('Splash'))),
          GetPage(name: AppRoutes.resetPassword, page: () => const Scaffold(body: Text('ResetPassword'))),
        ],
      ));
      await splash.resolve();
      await tester.pumpAndSettle();

      expect(Get.currentRoute, AppRoutes.resetPassword);
      splash.onClose();
    });

    testWidgets('RT-08b: Running ParentControlApp ignores callback error for active user', (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      await tester.pumpWidget(const ParentControlApp());
      Get.offAllNamed(AppRoutes.roleSelection);
      await tester.pumpAndSettle();

      supabase.authCallbackError.value =
          const AppException('expired', 'Expired link');
      await tester.pump();
      expect(Get.currentRoute, AppRoutes.roleSelection);
      expect(supabase.authCallbackError.value, isNull);
      // Let the non-destructive snackbar finish and dispose its overlay ticker.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });
  });

  group('FN-06.50 Safe Recovery Dismissal & Controller Safety', () {
    test('RT-09: Different-user recovery blocks cancelRecoveryToApp()', () async {
      supabase.fakeUser = _fakeUser('u-other');
      supabase.fakePreRecoveryUserId = 'u-child';
      supabase.fakeCanDismiss = true;

      final controller = ResetPasswordController(
        authRepository: authRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
        familyRepository: familyRepo,
      );

      expect(controller.canCancelToApp, isFalse);
      final ok = await controller.cancelRecoveryToApp();
      expect(ok, isFalse);
      expect(controller.error.value?.code, AppErrorCodes.forbidden);
      verifyNever(() => authRepo.clearPasswordRecovery());
    });

    testWidgets('RT-10: Same-user valid-session cancellation returns to app without signOut', (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      supabase.fakePreRecoveryUserId = 'u-child';
      supabase.fakeCanDismiss = true;
      supabase.isPasswordRecovery.value = true;
      when(() => authRepo.fetchProfile())
          .thenAnswer((_) async => _childProfile('u-child'));

      final controller = ResetPasswordController(
        authRepository: authRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
        familyRepository: familyRepo,
      );
      Get.put<ResetPasswordController>(controller);

      await tester.pumpWidget(GetMaterialApp(
        initialRoute: AppRoutes.resetPassword,
        getPages: [
          GetPage(name: AppRoutes.resetPassword, page: () => const ResetPasswordPage()),
          GetPage(name: AppRoutes.childShell, page: () => const Scaffold(body: Text('ChildShell'))),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.text('Cancel and return to app'), findsOneWidget);
      await tester.tap(find.text('Cancel and return to app'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Return to app'));
      await tester.pumpAndSettle();

      verifyNever(() => authRepo.signOut());
      verify(() => authRepo.clearPasswordRecovery()).called(1);
      expect(Get.currentRoute, AppRoutes.childShell);
    });

    test('RT-11: Double-tap cancelRecoveryToSignIn calls signOut exactly once', () async {
      supabase.fakeUser = _fakeUser('u-child');
      var signOutCalls = 0;
      when(() => authRepo.signOut()).thenAnswer((_) async {
        signOutCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });

      final controller = ResetPasswordController(
        authRepository: authRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
        familyRepository: familyRepo,
      );

      final first = controller.cancelRecoveryToSignIn();
      final second = controller.cancelRecoveryToSignIn();
      final results = await Future.wait([first, second]);

      expect(results, [true, false]);
      expect(signOutCalls, 1);
    });
  });

  group('FN-06.50 Form Validation Lifecycle (BUG-48-02)', () {
    testWidgets('RT-13/14/15: Clean initial form, empty submit shows errors, new recoveryEventVersion resets state', (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      supabase.isPasswordRecovery.value = true;
      final controller = ResetPasswordController(
        authRepository: authRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
        familyRepository: familyRepo,
      );
      Get.put<ResetPasswordController>(controller);

      await tester.pumpWidget(GetMaterialApp(
        initialRoute: AppRoutes.resetPassword,
        getPages: [
          GetPage(name: AppRoutes.resetPassword, page: () => const ResetPasswordPage()),
        ],
      ));
      await tester.pumpAndSettle();

      // RT-13: Fresh screen has zero premature red errors.
      expect(find.text('Password is required'), findsNothing);
      expect(find.text('Confirm the password'), findsNothing);

      // RT-14: Empty submit shows errors.
      await tester.tap(find.widgetWithText(FilledButton, 'Update password'));
      await tester.pump();
      expect(find.text('Password is required'), findsOneWidget);
      expect(find.text('Confirm the password'), findsOneWidget);

      // RT-15: Genuinely new recovery event resets dirty validation state even
      // while the same State instance stays mounted in a cached FlutterEngine.
      supabase.recoveryEventVersion.value = 1;
      await tester.pumpAndSettle();
      expect(find.text('Password is required'), findsNothing);
      expect(find.text('Confirm the password'), findsNothing);
    });
  });

  group('FN-06.50 Parent UI Polish (BUG-48-03)', () {
    test('RT-17: Platform capitalization, policy error label, and non-breaking ago spacing', () {
      final dev = Device(
        id: 'd1',
        familyId: 'f1',
        childUserId: 'c1',
        displayName: 'realme RMX2161',
        status: DeviceStatus.active,
        platform: 'android',
        lastSeenAt: DateTime.now().subtract(const Duration(seconds: 20)),
      );
      expect(dev.platformLabel, 'Android');
      expect(
        const Device(
          id: 'd2',
          familyId: 'f1',
          childUserId: 'c1',
          displayName: 'iPhone',
          status: DeviceStatus.active,
          platform: 'ios',
        ).platformLabel,
        'iOS',
      );
      expect(
        policyErrorLabel('device_owner_required'),
        'Device Owner setup is required to suspend or block apps on this phone.',
      );

      final now = DateTime.utc(2026, 12, 24, 12, 0);
      expect(
        relativeTime(now.subtract(const Duration(minutes: 5)), now: now),
        '5\u00A0min\u00A0ago',
      );
      expect(
        relativeTime(now.subtract(const Duration(hours: 2)), now: now),
        '2\u00A0h\u00A0ago',
      );
      expect(
        relativeTime(now.subtract(const Duration(days: 3)), now: now),
        '3\u00A0d\u00A0ago',
      );

      final raController = RemoteAssistanceController(
        remoteSessionRepository: _MockRemoteSessionRepository(),
        session: session,
        deviceId: 'd1',
      );
      raController.targetDevice.value = dev;
      expect(raController.telemetryFreshnessLabel, 'Synced just now');
    });
  });
}
