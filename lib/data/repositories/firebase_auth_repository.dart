import 'dart:async';
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/json_utils.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/edge_api.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Firebase-backed authentication bridged to Supabase Postgres & Edge Functions
/// via Supabase Third-Party Auth (Firebase ID tokens).
class FirebaseAuthRepository implements AuthRepository {
  FirebaseAuthRepository({
    required this._supabase,
    required this._edgeApi,
    fb.FirebaseAuth? firebaseAuth,
  }) : _auth = firebaseAuth ?? fb.FirebaseAuth.instance;

  final SupabaseService _supabase;
  final EdgeApi _edgeApi;
  final fb.FirebaseAuth _auth;

  @override
  String? get currentUserId => _auth.currentUser?.uid;

  @override
  String? get currentEmail => _auth.currentUser?.email;

  @override
  bool get isEmailVerified => _auth.currentUser?.emailVerified ?? false;

  @override
  bool get isPasswordRecovery => _supabase.isPasswordRecovery.value;

  @override
  Stream<void> get authChanges => _auth.userChanges().map<void>((_) {});

  @override
  Future<void> signIn({
    required String email,
    required String password,
  }) async {
    try {
      await _auth.signInWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<void> signUp({
    required String email,
    required String password,
    String? displayName,
    ProfileRole? role,
  }) async {
    final trimmedName = displayName?.trim() ?? '';
    try {
      final credential = await _auth.createUserWithEmailAndPassword(
        email: email.trim(),
        password: password,
      );
      final user = credential.user;
      if (user != null) {
        if (trimmedName.isNotEmpty) {
          await user.updateDisplayName(trimmedName);
        }
        if (!user.emailVerified) {
          await user.sendEmailVerification();
        }
      }
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<void> signOut() async {
    try {
      await _supabase.signOut();
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<void> requestPasswordReset({required String email}) async {
    try {
      await _auth.sendPasswordResetEmail(email: email.trim());
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<void> updatePassword({required String newPassword}) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AppException(
        AppErrorCodes.sessionExpired,
        'Your session has expired. Sign in again.',
      );
    }
    try {
      await user.updatePassword(newPassword);
      _supabase.clearPasswordRecovery();
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  void clearPasswordRecovery() {
    _supabase.clearPasswordRecovery();
  }

  @override
  Future<void> resendVerificationEmail({String? email}) async {
    final user = _auth.currentUser;
    if (user == null) {
      throw const AppException(
        AppErrorCodes.sessionExpired,
        'Sign in to resend your verification email.',
      );
    }
    try {
      await user.sendEmailVerification();
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<bool> refreshEmailVerification() async {
    final user = _auth.currentUser;
    if (user == null) return false;
    try {
      await user.reload();
      final refreshed = _auth.currentUser;
      if (refreshed?.emailVerified == true) {
        await refreshed?.getIdToken(true);
      }
      return refreshed?.emailVerified ?? false;
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<Profile?> fetchProfile() async {
    final userId = currentUserId;
    if (userId == null || userId.isEmpty) return null;
    try {
      final row = await _supabase.client
          .from('profiles')
          .select()
          .eq('firebase_uid', userId)
          .maybeSingle();
      if (row == null) return null;
      return Profile.fromJson(jsonMap(row));
    } catch (error) {
      throw _mapError(error);
    }
  }

  @override
  Future<Profile> setInitialRole({
    required ProfileRole role,
    String? displayName,
  }) async {
    if (!role.isChosen) {
      throw const AppException(
        AppErrorCodes.validation,
        'Choose whether this account is a parent or a child account.',
      );
    }
    final trimmedName = displayName?.trim() ?? '';
    try {
      final data = await _edgeApi.invokeMap(
        'auth-bootstrap',
        action: 'set_role',
        body: {
          'role': role.wireName,
          if (trimmedName.isNotEmpty) 'display_name': trimmedName,
        },
      );
      final profile = Profile.fromJson(data);
      if (profile.id.isEmpty || !profile.role.isChosen) {
        throw const AppException(
          AppErrorCodes.unknown,
          'The server did not confirm the role assignment. Try again.',
        );
      }
      return profile;
    } on AppException catch (error) {
      if (error.code == AppErrorCodes.unauthorized || error.statusCode == 401) {
        throw AppException(
          AppErrorCodes.backendNotConfigured,
          'Firebase authentication succeeded, but the Supabase Edge Function '
          'rejected the Firebase token.',
          statusCode: error.statusCode,
          cause: error,
        );
      }
      rethrow;
    } catch (error) {
      throw _mapError(error);
    }
  }

  AppException _mapError(Object error) {
    if (error is AppException) return error;
    if (error is fb.FirebaseAuthException) return _mapFirebaseError(error);
    if (error is PostgrestException) return _mapPostgrestException(error);
    if (error is TimeoutException) return AppException.timeout(error);
    if (error is SocketException) return AppException.network(error);
    if (error is HttpException) return AppException.network(error);
    return AppException.unexpected(error);
  }

  AppException _mapFirebaseError(fb.FirebaseAuthException error) {
    switch (error.code) {
      case 'invalid-credential':
      case 'wrong-password':
      case 'user-not-found':
      case 'invalid-email':
        return const AppException(
          AppErrorCodes.unauthorized,
          'The email or password is incorrect.',
        );
      case 'email-already-in-use':
        return const AppException(
          AppErrorCodes.conflict,
          'An account already exists for that email address.',
        );
      case 'weak-password':
        return const AppException(
          AppErrorCodes.validation,
          'Choose a stronger password.',
        );
      case 'too-many-requests':
        return const AppException(
          AppErrorCodes.rateLimited,
          'Too many attempts. Wait a moment before trying again.',
        );
      case 'network-request-failed':
        return AppException.network(error);
      case 'user-disabled':
        return const AppException(
          AppErrorCodes.forbidden,
          'This account has been disabled.',
        );
      case 'requires-recent-login':
        return const AppException(
          AppErrorCodes.sessionExpired,
          'Sign in again before updating your password.',
        );
      default:
        return AppException(
          AppErrorCodes.unknown,
          error.message ?? 'Authentication failed. Try again.',
          cause: error,
        );
    }
  }

  AppException _mapPostgrestException(PostgrestException error) {
    final code = error.code;
    final msg = error.message.toLowerCase();
    if (code == '22P02' || msg.contains('invalid input syntax for type uuid')) {
      return AppException(
        AppErrorCodes.backendNotConfigured,
        'Firebase authentication succeeded, but the Supabase backend schema '
        'still requires UUID user IDs.',
        cause: error,
      );
    }
    if (code == 'PGRST301' ||
        code == '42501' ||
        msg.contains('jwt') ||
        msg.contains('role')) {
      return AppException(
        AppErrorCodes.backendNotConfigured,
        'Firebase authentication succeeded, but the Supabase backend rejected '
        'the Firebase token (Third-Party Auth role claim or RLS migration required).',
        cause: error,
      );
    }
    return AppException.from(error);
  }
}
