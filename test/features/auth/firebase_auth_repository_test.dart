import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/firebase_auth_repository.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/edge_api.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/auth_session_flow.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class MockFirebaseAuth extends Mock implements fb.FirebaseAuth {}

class MockUserCredential extends Mock implements fb.UserCredential {}

class MockFirebaseUser extends Mock implements fb.User {}

class MockSupabaseService extends Mock implements SupabaseService {}

class MockEdgeApi extends Mock implements EdgeApi {}

class MockFamilyRepository extends Mock implements FamilyRepository {}

void main() {
  late MockFirebaseAuth mockFirebaseAuth;
  late MockSupabaseService mockSupabase;
  late MockEdgeApi mockEdgeApi;
  late MockFirebaseUser mockUser;
  late MockUserCredential mockCredential;
  late FirebaseAuthRepository repo;

  setUp(() {
    mockFirebaseAuth = MockFirebaseAuth();
    mockSupabase = MockSupabaseService();
    mockEdgeApi = MockEdgeApi();
    mockUser = MockFirebaseUser();
    mockCredential = MockUserCredential();

    when(() => mockSupabase.isPasswordRecovery).thenReturn(false.obs);
    when(() => mockSupabase.clearPasswordRecovery()).thenReturn(null);
    when(() => mockSupabase.signOut()).thenAnswer((_) async {});

    repo = FirebaseAuthRepository(
      supabase: mockSupabase,
      edgeApi: mockEdgeApi,
      firebaseAuth: mockFirebaseAuth,
    );
  });

  group('FirebaseAuthRepository — Firebase-only email auth', () {
    test('signUp creates Firebase user and sends Firebase verification only',
        () async {
      when(() => mockCredential.user).thenReturn(mockUser);
      when(() => mockUser.emailVerified).thenReturn(false);
      when(() => mockUser.updateDisplayName('ParentQA2'))
          .thenAnswer((_) async {});
      when(() => mockUser.sendEmailVerification()).thenAnswer((_) async {});
      when(
        () => mockFirebaseAuth.createUserWithEmailAndPassword(
          email: 'parent2@yopmail.com',
          password: 'TestPassword123',
        ),
      ).thenAnswer((_) async => mockCredential);

      await repo.signUp(
        email: ' parent2@yopmail.com ',
        password: 'TestPassword123',
        displayName: 'ParentQA2',
        role: ProfileRole.parent,
      );

      verify(
        () => mockFirebaseAuth.createUserWithEmailAndPassword(
          email: 'parent2@yopmail.com',
          password: 'TestPassword123',
        ),
      ).called(1);
      verify(() => mockUser.updateDisplayName('ParentQA2')).called(1);
      verify(() => mockUser.sendEmailVerification()).called(1);
      verifyNever(() => mockSupabase.client);
      verifyZeroInteractions(mockEdgeApi);
    });

    test('resendVerificationEmail sends via Firebase User only', () async {
      when(() => mockFirebaseAuth.currentUser).thenReturn(mockUser);
      when(() => mockUser.sendEmailVerification()).thenAnswer((_) async {});

      await repo.resendVerificationEmail(email: 'child2@yopmail.com');

      verify(() => mockUser.sendEmailVerification()).called(1);
      verifyNever(() => mockSupabase.client);
    });

    test('refreshEmailVerification reloads Firebase user and checks emailVerified',
        () async {
      when(() => mockFirebaseAuth.currentUser).thenReturn(mockUser);
      when(() => mockUser.reload()).thenAnswer((_) async {});
      when(() => mockUser.emailVerified).thenReturn(true);
      when(() => mockUser.getIdToken(true)).thenAnswer((_) async => 'tok');

      final verified = await repo.refreshEmailVerification();

      expect(verified, isTrue);
      verify(() => mockUser.reload()).called(1);
      verify(() => mockUser.getIdToken(true)).called(1);
      verifyNever(() => mockSupabase.client);
    });

    test('signIn authenticates via Firebase only without touching Supabase Auth',
        () async {
      when(
        () => mockFirebaseAuth.signInWithEmailAndPassword(
          email: 'parent2@yopmail.com',
          password: 'NewPassword123',
        ),
      ).thenAnswer((_) async => mockCredential);

      await repo.signIn(
        email: 'parent2@yopmail.com',
        password: 'NewPassword123',
      );

      verify(
        () => mockFirebaseAuth.signInWithEmailAndPassword(
          email: 'parent2@yopmail.com',
          password: 'NewPassword123',
        ),
      ).called(1);
      verifyNever(() => mockSupabase.client);
      verifyZeroInteractions(mockEdgeApi);
    });

    test('requestPasswordReset sends via Firebase only', () async {
      when(
        () => mockFirebaseAuth.sendPasswordResetEmail(
          email: 'child2@yopmail.com',
        ),
      ).thenAnswer((_) async {});

      await repo.requestPasswordReset(email: ' child2@yopmail.com ');

      verify(
        () => mockFirebaseAuth.sendPasswordResetEmail(
          email: 'child2@yopmail.com',
        ),
      ).called(1);
      verifyNever(() => mockSupabase.client);
    });

    test('updatePassword updates Firebase user password and clears recovery',
        () async {
      when(() => mockFirebaseAuth.currentUser).thenReturn(mockUser);
      when(() => mockUser.updatePassword('UpdatedPw123'))
          .thenAnswer((_) async {});

      await repo.updatePassword(newPassword: 'UpdatedPw123');

      verify(() => mockUser.updatePassword('UpdatedPw123')).called(1);
      verify(() => mockSupabase.clearPasswordRecovery()).called(1);
    });

    test('maps Firebase invalid-credential and too-many-requests cleanly',
        () async {
      when(
        () => mockFirebaseAuth.signInWithEmailAndPassword(
          email: 'parent2@yopmail.com',
          password: 'wrong',
        ),
      ).thenThrow(fb.FirebaseAuthException(code: 'invalid-credential'));

      await expectLater(
        () => repo.signIn(email: 'parent2@yopmail.com', password: 'wrong'),
        throwsA(
          isA<AppException>()
              .having((e) => e.code, 'code', AppErrorCodes.unauthorized),
        ),
      );

      when(
        () => mockFirebaseAuth.sendPasswordResetEmail(
          email: 'parent2@yopmail.com',
        ),
      ).thenThrow(fb.FirebaseAuthException(code: 'too-many-requests'));

      await expectLater(
        () => repo.requestPasswordReset(email: 'parent2@yopmail.com'),
        throwsA(
          isA<AppException>()
              .having((e) => e.code, 'code', AppErrorCodes.rateLimited),
        ),
      );
    });
  });

  group('Supabase backend incompatibility mapping & AuthSessionFlow', () {
    test('setInitialRole distinguishes Edge Function 401 from Firebase login',
        () async {
      when(
        () => mockEdgeApi.invokeMap(
          'auth-bootstrap',
          action: 'set_role',
          body: {'role': 'parent', 'display_name': 'ParentQA2'},
        ),
      ).thenThrow(
        const AppException(
          AppErrorCodes.unauthorized,
          'Your session is not valid. Sign in again.',
          statusCode: 401,
        ),
      );

      await expectLater(
        () => repo.setInitialRole(
          role: ProfileRole.parent,
          displayName: 'ParentQA2',
        ),
        throwsA(
          isA<AppException>()
              .having(
                (e) => e.code,
                'code',
                AppErrorCodes.backendNotConfigured,
              )
              .having(
                (e) => e.message,
                'message',
                contains('Firebase authentication succeeded'),
              ),
        ),
      );
    });

    test('AuthSessionFlow fails safely when Supabase rejects Firebase UID/JWT',
        () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await LocalSettingsService().init();
      final session = SessionService();
      final mockFamily = MockFamilyRepository();

      when(() => mockFirebaseAuth.currentUser).thenReturn(mockUser);
      when(() => mockUser.uid).thenReturn('P96mslfarLbX227d9Q4ZfsR5Vy72');
      when(() => mockUser.email).thenReturn('parent2@yopmail.com');
      when(() => mockUser.emailVerified).thenReturn(true);
      when(() => mockSupabase.client).thenThrow(
        const PostgrestException(
          message: 'invalid input syntax for type uuid',
          code: '22P02',
        ),
      );

      final flow = AuthSessionFlow(
        authRepository: repo,
        familyRepository: mockFamily,
        session: session,
        settings: settings,
      );

      await expectLater(
        flow.resolve(),
        throwsA(
          isA<AppException>().having(
            (e) => e.code,
            'code',
            AppErrorCodes.backendNotConfigured,
          ),
        ),
      );
      expect(session.profile.value, isNull);
      expect(session.activeFamily.value, isNull);
    });

    test('Parent and Child local role preferences remain independent', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = await LocalSettingsService().init();

      await settings.setCachedRole(ProfileRole.parent.wireName);
      expect(settings.cachedRole, 'parent');

      await settings.setCachedRole(ProfileRole.child.wireName);
      expect(settings.cachedRole, 'child');
    });
  });
}
