import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/app.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/config/env.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/auth_session_flow.dart';
import 'package:parent_control/features/auth/controllers/forgot_password_controller.dart';
import 'package:parent_control/features/auth/controllers/login_controller.dart';
import 'package:parent_control/features/auth/controllers/reset_password_controller.dart';
import 'package:parent_control/features/auth/controllers/splash_controller.dart';
import 'package:parent_control/features/auth/forgot_password_page.dart';
import 'package:parent_control/features/auth/login_page.dart';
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

  @override
  User? get currentUser => null;

  @override
  String? get preRecoveryUserId => null;

  @override
  bool get canDismissRecoverySafely => false;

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

void main() {
  late _MockAuthRepository authRepo;
  late _MockFamilyRepository familyRepo;
  late _FakeConnectivityService connectivity;
  late _FakeSupabaseService supabase;
  late SessionService session;
  late LocalSettingsService settings;

  setUp(() async {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({'cached_role': 'parent'});
    authRepo = _MockAuthRepository();
    familyRepo = _MockFamilyRepository();
    connectivity = _FakeConnectivityService();
    supabase = _FakeSupabaseService();
    session = SessionService();
    settings = await LocalSettingsService().init();

    when(() => authRepo.authChanges).thenAnswer((_) => const Stream<void>.empty());
    when(() => authRepo.isPasswordRecovery).thenAnswer((_) => supabase.isPasswordRecovery.value);
    when(() => authRepo.canDismissRecoverySafely).thenReturn(false);
    when(() => authRepo.preRecoveryUserId).thenReturn(null);
    when(() => authRepo.recoveryEventVersion).thenAnswer((_) => supabase.recoveryEventVersion.value);
    when(() => authRepo.clearPasswordRecovery()).thenAnswer((_) => supabase.clearPasswordRecovery());
    when(() => authRepo.clearAuthCallbackError()).thenAnswer((_) => supabase.clearAuthCallbackError());
    when(() => authRepo.signOut()).thenAnswer((_) async {});
    when(() => authRepo.currentUserId).thenReturn(null);
    when(() => authRepo.currentEmail).thenReturn(null);

    Get.put<ConnectivityService>(connectivity);
    Get.put<SupabaseService>(supabase);
    Get.put<SessionService>(session);
    Get.put<LocalSettingsService>(settings);
  });

  tearDown(() {
    Get.reset();
  });

  ForgotPasswordController makeForgotController() {
    final c = ForgotPasswordController(
      authRepository: authRepo,
      connectivity: connectivity,
    );
    Get.put<ForgotPasswordController>(c);
    return c;
  }

  ResetPasswordController makeResetController() {
    final c = ResetPasswordController(
      authRepository: authRepo,
      session: session,
      settings: settings,
      connectivity: connectivity,
    );
    Get.put<ResetPasswordController>(c);
    return c;
  }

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

  Widget buildAuthApp({String initialRoute = AppRoutes.forgotPassword}) {
    return GetMaterialApp(
      initialRoute: initialRoute,
      getPages: [
        GetPage(name: AppRoutes.login, page: () => const LoginPage()),
        GetPage(name: AppRoutes.forgotPassword, page: () => const ForgotPasswordPage()),
        GetPage(name: AppRoutes.resetPassword, page: () => const ResetPasswordPage()),
        GetPage(name: AppRoutes.roleSelection, page: () => const Scaffold(body: Text('RoleSelection'))),
        GetPage(name: AppRoutes.familySetup, page: () => const Scaffold(body: Text('FamilySetup'))),
      ],
    );
  }

  group('FN02-FP-001 to FP-010: Forgot Password Flow', () {
    testWidgets('FN02-FP-001: Tapping Forgot password? on LoginPage navigates to ForgotPasswordPage', (tester) async {
      makeLoginController();
      makeForgotController();
      await tester.pumpWidget(buildAuthApp(initialRoute: AppRoutes.login));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'Forgot password?'));
      await tester.pumpAndSettle();

      expect(find.text('Reset your password'), findsOneWidget);
      expect(find.text('Send reset link'), findsOneWidget);
    });

    testWidgets('FN02-FP-001b: ForgotPasswordPage prefills email, shows role banner, and uses parentcontrol://auth-callback', (tester) async {
      expect(Env.authRedirectUrl, 'parentcontrol://auth-callback');
      makeForgotController();
      await tester.pumpWidget(GetMaterialApp(
        initialRoute: AppRoutes.forgotPassword,
        getPages: [
          GetPage(name: AppRoutes.forgotPassword, page: () => const ForgotPasswordPage()),
        ],
      ));
      Get.find<ForgotPasswordController>().prepare(
        email: 'parent3@yopmail.com',
        role: ProfileRole.parent,
      );
      await tester.pumpAndSettle();

      expect(find.text('Resetting Parent mode password'), findsOneWidget);
    });

    testWidgets('FN02-FP-002 & FP-003: Empty and malformed email validation prevent backend call', (tester) async {
      makeForgotController();
      await tester.pumpWidget(buildAuthApp());
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Send reset link'));
      await tester.pump();
      expect(find.text('Email is required'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField), 'bad-email');
      await tester.tap(find.widgetWithText(FilledButton, 'Send reset link'));
      await tester.pump();
      expect(find.text('Enter a valid email address'), findsOneWidget);

      verifyNever(() => authRepo.requestPasswordReset(email: any(named: 'email')));
    });

    testWidgets('FN02-FP-004 to FP-007: Valid submission shows loading, prevents duplicates, and shows generic success banner', (tester) async {
      final completer = Completer<void>();
      var calls = 0;
      when(() => authRepo.requestPasswordReset(email: 'parent3@yopmail.com'))
          .thenAnswer((_) {
        calls++;
        return completer.future;
      });

      final controller = makeForgotController();
      await tester.pumpWidget(buildAuthApp());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField), '  parent3@yopmail.com  ');
      await tester.tap(find.widgetWithText(FilledButton, 'Send reset link'));
      await tester.pump();

      expect(controller.isSubmitting.value, isTrue);
      final btn = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(btn.onPressed, isNull);

      expect(await controller.submitReset('parent3@yopmail.com'), isFalse);
      expect(calls, 1);

      completer.complete();
      await tester.pumpAndSettle();

      expect(controller.isSubmitting.value, isFalse);
      expect(controller.requestSent.value, isTrue);
      expect(find.text('Check your email'), findsOneWidget);
      expect(find.textContaining('If an account exists for that address'), findsOneWidget);
    });

    test('FN02-FP-008 to FP-010: Network, rate-limit, and backend errors surface safely', () async {
      final controller = makeForgotController();

      // Network offline
      connectivity.isOnline.value = false;
      expect(await controller.submitReset('parent3@yopmail.com'), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.network);

      // Rate limit
      connectivity.isOnline.value = true;
      when(() => authRepo.requestPasswordReset(email: 'parent3@yopmail.com'))
          .thenThrow(const AppException(AppErrorCodes.rateLimited, 'Too many attempts. Wait a moment and try again.', statusCode: 429));
      expect(await controller.submitReset('parent3@yopmail.com'), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.rateLimited);

      // Generic backend error
      when(() => authRepo.requestPasswordReset(email: 'parent3@yopmail.com'))
          .thenThrow(const AppException(AppErrorCodes.unknown, 'Authentication failed. Check your details and try again.'));
      expect(await controller.submitReset('parent3@yopmail.com'), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.unknown);
    });
  });

  group('FN02-FP-011 to FP-015: Recovery Deep-Link & Error Handling', () {
    testWidgets('FN02-FP-011 & FP-012: SplashController routes to ResetPasswordPage when recovery link opened from closed state', (tester) async {
      supabase.isPasswordRecovery.value = true;
      makeResetController();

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
          GetPage(name: AppRoutes.resetPassword, page: () => const ResetPasswordPage()),
        ],
      ));
      await splash.resolve();
      await tester.pumpAndSettle();

      expect(find.text('Choose new password'), findsOneWidget);
      splash.onClose();
    });

    testWidgets('SplashController routes to ResetPasswordPage when authCallbackError is already set', (tester) async {
      supabase.authCallbackError.value = AppException.from(Exception('expired link'));
      makeResetController();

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
          GetPage(name: AppRoutes.resetPassword, page: () => const ResetPasswordPage()),
        ],
      ));
      await splash.resolve();
      await tester.pumpAndSettle();

      expect(find.text('Choose new password'), findsOneWidget);
      splash.onClose();
    });

    testWidgets('FN02-FP-013: ParentControlApp navigates to ResetPasswordPage when recovery link arrives while running', (tester) async {
      Get.put<AuthRepository>(authRepo);
      Get.put<FamilyRepository>(familyRepo);
      makeResetController();
      await tester.pumpWidget(const ParentControlApp());
      await tester.pump();

      expect(Get.currentRoute, isNot(AppRoutes.resetPassword));
      supabase.isPasswordRecovery.value = true;
      await tester.pumpAndSettle();

      expect(Get.currentRoute, AppRoutes.resetPassword);
    });

    testWidgets('FN02-FP-014 & FP-015: Expired/invalid recovery link sets authCallbackError and shows danger banner', (tester) async {
      makeResetController();
      when(() => authRepo.currentUserId).thenReturn(null);

      supabase.handleAuthStateError(Exception('otp_expired'));
      expect(supabase.isPasswordRecovery.value, isFalse);
      expect(supabase.authCallbackError.value, isNotNull);

      await tester.pumpWidget(buildAuthApp(initialRoute: AppRoutes.resetPassword));
      await tester.pumpAndSettle();

      expect(find.text('Reset link expired or invalid'), findsOneWidget);
    });
  });

  group('FN02-FP-016 to FP-024: Reset Password Screen & Post-Reset Auth', () {
    testWidgets('FN02-FP-016 to FP-018: ResetPasswordPage validates empty and mismatched passwords', (tester) async {
      supabase.isPasswordRecovery.value = true;
      when(() => authRepo.currentUserId).thenReturn('u-1');
      makeResetController();

      await tester.pumpWidget(buildAuthApp(initialRoute: AppRoutes.resetPassword));
      await tester.pumpAndSettle();

      expect(find.text('Set a new password'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Update password'));
      await tester.pump();
      expect(find.text('Password is required'), findsOneWidget);
      expect(find.text('Confirm the password'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).first, 'short77');
      await tester.enterText(find.byType(TextFormField).last, 'short77');
      await tester.tap(find.widgetWithText(FilledButton, 'Update password'));
      await tester.pump();
      expect(find.text('Use at least 8 characters'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).first, 'NewValidPass1!');
      await tester.enterText(find.byType(TextFormField).last, 'DifferentPass1!');
      await tester.tap(find.widgetWithText(FilledButton, 'Update password'));
      await tester.pump();
      expect(find.text('The passwords do not match'), findsOneWidget);

      verifyNever(() => authRepo.updatePassword(newPassword: any(named: 'newPassword')));
    });

    test('FN02-FP-016b: ResetPasswordController rejects update when hasRecoverySession is false', () async {
      when(() => authRepo.currentUserId).thenReturn(null);
      final controller = makeResetController();

      expect(
        await controller.updatePassword(
          newPassword: 'NewValidPass1!',
          confirmPassword: 'NewValidPass1!',
        ),
        isFalse,
      );
      expect(controller.error.value?.code, AppErrorCodes.unauthorized);
      verifyNever(() => authRepo.updatePassword(newPassword: any(named: 'newPassword')));
    });

    testWidgets('FN02-FP-019, FP-020, FP-023: Valid update clears recovery, signs out, and routes to login with notice; failure preserves form', (tester) async {
      supabase.isPasswordRecovery.value = true;
      when(() => authRepo.currentUserId).thenReturn('u-1');
      when(() => authRepo.currentEmail).thenReturn('parent3@yopmail.com');
      makeLoginController();
      final controller = makeResetController();

      // Failure case (FN02-FP-020)
      when(() => authRepo.updatePassword(newPassword: 'NewValidPass1!'))
          .thenThrow(const AppException(AppErrorCodes.validation, 'Choose a new password that is different from your current password.'));

      await tester.pumpWidget(buildAuthApp(initialRoute: AppRoutes.resetPassword));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'NewValidPass1!');
      await tester.enterText(find.byType(TextFormField).last, 'NewValidPass1!');
      await tester.tap(find.widgetWithText(FilledButton, 'Update password'));
      await tester.pumpAndSettle();

      expect(find.text('Could not update password'), findsOneWidget);
      expect(Get.currentRoute, AppRoutes.resetPassword);

      // Success case (FN02-FP-019 & FP-023)
      supabase.isPasswordRecovery.value = true;
      when(() => authRepo.updatePassword(newPassword: 'NewValidPass1!'))
          .thenAnswer((_) async => supabase.clearPasswordRecovery());

      await tester.tap(find.widgetWithText(FilledButton, 'Update password'));
      await tester.pumpAndSettle();

      verify(() => authRepo.updatePassword(newPassword: 'NewValidPass1!')).called(2);
      verify(() => authRepo.clearPasswordRecovery()).called(1);
      verify(() => authRepo.signOut()).called(1);
      expect(supabase.isPasswordRecovery.value, isFalse);
      expect(controller.isSubmitting.value, isFalse);
      expect(Get.currentRoute, AppRoutes.login);
      expect(find.text('Password updated. Sign in with your new password.'), findsOneWidget);
    });

    test('FN02-FP-021, FP-022, FP-024: Old password is rejected and updated password signs in normally', () async {
      final loginController = makeLoginController();

      when(() => authRepo.signIn(email: 'parent3@yopmail.com', password: 'OldPassword1!'))
          .thenThrow(const AppException(AppErrorCodes.unauthorized, 'The email or password is incorrect.'));
      when(() => authRepo.signIn(email: 'parent3@yopmail.com', password: 'NewValidPass1!'))
          .thenAnswer((_) async {});
      when(() => authRepo.currentUserId).thenReturn('u-1');
      when(() => authRepo.currentEmail).thenReturn('parent3@yopmail.com');
      when(() => authRepo.isEmailVerified).thenReturn(true);
      when(() => authRepo.fetchProfile()).thenAnswer(
        (_) async => Profile(
          id: 'u-1',
          role: ProfileRole.parent,
          displayName: 'QA Parent 3',
          createdAt: DateTime.utc(2026, 12, 14),
        ),
      );
      when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => const []);

      expect(
        await loginController.signIn(email: 'parent3@yopmail.com', password: 'OldPassword1!'),
        isNull,
      );
      expect(loginController.error.value?.message, 'The email or password is incorrect.');

      expect(
        await loginController.signIn(email: 'parent3@yopmail.com', password: 'NewValidPass1!'),
        SignedInDestination.familySetup,
      );
    });
  });
}
