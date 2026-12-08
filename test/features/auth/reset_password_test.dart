import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/auth_session_flow.dart';
import 'package:parent_control/features/auth/controllers/reset_password_controller.dart';
import 'package:parent_control/features/auth/reset_password_page.dart';

import 'fakes.dart';

void main() {
  setUpAll(registerRepositoryFallbacks);

  late MockAuthRepository auth;
  late MockFamilyRepository families;
  late SessionService session;
  late MockLocalSettingsService settings;
  late ConnectivityService connectivity;
  late ResetPasswordController controller;

  setUp(() {
    Get.testMode = true;
    auth = MockAuthRepository();
    families = MockFamilyRepository();
    session = SessionService();
    settings = MockLocalSettingsService();
    connectivity = ConnectivityService();
    connectivity.isOnline.value = true;

    when(() => auth.currentUserId).thenReturn('user-1');
    when(() => auth.currentEmail).thenReturn('parent1@yopmail.com');
    when(() => auth.isEmailVerified).thenReturn(true);
    when(() => auth.isPasswordRecovery).thenReturn(true);
    when(() => auth.clearPasswordRecovery()).thenReturn(null);
    when(() => auth.signOut()).thenAnswer((_) async {});
    when(() => settings.cachedRole).thenReturn('parent');

    controller = ResetPasswordController(
      authRepository: auth,
      session: session,
      settings: settings,
      connectivity: connectivity,
    );
  });

  tearDown(() async {
    await Get.deleteAll(force: true);
  });

  Future<void> pumpResetPage(WidgetTester tester) async {
    Get.put<ConnectivityService>(connectivity);
    Get.put<ResetPasswordController>(controller);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.light(),
        initialRoute: AppRoutes.resetPassword,
        getPages: [
          GetPage<dynamic>(
            name: AppRoutes.resetPassword,
            page: () => const ResetPasswordPage(),
          ),
          GetPage<dynamic>(
            name: AppRoutes.login,
            page: () => const Scaffold(body: Text('Login target')),
          ),
          GetPage<dynamic>(
            name: AppRoutes.roleSelection,
            page: () => const Scaffold(body: Text('Role selection target')),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
  }

  test('AuthSessionFlow stays in resetPassword when recovery is active',
      () async {
    final flow = AuthSessionFlow(
      authRepository: auth,
      familyRepository: families,
      session: session,
      settings: settings,
    );

    final destination = await flow.resolve();

    expect(destination, SignedInDestination.resetPassword);
    expect(routeForDestination(destination), AppRoutes.resetPassword);
    verifyNever(() => auth.fetchProfile());
  });

  test('fails with clear error when recovery session is missing', () async {
    when(() => auth.currentUserId).thenReturn(null);

    final ok = await controller.updatePassword(
      newPassword: 'NewPassword2026',
      confirmPassword: 'NewPassword2026',
    );

    expect(ok, isFalse);
    expect(controller.error.value?.code, AppErrorCodes.unauthorized);
    verifyNever(() => auth.updatePassword(newPassword: any(named: 'newPassword')));
  });

  test('rejects mismatched passwords before calling repository', () async {
    final ok = await controller.updatePassword(
      newPassword: 'NewPassword2026',
      confirmPassword: 'DifferentPassword2026',
    );

    expect(ok, isFalse);
    expect(controller.error.value?.code, AppErrorCodes.validation);
    verifyNever(() => auth.updatePassword(newPassword: any(named: 'newPassword')));
  });

  testWidgets('valid password update clears recovery, signs out, opens login',
      (tester) async {
    when(() => auth.updatePassword(newPassword: any(named: 'newPassword')))
        .thenAnswer((_) async {});
    await pumpResetPage(tester);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'NewPassword2026');
    await tester.enterText(fields.at(1), 'NewPassword2026');
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();

    verify(() => auth.updatePassword(newPassword: 'NewPassword2026')).called(1);
    verify(() => auth.clearPasswordRecovery()).called(1);
    verify(() => auth.signOut()).called(1);
    expect(session.isAuthenticated, isFalse);
    expect(find.text('Login target'), findsOneWidget);
  });

  testWidgets('expired recovery session shows recovery warning & back action',
      (tester) async {
    when(() => auth.currentUserId).thenReturn(null);
    await pumpResetPage(tester);

    expect(find.text('Reset link expired or invalid'), findsOneWidget);
    expect(find.text('Back to Sign in'), findsOneWidget);
  });

  test('SupabaseService captures auth stream errors and clears on recovery reset',
      () {
    final supabase = SupabaseService();
    supabase.isPasswordRecovery.value = true;

    supabase.handleAuthStateError(Exception('otp_expired'));

    expect(supabase.isPasswordRecovery.value, isFalse);
    expect(supabase.authCallbackError.value, isNotNull);

    supabase.clearPasswordRecovery();

    expect(supabase.authCallbackError.value, isNull);
  });
}
