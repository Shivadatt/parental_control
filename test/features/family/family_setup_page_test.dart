import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/family/controllers/family_setup_controller.dart';
import 'package:parent_control/features/family/family_setup_page.dart';

import '../auth/fakes.dart';

void main() {
  setUpAll(registerRepositoryFallbacks);

  late MockAuthRepository auth;
  late MockFamilyRepository families;
  late SessionService session;
  late MockLocalSettingsService settings;
  late ConnectivityService connectivity;
  late FamilySetupController controller;

  setUp(() {
    Get.testMode = true;
    auth = MockAuthRepository();
    families = MockFamilyRepository();
    session = SessionService();
    session.setAuthenticated(
      id: 'parent-1',
      address: 'parent@example.com',
      verified: true,
    );
    settings = MockLocalSettingsService();
    connectivity = ConnectivityService();
    connectivity.isOnline.value = true;
    when(() => settings.clearOnSignOut()).thenAnswer((_) async {});

    controller = FamilySetupController(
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

  Future<void> pumpSetup(WidgetTester tester) async {
    Get.put<ConnectivityService>(connectivity);
    Get.put<FamilySetupController>(controller);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.light(),
        initialRoute: AppRoutes.familySetup,
        getPages: [
          GetPage(
            name: AppRoutes.familySetup,
            page: () => const FamilySetupPage(),
          ),
          GetPage(
            name: AppRoutes.roleSelection,
            page: () => const Scaffold(body: Text('Role selection target')),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('displays an explicit Sign out action in the AppBar',
      (tester) async {
    await pumpSetup(tester);

    expect(find.text('Sign out'), findsOneWidget);
  });

  testWidgets(
      'tapping Sign out opens confirmation dialog and Cancel keeps session',
      (tester) async {
    await pumpSetup(tester);

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    expect(find.text('Sign out?'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    verifyNever(() => auth.signOut());

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Sign out?'), findsNothing);
    verifyNever(() => auth.signOut());
    expect(session.isAuthenticated, isTrue);
    expect(find.text('Role selection target'), findsNothing);
  });

  testWidgets('confirming Sign out signs out and navigates to role selection',
      (tester) async {
    when(() => auth.signOut()).thenAnswer((_) async {});
    await pumpSetup(tester);

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out').last);
    await tester.pumpAndSettle();

    verify(() => auth.signOut()).called(1);
    verify(() => settings.clearOnSignOut()).called(1);
    expect(session.isAuthenticated, isFalse);
    expect(find.text('Role selection target'), findsOneWidget);
  });

  testWidgets('sign-out failure surfaces an error and keeps the session',
      (tester) async {
    when(() => auth.signOut()).thenThrow(
      const AppException(AppErrorCodes.network, 'Offline'),
    );
    await pumpSetup(tester);

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out').last);
    await tester.pumpAndSettle();

    expect(find.text('Could not sign out'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
    expect(session.isAuthenticated, isTrue);
    expect(find.text('Role selection target'), findsNothing);
  });

  testWidgets('repeated Sign out taps while in flight do not duplicate calls',
      (tester) async {
    final pending = Completer<void>();
    when(() => auth.signOut()).thenAnswer((_) => pending.future);
    await pumpSetup(tester);

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out').last);
    await tester.pump();
    await tester.tap(find.text('Sign out').first);
    await tester.pump();

    verify(() => auth.signOut()).called(1);

    pending.complete();
    await tester.pumpAndSettle();
    expect(find.text('Role selection target'), findsOneWidget);
  });

  testWidgets(
      'empty submit shows required error, valid input clears it, and whitespace stays invalid',
      (tester) async {
    await pumpSetup(tester);

    await tester.tap(find.text('Create family'));
    await tester.pumpAndSettle();
    expect(find.text('Family name is required'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'ValidName');
    await tester.pumpAndSettle();
    expect(find.text('Family name is required'), findsNothing);

    await tester.enterText(find.byType(TextFormField), '   ');
    await tester.pumpAndSettle();
    expect(find.text('Family name is required'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField), 'Home');
    await tester.pumpAndSettle();
    expect(find.text('Family name is required'), findsNothing);
  });

  testWidgets('footer instructions reference Child ID consistently',
      (tester) async {
    await pumpSetup(tester);

    expect(find.textContaining('Child ID'), findsOneWidget);
    expect(find.textContaining('PC-XXXXXXXX'), findsOneWidget);
    expect(find.textContaining('8-character code'), findsNothing);
  });
}
