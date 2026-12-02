import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/child/controllers/child_requests_controller.dart';

import '../auth/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MockPairingRepository pairing;
  late ConnectivityService connectivity;
  late ChildRequestsController controller;

  setUpAll(registerRepositoryFallbacks);

  setUp(() {
    Get.testMode = true;
    pairing = MockPairingRepository();
    connectivity = ConnectivityService();
    controller = ChildRequestsController(
      pairingRepository: pairing,
      connectivity: connectivity,
    );
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => const <PairingRequest>[]);
  });

  tearDown(() {
    controller.onClose();
    Get.reset();
  });

  test('shows only open pairing requests', () async {
    final pending = testPairingRequest(childUserId: 'child-1');
    final expired = testPairingRequest(
      id: 'request-2',
      childUserId: 'child-1',
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
    );
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => [pending, expired]);

    await controller.load();

    expect(controller.error.value, isNull);
    expect(controller.pairingRequests.map((request) => request.id), ['request-1']);
    expect(controller.pendingCount, 1);
    expect(controller.lastLoadedAt.value, isNotNull);
  });

  test('declining a pairing request never links the family', () async {
    final pending = testPairingRequest(childUserId: 'child-1');
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => [pending]);
    when(() => pairing.respond(requestId: pending.id, approve: false))
        .thenAnswer((_) async {});

    await controller.load();
    final result = await controller.declinePairing(pending);

    expect(result, isTrue);
    expect(controller.actionError.value, isNull);
    expect(controller.actionMessage.value, contains('declined'));
    verify(() => pairing.respond(requestId: pending.id, approve: false))
        .called(1);
  });

  test('approving a pairing request confirms family linking', () async {
    final pending = testPairingRequest(childUserId: 'child-1');
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => [pending]);
    when(() => pairing.respond(requestId: pending.id, approve: true))
        .thenAnswer((_) async {});

    await controller.load();
    final result = await controller.approvePairing(pending);

    expect(result, isTrue);
    expect(controller.actionError.value, isNull);
    verify(() => pairing.respond(requestId: pending.id, approve: true))
        .called(1);
  });

  test('offline actions fail loudly and send nothing to the server', () async {
    final pending = testPairingRequest(childUserId: 'child-1');
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => [pending]);

    await controller.load();
    connectivity.isOnline.value = false;

    final result = await controller.declinePairing(pending);

    expect(result, isFalse);
    expect(controller.actionError.value?.code, 'network_error');
    verifyNever(
      () => pairing.respond(
        requestId: any(named: 'requestId'),
        approve: any(named: 'approve'),
      ),
    );
  });

  test('refuses an expired pairing request cleanly', () async {
    final expired = testPairingRequest(
      id: 'request-2',
      childUserId: 'child-1',
      expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
    );

    final result = await controller.approvePairing(expired);

    expect(result, isFalse);
    expect(controller.actionError.value?.code, 'validation_error');
    verifyNever(
      () => pairing.respond(
        requestId: any(named: 'requestId'),
        approve: any(named: 'approve'),
      ),
    );
  });

  test('surfaces pairing load failures on initial load', () async {
    when(() => pairing.fetchPendingForChild())
        .thenThrow(Exception('pairing unavailable'));

    await controller.load();

    expect(controller.error.value, isNotNull);
    expect(controller.pairingRequests, isEmpty);
  });
}
