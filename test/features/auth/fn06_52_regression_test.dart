import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/app.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/widgets/widgets.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/auth_session_flow.dart';
import 'package:parent_control/features/auth/controllers/login_controller.dart';
import 'package:parent_control/features/auth/controllers/reset_password_controller.dart';
import 'package:parent_control/features/auth/controllers/splash_controller.dart';
import 'package:parent_control/features/auth/login_page.dart';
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
    when(() => authRepo.currentUserId)
        .thenAnswer((_) => supabase.fakeUser?.id);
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

  LoginController makeLoginController() {
    final c = LoginController(
      authRepository: authRepo,
      familyRepository: familyRepo,
      session: session,
      settings: settings,
      connectivity: connectivity,
    );
    Get.put<LoginController>(c);
    return c;
  }

  ResetPasswordController makeResetController() {
    final c = ResetPasswordController(
      authRepository: authRepo,
      familyRepository: familyRepo,
      session: session,
      settings: settings,
      connectivity: connectivity,
    );
    Get.put<ResetPasswordController>(c);
    return c;
  }

  Widget buildLoginTestApp() {
    return GetMaterialApp(
      initialRoute: AppRoutes.splash,
      getPages: [
        GetPage(
          name: AppRoutes.splash,
          page: () => const Scaffold(body: Text('Splash')),
        ),
        GetPage(name: AppRoutes.login, page: () => const LoginPage()),
        GetPage(
          name: AppRoutes.roleSelection,
          page: () => const Scaffold(body: Text('RoleSelection')),
        ),
        GetPage(
          name: AppRoutes.childShell,
          page: () => const Scaffold(body: Text('ChildShell')),
        ),
        GetPage(
          name: AppRoutes.resetPassword,
          page: () => const Scaffold(body: Text('ResetPassword')),
        ),
      ],
    );
  }

  group('FN-06.52 W2 — LoginPage Notice Semantics', () {
    testWidgets('Success notice keeps BannerTone.success and Password updated title',
        (tester) async {
      makeLoginController();
      await tester.pumpWidget(buildLoginTestApp());
      Get.offAllNamed(
        AppRoutes.login,
        arguments: <String, dynamic>{
          'role': 'child',
          'notice': 'Password updated. Sign in with your new password.',
        },
      );
      await tester.pumpAndSettle();

      final banner = tester.widget<InfoBanner>(
        find.widgetWithText(InfoBanner, 'Password updated'),
      );
      expect(banner.tone, BannerTone.success);
      expect(
        banner.message,
        'Password updated. Sign in with your new password.',
      );
      expect(find.text('Sign-out error'), findsNothing);
    });

    testWidgets(
        'Sign-out failure routes errorNotice to danger banner and never shows Password updated',
        (tester) async {
      makeLoginController();
      final reset = makeResetController();
      when(() => authRepo.signOut()).thenThrow(
        const AppException(AppErrorCodes.network, 'Offline during sign-out.'),
      );

      await tester.pumpWidget(buildLoginTestApp());
      await reset.cancelRecoveryToSignIn();
      await tester.pumpAndSettle();

      expect(Get.currentRoute, AppRoutes.login);
      final banner = tester.widget<InfoBanner>(
        find.widgetWithText(InfoBanner, 'Sign-out error'),
      );
      expect(banner.tone, BannerTone.danger);
      expect(banner.message, 'Offline during sign-out.');
      expect(find.text('Password updated'), findsNothing);
    });

    testWidgets(
        'errorNotice takes precedence when both notice and errorNotice are passed',
        (tester) async {
      makeLoginController();
      await tester.pumpWidget(buildLoginTestApp());
      Get.offAllNamed(
        AppRoutes.login,
        arguments: <String, dynamic>{
          'notice': 'Should not appear',
          'errorNotice': 'Sign-out failed',
        },
      );
      await tester.pumpAndSettle();

      expect(find.text('Sign-out error'), findsOneWidget);
      expect(find.text('Sign-out failed'), findsOneWidget);
      expect(find.text('Password updated'), findsNothing);
    });

    testWidgets('Missing or malformed route arguments do not crash LoginPage',
        (tester) async {
      makeLoginController();
      await tester.pumpWidget(buildLoginTestApp());

      for (final args in <Object?>[
        null,
        'non-map-argument',
        <String, dynamic>{'notice': 123, 'errorNotice': '   ', 'role': ''},
        <String, dynamic>{'notice': null, 'errorNotice': null},
      ]) {
        Get.offAllNamed(AppRoutes.login, arguments: args);
        await tester.pumpAndSettle();
        expect(find.byType(LoginPage), findsOneWidget);
      }
      expect(find.text('Sign-out error'), findsNothing);
    });
  });

  group('FN-06.52 W3 — Safe Recovery State Ordering', () {
    test('AuthSessionFlow.resolve defaults to protecting active recovery',
        () async {
      supabase.fakeUser = _fakeUser('u-child');
      supabase.isPasswordRecovery.value = true;
      final flow = AuthSessionFlow(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
      );

      expect(await flow.resolve(), SignedInDestination.resetPassword);
      verifyNever(() => authRepo.fetchProfile());
    });

    testWidgets(
        'Same-user cancellation resolves first, clears recovery, and navigates without signOut',
        (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      supabase.fakePreRecoveryUserId = 'u-child';
      supabase.fakeCanDismiss = true;
      supabase.isPasswordRecovery.value = true;

      var recoveryActiveDuringFetch = false;
      when(() => authRepo.fetchProfile()).thenAnswer((_) async {
        recoveryActiveDuringFetch = supabase.isPasswordRecovery.value;
        return _childProfile('u-child');
      });

      final controller = makeResetController();
      await tester.pumpWidget(buildLoginTestApp());
      Get.offAllNamed(AppRoutes.resetPassword);
      await tester.pumpAndSettle();

      final ok = await controller.cancelRecoveryToApp();
      await tester.pumpAndSettle();

      expect(ok, isTrue);
      expect(recoveryActiveDuringFetch, isTrue);
      expect(supabase.isPasswordRecovery.value, isFalse);
      verifyNever(() => authRepo.signOut());
      verify(() => authRepo.clearPasswordRecovery()).called(1);
      expect(Get.currentRoute, AppRoutes.childShell);
    });

    test('Failed resolution preserves recovery state and preRecoveryUserId',
        () async {
      supabase.fakeUser = _fakeUser('u-child');
      supabase.fakePreRecoveryUserId = 'u-child';
      supabase.fakeCanDismiss = true;
      supabase.isPasswordRecovery.value = true;
      when(() => authRepo.fetchProfile()).thenThrow(
        const AppException(AppErrorCodes.network, 'Connection lost'),
      );

      final controller = makeResetController();
      final ok = await controller.cancelRecoveryToApp();

      expect(ok, isFalse);
      expect(controller.error.value?.code, AppErrorCodes.network);
      expect(supabase.isPasswordRecovery.value, isTrue);
      expect(supabase.preRecoveryUserId, 'u-child');
      verifyNever(() => authRepo.clearPasswordRecovery());
      verifyNever(() => authRepo.signOut());
    });

    test('Different-user cancellation remains rejected', () async {
      supabase.fakeUser = _fakeUser('u-other');
      supabase.fakePreRecoveryUserId = 'u-child';
      supabase.fakeCanDismiss = true;
      supabase.isPasswordRecovery.value = true;

      final controller = makeResetController();
      final ok = await controller.cancelRecoveryToApp();

      expect(ok, isFalse);
      expect(controller.error.value?.code, AppErrorCodes.forbidden);
      expect(supabase.isPasswordRecovery.value, isTrue);
      verifyNever(() => authRepo.clearPasswordRecovery());
    });

    test('Missing or invalidated session remains rejected without clearing',
        () async {
      // Case 1: invalid session before call
      supabase.fakeUser = null;
      supabase.fakePreRecoveryUserId = 'u-child';
      supabase.fakeCanDismiss = false;
      supabase.isPasswordRecovery.value = true;

      final controller = makeResetController();
      expect(await controller.cancelRecoveryToApp(), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.forbidden);
      expect(supabase.isPasswordRecovery.value, isTrue);
      verifyNever(() => authRepo.clearPasswordRecovery());

      // Case 2: session changes mid-resolve()
      supabase.fakeUser = _fakeUser('u-child');
      supabase.fakeCanDismiss = true;
      when(() => authRepo.fetchProfile()).thenAnswer((_) async {
        supabase.fakeUser = _fakeUser('u-other');
        supabase.fakeCanDismiss = false;
        return _childProfile('u-other');
      });

      expect(await controller.cancelRecoveryToApp(), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.forbidden);
      expect(supabase.isPasswordRecovery.value, isTrue);
      verifyNever(() => authRepo.clearPasswordRecovery());
    });

    testWidgets(
        'Concurrent cancelRecoveryToApp does not duplicate resolve or navigation',
        (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      supabase.fakePreRecoveryUserId = 'u-child';
      supabase.fakeCanDismiss = true;
      supabase.isPasswordRecovery.value = true;
      var fetchCalls = 0;
      when(() => authRepo.fetchProfile()).thenAnswer((_) async {
        fetchCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return _childProfile('u-child');
      });

      final controller = makeResetController();
      await tester.pumpWidget(buildLoginTestApp());
      Get.offAllNamed(AppRoutes.resetPassword);
      await tester.pumpAndSettle();

      final first = controller.cancelRecoveryToApp();
      final second = controller.cancelRecoveryToApp();
      await tester.pump(const Duration(milliseconds: 50));
      final results = await Future.wait([first, second]);
      await tester.pumpAndSettle();

      expect(results, [true, false]);
      expect(fetchCalls, 1);
      verify(() => authRepo.clearPasswordRecovery()).called(1);
      expect(Get.currentRoute, AppRoutes.childShell);
    });
  });

  group('FN-06.52 W5 — authCallbackError on ResetPasswordPage & Splash', () {
    testWidgets(
        'Signed-in user already on ResetPasswordPage clears stale authCallbackError without navigating away',
        (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      await tester.pumpWidget(const ParentControlApp());
      Get.offAllNamed(AppRoutes.resetPassword);
      await tester.pumpAndSettle();

      supabase.authCallbackError.value =
          const AppException('expired', 'Link expired');
      await tester.pump();

      expect(Get.currentRoute, AppRoutes.resetPassword);
      expect(supabase.authCallbackError.value, isNull);
      // Let non-destructive snackbar complete and dispose its overlay ticker.
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets(
        'Offline SplashController keeps authCallbackError until connectivity returns',
        (tester) async {
      supabase.fakeUser = _fakeUser('u-child');
      connectivity.isOnline.value = false;
      supabase.authCallbackError.value =
          const AppException('expired', 'Link expired');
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

      await tester.pumpWidget(buildLoginTestApp());
      await splash.resolve();
      expect(splash.error.value?.code, AppErrorCodes.network);
      expect(supabase.authCallbackError.value, isNotNull);

      connectivity.isOnline.value = true;
      await splash.resolve();
      await tester.pumpAndSettle();

      expect(supabase.authCallbackError.value, isNull);
      expect(Get.currentRoute, AppRoutes.childShell);
      splash.onClose();
    });
  });
}
