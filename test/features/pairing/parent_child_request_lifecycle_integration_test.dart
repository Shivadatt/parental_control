import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/child/child_requests_page.dart';
import 'package:parent_control/features/child/controllers/child_requests_controller.dart';
import 'package:parent_control/features/pairing/controllers/pairing_redeem_controller.dart';
import 'package:parent_control/features/pairing/controllers/pairing_requests_controller.dart';
import 'package:parent_control/features/pairing/pairing_redeem_page.dart';
import 'package:parent_control/features/pairing/pairing_requests_page.dart';

/// Disposable in-memory fake [PairingRepository] shared by Parent and Child
/// controllers/pages in the same test so both sides observe the exact same
/// underlying [PairingRequest] record, ID, and status transitions.
class _SharedInMemoryPairingRepository implements PairingRepository {
  final Map<String, PairingRequest> _requests = <String, PairingRequest>{};
  int _seq = 0;

  Completer<PairingRequest>? pendingRedeemCompleter;
  AppException? nextRedeemError;
  AppException? nextFetchError;
  AppException? nextRespondError;
  int redeemCalls = 0;

  PairingRequest? byId(String id) => _requests[id];

  void seed(PairingRequest request) {
    _requests[request.id] = request;
  }

  @override
  Future<PairingRequest> inviteChild({
    required String childId,
    required String familyId,
  }) =>
      _submit(familyId: familyId);

  @override
  Future<PairingRequest> redeemLinkingCode({
    required String code,
    required String familyId,
  }) =>
      _submit(familyId: familyId);

  Future<PairingRequest> _submit({required String familyId}) async {
    redeemCalls += 1;
    if (pendingRedeemCompleter != null) {
      return pendingRedeemCompleter!.future;
    }
    if (nextRedeemError != null) {
      final err = nextRedeemError!;
      nextRedeemError = null;
      throw err;
    }
    final id = 'req-${++_seq}';
    final created = PairingRequest(
      id: id,
      tokenId: 'tok-$_seq',
      familyId: familyId,
      familyName: 'HAVEN QA Fixture Family',
      parentUserId: 'parent-1',
      parentDisplayName: 'ParentOne',
      childUserId: 'child-1',
      childDisplayName: 'ChildOne',
      status: PairingRequestStatus.pendingChild,
      createdAt: DateTime(2026, 12, 8, 17, 30),
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
    _requests[id] = created;
    return created;
  }

  @override
  Future<List<PairingRequest>> fetchForFamily(String familyId) async {
    if (nextFetchError != null) {
      final err = nextFetchError!;
      nextFetchError = null;
      throw err;
    }
    return _requests.values
        .where((r) => r.familyId == familyId)
        .toList(growable: false);
  }

  @override
  Future<List<PairingRequest>> fetchPendingForChild() async {
    if (nextFetchError != null) {
      final err = nextFetchError!;
      nextFetchError = null;
      throw err;
    }
    return _requests.values.toList(growable: false);
  }

  @override
  Future<void> respond({
    required String requestId,
    required bool approve,
  }) async {
    if (nextRespondError != null) {
      final err = nextRespondError!;
      nextRespondError = null;
      throw err;
    }
    final existing = _requests[requestId]!;
    final updated = PairingRequest(
      id: existing.id,
      tokenId: existing.tokenId,
      familyId: existing.familyId,
      familyName: existing.familyName,
      parentUserId: existing.parentUserId,
      parentDisplayName: existing.parentDisplayName,
      childUserId: existing.childUserId,
      childDisplayName: existing.childDisplayName,
      status: approve
          ? PairingRequestStatus.approved
          : PairingRequestStatus.rejected,
      createdAt: existing.createdAt,
      expiresAt: existing.expiresAt,
      respondedAt: DateTime(2026, 12, 8, 17, 31),
    );
    _requests[requestId] = updated;
  }

  @override
  Future<void> cancel(String requestId) async {
    final existing = _requests[requestId]!;
    _requests[requestId] = PairingRequest(
      id: existing.id,
      tokenId: existing.tokenId,
      familyId: existing.familyId,
      familyName: existing.familyName,
      parentUserId: existing.parentUserId,
      parentDisplayName: existing.parentDisplayName,
      childUserId: existing.childUserId,
      childDisplayName: existing.childDisplayName,
      status: PairingRequestStatus.cancelled,
      createdAt: existing.createdAt,
      expiresAt: existing.expiresAt,
      respondedAt: DateTime(2026, 12, 8, 17, 32),
    );
  }

  @override
  Future<ChildContactId> fetchChildContactId() => throw UnimplementedError();

  @override
  Future<PairingCode> createLinkingCode() => throw UnimplementedError();

  @override
  Future<void> unlink({
    required String familyId,
    required String childUserId,
  }) =>
      throw UnimplementedError();
}

void main() {
  late _SharedInMemoryPairingRepository repo;
  late ConnectivityService connectivity;

  setUp(() {
    Get.testMode = true;
    repo = _SharedInMemoryPairingRepository();
    connectivity = ConnectivityService();
    connectivity.isOnline.value = true;
  });

  tearDown(Get.reset);

  test(
      'Parent submit, duplicate-submit guard, failure/retry, Child approve & Parent refresh observe same request ID and status',
      () async {
    final redeemCtrl = PairingRedeemController(
      pairingRepository: repo,
      connectivity: connectivity,
      statusPollInterval: null,
    );
    redeemCtrl.start('fam-1');

    // 1. Failure + retry.
    repo.nextRedeemError = AppException.network();
    expect(await redeemCtrl.redeem('PC-7K4M-2QRX'), isFalse);
    expect(redeemCtrl.error.value?.code, AppErrorCodes.network);
    expect(redeemCtrl.hasRequest, isFalse);

    // 2. Duplicate-submit prevention while in-flight.
    final completer = Completer<PairingRequest>();
    repo.pendingRedeemCompleter = completer;
    final firstFuture = redeemCtrl.redeem('PC-7K4M-2QRX');
    expect(redeemCtrl.isRedeeming.value, isTrue);
    expect(await redeemCtrl.redeem('PC-7K4M-2QRX'), isFalse);
    expect(repo.redeemCalls, 2); // 1 failed + 1 in-flight, duplicate skipped.

    final created = PairingRequest(
      id: 'req-sync-1',
      tokenId: 'tok-1',
      familyId: 'fam-1',
      familyName: 'HAVEN QA Fixture Family',
      parentUserId: 'parent-1',
      parentDisplayName: 'ParentOne',
      childUserId: 'child-1',
      childDisplayName: 'ChildOne',
      status: PairingRequestStatus.pendingChild,
      createdAt: DateTime(2026, 12, 8, 17, 30),
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
    repo.seed(created);
    repo.pendingRedeemCompleter = null;
    completer.complete(created);

    expect(await firstFuture, isTrue);
    expect(redeemCtrl.isRedeeming.value, isFalse);
    expect(redeemCtrl.request.value?.id, 'req-sync-1');
    expect(redeemCtrl.request.value?.status, PairingRequestStatus.pendingChild);
    redeemCtrl.onClose();

    // 3. Parent & Child both observe the exact same pending record.
    final parentRequests = PairingRequestsController(
      pairingRepository: repo,
      connectivity: connectivity,
    );
    await parentRequests.start('fam-1');
    expect(parentRequests.requests.single.id, 'req-sync-1');
    expect(
      parentRequests.requests.single.status,
      PairingRequestStatus.pendingChild,
    );

    final childRequests = ChildRequestsController(
      pairingRepository: repo,
      connectivity: connectivity,
    );
    await childRequests.load();
    expect(childRequests.pairingRequests.single.id, 'req-sync-1');
    expect(
      childRequests.pairingRequests.single.status,
      PairingRequestStatus.pendingChild,
    );

    // 4. Child approves -> Parent refresh observes Approved on same ID.
    expect(await childRequests.approvePairing(created), isTrue);
    expect(repo.byId('req-sync-1')?.status, PairingRequestStatus.approved);

    await parentRequests.refresh();
    expect(parentRequests.requests.single.id, 'req-sync-1');
    expect(
      parentRequests.requests.single.status,
      PairingRequestStatus.approved,
    );
    expect(parentRequests.requests.single.status.label, 'Approved');

    parentRequests.onClose();
    childRequests.onClose();
  });

  test(
      'Child decline, Parent cancel, expired/stale guard, network error & malformed JSON recovery',
      () async {
    final childRequests = ChildRequestsController(
      pairingRepository: repo,
      connectivity: connectivity,
    );
    final parentRequests = PairingRequestsController(
      pairingRepository: repo,
      connectivity: connectivity,
    );

    // Empty initial state.
    await childRequests.load();
    expect(childRequests.pairingRequests, isEmpty);
    expect(childRequests.isLoading.value, isFalse);

    // Seed pending -> Child declines -> Parent sees Declined.
    final reqDecline = PairingRequest(
      id: 'req-decline',
      tokenId: 'tok-d',
      familyId: 'fam-1',
      familyName: 'HAVEN QA Fixture Family',
      parentUserId: 'parent-1',
      parentDisplayName: 'ParentOne',
      childUserId: 'child-1',
      childDisplayName: 'ChildOne',
      status: PairingRequestStatus.pendingChild,
      createdAt: DateTime(2026, 12, 8, 17, 30),
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
    repo.seed(reqDecline);
    await childRequests.load();
    expect(await childRequests.declinePairing(reqDecline), isTrue);
    expect(childRequests.pairingRequests, isEmpty);

    await parentRequests.start('fam-1');
    expect(parentRequests.requests.single.id, 'req-decline');
    expect(
      parentRequests.requests.single.status,
      PairingRequestStatus.rejected,
    );
    expect(parentRequests.requests.single.status.label, 'Declined');

    // Seed pending -> Parent cancels -> Child refresh removes it.
    final reqCancel = PairingRequest(
      id: 'req-cancel',
      tokenId: 'tok-c',
      familyId: 'fam-1',
      familyName: 'HAVEN QA Fixture Family',
      parentUserId: 'parent-1',
      parentDisplayName: 'ParentOne',
      childUserId: 'child-1',
      childDisplayName: 'ChildOne',
      status: PairingRequestStatus.pendingChild,
      createdAt: DateTime(2026, 12, 8, 17, 35),
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
    repo.seed(reqCancel);
    await parentRequests.refresh();
    expect(await parentRequests.cancel(reqCancel), isTrue);
    expect(repo.byId('req-cancel')?.status, PairingRequestStatus.cancelled);
    await childRequests.refresh();
    expect(childRequests.pairingRequests, isEmpty);

    // Stale/expired request cannot be approved or cancelled.
    final expiredReq = PairingRequest(
      id: 'req-expired',
      tokenId: 'tok-e',
      familyId: 'fam-1',
      familyName: 'HAVEN QA Fixture Family',
      parentUserId: 'parent-1',
      parentDisplayName: 'ParentOne',
      childUserId: 'child-1',
      childDisplayName: 'ChildOne',
      status: PairingRequestStatus.pendingChild,
      createdAt: DateTime(2026, 12, 7, 10, 0),
      expiresAt: DateTime(2026, 12, 7, 11, 0),
    );
    expect(expiredReq.isExpired, isTrue);
    expect(expiredReq.isPending, isFalse);
    expect(await childRequests.approvePairing(expiredReq), isFalse);
    expect(childRequests.actionError.value?.code, AppErrorCodes.validation);
    expect(await parentRequests.cancel(expiredReq), isFalse);
    expect(parentRequests.actionError.value?.code, AppErrorCodes.validation);

    // Network failure on refresh settles loading & allows retry.
    repo.nextFetchError = AppException.network();
    await parentRequests.refresh();
    expect(parentRequests.isRefreshing.value, isFalse);
    expect(parentRequests.actionError.value?.code, AppErrorCodes.network);

    // Malformed JSON defaults safely without throwing.
    final malformed = PairingRequest.fromJson(const <String, dynamic>{
      'id': 123,
      'status': 'unexpected_wire_value',
    });
    expect(malformed.familyName, 'Family');
    expect(malformed.status, PairingRequestStatus.pendingChild);

    childRequests.onClose();
    parentRequests.onClose();
  });

  testWidgets(
      'Parent PairingRequestsPage and ChildRequestsPage render shared pending request consistently and clear stale state on navigate back',
      (tester) async {
    final sharedReq = PairingRequest(
      id: 'req-ui-1',
      tokenId: 'tok-ui',
      familyId: 'fam-1',
      familyName: 'HAVEN QA Fixture Family',
      parentUserId: 'parent-1',
      parentDisplayName: 'ParentOne',
      childUserId: 'child-1',
      childDisplayName: 'ChildOne',
      status: PairingRequestStatus.pendingChild,
      createdAt: DateTime(2026, 12, 8, 17, 30),
      expiresAt: DateTime.now().add(const Duration(hours: 24)),
    );
    repo.seed(sharedReq);

    final parentCtrl = PairingRequestsController(
      pairingRepository: repo,
      connectivity: connectivity,
    );
    final childCtrl = ChildRequestsController(
      pairingRepository: repo,
      connectivity: connectivity,
    );
    Get.put<ConnectivityService>(connectivity);
    Get.put<PairingRequestsController>(parentCtrl);
    Get.put<ChildRequestsController>(childCtrl);

    await tester.pumpWidget(
      GetMaterialApp(
        initialRoute: AppRoutes.pairingRequests,
        getPages: [
          GetPage(
            name: AppRoutes.pairingRequests,
            page: () => const PairingRequestsPage(),
          ),
          GetPage(
            name: AppRoutes.childRequests,
            page: () => const ChildRequestsPage(),
          ),
          GetPage(
            name: AppRoutes.pairingRedeem,
            page: () => const PairingRedeemPage(),
          ),
        ],
      ),
    );
    await parentCtrl.start('fam-1');
    await tester.pumpAndSettle();

    expect(find.text('Waiting for child approval'), findsWidgets);
    expect(find.text('HAVEN QA Fixture Family'), findsOneWidget);

    // Switch to ChildRequestsPage and verify the same pending family request.
    Get.toNamed(AppRoutes.childRequests);
    await childCtrl.load();
    await tester.pumpAndSettle();

    expect(find.text('HAVEN QA Fixture Family'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);

    // Navigate back to Parent PairingRequestsPage cleanly without stale errors.
    Get.back();
    await tester.pumpAndSettle();
    expect(parentCtrl.error.value, isNull);
    expect(find.text('Waiting for child approval'), findsWidgets);

    parentCtrl.onClose();
    childCtrl.onClose();
  });
}
