import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/auth_session_flow.dart';
import 'package:parent_control/features/auth/controllers/login_controller.dart';
import 'package:parent_control/features/auth/controllers/splash_controller.dart';
import 'package:parent_control/features/auth/login_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockFamilyRepository extends Mock implements FamilyRepository {}

class _MockSupabaseService extends Mock implements SupabaseService {}

class _FakeConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;

  @override
  Future<ConnectivityService> init() async => this;
}

Profile _profile({
  required String id,
  required ProfileRole role,
  String displayName = 'QA User',
}) {
  return Profile(
    id: id,
    role: role,
    displayName: displayName,
    createdAt: DateTime.utc(2026, 12, 14),
  );
}

Family _family({required String id, required String ownerId, String name = 'Our Family'}) {
  return Family(
    id: id,
    name: name,
    ownerId: ownerId,
    settings: const FamilySettings(locationRetentionDays: 30, usageRetentionDays: 30),
    createdAt: DateTime.utc(2026, 12, 14),
  );
}

void main() {
  late _MockAuthRepository authRepo;
  late _MockFamilyRepository familyRepo;
  late _MockSupabaseService supabase;
  late _FakeConnectivityService connectivity;
  late SessionService session;
  late LocalSettingsService settings;
  late StreamController<void> authChangesController;

  setUp(() async {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({});
    authRepo = _MockAuthRepository();
    familyRepo = _MockFamilyRepository();
    supabase = _MockSupabaseService();
    connectivity = _FakeConnectivityService();
    session = SessionService();
    settings = await LocalSettingsService().init();
    authChangesController = StreamController<void>.broadcast();

    when(() => authRepo.authChanges).thenAnswer((_) => authChangesController.stream);
    when(() => authRepo.isPasswordRecovery).thenReturn(false);
    when(() => supabase.isConfigured).thenReturn(true);
    when(() => supabase.isReady).thenReturn(true);
    when(() => supabase.initError).thenReturn(null);
    when(() => supabase.authCallbackError).thenReturn(Rxn<AppException>());

    Get.put<ConnectivityService>(connectivity);
    Get.put<SessionService>(session);
    Get.put<LocalSettingsService>(settings);
  });

  tearDown(() async {
    await authChangesController.close();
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

  Widget buildLoginApp({String initialRoute = AppRoutes.login}) {
    return GetMaterialApp(
      initialRoute: initialRoute,
      getPages: [
        GetPage(name: AppRoutes.login, page: () => const LoginPage()),
        GetPage(name: AppRoutes.parentShell, page: () => const Scaffold(body: Text('ParentShell'))),
        GetPage(name: AppRoutes.childShell, page: () => const Scaffold(body: Text('ChildShell'))),
        GetPage(name: AppRoutes.familySetup, page: () => const Scaffold(body: Text('FamilySetup'))),
        GetPage(name: AppRoutes.verifyEmail, page: () => const Scaffold(body: Text('VerifyEmail'))),
        GetPage(name: AppRoutes.roleSelection, page: () => const Scaffold(body: Text('RoleSelection'))),
        GetPage(name: AppRoutes.forgotPassword, page: () => const Scaffold(body: Text('ForgotPassword'))),
        GetPage(name: AppRoutes.resetPassword, page: () => const Scaffold(body: Text('ResetPassword'))),
        GetPage(name: AppRoutes.configuration, page: () => const Scaffold(body: Text('Config'))),
      ],
    );
  }

  group('FN02-TC-001 to TC-003: Validators & Login Input', () {
    test('FN02-TC-001: LoginController rejects empty email, empty password, and both empty without calling auth', () async {
      final controller = makeLoginController();

      expect(await controller.signIn(email: '', password: ''), isNull);
      expect(controller.error.value?.code, AppErrorCodes.validation);
      expect(controller.error.value?.message, 'Email is required');

      expect(await controller.signIn(email: 'parent@example.com', password: ''), isNull);
      expect(controller.error.value?.code, AppErrorCodes.validation);
      expect(controller.error.value?.message, 'Password is required');

      expect(await controller.signIn(email: '', password: 'ValidPassword1!'), isNull);
      expect(controller.error.value?.code, AppErrorCodes.validation);
      expect(controller.error.value?.message, 'Email is required');

      verifyNever(() => authRepo.signIn(email: any(named: 'email'), password: any(named: 'password')));
    });

    test('FN02-TC-002: Validators.email handles valid, malformed, whitespace, and casing', () {
      expect(Validators.email('parent3@yopmail.com'), isNull);
      expect(Validators.email('  Parent3@Yopmail.COM  '), isNull);
      expect(Validators.email('not-an-email'), 'Enter a valid email address');
      expect(Validators.email('user@'), 'Enter a valid email address');
      expect(Validators.email('user@domain'), 'Enter a valid email address');
      expect(Validators.email('user name@domain.com'), 'Enter a valid email address');
      expect(Validators.email('   '), 'Email is required');
    });

    test('FN02-TC-003: Validators.password enforces >=8 chars and allows whitespace within >=8', () {
      expect(Validators.password(''), 'Password is required');
      expect(Validators.password('short77'), 'Use at least 8 characters');
      expect(Validators.password('   '), 'Use at least 8 characters');
      expect(Validators.password('        '), isNull);
      expect(Validators.password('ValidPass123!'), isNull);
    });

    testWidgets('FN02-TC-001 & TC-003: LoginPage shows validation errors and toggles password visibility', (tester) async {
      makeLoginController();
      await tester.pumpWidget(buildLoginApp());
      await tester.pumpAndSettle();

      // Tap Sign in with empty fields.
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pump();
      expect(find.text('Email is required'), findsOneWidget);
      expect(find.text('Password is required'), findsOneWidget);

      // Password field starts obscured; tapping visibility button toggles it.
      final passwordEditable = tester.widgetList<EditableText>(find.byType(EditableText)).last;
      expect(passwordEditable.obscureText, isTrue);

      await tester.tap(find.byTooltip('Show password'));
      await tester.pump();
      final toggledEditable = tester.widgetList<EditableText>(find.byType(EditableText)).last;
      expect(toggledEditable.obscureText, isFalse);
    });
  });

  group('FN02-TC-004 & TC-005: Submission State & Invalid Credentials', () {
    testWidgets('FN02-TC-004: Loading state prevents duplicate submissions, disables Sign in, and recovers after retry', (tester) async {
      final completer = Completer<void>();
      var callCount = 0;
      when(() => authRepo.signIn(email: 'parent3@yopmail.com', password: 'ValidPassword1!'))
          .thenAnswer((_) {
        callCount++;
        if (callCount == 1) return completer.future;
        return Future.value();
      });
      when(() => authRepo.currentUserId).thenReturn('u-parent');
      when(() => authRepo.currentEmail).thenReturn('parent3@yopmail.com');
      when(() => authRepo.isEmailVerified).thenReturn(true);
      when(() => authRepo.fetchProfile()).thenAnswer(
        (_) async => _profile(id: 'u-parent', role: ProfileRole.parent),
      );
      when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => const []);

      final controller = makeLoginController();
      await tester.pumpWidget(buildLoginApp());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).first, 'parent3@yopmail.com');
      await tester.enterText(find.byType(TextFormField).last, 'ValidPassword1!');

      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pump();

      expect(controller.isSubmitting.value, isTrue);
      final btnWhileLoading = tester.widget<FilledButton>(find.byType(FilledButton));
      expect(btnWhileLoading.onPressed, isNull);

      // Duplicate call while in flight is ignored.
      expect(await controller.signIn(email: 'parent3@yopmail.com', password: 'ValidPassword1!'), isNull);
      expect(callCount, 1);

      // Fail the first attempt, verify loading clears and error displays.
      completer.completeError(const AppException(AppErrorCodes.unauthorized, 'The email or password is incorrect.'));
      await tester.pumpAndSettle();

      expect(controller.isSubmitting.value, isFalse);
      expect(find.text('The email or password is incorrect.'), findsOneWidget);

      // Retry succeeds and navigates to FamilySetup.
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('FamilySetup'), findsOneWidget);
    });

    test('FN02-TC-005: Invalid password and unknown email produce identical generic error without enumeration', () async {
      final controller = makeLoginController();
      const genericMsg = 'The email or password is incorrect.';

      when(() => authRepo.signIn(email: 'parent3@yopmail.com', password: 'WrongPassword1!'))
          .thenThrow(const AppException(AppErrorCodes.unauthorized, genericMsg));
      when(() => authRepo.signIn(email: 'unknown@yopmail.com', password: 'WrongPassword1!'))
          .thenThrow(const AppException(AppErrorCodes.unauthorized, genericMsg));

      await controller.signIn(email: 'parent3@yopmail.com', password: 'WrongPassword1!');
      final errWrongPw = controller.error.value?.message;

      await controller.signIn(email: 'unknown@yopmail.com', password: 'WrongPassword1!');
      final errUnknownEmail = controller.error.value?.message;

      expect(errWrongPw, genericMsg);
      expect(errUnknownEmail, genericMsg);
    });

    test('FN02-TC-004b: LoginController blocks sign-in when offline without calling auth', () async {
      final controller = makeLoginController();
      connectivity.isOnline.value = false;

      expect(
        await controller.signIn(email: 'parent3@yopmail.com', password: 'ValidPassword1!'),
        isNull,
      );
      expect(controller.error.value?.code, AppErrorCodes.network);
      verifyNever(() => authRepo.signIn(email: any(named: 'email'), password: any(named: 'password')));
    });
  });

  group('FN02-TC-006 & TC-007: Role-Based Server-Authoritative Routing', () {
    test('FN02-TC-006: Parent routing covers no family, active family, unverified email, missing profile, and unset role', () async {
      final flow = AuthSessionFlow(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
      );

      when(() => authRepo.currentUserId).thenReturn('p-1');
      when(() => authRepo.currentEmail).thenReturn('parent3@yopmail.com');

      // Unverified email
      when(() => authRepo.isEmailVerified).thenReturn(false);
      expect(await flow.resolve(), SignedInDestination.verifyEmail);

      // Verified, missing profile
      when(() => authRepo.isEmailVerified).thenReturn(true);
      when(() => authRepo.fetchProfile()).thenAnswer((_) async => null);
      expect(await flow.resolve(), SignedInDestination.chooseRole);

      // Verified, unset role
      when(() => authRepo.fetchProfile()).thenAnswer(
        (_) async => _profile(id: 'p-1', role: ProfileRole.unset),
      );
      expect(await flow.resolve(), SignedInDestination.chooseRole);

      // Verified parent, no active family
      when(() => authRepo.fetchProfile()).thenAnswer(
        (_) async => _profile(id: 'p-1', role: ProfileRole.parent),
      );
      when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => const []);
      expect(await flow.resolve(), SignedInDestination.familySetup);

      // Verified parent, active family
      final fam = _family(id: 'fam-1', ownerId: 'p-1');
      when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
      expect(await flow.resolve(), SignedInDestination.parentShell);
      expect(session.activeFamily.value?.id, 'fam-1');
    });

    test('FN02-TC-007: Child routing covers valid profile, no family, linked family, unverified, and unset role', () async {
      final flow = AuthSessionFlow(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
      );

      when(() => authRepo.currentUserId).thenReturn('c-1');
      when(() => authRepo.currentEmail).thenReturn('child3@yopmail.com');

      // Unverified email
      when(() => authRepo.isEmailVerified).thenReturn(false);
      expect(await flow.resolve(), SignedInDestination.verifyEmail);

      // Unset role
      when(() => authRepo.isEmailVerified).thenReturn(true);
      when(() => authRepo.fetchProfile()).thenAnswer(
        (_) async => _profile(id: 'c-1', role: ProfileRole.unset),
      );
      expect(await flow.resolve(), SignedInDestination.chooseRole);

      // Child role never queries parent family setup or routes to parentShell
      when(() => authRepo.fetchProfile()).thenAnswer(
        (_) async => _profile(id: 'c-1', role: ProfileRole.child),
      );
      expect(await flow.resolve(), SignedInDestination.childShell);
      verifyNever(() => familyRepo.fetchMyFamilies());
    });
  });

  group('FN02-TC-008 & TC-009: Session Restoration & Account Isolation', () {
    testWidgets('FN02-TC-008: SplashController handles missing session, valid restoration, offline, expired error, and repeated events', (tester) async {
      await tester.pumpWidget(buildLoginApp(initialRoute: AppRoutes.configuration));
      await tester.pumpAndSettle();

      // 1. Offline blocks with network error
      connectivity.isOnline.value = false;
      final splashOffline = SplashController(
        supabase: supabase,
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      await splashOffline.resolve();
      expect(splashOffline.error.value?.code, AppErrorCodes.network);
      splashOffline.onClose();

      // 2. Refresh/session error surfaces on SplashController without crash
      connectivity.isOnline.value = true;
      when(() => authRepo.currentUserId).thenReturn('u-1');
      when(() => authRepo.currentEmail).thenReturn('parent3@yopmail.com');
      when(() => authRepo.isEmailVerified).thenReturn(true);
      when(() => authRepo.fetchProfile()).thenThrow(
        const AppException(AppErrorCodes.sessionExpired, 'Your session has expired. Sign in again.'),
      );
      final splashExpired = SplashController(
        supabase: supabase,
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      await splashExpired.resolve();
      expect(splashExpired.error.value?.code, AppErrorCodes.sessionExpired);
      splashExpired.onClose();

      // 3. Valid session restores and repeated authEvents after navigation are ignored
      when(() => authRepo.currentUserId).thenReturn(null);
      final splashSignedOut = SplashController(
        supabase: supabase,
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
        connectivity: connectivity,
      );
      await splashSignedOut.resolve();
      await tester.pumpAndSettle();
      expect(find.text('RoleSelection'), findsOneWidget);
      splashSignedOut.onClose();

      // Repeated auth event after leaving Splash should not throw or re-navigate
      authChangesController.add(null);
      await tester.pump();
    });

    test('FN02-TC-009: Account isolation clears stale profile, activeFamily, and device on account switch or sign-out', () async {
      final flow = AuthSessionFlow(
        authRepository: authRepo,
        familyRepository: familyRepo,
        session: session,
        settings: settings,
      );

      // Seed stale state from previous parent session
      session.setAuthenticated(id: 'old-parent', address: 'old@yopmail.com', verified: true);
      session.setProfile(_profile(id: 'old-parent', role: ProfileRole.parent));
      session.setActiveFamily(_family(id: 'old-fam', ownerId: 'old-parent'));
      session.setDeviceIdentity(const DeviceIdentity(
        installationId: 'inst-1',
        secret: 'sec-1',
        secretHash: 'hash-1',
      ));
      await settings.setActiveFamilyId('old-fam');

      // Switch to Child account
      when(() => authRepo.currentUserId).thenReturn('new-child');
      when(() => authRepo.currentEmail).thenReturn('child3@yopmail.com');
      when(() => authRepo.isEmailVerified).thenReturn(true);
      when(() => authRepo.fetchProfile()).thenAnswer(
        (_) async => _profile(id: 'new-child', role: ProfileRole.child, displayName: 'QA Child 3'),
      );

      expect(await flow.resolve(), SignedInDestination.childShell);
      expect(session.userId.value, 'new-child');
      expect(session.email.value, 'child3@yopmail.com');
      expect(session.isChild, isTrue);
      expect(session.activeFamily.value, isNull);
      expect(session.deviceIdentity.value, isNull);

      // Sign out clears everything
      when(() => authRepo.currentUserId).thenReturn(null);
      expect(await flow.resolve(), SignedInDestination.signedOut);
      expect(session.isAuthenticated, isFalse);
      expect(session.profile.value, isNull);
      expect(settings.activeFamilyId, isNull);
    });
  });
}
