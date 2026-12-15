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

  @override
  void initState() {
    super.initState();
    if (Get.isRegistered<SupabaseService>()) {
      final SupabaseService supabase = Get.find<SupabaseService>();
      _recoveryWorker = ever<bool>(supabase.isPasswordRecovery, (
        bool isRecovery,
      ) {
        if (isRecovery && Get.currentRoute != AppRoutes.resetPassword) {
          Get.offAllNamed(AppRoutes.resetPassword);
        }
      });
      _authErrorWorker = ever<dynamic>(supabase.authCallbackError, (
        dynamic callbackError,
      ) {
        if (callbackError != null &&
            Get.currentRoute != AppRoutes.resetPassword) {
          Get.offAllNamed(AppRoutes.resetPassword);
        }
      });
      // Handle recovery/callback-error events emitted before initState ran.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if ((supabase.isPasswordRecovery.value ||
                supabase.authCallbackError.value != null) &&
            Get.currentRoute != AppRoutes.resetPassword) {
          Get.offAllNamed(AppRoutes.resetPassword);
        }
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
