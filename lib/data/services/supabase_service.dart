import 'dart:async';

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
  StreamSubscription<AuthState>? _authSub;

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
      );
      _initialized = true;
      _initError = null;
      _authSub?.cancel();
      _authSub = client.auth.onAuthStateChange.listen(
        (state) {
          if (state.event == AuthChangeEvent.passwordRecovery) {
            authCallbackError.value = null;
            isPasswordRecovery.value = true;
          } else if (state.event == AuthChangeEvent.signedIn ||
              state.event == AuthChangeEvent.signedOut ||
              state.event == AuthChangeEvent.userUpdated) {
            authCallbackError.value = null;
            if (state.event != AuthChangeEvent.signedIn) {
              isPasswordRecovery.value = false;
            }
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

  User? get currentUser => _initialized ? client.auth.currentUser : null;
  Session? get currentSession => _initialized ? client.auth.currentSession : null;
  Stream<AuthState> get authStateChanges {
    if (!_initialized) return const Stream<AuthState>.empty();
    return client.auth.onAuthStateChange;
  }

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
    if (!_initialized) return;
    await client.auth.signOut();
  }

  @override
  void onClose() {
    _authSub?.cancel();
    _authSub = null;
    super.onClose();
  }
}
