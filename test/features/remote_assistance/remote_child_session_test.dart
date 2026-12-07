import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/device_admin_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/remote_assistance/remote_session_controller.dart';

class _MockRemoteSessionRepository extends Mock
    implements RemoteSessionRepository {}

class _FakeDeviceAdminService extends DeviceAdminService {
  @override
  Future<Map<String, bool>> requestPermissions({
    bool camera = false,
    bool microphone = false,
    bool location = false,
    bool backgroundLocation = false,
    bool notifications = false,
  }) async =>
      const {'camera': true, 'microphone': true};
}

RemoteSession _session({
  RemoteSessionStatus status = RemoteSessionStatus.requested,
  Duration expiresIn = const Duration(minutes: 10),
}) =>
    RemoteSession(
      id: 'session-1',
      familyId: 'family-1',
      deviceId: 'device-1',
      parentUserId: 'parent-1',
      childUserId: 'child-1',
      kind: SessionKind.video,
      status: status,
      requestedAt: DateTime.now().subtract(const Duration(minutes: 2)),
      expiresAt: DateTime.now().add(expiresIn),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _MockRemoteSessionRepository repository;
  late RemoteSessionController controller;

  setUpAll(() {
    registerFallbackValue(SignalKind.offer);
    registerFallbackValue(<String, dynamic>{});
  });

  setUp(() {
    repository = _MockRemoteSessionRepository();
    when(() => repository.watchSession('session-1'))
        .thenAnswer((_) => const Stream<RemoteSession>.empty());
    when(() => repository.watchSignals('session-1'))
        .thenAnswer((_) => const Stream<List<WebRtcSignal>>.empty());
    when(() => repository.fetchIceConfig('session-1')).thenAnswer(
      (_) async => const IceConfig(
        iceServers: [
          IceServerConfig(urls: ['stun:stun.l.google.com:19302']),
        ],
      ),
    );
    when(
      () => repository.end(
        sessionId: any(named: 'sessionId'),
        reason: any(named: 'reason'),
      ),
    ).thenAnswer((_) async {});
    controller = RemoteSessionController(
      remoteSessionRepository: repository,
      session: SessionService(),
      deviceAdmin: _FakeDeviceAdminService(),
      sessionId: 'session-1',
      role: 'child',
    );
  });

  tearDown(() => controller.onClose());

  test('child cannot start media on un-migrated requested session (OD-AV-02.19-01)', () async {
    when(() => repository.fetchById('session-1'))
        .thenAnswer((_) async => _session());

    await controller.load();
    expect(controller.canJoin, isFalse);

    await controller.join();

    expect(controller.actionError.value?.code, 'consent_required');
    expect(
      controller.actionError.value?.message,
      contains('Persistent consent'),
    );
    expect(controller.hasActivePeer.value, isFalse);
    verifyNever(() => repository.fetchIceConfig('session-1'));
    verifyNever(
      () => repository.sendSignal(
        sessionId: any(named: 'sessionId'),
        kind: any(named: 'kind'),
        payload: any(named: 'payload'),
      ),
    );
  });

  test('legacy respond() fails closed and never mutates server state', () async {
    when(() => repository.fetchById('session-1'))
        .thenAnswer((_) async => _session());

    await controller.load();
    final result = await controller.respond(accept: true);

    expect(result, isFalse);
    expect(controller.actionError.value?.code, 'unsupported');
    verifyNever(
      () => repository.respond(
        sessionId: any(named: 'sessionId'),
        accept: any(named: 'accept'),
      ),
    );
  });

  test('accepted session past 2-minute fallback window times out locally',
      () async {
    when(() => repository.fetchById('session-1')).thenAnswer(
      (_) async => RemoteSession(
        id: 'session-1',
        familyId: 'family-1',
        deviceId: 'device-1',
        parentUserId: 'parent-1',
        childUserId: 'child-1',
        kind: SessionKind.video,
        status: RemoteSessionStatus.accepted,
        requestedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        acceptedAt: DateTime.now().subtract(const Duration(minutes: 3)),
      ),
    );

    await controller.load();

    expect(controller.isAcceptedTimedOut, isTrue);
    expect(controller.canJoin, isFalse);
    expect(controller.statusLabel, 'Timed out');

    await controller.join();

    expect(controller.actionError.value?.code, 'session_timed_out');
    verifyNever(() => repository.end(sessionId: any(named: 'sessionId')));
    verifyNever(() => repository.fetchIceConfig('session-1'));
  });

  test('withdrawConsent stops local capture and requests childStopSharing without revival',
      () async {
    final active = _session(status: RemoteSessionStatus.active);
    final ended = RemoteSession(
      id: 'session-1',
      familyId: 'family-1',
      deviceId: 'device-1',
      parentUserId: 'parent-1',
      childUserId: 'child-1',
      kind: SessionKind.video,
      status: RemoteSessionStatus.ended,
      requestedAt: active.requestedAt,
      endedAt: DateTime.now(),
      endedReason: 'child_stopped',
    );
    when(() => repository.fetchById('session-1'))
        .thenAnswer((_) async => active);
    when(() => repository.childStopSharing(sessionId: 'session-1'))
        .thenAnswer((_) async => ended);

    await controller.load();
    final stopped = await controller.withdrawConsent();

    expect(stopped, isTrue);
    expect(controller.session.value?.status, RemoteSessionStatus.ended);
    expect(controller.canJoin, isFalse);
    verify(() => repository.childStopSharing(sessionId: 'session-1')).called(1);

    await controller.join();
    expect(controller.actionError.value?.code, 'session_terminal');
  });

  test('withdrawConsent fails closed when childStopSharing server call fails',
      () async {
    when(() => repository.fetchById('session-1'))
        .thenAnswer((_) async => _session(status: RemoteSessionStatus.active));
    when(() => repository.childStopSharing(sessionId: 'session-1'))
        .thenThrow(const AppException('network_error', 'Offline'));

    await controller.load();
    final stopped = await controller.withdrawConsent();

    expect(stopped, isFalse);
    expect(controller.endError, contains('Offline'));
    // Still refuses revival after local Stop even while server confirmation failed.
    expect(controller.canJoin, isFalse);
  });
}
