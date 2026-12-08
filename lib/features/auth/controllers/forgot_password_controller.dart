import 'package:get/get.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';

class ForgotPasswordController extends GetxController {
  ForgotPasswordController({
    required AuthRepository authRepository,
    required this._connectivity,
  }) : _auth = authRepository;

  final AuthRepository _auth;
  final ConnectivityService _connectivity;

  final RxBool isSubmitting = false.obs;
  final RxBool requestSent = false.obs;
  final Rxn<AppException> error = Rxn<AppException>();
  final Rx<ProfileRole> intendedRole = ProfileRole.unset.obs;
  final RxString initialEmail = ''.obs;

  void prepare({String? email, ProfileRole? role}) {
    final trimmed = email?.trim() ?? '';
    if (trimmed.isNotEmpty) initialEmail.value = trimmed;
    if (role != null && role.isChosen) intendedRole.value = role;
  }

  void clearError() => error.value = null;

  Future<bool> submitReset(String email) async {
    if (isSubmitting.value) return false;
    error.value = null;
    requestSent.value = false;

    final problem = Validators.email(email);
    if (problem != null) {
      error.value = AppException(AppErrorCodes.validation, problem);
      return false;
    }
    if (!_connectivity.isOnline.value) {
      error.value = AppException.network();
      return false;
    }

    isSubmitting.value = true;
    try {
      await _auth.requestPasswordReset(email: email.trim());
      requestSent.value = true;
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
}
