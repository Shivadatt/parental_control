import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/auth/controllers/login_controller.dart';
import 'package:parent_control/features/auth/login_page.dart';

import 'fakes.dart';

void main() {
  setUpAll(registerRepositoryFallbacks);

  late MockAuthRepository auth;
  late MockFamilyRepository families;
  late SessionService session;
  late MockLocalSettingsService settings;
  late ConnectivityService connectivity;
  late LoginController controller;

  setUp(() {
    Get.testMode = true;
    auth = MockAuthRepository();
    families = MockFamilyRepository();
    session = SessionService();
    settings = MockLocalSettingsService();
    connectivity = ConnectivityService();
    connectivity.isOnline.value = true;
    when(() => settings.cachedRole).thenReturn('parent');

    controller = LoginController(
      authRepository: auth,
      familyRepository: families,
      session: session,
      settings: settings,
      connectivity: connectivity,
    );
  });

  tearDown(() async {
    await Get.deleteAll(force: true);
  });

  Future<void> pumpLoginPage(WidgetTester tester) async {
    Get.put<ConnectivityService>(connectivity);
    Get.put<LoginController>(controller);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.light(),
        initialRoute: AppRoutes.login,
        getPages: [
          GetPage<dynamic>(
            name: AppRoutes.login,
            page: () => const LoginPage(),
          ),
          GetPage<dynamic>(
            name: AppRoutes.forgotPassword,
            page: () => const Scaffold(body: Text('Forgot password target')),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
  }

  test('AV067-UI-01: AppTheme enforces dark status bar icons on light theme',
      () {
    final theme = AppTheme.light();
    expect(AppTheme.lightSystemOverlay.statusBarIconBrightness, Brightness.dark);
    expect(AppTheme.lightSystemOverlay.statusBarBrightness, Brightness.light);
    expect(
      theme.appBarTheme.systemOverlayStyle?.statusBarIconBrightness,
      Brightness.dark,
    );
  });

  testWidgets('Forgot password? action navigates to forgot password screen',
      (tester) async {
    await pumpLoginPage(tester);

    expect(find.text('Forgot password?'), findsOneWidget);
    await tester.tap(find.text('Forgot password?'));
    await tester.pumpAndSettle();

    expect(find.text('Forgot password target'), findsOneWidget);
  });

  testWidgets('Show password button is excluded from keyboard Tab traversal',
      (tester) async {
    await pumpLoginPage(tester);

    final passwordField = find.byType(TextFormField).at(1);
    await tester.tap(passwordField);
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    final showPasswordButton = find.byType(IconButton);
    expect(showPasswordButton, findsOneWidget);
    expect(Focus.of(tester.element(showPasswordButton)).hasFocus, isFalse);
  });
}
