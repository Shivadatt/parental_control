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
  final RxInt recoveryEventVersion = 0.obs;
  String? _lastAuthenticatedUserId;
  String? _preRecoveryUserId;
  bool _explicitPasswordSignInInProgress = false;
  StreamSubscription<AuthState>? _authSub;

  bool get isConfigured => Env.isBackendConfigured;
  bool get isReady => _initialized;
  AppException? get initError => _initError;

  /// User ID that was already authenticated before a recovery or callback-error
  /// event arrived. Used strictly to forbid cross-user recovery dismissal.
  String? get preRecoveryUserId => _preRecoveryUserId;

  /// True only when the current valid session belongs to the exact same user
  /// who was already authenticated before recovery/callback error started.
  bool get canDismissRecoverySafely {
    final priorUserId = _preRecoveryUserId;
    final activeUserId = currentUser?.id;
    return priorUserId != null &&
        priorUserId.isNotEmpty &&
        activeUserId != null &&
        activeUserId == priorUserId &&
        currentSession != null;
  }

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
      _lastAuthenticatedUserId = currentUser?.id;
      _authSub?.cancel();
      _authSub = client.auth.onAuthStateChange.listen(
        (state) {
          handleAuthChangeEvent(
            state.event,
            userId: state.session?.user.id,
          );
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

  /// Processes Supabase auth events deterministically so recovery state stays
  /// active across `passwordRecovery -> signedIn` exchanges while clearing on
  /// deliberate password sign-in, sign-out, or completed password update.
  @visibleForTesting
  void handleAuthChangeEvent(
    AuthChangeEvent event, {
    String? userId,
  }) {
    if (event == AuthChangeEvent.passwordRecovery) {
      _preRecoveryUserId ??= _lastAuthenticatedUserId;
      if (userId != null && userId.isNotEmpty) {
        _lastAuthenticatedUserId = userId;
      }
      authCallbackError.value = null;
      isPasswordRecovery.value = true;
      recoveryEventVersion.value = recoveryEventVersion.value + 1;
      return;
    }
    if (event == AuthChangeEvent.signedIn) {
      if (userId != null && userId.isNotEmpty) {
        _lastAuthenticatedUserId = userId;
      }
      authCallbackError.value = null;
      if (_explicitPasswordSignInInProgress) {
        isPasswordRecovery.value = false;
        _preRecoveryUserId = null;
      }
      return;
    }
    if (event == AuthChangeEvent.signedOut) {
      _lastAuthenticatedUserId = null;
      _preRecoveryUserId = null;
      authCallbackError.value = null;
      isPasswordRecovery.value = false;
      return;
    }
    if (event == AuthChangeEvent.userUpdated) {
      if (userId != null && userId.isNotEmpty) {
        _lastAuthenticatedUserId = userId;
      }
      authCallbackError.value = null;
      isPasswordRecovery.value = false;
      _preRecoveryUserId = null;
      return;
    }
    if (event == AuthChangeEvent.initialSession ||
        event == AuthChangeEvent.tokenRefreshed) {
      if (userId != null && userId.isNotEmpty && !isPasswordRecovery.value) {
        _lastAuthenticatedUserId = userId;
      }
    }
  }

  /// Marks an explicit `signInWithPassword` attempt so a stale in-memory
  /// recovery flag is cleared only for a deliberate normal sign-in.
  void beginExplicitPasswordSignIn() {
    _explicitPasswordSignInInProgress = true;
  }

  void completeExplicitPasswordSignIn({required bool succeeded, String? userId}) {
    _explicitPasswordSignInInProgress = false;
    if (!succeeded) return;
    isPasswordRecovery.value = false;
    authCallbackError.value = null;
    _preRecoveryUserId = null;
    if (userId != null && userId.isNotEmpty) {
      _lastAuthenticatedUserId = userId;
    }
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
    _preRecoveryUserId ??= _lastAuthenticatedUserId ?? currentUser?.id;
    // Do not tear down an active genuine recovery session for an already
    // authenticated user when an unrelated/expired callback error arrives.
    if (!(isPasswordRecovery.value && currentUser != null)) {
      isPasswordRecovery.value = false;
    }
    authCallbackError.value = AppException.from(error);
  }

  void clearAuthCallbackError() {
    authCallbackError.value = null;
  }

  void clearPasswordRecovery() {
    isPasswordRecovery.value = false;
    authCallbackError.value = null;
    _preRecoveryUserId = null;
  }

  Future<void> signOut() async {
    isPasswordRecovery.value = false;
    authCallbackError.value = null;
    _preRecoveryUserId = null;
    _lastAuthenticatedUserId = null;
    _explicitPasswordSignInInProgress = false;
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
