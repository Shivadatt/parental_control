import 'package:get/get.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';

class ResetPasswordController extends GetxController {
  ResetPasswordController({
    required AuthRepository authRepository,
    required this._session,
    required this._settings,
    required this._connectivity,
  }) : _auth = authRepository;

  final AuthRepository _auth;
  final SessionService _session;
  final LocalSettingsService _settings;
  final ConnectivityService _connectivity;

  final RxBool isSubmitting = false.obs;
  final Rxn<AppException> error = Rxn<AppException>();

  bool get hasRecoverySession {
    final userId = _auth.currentUserId;
    return userId != null && userId.isNotEmpty;
  }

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

  Future<void> cancelRecoveryToSignIn() async {
    final role = preservedRole;
    _auth.clearPasswordRecovery();
    try {
      await _auth.signOut();
    } catch (_) {}
    _session.clear();
    Get.offAllNamed(
      role.isChosen ? AppRoutes.login : AppRoutes.roleSelection,
      arguments: role.isChosen ? {'role': role.wireName} : null,
    );
  }
}
