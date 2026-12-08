import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/core/widgets/widgets.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/features/auth/controllers/forgot_password_controller.dart';
import 'package:parent_control/features/auth/route_arguments.dart';
import 'package:parent_control/features/auth/widgets/offline_notice.dart';

class ForgotPasswordPage extends StatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  State<ForgotPasswordPage> createState() => _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends State<ForgotPasswordPage> {
  late final ForgotPasswordController _controller =
      Get.find<ForgotPasswordController>();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _email = TextEditingController();
  bool _hasAttemptedSubmit = false;

  @override
  void initState() {
    super.initState();
    final roleValue = routeString('role');
    _controller.prepare(
      email: routeString('email'),
      role: roleValue == null ? null : ProfileRole.fromWire(roleValue),
    );
    _email.text = _controller.initialEmail.value;
  }

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_hasAttemptedSubmit) {
      setState(() => _hasAttemptedSubmit = true);
    }
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    await _controller.submitReset(_email.text);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Forgot password')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              child: Obx(() {
                final error = _controller.error.value;
                final sent = _controller.requestSent.value;
                final intendedRole = _controller.intendedRole.value;
                return Form(
                  key: _formKey,
                  autovalidateMode: _hasAttemptedSubmit
                      ? AutovalidateMode.onUserInteraction
                      : AutovalidateMode.disabled,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const OfflineNotice(),
                      if (intendedRole.isChosen)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: InfoBanner(
                            title:
                                'Resetting ${intendedRole.isChild ? 'Child mode' : 'Parent mode'} password',
                            message:
                                'Open the reset email link on this device to '
                                'set a new password.',
                          ),
                        ),
                      if (error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: InfoBanner(
                            tone: BannerTone.danger,
                            title: 'Could not send reset link',
                            message: error.message,
                            actionLabel: 'Dismiss',
                            onAction: _controller.clearError,
                          ),
                        ),
                      if (sent)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 16),
                          child: InfoBanner(
                            tone: BannerTone.success,
                            title: 'Check your email',
                            message:
                                'If an account exists for that address, a '
                                'password reset link has been sent. Open the '
                                'link on this phone to choose a new password.',
                          ),
                        ),
                      Text(
                        'Reset your password',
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
                        'Enter the email address for your account. We will '
                        'send a password reset link.',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                              color: AppColors.muted,
                              height: 1.45,
                            ),
                      ),
                      const SizedBox(height: 22),
                      AppTextField(
                        controller: _email,
                        label: 'Email',
                        keyboardType: TextInputType.emailAddress,
                        textInputAction: TextInputAction.done,
                        autofillHints: const [AutofillHints.email],
                        validator: Validators.email,
                        prefixIcon: Icons.alternate_email,
                        onFieldSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: 22),
                      AppButton(
                        label: 'Send reset link',
                        icon: Icons.mark_email_read_outlined,
                        isLoading: _controller.isSubmitting.value,
                        onPressed: _controller.isSubmitting.value
                            ? null
                            : _submit,
                      ),
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: _controller.isSubmitting.value
                            ? null
                            : () => Get.back(),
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
