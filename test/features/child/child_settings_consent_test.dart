import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/tabs/child_settings_tab.dart';

class _MockChildShellController extends GetxController
    with Mock
    implements ChildShellController {
  @override
  final RxBool isLoading = false.obs;
  @override
  final RxBool isRefreshing = false.obs;
  @override
  final Rxn<AppException> error = Rxn<AppException>();
  @override
  final Rxn<AppException> actionError = Rxn<AppException>();
  @override
  final RxnString actionMessage = RxnString();
  @override
  final Rxn<Family> family = Rxn<Family>();
  @override
  final Rxn<Device> device = Rxn<Device>();
  @override
  final Rxn<DeviceCapabilities> capabilities = Rxn<DeviceCapabilities>();
  @override
  final Rxn<GuardianServiceStatus> guardian = Rxn<GuardianServiceStatus>();
  @override
  final Rx<DeviceRemoteConsents> remoteConsents =
      DeviceRemoteConsents.empty().obs;
  @override
  final Rxn<AppException> consentError = Rxn<AppException>();
  @override
  final RxBool isUpdatingAudioConsent = false.obs;
  @override
  final RxBool isUpdatingVideoConsent = false.obs;
  @override
  final RxBool isStartingGuardian = false.obs;
  @override
  final Rxn<AppException> backgroundError = Rxn<AppException>();
  @override
  final RxnString backgroundMessage = RxnString();

  @override
  bool get hasFamily => true;
  @override
  bool get isEnrolled => true;
  @override
  String get familyName => 'QA Family 0';

  final List<({SessionKind kind, bool enabled})> consentCalls = [];

  @override
  Future<bool> setAssistanceConsent({
    required SessionKind kind,
    required bool enabled,
  }) async {
    consentCalls.add((kind: kind, enabled: enabled));
    final current = remoteConsents.value;
    remoteConsents.value = DeviceRemoteConsents(
      deviceId: 'dev-1',
      audioConsented: kind == SessionKind.audio ? enabled : current.audioConsented,
      videoConsented: kind == SessionKind.video ? enabled : current.videoConsented,
    );
    return true;
  }
}

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
    Get.put<SessionService>(SessionService()..userId.value = 'u-child');
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'FN06.03A: ChildSettingsTab keeps Audio and Video consent switches enabled in both ON and OFF states and updates independently',
    (tester) async {
      final controller = _MockChildShellController();
      Get.put<ChildShellController>(controller);

      await tester.pumpWidget(
        const GetMaterialApp(home: Scaffold(body: ChildSettingsTab())),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('You can turn either option on or off at any time.'),
        findsOneWidget,
      );

      final audioFinder = find.widgetWithText(
        SwitchListTile,
        'Allow Audio assistance',
      );
      final videoFinder = find.widgetWithText(
        SwitchListTile,
        'Allow Video assistance',
      );

      // Initially both OFF and interactive.
      var audioTile = tester.widget<SwitchListTile>(audioFinder);
      var videoTile = tester.widget<SwitchListTile>(videoFinder);
      expect(audioTile.value, isFalse);
      expect(audioTile.onChanged, isNotNull);
      expect(videoTile.value, isFalse);
      expect(videoTile.onChanged, isNotNull);

      // Turn Audio ON -> remains interactive while Video stays OFF.
      await tester.scrollUntilVisible(audioFinder, 200);
      await tester.tap(audioFinder);
      await tester.pumpAndSettle();

      audioTile = tester.widget<SwitchListTile>(audioFinder);
      videoTile = tester.widget<SwitchListTile>(videoFinder);
      expect(audioTile.value, isTrue);
      expect(audioTile.onChanged, isNotNull);
      expect(videoTile.value, isFalse);
      expect(videoTile.onChanged, isNotNull);

      // Turn Video ON -> both ON and both remain interactive.
      await tester.scrollUntilVisible(videoFinder, 200);
      await tester.tap(videoFinder);
      await tester.pumpAndSettle();

      audioTile = tester.widget<SwitchListTile>(audioFinder);
      videoTile = tester.widget<SwitchListTile>(videoFinder);
      expect(audioTile.value, isTrue);
      expect(audioTile.onChanged, isNotNull);
      expect(videoTile.value, isTrue);
      expect(videoTile.onChanged, isNotNull);

      // Turn Audio OFF -> opens confirmation dialog -> Audio becomes OFF while Video stays ON.
      await tester.scrollUntilVisible(audioFinder, -200);
      await tester.tap(audioFinder);
      await tester.pumpAndSettle();
      expect(find.text('Turn off audio assistance?'), findsOneWidget);
      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();

      audioTile = tester.widget<SwitchListTile>(audioFinder);
      videoTile = tester.widget<SwitchListTile>(videoFinder);
      expect(audioTile.value, isFalse);
      expect(audioTile.onChanged, isNotNull);
      expect(videoTile.value, isTrue);
      expect(videoTile.onChanged, isNotNull);
    },
  );
}
