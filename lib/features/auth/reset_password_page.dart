import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/core/widgets/widgets.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/auth/controllers/reset_password_controller.dart';
import 'package:parent_control/features/auth/widgets/offline_notice.dart';

class ResetPasswordPage extends StatefulWidget {
  const ResetPasswordPage({super.key});

  @override
  State<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends State<ResetPasswordPage> {
  late final ResetPasswordController _controller =
      Get.find<ResetPasswordController>();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _newPassword = TextEditingController();
  final TextEditingController _confirmPassword = TextEditingController();
  final FocusNode _newPasswordFocus = FocusNode();
  final FocusNode _confirmPasswordFocus = FocusNode();
  Worker? _recoveryVersionWorker;
  bool _hasAttemptedSubmit = false;
  bool _obscureNew = true;
  bool _obscureConfirm = true;

  @override
  void initState() {
    super.initState();
    // Reset stale validation state when a genuinely new recovery event fires
    // while the cached FlutterEngine keeps this State instance alive.
    if (Get.isRegistered<SupabaseService>()) {
      final supabase = Get.find<SupabaseService>();
      _recoveryVersionWorker = ever<int>(supabase.recoveryEventVersion, (_) {
        if (!mounted) return;
        _resetFormState();
      });
    }
  }

  void _resetFormState() {
    _newPassword.clear();
    _confirmPassword.clear();
    _formKey.currentState?.reset();
    if (_hasAttemptedSubmit || !_obscureNew || !_obscureConfirm) {
      setState(() {
        _hasAttemptedSubmit = false;
        _obscureNew = true;
        _obscureConfirm = true;
      });
    }
    _controller.clearError();
  }

  @override
  void dispose() {
    _recoveryVersionWorker?.dispose();
    _recoveryVersionWorker = null;
    _newPassword.dispose();
    _confirmPassword.dispose();
    _newPasswordFocus.dispose();
    _confirmPasswordFocus.dispose();
    super.dispose();
  }

  Future<void> _confirmCancelToApp() async {
    final confirmed = await ConfirmDialog.show(
      context,
      title: 'Return without changing password?',
      message:
          'Your current signed-in session will remain active and your password '
          'will not be changed.',
      confirmLabel: 'Return to app',
      cancelLabel: 'Stay here',
    );
    if (!confirmed || !mounted) return;
    await _controller.cancelRecoveryToApp();
  }

  Future<void> _submit() async {
    if (!_hasAttemptedSubmit) {
      setState(() => _hasAttemptedSubmit = true);
    }
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    await _controller.updatePassword(
      newPassword: _newPassword.text,
      confirmPassword: _confirmPassword.text,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Choose new password')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              child: Obx(() {
                final error = _controller.error.value;
                final validSession = _controller.hasRecoverySession;
                final ordinarySessionOnly =
                    _controller.hasAuthenticatedSession && !validSession;
                return Form(
                  key: _formKey,
                  autovalidateMode: _hasAttemptedSubmit
                      ? AutovalidateMode.onUserInteraction
                      : AutovalidateMode.disabled,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const OfflineNotice(),
                      if (!validSession)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: InfoBanner(
                            tone: BannerTone.danger,
                            title: ordinarySessionOnly
                                ? 'No active password reset link'
                                : 'Reset link expired or invalid',
                            message: ordinarySessionOnly
                                ? 'Open a password reset link from your email '
                                      'to change your password here.'
                                : 'This password reset link is invalid or has '
                                      'expired. Request a new reset link from '
                                      'Sign in.',
                          ),
                        ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: InfoBanner(
                            tone: BannerTone.danger,
                            title: 'Could not update password',
                            message: error.message,
                            actionLabel: 'Dismiss',
                            onAction: _controller.clearError,
                          ),
                        ),
                      Text(
                        'Set a new password',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF172033),
                            ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Enter a new password for your account, then sign in '
                        'again.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppColors.muted,
                              height: 1.45,
                            ),
                      ),
                      const SizedBox(height: 22),
                      AppTextField(
                        controller: _newPassword,
                        focusNode: _newPasswordFocus,
                        label: 'New password',
                        obscureText: _obscureNew,
                        textInputAction: TextInputAction.next,
                        autofillHints: const [AutofillHints.newPassword],
                        validator: Validators.password,
                        prefixIcon: Icons.lock_outline,
                        onFieldSubmitted: (_) =>
                            _confirmPasswordFocus.requestFocus(),
                        suffix: ExcludeFocusTraversal(
                          child: IconButton(
                            onPressed: () =>
                                setState(() => _obscureNew = !_obscureNew),
                            icon: Icon(
                              _obscureNew
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            tooltip:
                                _obscureNew ? 'Show password' : 'Hide password',
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      AppTextField(
                        controller: _confirmPassword,
                        focusNode: _confirmPasswordFocus,
                        label: 'Confirm password',
                        obscureText: _obscureConfirm,
                        textInputAction: TextInputAction.done,
                        autofillHints: const [AutofillHints.newPassword],
                        validator: (value) {
                          if ((value ?? '').isEmpty) {
                            return 'Confirm the password';
                          }
                          if (value != _newPassword.text) {
                            return 'The passwords do not match';
                          }
                          return null;
                        },
                        prefixIcon: Icons.lock_outline,
                        suffix: ExcludeFocusTraversal(
                          child: IconButton(
                            onPressed: () => setState(
                              () => _obscureConfirm = !_obscureConfirm,
                            ),
                            icon: Icon(
                              _obscureConfirm
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            tooltip: _obscureConfirm
                                ? 'Show password'
                                : 'Hide password',
                          ),
                        ),
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 22),
                      AppButton(
                        label: 'Update password',
                        icon: Icons.lock_reset,
                        isLoading: _controller.isSubmitting.value,
                        onPressed: _controller.isSubmitting.value ||
                                !validSession
                            ? null
                            : _submit,
                      ),
                      const SizedBox(height: 8),
                      if (_controller.canCancelToApp)
                        AppButton(
                          label: 'Cancel and return to app',
                          icon: Icons.arrow_back,
                          outlined: true,
                          onPressed: _controller.isSubmitting.value
                              ? null
                              : _confirmCancelToApp,
                        ),
                      TextButton(
                        onPressed: _controller.isSubmitting.value
                            ? null
                            : _controller.cancelRecoveryToSignIn,
                        child: const Text('Back to Sign in'),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }
}
