import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/services/child_preferences.dart';
import 'package:parent_control/features/child/tabs/child_settings_tab.dart';

class _MockFamilyRepository extends Mock implements FamilyRepository {}

class _MockPairingRepository extends Mock implements PairingRepository {}

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _MockRemoteConsentRepository extends Mock
    implements RemoteConsentRepository {}

class _MockDeviceAdminService extends Mock implements DeviceAdminService {}

class _MockLocalSettingsService extends Mock implements LocalSettingsService {}

class _MockChildPreferences extends Mock implements ChildPreferences {}

class _FakeConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;

  @override
  Future<ConnectivityService> init() async => this;
}

DeviceRemoteConsents _consents({
  required bool audio,
  required bool video,
}) {
  return DeviceRemoteConsents(
    deviceId: 'dev-1',
    audio: ModalityConsent(
      kind: SessionKind.audio,
      status: audio
          ? ModalityConsentStatus.enabled
          : ModalityConsentStatus.disabled,
      enabled: audio,
      version: 1,
    ),
    video: ModalityConsent(
      kind: SessionKind.video,
      status: video
          ? ModalityConsentStatus.enabled
          : ModalityConsentStatus.disabled,
      enabled: video,
      version: 1,
    ),
    isServerConfirmed: true,
  );
}

void main() {
  late _MockFamilyRepository familyRepo;
  late _MockPairingRepository pairingRepo;
  late _MockDeviceRepository deviceRepo;
  late _MockPolicyRepository policyRepo;
  late _MockAuthRepository authRepo;
  late _MockRemoteSessionRepository remoteSessionRepo;
  late _MockRemoteConsentRepository consentRepo;
  late _MockDeviceAdminService deviceAdmin;
  late _MockLocalSettingsService localSettings;
  late _MockChildPreferences preferences;
  late _FakeConnectivityService connectivity;
  late SessionService session;
  late ChildShellController controller;

  setUpAll(() {
    registerFallbackValue(SessionKind.audio);
  });

  setUp(() {
    Get.testMode = true;
    familyRepo = _MockFamilyRepository();
    pairingRepo = _MockPairingRepository();
    deviceRepo = _MockDeviceRepository();
    policyRepo = _MockPolicyRepository();
    authRepo = _MockAuthRepository();
    remoteSessionRepo = _MockRemoteSessionRepository();
    consentRepo = _MockRemoteConsentRepository();
    deviceAdmin = _MockDeviceAdminService();
    localSettings = _MockLocalSettingsService();
    preferences = _MockChildPreferences();
    connectivity = _FakeConnectivityService();
    session = SessionService()..userId.value = 'u-child';

    when(() => deviceAdmin.isAvailable).thenReturn(true);
    when(() => deviceAdmin.events).thenAnswer((_) => const Stream.empty());
    when(() => deviceAdmin.requestPermissions(
          microphone: any(named: 'microphone'),
          camera: any(named: 'camera'),
          notifications: any(named: 'notifications'),
        )).thenAnswer((_) async => const {'microphone': true, 'camera': true});
    when(() => deviceAdmin.getCapabilities()).thenAnswer(
      (_) async => const DeviceCapabilities(
        available: true,
        microphoneGranted: true,
        cameraGranted: true,
        notificationsGranted: true,
      ),
    );
    when(() => deviceAdmin.areNotificationsGranted())
        .thenAnswer((_) async => true);

    controller = ChildShellController(
      familyRepository: familyRepo,
      pairingRepository: pairingRepo,
      deviceRepository: deviceRepo,
      policyRepository: policyRepo,
      authRepository: authRepo,
      remoteSessionRepository: remoteSessionRepo,
      remoteConsentRepository: consentRepo,
      session: session,
      localSettings: localSettings,
      connectivity: connectivity,
      deviceAdmin: deviceAdmin,
      preferences: preferences,
    );

    controller.family.value = Family(
      id: 'fam-1',
      name: 'QA Family 0',
      ownerId: 'u-parent',
      settings: const FamilySettings(
        locationRetentionDays: 30,
        usageRetentionDays: 90,
      ),
      createdAt: DateTime.utc(2026, 12, 15),
    );
    controller.device.value = Device(
      id: 'dev-1',
      familyId: 'fam-1',
      childUserId: 'u-child',
      displayName: 'realme RMX2161',
      status: DeviceStatus.active,
    );

    Get.put<ChildShellController>(controller);
  });

  tearDown(() {
    Get.reset();
  });

  Widget buildSettings() {
    return const GetMaterialApp(
      home: Scaffold(body: ChildSettingsTab()),
    );
  }

  testWidgets(
    'FN06.03A-01..22: Audio & Video switches remain interactive in both ON and OFF states and update independently',
    (tester) async {
      var audio = true;
      var video = true;
      when(
        () => consentRepo.setModalityConsent(
          deviceId: 'dev-1',
          kind: any(named: 'kind'),
          enabled: any(named: 'enabled'),
        ),
      ).thenAnswer((invocation) async {
        final kind = invocation.namedArguments[#kind] as SessionKind;
        final enabled = invocation.namedArguments[#enabled] as bool;
        if (kind == SessionKind.audio) audio = enabled;
        if (kind == SessionKind.video) video = enabled;
        return _consents(audio: audio, video: video);
      });

      controller.remoteConsents.value = _consents(audio: true, video: true);

      await tester.pumpWidget(buildSettings());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        find.textContaining('turn either option on or off at any time'),
        findsOneWidget,
      );

      final audioTile =
          find.widgetWithText(SwitchListTile, 'Allow Audio assistance');
      final videoTile =
          find.widgetWithText(SwitchListTile, 'Allow Video assistance');
      expect(tester.widget<SwitchListTile>(audioTile).onChanged, isNotNull);
      expect(tester.widget<SwitchListTile>(videoTile).onChanged, isNotNull);

      // Turn Audio OFF via UI -> confirm Turn off -> Video stays ON.
      await tester.ensureVisible(audioTile);
      await tester.pump();
      await tester.tap(audioTile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('Turn off'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(controller.remoteConsents.value.audioConsented, isFalse);
      expect(controller.remoteConsents.value.videoConsented, isTrue);

      // Turn Audio ON again.
      await tester.tap(audioTile);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(controller.remoteConsents.value.audioConsented, isTrue);
      expect(controller.remoteConsents.value.videoConsented, isTrue);
    },
  );

  test(
    'FN06.03A: Offline failure and rapid duplicate taps do not corrupt consent state',
    () async {
      controller.remoteConsents.value = _consents(audio: true, video: false);

      connectivity.isOnline.value = false;
      final offlineOk = await controller.setAssistanceConsent(
        kind: SessionKind.audio,
        enabled: false,
      );
      expect(offlineOk, isFalse);
      expect(controller.remoteConsents.value.audioConsented, isTrue);
      expect(controller.consentError.value?.code, AppErrorCodes.network);

      connectivity.isOnline.value = true;
      final completer = Completer<DeviceRemoteConsents>();
      var calls = 0;
      when(
        () => consentRepo.setModalityConsent(
          deviceId: 'dev-1',
          kind: SessionKind.audio,
          enabled: false,
        ),
      ).thenAnswer((_) {
        calls++;
        return completer.future;
      });

      final f1 = controller.setAssistanceConsent(
        kind: SessionKind.audio,
        enabled: false,
      );
      final f2 = controller.setAssistanceConsent(
        kind: SessionKind.audio,
        enabled: false,
      );
      expect(await f2, isFalse);
      expect(calls, 1);

      completer.complete(_consents(audio: false, video: false));
      expect(await f1, isTrue);
      expect(controller.remoteConsents.value.audioConsented, isFalse);
    },
  );
}
