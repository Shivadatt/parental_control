import 'package:get/get.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';

import 'package:parent_control/features/auth/auth_session_flow.dart';

class ResetPasswordController extends GetxController {
  ResetPasswordController({
    required AuthRepository authRepository,
    required this._session,
    required this._settings,
    required this._connectivity,
    FamilyRepository? familyRepository,
  }) : _auth = authRepository,
       _family = familyRepository;

  final AuthRepository _auth;
  final SessionService _session;
  final LocalSettingsService _settings;
  final ConnectivityService _connectivity;
  final FamilyRepository? _family;

  final RxBool isSubmitting = false.obs;
  final Rxn<AppException> error = Rxn<AppException>();

  /// True when any user session is currently present (may be an ordinary
  /// authenticated session, not necessarily a password-recovery flow).
  bool get hasAuthenticatedSession {
    final userId = _auth.currentUserId;
    return userId != null && userId.isNotEmpty;
  }

  /// True strictly when an authenticated session is backed by an active
  /// password-recovery event (never satisfied by an ordinary session alone).
  bool get hasRecoverySession =>
      _auth.isPasswordRecovery && hasAuthenticatedSession;

  /// True strictly when recovery arrived for the exact same user who already
  /// held a valid authenticated session — forbids cross-user bypass.
  bool get canCancelToApp {
    final activeUserId = _auth.currentUserId;
    final priorUserId = _auth.preRecoveryUserId;
    return _auth.canDismissRecoverySafely &&
        activeUserId != null &&
        activeUserId.isNotEmpty &&
        priorUserId != null &&
        priorUserId == activeUserId;
  }

  int get recoveryEventVersion => _auth.recoveryEventVersion;

  ProfileRole get preservedRole {
    final cached = _settings.cachedRole;
    if (cached == null || cached.isEmpty) return ProfileRole.unset;
    return ProfileRole.fromWire(cached);
  }

  void clearError() => error.value = null;

  Future<bool> updatePassword({
    required String newPassword,
    required String confirmPassword,
  }) async {
    if (isSubmitting.value) return false;
    error.value = null;

    if (!hasRecoverySession) {
      error.value = const AppException(
        AppErrorCodes.unauthorized,
        'This password reset link is invalid or has expired. Request a new '
        'reset email.',
      );
      return false;
    }
    final passwordProblem = Validators.password(newPassword);
    if (passwordProblem != null) {
      error.value = AppException(AppErrorCodes.validation, passwordProblem);
      return false;
    }
    if (confirmPassword != newPassword) {
      error.value = const AppException(
        AppErrorCodes.validation,
        'The passwords do not match',
      );
      return false;
    }
    if (!_connectivity.isOnline.value) {
      error.value = AppException.network();
      return false;
    }

    isSubmitting.value = true;
    try {
      final email = _auth.currentEmail ?? '';
      final role = preservedRole;
      await _auth.updatePassword(newPassword: newPassword);
      _auth.clearPasswordRecovery();
      await _auth.signOut();
      _session.clear();
      Get.offAllNamed(
        role.isChosen ? AppRoutes.login : AppRoutes.roleSelection,
        arguments: <String, dynamic>{
          if (role.isChosen) 'role': role.wireName,
          if (email.isNotEmpty) 'email': email,
          'notice': 'Password updated. Sign in with your new password.',
        },
      );
      return true;
    } on AppException catch (exception) {
      error.value = exception;
      return false;
    } catch (exception) {
      error.value = AppException.from(exception);
      return false;
    } finally {
      isSubmitting.value = false;
    }
  }

  /// Safely cancels recovery without signing out ONLY when the exact same user
  /// already held a valid authenticated session before recovery began.
  Future<bool> cancelRecoveryToApp() async {
    if (isSubmitting.value) return false;
    error.value = null;
    if (!canCancelToApp) {
      error.value = const AppException(
        AppErrorCodes.forbidden,
        'Cannot return to the previous session. Please sign in again.',
      );
      return false;
    }
    final familyRepo =
        _family ??
        (Get.isRegistered<FamilyRepository>()
            ? Get.find<FamilyRepository>()
            : null);
    if (familyRepo == null) {
      error.value = const AppException(
        AppErrorCodes.unknown,
        'Session navigation is unavailable right now. Please sign in again.',
      );
      return false;
    }
    isSubmitting.value = true;
    try {
      final flow = AuthSessionFlow(
        authRepository: _auth,
        familyRepository: familyRepo,
        session: _session,
        settings: _settings,
      );
      final destination = await flow.resolve(ignorePasswordRecovery: true);
      if (destination == SignedInDestination.signedOut ||
          destination == SignedInDestination.resetPassword ||
          !canCancelToApp) {
        error.value = const AppException(
          AppErrorCodes.forbidden,
          'Cannot return to the previous session. Please sign in again.',
        );
        return false;
      }
      _auth.clearPasswordRecovery();
      openDestination(destination, email: _auth.currentEmail ?? '');
      return true;
    } on AppException catch (exception) {
      error.value = exception;
      return false;
    } catch (exception) {
      error.value = AppException.from(exception);
      return false;
    } finally {
      isSubmitting.value = false;
    }
  }

  Future<bool> cancelRecoveryToSignIn() async {
    if (isSubmitting.value) return false;
    error.value = null;
    isSubmitting.value = true;
    try {
      final role = preservedRole;
      _auth.clearPasswordRecovery();
      try {
        await _auth.signOut();
      } on AppException catch (exception) {
        error.value = exception;
      } catch (exception) {
        error.value = AppException.from(exception);
      }
      _session.clear();
      Get.offAllNamed(
        role.isChosen ? AppRoutes.login : AppRoutes.roleSelection,
        arguments: <String, dynamic>{
          if (role.isChosen) 'role': role.wireName,
          if (error.value != null) 'errorNotice': error.value!.message,
        },
      );
      return true;
    } finally {
      isSubmitting.value = false;
    }
  }
}
