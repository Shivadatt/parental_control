import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/app.dart';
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

/// Real [SupabaseService] subclass that only supplies a deterministic
/// [currentUser] and [currentSession] without initializing a live client.
class _DeterministicSupabaseService extends SupabaseService {
  User? fakeUser;
  Session? fakeSession;

  @override
  User? get currentUser => fakeUser;

  @override
  Session? get currentSession => fakeSession;

  @override
  bool get isConfigured => true;

  @override
  bool get isReady => true;
}

User _fakeUser(String id) => User(
      id: id,
      appMetadata: const {},
      userMetadata: const {},
      aud: 'authenticated',
      createdAt: '2026-12-14T00:00:00Z',
      email: '$id@example.com',
      emailConfirmedAt: '2026-12-14T00:01:00Z',
    );

Session _fakeSession(User user) => Session(
      accessToken: 'test-access-token',
      tokenType: 'bearer',
      user: user,
    );

void main() {
  late _MockAuthRepository authRepo;
  late _MockFamilyRepository familyRepo;
  late _FakeConnectivityService connectivity;
  late _DeterministicSupabaseService supabase;
  late SessionService session;
  late LocalSettingsService settings;

  setUp(() async {
    Get.testMode = true;
    Get.reset();
    SharedPreferences.setMockInitialValues({'cached_role': 'child'});
    authRepo = _MockAuthRepository();
    familyRepo = _MockFamilyRepository();
    connectivity = _FakeConnectivityService();
    supabase = _DeterministicSupabaseService();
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
    when(() => authRepo.currentUserId)
        .thenAnswer((_) => supabase.currentUser?.id);
    when(() => authRepo.currentEmail)
        .thenAnswer((_) => supabase.currentUser?.email);
    when(() => authRepo.signOut()).thenAnswer((_) async {});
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

  test('Genuine passwordRecovery activates recovery and signedIn preserves it',
      () {
    final user = _fakeUser('u-child');
    supabase.fakeUser = user;
    supabase.fakeSession = _fakeSession(user);

    supabase.handleAuthChangeEvent(
      AuthChangeEvent.passwordRecovery,
      userId: user.id,
    );
    expect(supabase.isPasswordRecovery.value, isTrue);

    supabase.handleAuthChangeEvent(
      AuthChangeEvent.signedIn,
      userId: user.id,
    );
    expect(supabase.isPasswordRecovery.value, isTrue);
  });

  test('Explicit successful password sign-in clears stale recovery state', () {
    final user = _fakeUser('u-child');
    supabase.fakeUser = user;
    supabase.fakeSession = _fakeSession(user);

    supabase.handleAuthChangeEvent(
      AuthChangeEvent.passwordRecovery,
      userId: user.id,
    );
    expect(supabase.isPasswordRecovery.value, isTrue);

    supabase.beginExplicitPasswordSignIn();
    supabase.handleAuthChangeEvent(AuthChangeEvent.signedIn, userId: user.id);
    supabase.completeExplicitPasswordSignIn(succeeded: true, userId: user.id);

    expect(supabase.isPasswordRecovery.value, isFalse);
    expect(supabase.preRecoveryUserId, isNull);
  });

  test('Failed explicit password sign-in keeps genuine recovery intact', () {
    final user = _fakeUser('u-child');
    supabase.fakeUser = user;
    supabase.fakeSession = _fakeSession(user);

    supabase.handleAuthChangeEvent(
      AuthChangeEvent.passwordRecovery,
      userId: user.id,
    );
    supabase.beginExplicitPasswordSignIn();
    supabase.completeExplicitPasswordSignIn(succeeded: false);

    expect(supabase.isPasswordRecovery.value, isTrue);
  });

  test('Auth-state error without recovery preserves existing error behavior',
      () {
    supabase.fakeUser = null;
    supabase.fakeSession = null;

    supabase.handleAuthStateError(Exception('otp_expired'));

    expect(supabase.isPasswordRecovery.value, isFalse);
    expect(supabase.authCallbackError.value, isNotNull);
  });

  testWidgets(
      'Auth-state error during genuine signed-in recovery preserves recovery state and surfaces non-destructive notice',
      (tester) async {
    final user = _fakeUser('u-child');
    supabase.fakeUser = user;
    supabase.fakeSession = _fakeSession(user);
    supabase.handleAuthChangeEvent(
      AuthChangeEvent.initialSession,
      userId: user.id,
    );
    supabase.handleAuthChangeEvent(
      AuthChangeEvent.passwordRecovery,
      userId: user.id,
    );
    makeResetController();

    await tester.pumpWidget(const ParentControlApp());
    Get.offAllNamed(AppRoutes.resetPassword);
    await tester.pumpAndSettle();

    supabase.handleAuthStateError(Exception('otp_expired'));
    await tester.pump();

    expect(supabase.isPasswordRecovery.value, isTrue);
    expect(supabase.authCallbackError.value, isNull);
    expect(Get.currentRoute, AppRoutes.resetPassword);
    expect(find.text('No active password reset link'), findsNothing);
    expect(find.text('Reset link expired or invalid'), findsNothing);

    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets(
      'Authenticated session without recovery is NOT classified as recovery session',
      (tester) async {
    final user = _fakeUser('u-child');
    supabase.fakeUser = user;
    supabase.fakeSession = _fakeSession(user);
    final controller = makeResetController();

    expect(controller.hasAuthenticatedSession, isTrue);
    expect(controller.hasRecoverySession, isFalse);
    expect(
      await controller.updatePassword(
        newPassword: 'NewValidPass1!',
        confirmPassword: 'NewValidPass1!',
      ),
      isFalse,
    );
    expect(controller.error.value?.code, AppErrorCodes.unauthorized);
    verifyNever(() => authRepo.updatePassword(newPassword: any(named: 'newPassword')));

    await tester.pumpWidget(GetMaterialApp(
      initialRoute: AppRoutes.resetPassword,
      getPages: [
        GetPage(
          name: AppRoutes.resetPassword,
          page: () => const ResetPasswordPage(),
        ),
      ],
    ));
    await tester.pumpAndSettle();

    expect(find.text('No active password reset link'), findsOneWidget);
    expect(find.text('Reset link expired or invalid'), findsNothing);
    final btn = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Update password'),
    );
    expect(btn.onPressed, isNull);
  });

  test('Same-user recovery with valid prior identity preserves safe cancellation',
      () {
    final user = _fakeUser('u-child');
    supabase.fakeUser = user;
    supabase.fakeSession = _fakeSession(user);
    supabase.handleAuthChangeEvent(
      AuthChangeEvent.initialSession,
      userId: user.id,
    );
    supabase.handleAuthChangeEvent(
      AuthChangeEvent.passwordRecovery,
      userId: user.id,
    );
    final controller = makeResetController();

    expect(supabase.preRecoveryUserId, 'u-child');
    expect(supabase.canDismissRecoverySafely, isTrue);
    expect(controller.canCancelToApp, isTrue);
  });

  test('Cross-user recovery prohibits same-user cancellation', () {
    final userA = _fakeUser('u-child');
    final userB = _fakeUser('u-other');
    supabase.fakeUser = userA;
    supabase.fakeSession = _fakeSession(userA);
    supabase.handleAuthChangeEvent(
      AuthChangeEvent.initialSession,
      userId: userA.id,
    );

    supabase.fakeUser = userB;
    supabase.fakeSession = _fakeSession(userB);
    supabase.handleAuthChangeEvent(
      AuthChangeEvent.passwordRecovery,
      userId: userB.id,
    );
    final controller = makeResetController();

    expect(supabase.preRecoveryUserId, 'u-child');
    expect(supabase.canDismissRecoverySafely, isFalse);
    expect(controller.canCancelToApp, isFalse);
  });

  test('Cold-start recovery keeps same-user cancellation unavailable', () {
    final user = _fakeUser('u-child');
    supabase.fakeUser = user;
    supabase.fakeSession = _fakeSession(user);
    supabase.handleAuthChangeEvent(
      AuthChangeEvent.passwordRecovery,
      userId: user.id,
    );
    final controller = makeResetController();

    expect(supabase.preRecoveryUserId, isNull);
    expect(supabase.canDismissRecoverySafely, isFalse);
    expect(controller.canCancelToApp, isFalse);
  });
}
