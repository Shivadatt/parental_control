import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../core/config/env.dart';
import '../core/theme/app_theme.dart';
import '../data/services/supabase_service.dart';
import 'routes/app_pages.dart';
import 'routes/app_routes.dart';

class ParentControlApp extends StatefulWidget {
  const ParentControlApp({super.key});

  @override
  State<ParentControlApp> createState() => _ParentControlAppState();
}

class _ParentControlAppState extends State<ParentControlApp> {
  Worker? _recoveryWorker;
  Worker? _authErrorWorker;
  bool _isRedirectingToReset = false;

  void _navigateToResetOnce() {
    if (_isRedirectingToReset || Get.currentRoute == AppRoutes.resetPassword) {
      return;
    }
    _isRedirectingToReset = true;
    try {
      Get.offAllNamed(AppRoutes.resetPassword);
    } finally {
      _isRedirectingToReset = false;
    }
  }

  void _surfaceCallbackErrorNonDestructively(
    SupabaseService supabase,
    dynamic callbackError,
  ) {
    supabase.clearAuthCallbackError();
    if (Get.context != null && !Get.isSnackbarOpen) {
      Get.snackbar(
        'Authentication link error',
        callbackError.message,
        snackPosition: SnackPosition.BOTTOM,
        duration: const Duration(seconds: 5),
      );
    }
  }

  void _handleRecoveryState(SupabaseService supabase) {
    final callbackError = supabase.authCallbackError.value;
    if (supabase.isPasswordRecovery.value) {
      _navigateToResetOnce();
      if (callbackError != null &&
          supabase.currentUser != null &&
          Get.currentRoute != AppRoutes.splash) {
        _surfaceCallbackErrorNonDestructively(supabase, callbackError);
      }
      return;
    }
    if (callbackError == null) return;
    // Unrelated/expired callback errors must NOT wipe an already-authenticated
    // Parent or Child session (including while already on ResetPasswordPage);
    // clear the stale error and surface a non-destructive notice instead.
    if (supabase.currentUser != null && Get.currentRoute != AppRoutes.splash) {
      _surfaceCallbackErrorNonDestructively(supabase, callbackError);
      return;
    }
    if (supabase.currentUser == null) {
      _navigateToResetOnce();
    }
  }

  @override
  void initState() {
    super.initState();
    if (Get.isRegistered<SupabaseService>()) {
      final SupabaseService supabase = Get.find<SupabaseService>();
      _recoveryWorker = ever<bool>(supabase.isPasswordRecovery, (
        bool isRecovery,
      ) {
        if (isRecovery) _navigateToResetOnce();
      });
      _authErrorWorker = ever<dynamic>(supabase.authCallbackError, (
        dynamic callbackError,
      ) {
        if (callbackError != null) _handleRecoveryState(supabase);
      });
      // Handle recovery/callback-error events emitted before initState ran.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _handleRecoveryState(supabase);
      });
    }
  }

  @override
  void dispose() {
    _recoveryWorker?.dispose();
    _authErrorWorker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: Env.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      initialRoute: AppRoutes.splash,
      getPages: AppPages.routes,
      defaultTransition: Transition.cupertino,
      transitionDuration: const Duration(milliseconds: 240),
      builder: (BuildContext context, Widget? child) {
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: AppTheme.lightSystemOverlay,
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
