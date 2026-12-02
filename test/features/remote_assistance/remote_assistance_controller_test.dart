import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/remote_consent.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/remote_assistance/remote_assistance_controller.dart';

import '../auth/fakes.dart';

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _MockRemoteConsentRepository extends Mock
    implements RemoteConsentRepository {}

class _MockDeviceRepository extends Mock implements DeviceRepository {}

RemoteSession _session({
  String id = 'session-1',
  RemoteSessionStatus status = RemoteSessionStatus.requested,
  DateTime? expiresAt,
}) {
  final now = DateTime.now();
  return RemoteSession(
    id: id,
    familyId: 'family-1',
    deviceId: 'device-1',
    parentUserId: 'parent-1',
    childUserId: 'child-1',
    kind: SessionKind.video,
    status: status,
    requestedAt: now.subtract(const Duration(minutes: 1)),
    expiresAt: expiresAt ?? now.add(const Duration(minutes: 5, seconds: 30)),
  );
}

RemoteAssistanceController _controller(_MockRemoteSessionRepository repo) {
  final session = SessionService();
  session.setActiveFamily(testFamily());
  return RemoteAssistanceController(
    remoteSessionRepository: repo,
    session: session,
    deviceId: 'device-1',
  );
}

void main() {
  test('load keeps the server order of sessions', () async {
    final repo = _MockRemoteSessionRepository();
    final first = _session(id: 'session-1');
    final second = _session(id: 'session-2');
    when(() => repo.fetchForFamily('family-1'))
        .thenAnswer((_) async => [first, second]);

    final controller = _controller(repo);
    await controller.load();

    expect(controller.sessions.map((session) => session.id), ['session-1', 'session-2']);
    expect(controller.isLoading.value, isFalse);
    expect(controller.error.value, isNull);
  });

  test('a new request is inserted first when consent and telemetry permit', () async {
    final repo = _MockRemoteSessionRepository();
    final consentRepo = _MockRemoteConsentRepository();
    final deviceRepo = _MockDeviceRepository();
    final existing = _session(id: 'session-1', status: RemoteSessionStatus.ended);
    final created = _session(id: 'session-2', status: RemoteSessionStatus.accepted);
    when(() => repo.fetchForFamily('family-1'))
        .thenAnswer((_) async => [existing]);
    when(() => deviceRepo.fetchDevice('device-1')).thenAnswer(
      (_) async => Device(
        id: 'device-1',
        familyId: 'family-1',
        childUserId: 'child-1',
        displayName: 'Mia phone',
        status: DeviceStatus.active,
        lastSeenAt: DateTime.now().subtract(const Duration(minutes: 1)),
        microphoneGranted: true,
        notificationsGranted: true,
      ),
    );
    when(() => consentRepo.fetchForDevice('device-1')).thenAnswer(
      (_) async => const DeviceRemoteConsents(
        deviceId: 'device-1',
        audio: ModalityConsent(
          kind: SessionKind.audio,
          status: ModalityConsentStatus.enabled,
          enabled: true,
          version: 1,
        ),
        video: ModalityConsent.unconfigured(SessionKind.video),
        isServerConfirmed: true,
      ),
    );
    when(() => repo.request(
          deviceId: 'device-1',
          kind: SessionKind.audio,
        )).thenAnswer((_) async => created);

    final activeSession = SessionService()..setActiveFamily(testFamily());
    final controller = RemoteAssistanceController(
      remoteSessionRepository: repo,
      remoteConsentRepository: consentRepo,
      deviceRepository: deviceRepo,
      session: activeSession,
      deviceId: 'device-1',
    );
    await controller.load();
    final result = await controller.requestSession(SessionKind.audio);

    expect(result?.id, 'session-2');
    expect(controller.sessions.map((session) => session.id), ['session-2', 'session-1']);
    expect(controller.isRequesting, isFalse);

    // Independent modality check: video remains blocked when child video consent is off.
    final blockedVideo = await controller.requestSession(SessionKind.video);
    expect(blockedVideo, isNull);
    expect(controller.actionError.value?.code, AppErrorCodes.validation);
    verifyNever(() => repo.request(deviceId: 'device-1', kind: SessionKind.video));
  });

  test('statusLabel names the server state without claiming media is live', () {
    final controller = _controller(_MockRemoteSessionRepository());

    expect(
      controller.statusLabel(
        _session(status: RemoteSessionStatus.requested),
      ),
      'Waiting for consent',
    );
    expect(
      controller.statusLabel(
        _session(status: RemoteSessionStatus.accepted),
      ),
      'Accepted',
    );
    expect(
      controller.statusLabel(
        _session(status: RemoteSessionStatus.active),
      ),
      'Session active',
    );
    expect(
      controller.statusLabel(
        _session(status: RemoteSessionStatus.ended),
      ),
      'Ended',
    );
    expect(
      controller.statusLabel(
        _session(
          status: RemoteSessionStatus.active,
          expiresAt: DateTime.now().subtract(const Duration(minutes: 2)),
        ),
      ),
      'Session active',
    );
    expect(
      controller.statusLabel(
        _session(
          status: RemoteSessionStatus.requested,
          expiresAt: DateTime.now().subtract(const Duration(seconds: 5)),
        ),
      ),
      'Request expired',
    );
  });

  test('no status label claims that audio is live', () {
    for (final status in RemoteSessionStatus.values) {
      expect(status.label.toLowerCase(), isNot('live'));
      expect(status.label.toLowerCase(), isNot(contains('live')));
    }
  });

  test('expiryLabel counts down pending requests and names parent control for '
      'consented sessions', () {
    final controller = _controller(_MockRemoteSessionRepository());
    final soon = DateTime.now().add(const Duration(minutes: 5, seconds: 30));

    expect(
      controller.expiryLabel(
        _session(status: RemoteSessionStatus.requested, expiresAt: soon),
      ),
      'in 5 min',
    );
    expect(
      controller.expiryLabel(
        _session(
          status: RemoteSessionStatus.accepted,
          expiresAt: DateTime.now().subtract(const Duration(minutes: 2)),
        ),
      ),
      'Timed out (2 min)',
    );
    expect(
      controller.expiryLabel(
        _session(
          status: RemoteSessionStatus.accepted,
          expiresAt: DateTime.now().add(const Duration(minutes: 2)),
        ),
      ),
      startsWith('Start window '),
    );
    expect(
      controller.expiryLabel(
        _session(status: RemoteSessionStatus.active),
      ),
      'Until you end it',
    );

    expect(
      controller.expiryLabel(
        _session(status: RemoteSessionStatus.ended),
      ),
      '—',
    );
  });

  test('session cards describe media honestly', () {
    expect(
      _session(status: RemoteSessionStatus.requested).mediaNote,
      contains('Off'),
    );
    expect(
      _session(status: RemoteSessionStatus.accepted).mediaNote,
      contains('waiting for child device to start'),
    );
    expect(
      _session(status: RemoteSessionStatus.active).mediaNote,
      contains('not verified here'),
    );
    expect(
      _session(status: RemoteSessionStatus.declined).mediaNote,
      'No media was opened',
    );
  });

  test('isServerActive follows server status only, never elapsed time', () {
    final active = _session(status: RemoteSessionStatus.active);
    final staleDeadline = _session(
      status: RemoteSessionStatus.active,
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
    );
    final ended = _session(status: RemoteSessionStatus.ended);

    expect(active.isServerActive, isTrue);
    expect(staleDeadline.isServerActive, isTrue);
    expect(ended.isServerActive, isFalse);
  });

  test(
    'loads read-only child consent status and fails closed when unavailable',
    () async {
      final sessionRepo = _MockRemoteSessionRepository();
      final consentRepo = _MockRemoteConsentRepository();
      final deviceRepo = _MockDeviceRepository();
      final activeSession = SessionService()..setActiveFamily(testFamily());

      when(() => sessionRepo.fetchForFamily('family-1'))
          .thenAnswer((_) async => const <RemoteSession>[]);
      when(() => deviceRepo.fetchDevice('device-1')).thenAnswer(
        (_) async => Device(
          id: 'device-1',
          familyId: 'family-1',
          childUserId: 'child-1',
          displayName: 'Mia phone',
          status: DeviceStatus.active,
          lastSeenAt: DateTime.now().subtract(const Duration(minutes: 4)),
          microphoneGranted: true,
          cameraGranted: false,
          notificationsGranted: true,
        ),
      );
      when(() => consentRepo.fetchForDevice('device-1')).thenAnswer(
        (_) async => const DeviceRemoteConsents(
          deviceId: 'device-1',
          audio: ModalityConsent(
            kind: SessionKind.audio,
            status: ModalityConsentStatus.enabled,
            enabled: true,
            version: 1,
          ),
          video: ModalityConsent(
            kind: SessionKind.video,
            status: ModalityConsentStatus.disabled,
            enabled: false,
            version: 1,
          ),
          isServerConfirmed: true,
        ),
      );

      final controller = RemoteAssistanceController(
        remoteSessionRepository: sessionRepo,
        remoteConsentRepository: consentRepo,
        deviceRepository: deviceRepo,
        session: activeSession,
        deviceId: 'device-1',
      );
      await controller.load();

      expect(controller.audioAllowedByChild, isTrue);
      expect(controller.videoAllowedByChild, isFalse);
      expect(
        controller.consentStatusLabel(SessionKind.audio),
        'Allowed by child',
      );
      expect(
        controller.consentStatusLabel(SessionKind.video),
        'Off by child',
      );
      expect(controller.telemetryFreshnessLabel, contains('min ago'));

      when(() => consentRepo.fetchForDevice('device-1')).thenThrow(
        const AppException(AppErrorCodes.notFound, 'Consent RPC unavailable.'),
      );
      await controller.load(refresh: true);

      expect(controller.audioAllowedByChild, isFalse);
      expect(controller.videoAllowedByChild, isFalse);
      expect(controller.consentStatusLabel(SessionKind.audio), 'Unavailable');
      expect(controller.consentError.value?.code, AppErrorCodes.notFound);
    },
  );

  test(
    'OD-AV-02.19-03: explicit false permission blocks initiation while null/stale telemetry warns cleanly',
    () async {
      final sessionRepo = _MockRemoteSessionRepository();
      final consentRepo = _MockRemoteConsentRepository();
      final deviceRepo = _MockDeviceRepository();
      final activeSession = SessionService()..setActiveFamily(testFamily());

      when(() => sessionRepo.fetchForFamily('family-1'))
          .thenAnswer((_) async => const <RemoteSession>[]);
      when(() => consentRepo.fetchForDevice('device-1')).thenAnswer(
        (_) async => const DeviceRemoteConsents(
          deviceId: 'device-1',
          audio: ModalityConsent(
            kind: SessionKind.audio,
            status: ModalityConsentStatus.enabled,
            enabled: true,
            version: 1,
          ),
          video: ModalityConsent(
            kind: SessionKind.video,
            status: ModalityConsentStatus.enabled,
            enabled: true,
            version: 1,
          ),
          isServerConfirmed: true,
        ),
      );
      when(() => deviceRepo.fetchDevice('device-1')).thenAnswer(
        (_) async => Device(
          id: 'device-1',
          familyId: 'family-1',
          childUserId: 'child-1',
          displayName: 'Mia phone',
          status: DeviceStatus.active,
          lastSeenAt: DateTime.now().subtract(const Duration(minutes: 2)),
          microphoneGranted: false,
          cameraGranted: null,
          notificationsGranted: true,
        ),
      );

      final controller = RemoteAssistanceController(
        remoteSessionRepository: sessionRepo,
        remoteConsentRepository: consentRepo,
        deviceRepository: deviceRepo,
        session: activeSession,
        deviceId: 'device-1',
      );
      await controller.load();

      expect(
        controller.initiationBlockReason(SessionKind.audio),
        contains('Microphone permission is denied'),
      );
      expect(
        controller.initiationBlockReason(SessionKind.video),
        contains('Microphone permission is denied'),
      );

      // Now mic/notif are null and lastSeenAt is stale (> 10 min): must warn,
      // not report confirmed granted or treat null as confirmed denial.
      when(() => deviceRepo.fetchDevice('device-1')).thenAnswer(
        (_) async => Device(
          id: 'device-1',
          familyId: 'family-1',
          childUserId: 'child-1',
          displayName: 'Mia phone',
          status: DeviceStatus.active,
          lastSeenAt: DateTime.now().subtract(const Duration(minutes: 25)),
        ),
      );
      await controller.load(refresh: true);

      expect(controller.hasStaleOrUnavailableTelemetry, isTrue);
      expect(controller.telemetryFreshnessLabel, startsWith('Stale ('));
      expect(controller.telemetryWarningLabel, isNotNull);
      expect(controller.initiationBlockReason(SessionKind.audio), isNull);
    },
  );
}
