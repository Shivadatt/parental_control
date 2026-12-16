import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/family/controllers/family_controller.dart';
import 'package:parent_control/features/family/family_page.dart';

class _MockFamilyRepository extends Mock implements FamilyRepository {}

class _MockPairingRepository extends Mock implements PairingRepository {}

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _FakeConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;

  @override
  Future<ConnectivityService> init() async => this;
}

Family _family({
  String id = 'fam-100',
  String name = 'QA Household',
  String ownerId = 'u-parent',
}) {
  return Family(
    id: id,
    name: name,
    ownerId: ownerId,
    settings: const FamilySettings(locationRetentionDays: 30, usageRetentionDays: 30),
    createdAt: DateTime.utc(2026, 12, 14),
  );
}

List<FamilyMember> _members() {
  return [
    FamilyMember(
      id: 'mem-parent',
      familyId: 'fam-100',
      userId: 'u-parent',
      role: FamilyMemberRole.parent,
      status: FamilyMemberStatus.active,
      displayName: 'Parent One',
      joinedAt: DateTime.utc(2026, 12, 14),
    ),
    FamilyMember(
      id: 'mem-child',
      familyId: 'fam-100',
      userId: 'u-child',
      role: FamilyMemberRole.child,
      status: FamilyMemberStatus.active,
      displayName: 'Child One',
      joinedAt: DateTime.utc(2026, 12, 14),
    ),
  ];
}

Device _device({
  required DateTime lastSeenAt,
  String displayName = 'Pixel Kid',
}) {
  return Device(
    id: 'dev-1',
    familyId: 'fam-100',
    childUserId: 'u-child',
    displayName: displayName,
    status: DeviceStatus.active,
    lastSeenAt: lastSeenAt,
    batteryLevel: 85,
    isCharging: false,
    enforcementMode: 'device_owner',
  );
}

void main() {
  late _MockFamilyRepository familyRepo;
  late _MockPairingRepository pairingRepo;
  late _MockDeviceRepository deviceRepo;
  late _FakeConnectivityService connectivity;
  late SessionService session;
  late FamilyController controller;

  setUp(() {
    Get.testMode = true;
    familyRepo = _MockFamilyRepository();
    pairingRepo = _MockPairingRepository();
    deviceRepo = _MockDeviceRepository();
    connectivity = _FakeConnectivityService();
    session = SessionService();
    session.userId.value = 'u-parent';

    controller = FamilyController(
      familyRepository: familyRepo,
      pairingRepository: pairingRepo,
      deviceRepository: deviceRepo,
      session: session,
      connectivity: connectivity,
    );

    Get.put<ConnectivityService>(connectivity);
    Get.put<SessionService>(session);
    Get.put<FamilyController>(controller, permanent: true);
  });

  tearDown(() {
    Get.reset();
  });

  Widget buildApp() {
    return GetMaterialApp(
      initialRoute: '/home',
      getPages: [
        GetPage(
          name: '/home',
          page: () => const Scaffold(body: Text('HomePlaceholder')),
        ),
        GetPage(
          name: AppRoutes.family,
          page: () => const FamilyPage(),
        ),
        GetPage(
          name: AppRoutes.auditLogs,
          page: () => const Scaffold(body: Text('AuditLogsPlaceholder')),
        ),
      ],
    );
  }

  group('BUG-FN04-02: FamilyPage route re-entry & stale state', () {
    testWidgets(
      'Route re-entry triggers refresh and replaces stale Offline device state',
      (tester) async {
        final staleTime = DateTime.now().subtract(const Duration(hours: 2));
        final freshTime = DateTime.now().subtract(const Duration(minutes: 1));
        var deviceFetchCount = 0;
        final refreshDevicesCompleter = Completer<List<Device>>();

        when(() => familyRepo.fetchFamily('fam-100'))
            .thenAnswer((_) async => _family());
        when(() => familyRepo.fetchMembers('fam-100'))
            .thenAnswer((_) async => _members());
        when(() => pairingRepo.fetchForFamily('fam-100'))
            .thenAnswer((_) async => <PairingRequest>[]);
        when(() => deviceRepo.fetchDevices('fam-100')).thenAnswer((_) {
          deviceFetchCount++;
          if (deviceFetchCount == 1) {
            return Future.value([_device(lastSeenAt: staleTime)]);
          }
          return refreshDevicesCompleter.future;
        });

        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();
        unawaited(
          Get.toNamed(AppRoutes.family, arguments: {'familyId': 'fam-100'}),
        );
        await tester.pumpAndSettle();

        expect(deviceFetchCount, 1);
        expect(find.text('Pixel Kid'), findsOneWidget);
        expect(find.text('Offline'), findsOneWidget);

        // Navigate away to AuditLogsPage.
        unawaited(Get.toNamed(AppRoutes.auditLogs));
        await tester.pumpAndSettle();
        expect(find.text('AuditLogsPlaceholder'), findsOneWidget);

        // Return to FamilyPage: route re-entry should trigger a refresh.
        Get.back<void>();
        await tester.pump();
        await tester.pump();

        expect(deviceFetchCount, 2);
        // Cached view is preserved while refreshing (no blanking or loading state).
        expect(find.text('QA Household'), findsWidgets);
        expect(find.text('Pixel Kid'), findsOneWidget);

        // Complete the refresh with fresh online heartbeat.
        refreshDevicesCompleter.complete([_device(lastSeenAt: freshTime)]);
        await tester.pumpAndSettle();

        expect(find.text('Offline'), findsNothing);
        expect(find.text('Online'), findsOneWidget);
      },
    );

    testWidgets(
      'App lifecycle resume refreshes only when FamilyPage is current route',
      (tester) async {
        final staleTime = DateTime.now().subtract(const Duration(hours: 2));
        final freshTime = DateTime.now().subtract(const Duration(minutes: 1));
        var deviceFetchCount = 0;

        when(() => familyRepo.fetchFamily('fam-100'))
            .thenAnswer((_) async => _family());
        when(() => familyRepo.fetchMembers('fam-100'))
            .thenAnswer((_) async => _members());
        when(() => pairingRepo.fetchForFamily('fam-100'))
            .thenAnswer((_) async => <PairingRequest>[]);
        when(() => deviceRepo.fetchDevices('fam-100')).thenAnswer((_) async {
          deviceFetchCount++;
          return [
            _device(lastSeenAt: deviceFetchCount == 1 ? staleTime : freshTime),
          ];
        });

        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();
        unawaited(
          Get.toNamed(AppRoutes.family, arguments: {'familyId': 'fam-100'}),
        );
        await tester.pumpAndSettle();

        expect(deviceFetchCount, 1);
        expect(find.text('Offline'), findsOneWidget);

        // Background and resume while FamilyPage is current.
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(deviceFetchCount, 2);
        expect(find.text('Online'), findsOneWidget);

        // Navigate away; lifecycle resume while covered should NOT refresh FamilyPage.
        unawaited(Get.toNamed(AppRoutes.auditLogs));
        await tester.pumpAndSettle();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(deviceFetchCount, 2);
      },
    );

    testWidgets(
      'Failed refresh preserves last known good state and clears stale error on recovery',
      (tester) async {
        final goodTime = DateTime.now().subtract(const Duration(minutes: 2));
        var familyFetchCount = 0;
        var deviceFetchCount = 0;

        when(() => familyRepo.fetchFamily('fam-100')).thenAnswer((_) async {
          familyFetchCount++;
          if (familyFetchCount == 2) {
            throw AppException.network();
          }
          return _family();
        });
        when(() => familyRepo.fetchMembers('fam-100'))
            .thenAnswer((_) async => _members());
        when(() => pairingRepo.fetchForFamily('fam-100'))
            .thenAnswer((_) async => <PairingRequest>[]);
        when(() => deviceRepo.fetchDevices('fam-100')).thenAnswer((_) async {
          deviceFetchCount++;
          if (deviceFetchCount == 2) {
            throw const AppException(
              AppErrorCodes.network,
              'Device query timed out',
            );
          }
          return [_device(lastSeenAt: goodTime)];
        });

        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();
        unawaited(
          Get.toNamed(AppRoutes.family, arguments: {'familyId': 'fam-100'}),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pixel Kid'), findsOneWidget);
        expect(find.text('Online'), findsOneWidget);

        // 1) Family fetch fails on refresh -> preserves family, members, devices.
        await controller.refresh();
        await tester.pumpAndSettle();

        expect(find.text('Action not confirmed'), findsOneWidget);
        expect(find.text('Pixel Kid'), findsOneWidget);
        expect(find.text('Online'), findsOneWidget);

        // 2) Family fetch succeeds, device fetch fails -> clears actionError,
        //    preserves last known good devices, and shows warning banner.
        await controller.refresh();
        await tester.pumpAndSettle();

        expect(find.text('Action not confirmed'), findsNothing);
        expect(find.text('Device status incomplete'), findsOneWidget);
        expect(find.text('Pixel Kid'), findsOneWidget);
        expect(find.text('Online'), findsOneWidget);
      },
    );

    test(
      'No duplicate simultaneous or queued refresh for same family',
      () async {
        final familyCompleter = Completer<Family?>();
        var familyFetchCount = 0;

        when(() => familyRepo.fetchFamily('fam-100')).thenAnswer((_) {
          familyFetchCount++;
          if (familyFetchCount == 1) {
            return Future.value(_family());
          }
          return familyCompleter.future;
        });
        when(() => familyRepo.fetchMembers('fam-100'))
            .thenAnswer((_) async => _members());
        when(() => pairingRepo.fetchForFamily('fam-100'))
            .thenAnswer((_) async => <PairingRequest>[]);
        when(() => deviceRepo.fetchDevices('fam-100')).thenAnswer(
          (_) async => [
            _device(lastSeenAt: DateTime.now().subtract(const Duration(minutes: 1))),
          ],
        );

        await controller.start('fam-100');
        expect(familyFetchCount, 1);

        // Trigger multiple concurrent refreshes while one is in flight.
        final r1 = controller.refresh();
        final r2 = controller.refresh();
        final r3 = controller.start('fam-100');

        expect(controller.isRefreshing.value, isTrue);
        expect(familyFetchCount, 2);

        familyCompleter.complete(_family());
        await Future.wait([r1, r2, r3]);

        // Must not fire a duplicate follow-up request after completion.
        expect(familyFetchCount, 2);
        expect(controller.isRefreshing.value, isFalse);
      },
    );

    test(
      'FN05-59/60: Delayed load completing after sign-out or account switch does not commit stale family',
      () async {
        final familyCompleter = Completer<Family?>();
        when(() => familyRepo.fetchFamily('fam-100'))
            .thenAnswer((_) => familyCompleter.future);

        final loadFuture = controller.start('fam-100');
        expect(controller.isLoading.value, isTrue);

        // Simulate sign-out mid-flight.
        session.clear();
        familyCompleter.complete(_family(id: 'fam-100', name: 'Old Family'));
        await loadFuture;

        expect(controller.family.value, isNull);
        expect(session.activeFamily.value, isNull);
        expect(controller.members, isEmpty);

        // Simulate switching to a new account mid-flight.
        final secondCompleter = Completer<Family?>();
        when(() => familyRepo.fetchFamily('fam-100'))
            .thenAnswer((_) => secondCompleter.future);
        session.userId.value = 'u-parent';
        final switchFuture = controller.start('fam-100');
        session.userId.value = 'u-other-parent';
        secondCompleter.complete(_family(id: 'fam-100', name: 'Wrong Account'));
        await switchFuture;

        expect(controller.family.value, isNull);
        expect(session.activeFamily.value, isNull);
      },
    );

    testWidgets(
      'FN05-49: Partial initial failure shows error state and pairing auxError hides misleading empty text',
      (tester) async {
        when(() => familyRepo.fetchFamily('fam-100'))
            .thenAnswer((_) async => _family());
        when(() => familyRepo.fetchMembers('fam-100'))
            .thenThrow(AppException.network());

        await tester.pumpWidget(buildApp());
        await tester.pumpAndSettle();
        unawaited(
          Get.toNamed(AppRoutes.family, arguments: {'familyId': 'fam-100'}),
        );
        await tester.pumpAndSettle();

        expect(controller.family.value, isNull);
        expect(controller.error.value, isNotNull);
        expect(find.text('No children linked yet'), findsNothing);

        // Now family + members succeed, but pairingRequests fails.
        when(() => familyRepo.fetchMembers('fam-100'))
            .thenAnswer((_) async => _members());
        when(() => deviceRepo.fetchDevices('fam-100')).thenAnswer(
          (_) async => [
            _device(lastSeenAt: DateTime.now().subtract(const Duration(minutes: 1))),
          ],
        );
        when(() => pairingRepo.fetchForFamily('fam-100')).thenThrow(
          const AppException(
            AppErrorCodes.network,
            'Pairing service unavailable',
          ),
        );

        await controller.refresh();
        await tester.pumpAndSettle();

        expect(find.text('Pairing requests not loaded'), findsOneWidget);
        expect(
          find.text('No pairing request is waiting for a child to approve.'),
          findsNothing,
        );
      },
    );
  });
}
