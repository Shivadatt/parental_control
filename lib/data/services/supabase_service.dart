import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:firebase_core/firebase_core.dart' as fb_core;
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/config/env.dart';
import '../../core/errors/app_exception.dart';

class SupabaseService extends GetxService {
  bool _initialized = false;
  AppException? _initError;
  final RxBool isPasswordRecovery = false.obs;
  final Rxn<AppException> authCallbackError = Rxn<AppException>();
  StreamSubscription<fb.User?>? _authSub;

  bool get isConfigured => Env.isBackendConfigured;
  bool get isReady => _initialized;
  AppException? get initError => _initError;

  Future<SupabaseService> init() async {
    if (!isConfigured) {
      final problem = Env.configurationProblem;
      _initError = problem == null
          ? AppException.backendNotConfigured()
          : AppException(
              AppErrorCodes.backendNotConfigured,
              'The backend configuration was rejected. $problem '
              'Fix the --dart-define values and restart the app.',
            );
      return this;
    }
    try {
      await Supabase.initialize(
        url: Env.supabaseUrl,
        publishableKey: Env.supabaseAnonKey,
        accessToken: () async {
          final user = fb.FirebaseAuth.instance.currentUser;
          if (user == null) return null;
          return await user.getIdToken();
        },
      );
      _initialized = true;
      _initError = null;
      _authSub?.cancel();
      _authSub = fb.FirebaseAuth.instance.authStateChanges().listen(
        (user) {
          authCallbackError.value = null;
          if (user == null) {
            isPasswordRecovery.value = false;
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          handleAuthStateError(error);
        },
      );
    } catch (error) {
      _initError = const AppException(
        'backend_init_failed',
        'The Supabase client could not start. Check SUPABASE_URL and '
        'SUPABASE_ANON_KEY, then restart the app.',
      );
    }
    return this;
  }

  SupabaseClient get client {
    if (!_initialized) {
      throw _initError ?? AppException.backendNotConfigured();
    }
    return Supabase.instance.client;
  }

  String? get currentUserId => fb_core.Firebase.apps.isEmpty
      ? null
      : fb.FirebaseAuth.instance.currentUser?.uid;
  User? get currentUser => null;
  Session? get currentSession => null;
  Stream<AuthState> get authStateChanges => const Stream<AuthState>.empty();

  @visibleForTesting
  void handleAuthStateError(Object error) {
    isPasswordRecovery.value = false;
    authCallbackError.value = AppException.from(error);
  }

  void clearPasswordRecovery() {
    isPasswordRecovery.value = false;
    authCallbackError.value = null;
  }

  Future<void> signOut() async {
    isPasswordRecovery.value = false;
    authCallbackError.value = null;
    if (fb_core.Firebase.apps.isNotEmpty) {
      await fb.FirebaseAuth.instance.signOut();
    }
  }

  @override
  void onClose() {
    _authSub?.cancel();
    _authSub = null;
    super.onClose();
  }
}
