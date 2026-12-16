import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/dashboard/dashboard_controller.dart';
import 'package:parent_control/features/dashboard/parent_dashboard_tab.dart';
import 'package:parent_control/features/devices/devices_controller.dart';

class _MockDeviceRepository extends Mock implements DeviceRepository {}

class _MockFamilyRepository extends Mock implements FamilyRepository {}

class _MockPolicyRepository extends Mock implements PolicyRepository {}

class _FakeConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;
}

Family _family({String id = 'fam-1', String name = 'Test Family'}) => Family(
      id: id,
      name: name,
      ownerId: 'user-a',
      settings: const FamilySettings(),
      createdAt: DateTime(2026, 1, 1),
    );

FamilyMember _childMember({
  String id = 'mem-1',
  String familyId = 'fam-1',
  String userId = 'child-1',
  String name = 'Ayaan',
}) =>
    FamilyMember(
      id: id,
      familyId: familyId,
      userId: userId,
      role: FamilyMemberRole.child,
      status: FamilyMemberStatus.active,
      displayName: name,
    );

Device _device({
  String id = 'dev-1',
  String familyId = 'fam-1',
  String childUserId = 'child-1',
  String name = 'Pixel 7',
}) =>
    Device(
      id: id,
      familyId: familyId,
      childUserId: childUserId,
      displayName: name,
      status: DeviceStatus.active,
      lastSeenAt: DateTime.now(),
    );

void main() {
  late _MockDeviceRepository deviceRepo;
  late _MockFamilyRepository familyRepo;
  late _MockPolicyRepository policyRepo;
  late SessionService session;
  late _FakeConnectivityService connectivity;

  setUp(() {
    Get.testMode = true;
    Get.reset();
    deviceRepo = _MockDeviceRepository();
    familyRepo = _MockFamilyRepository();
    policyRepo = _MockPolicyRepository();
    session = SessionService();
    session.setAuthenticated(
      id: 'user-a',
      address: 'parent@example.com',
      verified: true,
    );
    connectivity = _FakeConnectivityService();

    when(() => policyRepo.fetchLatestPolicy(any()))
        .thenAnswer((_) async => null);
  });

  tearDown(() {
    Get.reset();
  });

  DashboardController createDashboardController({
    Duration? refreshInterval = const Duration(seconds: 60),
  }) {
    return DashboardController(
      deviceRepository: deviceRepo,
      familyRepository: familyRepo,
      policyRepository: policyRepo,
      session: session,
      connectivity: connectivity,
      refreshInterval: refreshInterval,
    );
  }

  DevicesController createDevicesController({
    Duration? refreshInterval = const Duration(seconds: 60),
  }) {
    return DevicesController(
      deviceRepository: deviceRepo,
      familyRepository: familyRepo,
      session: session,
      connectivity: connectivity,
      refreshInterval: refreshInterval,
    );
  }

  group('RISK-FN04-03: Background refresh loading indicator', () {
    testWidgets('periodic background refresh does not set isLoading',
        (tester) async {
      final fam = _family();
      when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
      when(() => familyRepo.fetchMembers(fam.id))
          .thenAnswer((_) async => [_childMember()]);
      when(() => deviceRepo.fetchDevices(fam.id))
          .thenAnswer((_) async => [_device()]);

      final controller = createDashboardController();
      final loadingStates = <bool>[];
      final worker = ever<bool>(controller.isLoading, loadingStates.add);

      controller.onInit();
      await tester.pump();

      expect(controller.isLoading.value, isFalse);
      expect(loadingStates, equals([true, false]));

      // Advance 60s for periodic background refresh.
      loadingStates.clear();
      final refreshCompleter = Completer<List<Device>>();
      when(() => deviceRepo.fetchDevices(fam.id))
          .thenAnswer((_) => refreshCompleter.future);

      await tester.pump(const Duration(seconds: 60));

      // While background refresh is in flight, isLoading remains false.
      expect(controller.isLoading.value, isFalse);
      expect(controller.isRefreshing.value, isTrue);
      expect(loadingStates, isEmpty);

      refreshCompleter.complete([_device()]);
      await tester.pump();

      expect(controller.isLoading.value, isFalse);
      expect(controller.isRefreshing.value, isFalse);
      expect(loadingStates, isEmpty);

      worker.dispose();
      controller.onClose();
    });

    testWidgets(
      'ParentDashboardTab does not flash LinearProgressIndicator during silent refresh',
      (tester) async {
        final fam = _family();
        when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
        when(() => familyRepo.fetchMembers(fam.id))
            .thenAnswer((_) async => [_childMember()]);
        when(() => deviceRepo.fetchDevices(fam.id))
            .thenAnswer((_) async => [_device()]);

        final controller = createDashboardController(refreshInterval: null);
        Get.put<DashboardController>(controller);

        await tester.pumpWidget(const GetMaterialApp(home: ParentDashboardTab()));
        await tester.pumpAndSettle();

        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.text('Ayaan'), findsOneWidget);

        final refreshCompleter = Completer<List<Device>>();
        when(() => deviceRepo.fetchDevices(fam.id))
            .thenAnswer((_) => refreshCompleter.future);

        final refreshFuture = controller.refresh();
        await tester.pump();

        expect(controller.isRefreshing.value, isTrue);
        expect(controller.isLoading.value, isFalse);
        expect(find.byType(LinearProgressIndicator), findsNothing);

        refreshCompleter.complete([_device()]);
        await refreshFuture;
        await tester.pumpAndSettle();
      },
    );
  });

  group('RISK-FN04-04: Partial initial-load failure', () {
    testWidgets(
      'fetchMembers failure on initial load shows ErrorState instead of No child linked yet, and retry recovers',
      (tester) async {
        final fam = _family();
        when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
        when(() => familyRepo.fetchMembers(fam.id))
            .thenThrow(const AppException(AppErrorCodes.network, 'Timeout'));

        final controller = createDashboardController(refreshInterval: null);
        Get.put<DashboardController>(controller);

        await tester.pumpWidget(const GetMaterialApp(home: ParentDashboardTab()));
        await tester.pumpAndSettle();

        expect(controller.family.value, isNull);
        expect(controller.error.value, isNotNull);
        expect(find.text('No child linked yet'), findsNothing);
        expect(find.text('Timeout'), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);

        // Retry succeeds.
        when(() => familyRepo.fetchMembers(fam.id))
            .thenAnswer((_) async => [_childMember()]);
        when(() => deviceRepo.fetchDevices(fam.id))
            .thenAnswer((_) async => [_device()]);

        await tester.tap(find.text('Try again'));
        await tester.pumpAndSettle();

        expect(controller.error.value, isNull);
        expect(controller.family.value, equals(fam));
        expect(find.text('Ayaan'), findsOneWidget);
        expect(find.text('No child linked yet'), findsNothing);
      },
    );

    test(
      'subsequent refresh failure preserves last known good family, children, devices, and policies',
      () async {
        final fam = _family();
        final child = _childMember();
        final dev = _device();
        when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
        when(() => familyRepo.fetchMembers(fam.id))
            .thenAnswer((_) async => [child]);
        when(() => deviceRepo.fetchDevices(fam.id))
            .thenAnswer((_) async => [dev]);

        final controller = createDashboardController(refreshInterval: null);
        controller.onInit();
        await Future<void>.delayed(Duration.zero);

        final firstRefreshAt = controller.lastRefreshedAt.value;
        expect(controller.family.value, equals(fam));
        expect(controller.children, hasLength(1));
        expect(controller.devices, hasLength(1));

        // Partial refresh failure: fetchMembers succeeds, fetchDevices throws.
        when(() => familyRepo.fetchMembers(fam.id))
            .thenAnswer((_) async => []);
        when(() => deviceRepo.fetchDevices(fam.id))
            .thenThrow(const AppException(AppErrorCodes.network, 'Lost link'));

        await controller.refresh();

        expect(controller.error.value?.message, 'Lost link');
        expect(controller.family.value, equals(fam));
        expect(controller.children, hasLength(1));
        expect(controller.devices, hasLength(1));
        expect(controller.lastRefreshedAt.value, equals(firstRefreshAt));

        controller.onClose();
      },
    );

    testWidgets(
      'genuine empty family shows No child linked yet without error banner',
      (tester) async {
        final fam = _family();
        when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
        when(() => familyRepo.fetchMembers(fam.id)).thenAnswer((_) async => []);
        when(() => deviceRepo.fetchDevices(fam.id)).thenAnswer((_) async => []);

        final controller = createDashboardController(refreshInterval: null);
        Get.put<DashboardController>(controller);

        await tester.pumpWidget(const GetMaterialApp(home: ParentDashboardTab()));
        await tester.pumpAndSettle();

        expect(controller.error.value, isNull);
        expect(controller.family.value, equals(fam));
        expect(find.text('No child linked yet'), findsOneWidget);
        expect(find.text('Could not refresh'), findsNothing);
      },
    );
  });

  group('RISK-FN04-05: Active family write after sign-out or account switch', () {
    test('does not write activeFamily after session.clear() while in flight',
        () async {
      final familiesCompleter = Completer<List<Family>>();
      when(() => familyRepo.fetchMyFamilies())
          .thenAnswer((_) => familiesCompleter.future);

      final controller = createDashboardController(refreshInterval: null);
      controller.onInit();
      await Future<void>.delayed(Duration.zero);

      session.clear();
      familiesCompleter.complete([_family(id: 'old-fam')]);
      await Future<void>.delayed(Duration.zero);

      expect(session.activeFamily.value, isNull);
      expect(controller.family.value, isNull);
      expect(controller.error.value, isNull);

      controller.onClose();
    });

    test(
      'does not write old session activeFamily after account switch while in flight',
      () async {
        final familiesCompleter = Completer<List<Family>>();
        when(() => familyRepo.fetchMyFamilies())
            .thenAnswer((_) => familiesCompleter.future);

        final controller = createDashboardController(refreshInterval: null);
        controller.onInit();
        await Future<void>.delayed(Duration.zero);

        session.clear();
        session.setAuthenticated(
          id: 'user-b',
          address: 'other@example.com',
          verified: true,
        );

        familiesCompleter.complete([_family(id: 'user-a-fam')]);
        await Future<void>.delayed(Duration.zero);

        expect(session.activeFamily.value, isNull);
        expect(controller.family.value, isNull);

        controller.onClose();
      },
    );
  });

  group('RISK-FN04-06: Lifecycle pause/resume and timer disposal', () {
    testWidgets(
      'DashboardController pauses timer when backgrounded, resumes with single refresh on foreground, and stops on close',
      (tester) async {
        final fam = _family();
        var deviceCalls = 0;
        when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
        when(() => familyRepo.fetchMembers(fam.id))
            .thenAnswer((_) async => [_childMember()]);
        when(() => deviceRepo.fetchDevices(fam.id)).thenAnswer((_) async {
          deviceCalls += 1;
          return [_device()];
        });

        final controller = createDashboardController();
        controller.onInit();
        await tester.pump();
        expect(deviceCalls, 1);

        // Background the app: timer must not fire even after 3 minutes.
        controller.didChangeAppLifecycleState(AppLifecycleState.paused);
        await tester.pump(const Duration(minutes: 3));
        expect(deviceCalls, 1);

        // Connectivity change while backgrounded must not refresh either.
        connectivity.isOnline.value = false;
        connectivity.isOnline.value = true;
        await tester.pump();
        expect(deviceCalls, 1);

        // Resume to foreground: triggers one controlled refresh and restarts timer.
        controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        expect(deviceCalls, 2);

        // Duplicate resumed event while already foregrounded is a no-op.
        controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        expect(deviceCalls, 2);

        // Periodic timer runs again after 60s.
        await tester.pump(const Duration(seconds: 60));
        expect(deviceCalls, 3);

        // Dispose cancels timer and suppresses any further callbacks.
        controller.onClose();
        await tester.pump(const Duration(minutes: 3));
        controller.didChangeAppLifecycleState(AppLifecycleState.paused);
        controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        expect(deviceCalls, 3);
      },
    );

    testWidgets(
      'DevicesController pauses timer when backgrounded, resumes cleanly, and stops on close',
      (tester) async {
        final fam = _family();
        var deviceCalls = 0;
        when(() => familyRepo.fetchMyFamilies()).thenAnswer((_) async => [fam]);
        when(() => deviceRepo.fetchDevices(fam.id)).thenAnswer((_) async {
          deviceCalls += 1;
          return [_device()];
        });

        final controller = createDevicesController();
        controller.onInit();
        await tester.pump();
        expect(deviceCalls, 1);

        controller.didChangeAppLifecycleState(AppLifecycleState.hidden);
        await tester.pump(const Duration(minutes: 2));
        expect(deviceCalls, 1);

        controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        expect(deviceCalls, 2);

        await tester.pump(const Duration(seconds: 60));
        expect(deviceCalls, 3);

        controller.onClose();
        await tester.pump(const Duration(minutes: 2));
        expect(deviceCalls, 3);
      },
    );
  });
}
