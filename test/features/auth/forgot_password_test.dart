import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/auth/controllers/forgot_password_controller.dart';
import 'package:parent_control/features/auth/forgot_password_page.dart';

import 'fakes.dart';

void main() {
  setUpAll(registerRepositoryFallbacks);

  late MockAuthRepository auth;
  late ConnectivityService connectivity;
  late ForgotPasswordController controller;

  setUp(() {
    Get.testMode = true;
    auth = MockAuthRepository();
    connectivity = ConnectivityService();
    connectivity.isOnline.value = true;
    controller = ForgotPasswordController(
      authRepository: auth,
      connectivity: connectivity,
    );
  });

  tearDown(() async {
    await Get.deleteAll(force: true);
  });

  Future<void> pumpForgotPassword(
    WidgetTester tester, {
    Map<String, dynamic>? arguments,
  }) async {
    Get.put<ConnectivityService>(connectivity);
    Get.put<ForgotPasswordController>(controller);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.light(),
        initialRoute: AppRoutes.forgotPassword,
        getPages: [
          GetPage<dynamic>(
            name: AppRoutes.forgotPassword,
            page: () => const ForgotPasswordPage(),
          ),
          GetPage<dynamic>(
            name: AppRoutes.login,
            page: () => const Scaffold(body: Text('Login target')),
          ),
        ],
        routingCallback: (_) {},
      ),
    );
    if (arguments != null) {
      Get.offAllNamed(AppRoutes.forgotPassword, arguments: arguments);
    }
    await tester.pumpAndSettle();
  }

  test('rejects invalid email without calling repository', () async {
    final sent = await controller.submitReset('not-an-email');

    expect(sent, isFalse);
    expect(controller.error.value?.code, AppErrorCodes.validation);
    verifyNever(() => auth.requestPasswordReset(email: any(named: 'email')));
  });

  test('rejects submission when offline', () async {
    connectivity.isOnline.value = false;

    final sent = await controller.submitReset('parent1@yopmail.com');

    expect(sent, isFalse);
    expect(controller.error.value?.code, AppErrorCodes.network);
    verifyNever(() => auth.requestPasswordReset(email: any(named: 'email')));
  });

  test('prevents duplicate submissions while request is in flight', () async {
    final pending = Completer<void>();
    when(() => auth.requestPasswordReset(email: any(named: 'email')))
        .thenAnswer((_) => pending.future);

    final first = controller.submitReset('parent1@yopmail.com');
    final second = controller.submitReset('parent1@yopmail.com');
    expect(await second, isFalse);

    pending.complete();
    expect(await first, isTrue);
    verify(() => auth.requestPasswordReset(email: 'parent1@yopmail.com'))
        .called(1);
  });

  testWidgets('submitting valid email shows non-enumerating confirmation',
      (tester) async {
    when(() => auth.requestPasswordReset(email: any(named: 'email')))
        .thenAnswer((_) async {});
    controller.prepare(
      email: 'parent1@yopmail.com',
      role: ProfileRole.parent,
    );
    await pumpForgotPassword(tester);

    expect(find.text('parent1@yopmail.com'), findsOneWidget);

    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();

    verify(() => auth.requestPasswordReset(email: 'parent1@yopmail.com'))
        .called(1);
    expect(find.text('Check your email'), findsOneWidget);
    expect(find.textContaining('If an account exists for'), findsOneWidget);
    expect(find.text('Back to Sign in'), findsOneWidget);
  });

  testWidgets('surfaces backend error cleanly when reset request fails',
      (tester) async {
    when(() => auth.requestPasswordReset(email: any(named: 'email')))
        .thenThrow(const AppException(AppErrorCodes.rateLimited, 'Slow down'));
    await pumpForgotPassword(tester);

    await tester.enterText(find.byType(TextFormField), 'parent1@yopmail.com');
    await tester.tap(find.text('Send reset link'));
    await tester.pumpAndSettle();

    expect(find.text('Could not send reset link'), findsOneWidget);
    expect(find.text('Slow down'), findsOneWidget);
  });
}
