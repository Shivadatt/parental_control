import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/theme/app_theme.dart';
import 'package:parent_control/core/widgets/app_button.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/role_selection/controllers/role_selection_controller.dart';
import 'package:parent_control/features/role_selection/role_selection_page.dart';

import '../auth/fakes.dart';

void main() {
  setUpAll(registerRepositoryFallbacks);

  late MockAuthRepository auth;
  late MockFamilyRepository families;
  late MockLocalSettingsService settings;
  late SessionService session;
  late ConnectivityService connectivity;
  late RoleSelectionController controller;

  setUp(() {
    auth = MockAuthRepository();
    families = MockFamilyRepository();
    settings = MockLocalSettingsService();
    session = SessionService();
    connectivity = ConnectivityService();
    when(() => settings.cachedRole).thenReturn('');
    when(() => settings.setCachedRole(any())).thenAnswer((_) async {});
    controller = RoleSelectionController(
      authRepository: auth,
      familyRepository: families,
      session: session,
      settings: settings,
      connectivity: connectivity,
    );
  });

  tearDown(Get.reset);

  Future<void> pumpAtSize(
    WidgetTester tester,
    Size physicalSize, {
    TextScaler textScaler = TextScaler.noScaling,
  }) async {
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Get.put(connectivity);
    Get.put(controller);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: AppTheme.light(),
        builder: textScaler == TextScaler.noScaling
            ? null
            : (context, child) {
                final data = MediaQuery.of(context);
                return MediaQuery(
                  data: data.copyWith(textScaler: textScaler),
                  child: child!,
                );
              },
        home: const RoleSelectionPage(),
      ),
    );
    await tester.pumpAndSettle();
  }

  void expectNoLabelTruncation(WidgetTester tester, String label, int count) {
    final textFinder = find.text(label);
    expect(textFinder, findsNWidgets(count));
    for (var i = 0; i < count; i++) {
      final renderParagraph = tester.renderObject<RenderParagraph>(
        textFinder.at(i),
      );
      expect(
        renderParagraph.didExceedMaxLines,
        isFalse,
        reason: 'Label "$label" #$i should not truncate with ellipsis',
      );
    }

    final buttonFinder = find.widgetWithText(AppButton, label);
    expect(buttonFinder, findsNWidgets(count));
    for (var i = 0; i < count; i++) {
      final size = tester.getSize(buttonFinder.at(i));
      expect(size.height, greaterThanOrEqualTo(48));
    }
  }

  testWidgets(
    'RMX2161 logical viewport (360x800) displays full Create account labels without truncation',
    (tester) async {
      await pumpAtSize(tester, const Size(360, 800));

      expectNoLabelTruncation(tester, 'Sign in', 2);
      expectNoLabelTruncation(tester, 'Create account', 2);
    },
  );

  testWidgets(
    'smaller supported viewport (320x640) stacks role actions vertically without overflow',
    (tester) async {
      await pumpAtSize(tester, const Size(320, 640));

      expect(find.text('Sign in'), findsNWidgets(2));
      expect(find.text('Create account'), findsNWidgets(2));

      final signInTopLeft = tester.getTopLeft(
        find.widgetWithText(AppButton, 'Sign in').first,
      );
      final createTopLeft = tester.getTopLeft(
        find.widgetWithText(AppButton, 'Create account').first,
      );
      expect(createTopLeft.dy, greaterThan(signInTopLeft.dy));
      expect(
        tester.getSize(find.widgetWithText(AppButton, 'Create account').first).width,
        greaterThanOrEqualTo(240),
      );

      final signInButtons = find.widgetWithText(AppButton, 'Sign in');
      final createButtons = find.widgetWithText(AppButton, 'Create account');
      expect(signInButtons, findsNWidgets(2));
      expect(createButtons, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        expect(tester.getSize(signInButtons.at(i)).height, greaterThanOrEqualTo(48));
        expect(tester.getSize(createButtons.at(i)).height, greaterThanOrEqualTo(48));
      }
    },
  );

  testWidgets(
    'wide viewport (412x915) at normal text scale keeps role actions side-by-side with flex 2:3',
    (tester) async {
      await pumpAtSize(tester, const Size(412, 915));

      expect(find.text('Sign in'), findsNWidgets(2));
      expect(find.text('Create account'), findsNWidgets(2));

      final signInButtons = find.widgetWithText(AppButton, 'Sign in');
      final createButtons = find.widgetWithText(AppButton, 'Create account');
      expect(signInButtons, findsNWidgets(2));
      expect(createButtons, findsNWidgets(2));

      for (var i = 0; i < 2; i++) {
        final signInTopLeft = tester.getTopLeft(signInButtons.at(i));
        final createTopLeft = tester.getTopLeft(createButtons.at(i));
        final signInSize = tester.getSize(signInButtons.at(i));
        final createSize = tester.getSize(createButtons.at(i));

        expect(createTopLeft.dy, closeTo(signInTopLeft.dy, 0.5));
        expect(createTopLeft.dx, greaterThan(signInTopLeft.dx));
        expect(createSize.width, greaterThan(signInSize.width));
        expect(signInSize.height, greaterThanOrEqualTo(48));
        expect(createSize.height, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'wide viewport (412x915) with TextScaler.linear(1.3) stacks role actions vertically',
    (tester) async {
      await pumpAtSize(
        tester,
        const Size(412, 915),
        textScaler: const TextScaler.linear(1.3),
      );

      expect(find.text('Sign in'), findsNWidgets(2));
      expect(find.text('Create account'), findsNWidgets(2));

      final signInButtons = find.widgetWithText(AppButton, 'Sign in');
      final createButtons = find.widgetWithText(AppButton, 'Create account');
      expect(signInButtons, findsNWidgets(2));
      expect(createButtons, findsNWidgets(2));

      for (var i = 0; i < 2; i++) {
        final signInTopLeft = tester.getTopLeft(signInButtons.at(i));
        final createTopLeft = tester.getTopLeft(createButtons.at(i));
        final signInSize = tester.getSize(signInButtons.at(i));
        final createSize = tester.getSize(createButtons.at(i));

        expect(createTopLeft.dy, greaterThan(signInTopLeft.dy));
        expect(createSize.width, closeTo(signInSize.width, 0.5));
        expect(signInSize.height, greaterThanOrEqualTo(48));
        expect(createSize.height, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    },
  );
}
