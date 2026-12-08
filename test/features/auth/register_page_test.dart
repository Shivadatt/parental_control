import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/core/widgets/app_button.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/auth/controllers/register_controller.dart';
import 'package:parent_control/features/auth/register_page.dart';

import 'fakes.dart';

void main() {
  setUpAll(registerRepositoryFallbacks);

  late MockAuthRepository auth;
  late MockFamilyRepository families;
  late SessionService session;
  late MockLocalSettingsService settings;
  late ConnectivityService connectivity;
  late RegisterController controller;

  setUp(() {
    Get.testMode = true;
    auth = MockAuthRepository();
    families = MockFamilyRepository();
    session = SessionService();
    settings = MockLocalSettingsService();
    connectivity = ConnectivityService();
    connectivity.isOnline.value = true;
    when(() => settings.cachedRole).thenReturn('parent');

    controller = RegisterController(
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

  Future<void> pumpRegisterPage(WidgetTester tester) async {
    Get.put<ConnectivityService>(connectivity);
    Get.put<RegisterController>(controller);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.light(),
        initialRoute: AppRoutes.register,
        getPages: [
          GetPage<dynamic>(
            name: AppRoutes.register,
            page: () => const RegisterPage(),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
      'AV067-UI-02: validation errors clear live while typing after submit attempt',
      (tester) async {
    await pumpRegisterPage(tester);

    // Empty submit triggers validation errors across fields.
    final submitBtn = find.byType(AppButton);
    await tester.ensureVisible(submitBtn);
    await tester.pumpAndSettle();
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();

    expect(find.text('Email is required'), findsOneWidget);
    expect(find.text('Password is required'), findsOneWidget);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'Parent One');
    await tester.enterText(fields.at(1), 'parent1@yopmail.com');
    await tester.enterText(fields.at(2), 'StrongPass123');
    await tester.enterText(fields.at(3), 'StrongPass123');
    await tester.pumpAndSettle();

    expect(find.text('Email is required'), findsNothing);
    expect(find.text('Password is required'), findsNothing);
    expect(find.text('The passwords do not match'), findsNothing);

    // Changing confirm password to mismatch immediately re-validates.
    await tester.enterText(fields.at(3), 'MismatchPass');
    await tester.pumpAndSettle();
    expect(find.text('The passwords do not match'), findsOneWidget);
  });

  testWidgets(
      'AV067-UI-03: Tab from Password skips Show password and focuses Confirm password',
      (tester) async {
    await pumpRegisterPage(tester);

    final fields = find.byType(TextFormField);
    await tester.tap(fields.at(2)); // Password field
    await tester.pumpAndSettle();

    final passwordNode = FocusManager.instance.primaryFocus;
    expect(passwordNode, isNotNull);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    final afterTabNode = FocusManager.instance.primaryFocus;
    expect(afterTabNode, isNotNull);
    expect(afterTabNode, isNot(equals(passwordNode)));

    // Typing after Tab should go into Confirm password (field index 3).
    await tester.enterText(fields.at(3), 'CheckTabTarget');
    final confirmEditable = tester.widget<EditableText>(
      find.descendant(
        of: fields.at(3),
        matching: find.byType(EditableText),
      ),
    );
    expect(confirmEditable.controller.text, 'CheckTabTarget');

    // Verify neither Show password IconButton holds focus.
    final visibilityButtons = find.byType(IconButton);
    for (final element in visibilityButtons.evaluate()) {
      expect(Focus.of(element).hasFocus, isFalse);
    }
  });
}
