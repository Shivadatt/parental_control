import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/repositories/supabase_family_repository.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/edge_api.dart';
import 'package:parent_control/data/services/local_settings_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/data/services/supabase_service.dart';
import 'package:parent_control/features/family/controllers/family_setup_controller.dart';
import 'package:parent_control/features/family/family_setup_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockAuthRepository extends Mock implements AuthRepository {}

class _MockFamilyRepository extends Mock implements FamilyRepository {}

class _MockEdgeApi extends Mock implements EdgeApi {}

class _MockSupabaseService extends Mock implements SupabaseService {}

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

void main() {
  late _MockAuthRepository authRepo;
  late _MockFamilyRepository familyRepo;
  late _FakeConnectivityService connectivity;
  late SessionService session;
  late LocalSettingsService settings;

  setUp(() async {
    Get.testMode = true;
    SharedPreferences.setMockInitialValues({});
    authRepo = _MockAuthRepository();
    familyRepo = _MockFamilyRepository();
    connectivity = _FakeConnectivityService();
    session = SessionService();
    settings = await LocalSettingsService().init();

    Get.put<ConnectivityService>(connectivity);
    Get.put<SessionService>(session);
    Get.put<LocalSettingsService>(settings);
  });

  tearDown(() {
    Get.reset();
  });

  FamilySetupController makeController() {
    final c = FamilySetupController(
      authRepository: authRepo,
      familyRepository: familyRepo,
      session: session,
      settings: settings,
      connectivity: connectivity,
    );
    Get.put<FamilySetupController>(c);
    return c;
  }

  Widget buildFamilySetupApp() {
    return GetMaterialApp(
      initialRoute: AppRoutes.familySetup,
      getPages: [
        GetPage(name: AppRoutes.familySetup, page: () => const FamilySetupPage()),
        GetPage(name: AppRoutes.parentShell, page: () => const Scaffold(body: Text('ParentShell'))),
        GetPage(name: AppRoutes.roleSelection, page: () => const Scaffold(body: Text('RoleSelection'))),
      ],
    );
  }

  group('FN02-FAM-001 to FAM-014: FamilySetupController', () {
    test('FN02-FAM-001 to FAM-004: Validates empty, whitespace, valid, and >80 char names', () async {
      final controller = makeController();

      expect(await controller.create(''), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.validation);
      expect(controller.error.value?.message, 'Family name is required');

      expect(await controller.create('   \t\n '), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.validation);
      expect(controller.error.value?.message, 'Family name is required');

      expect(await controller.create('A' * 81), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.validation);
      expect(controller.error.value?.message, 'Keep the name under 80 characters');

      expect(Validators.familyName('A' * 80), isNull);
      verifyNever(() => familyRepo.createFamily(any()));
    });

    testWidgets('FN02-FAM-005, FAM-007, FAM-008, FAM-009, FAM-014: Trims name, prevents duplicates, navigates only on server confirmation', (tester) async {
      final completer = Completer<Family>();
      var calls = 0;
      when(() => familyRepo.createFamily('Our Household')).thenAnswer((_) {
        calls++;
        return completer.future;
      });

      final controller = makeController();
      await tester.pumpWidget(buildFamilySetupApp());
      await tester.pumpAndSettle();

      final createFuture = controller.create('  Our Household  ');
      await tester.pump();

      expect(controller.isSubmitting.value, isTrue);
      expect(Get.currentRoute, AppRoutes.familySetup);

      // Duplicate call ignored while in flight
      expect(await controller.create('Our Household'), isFalse);
      expect(calls, 1);

      completer.complete(_family(id: 'fam-100', name: 'Our Household'));
      expect(await createFuture, isTrue);
      await tester.pumpAndSettle();

      expect(controller.isSubmitting.value, isFalse);
      expect(session.activeFamily.value?.id, 'fam-100');
      expect(settings.activeFamilyId, 'fam-100');
      expect(Get.currentRoute, AppRoutes.parentShell);
    });

    test('FN02-FAM-006: Offline check blocks RPC call and sets network error', () async {
      connectivity.isOnline.value = false;
      final controller = makeController();

      expect(await controller.create('Our Household'), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.network);
      verifyNever(() => familyRepo.createFamily(any()));
    });

    testWidgets('FN02-FAM-010: Existing family 409 conflict reloads existing family and opens ParentShell', (tester) async {
      when(() => familyRepo.createFamily('Our Household')).thenThrow(
        const AppException('family_exists', 'You already own an active family.', statusCode: 409),
      );
      when(() => familyRepo.fetchMyFamilies()).thenAnswer(
        (_) async => [_family(id: 'fam-existing', name: 'QA Family 0654')],
      );

      final controller = makeController();
      await tester.pumpWidget(buildFamilySetupApp());
      await tester.pumpAndSettle();

      expect(await controller.create('Our Household'), isTrue);
      await tester.pumpAndSettle();

      expect(session.activeFamily.value?.id, 'fam-existing');
      expect(session.activeFamily.value?.name, 'QA Family 0654');
      expect(Get.currentRoute, AppRoutes.parentShell);
    });

    test('FN02-FAM-011 to FAM-013: Network, unauthorized, and invalid response errors do not navigate', () async {
      final controller = makeController();

      when(() => familyRepo.createFamily('Our Household')).thenThrow(AppException.network());
      expect(await controller.create('Our Household'), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.network);
      expect(session.activeFamily.value, isNull);

      when(() => familyRepo.createFamily('Our Household')).thenThrow(
        const AppException(AppErrorCodes.forbidden, 'You do not have permission to perform this action.', statusCode: 403),
      );
      expect(await controller.create('Our Household'), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.forbidden);

      when(() => familyRepo.createFamily('Our Household')).thenThrow(
        const AppException(AppErrorCodes.unknown, 'The server did not return the created family. Refresh and try again.'),
      );
      expect(await controller.create('Our Household'), isFalse);
      expect(controller.error.value?.code, AppErrorCodes.unknown);
    });
  });

  group('FN02-FAM-015 to FAM-020: FamilySetupPage Widget & Contract Tests', () {
    testWidgets('FN02-FAM-015 to FAM-019: Renders form, validates required & max length, shows loading and error banner', (tester) async {
      final controller = makeController();
      await tester.pumpWidget(buildFamilySetupApp());
      await tester.pumpAndSettle();

      expect(find.text('Create your family'), findsOneWidget);
      expect(find.text('One real family, owned by you'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Create family'), findsOneWidget);

      // Required-field feedback
      await tester.tap(find.widgetWithText(FilledButton, 'Create family'));
      await tester.pump();
      expect(find.text('Family name is required'), findsOneWidget);

      // Max-length feedback
      await tester.enterText(find.byType(TextFormField), 'A' * 85);
      await tester.tap(find.widgetWithText(FilledButton, 'Create family'));
      await tester.pump();
      expect(find.text('Keep the name under 80 characters'), findsOneWidget);

      // Loading button state & error display
      final completer = Completer<Family>();
      when(() => familyRepo.createFamily('Valid Family')).thenAnswer((_) => completer.future);

      await tester.enterText(find.byType(TextFormField), 'Valid Family');
      await tester.tap(find.widgetWithText(FilledButton, 'Create family'));
      await tester.pump();

      expect(controller.isSubmitting.value, isTrue);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNull);

      completer.completeError(const AppException(AppErrorCodes.forbidden, 'Only parent accounts can create a family.'));
      await tester.pumpAndSettle();

      expect(find.text('The family was not created'), findsOneWidget);
      expect(find.text('Only parent accounts can create a family.'), findsOneWidget);
    });

    testWidgets('FN02-FAM-020: Valid submission navigates to ParentShell on mocked success', (tester) async {
      when(() => familyRepo.createFamily('Valid Family')).thenAnswer(
        (_) async => _family(id: 'fam-200', name: 'Valid Family'),
      );

      makeController();
      await tester.pumpWidget(buildFamilySetupApp());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField), 'Valid Family');
      await tester.tap(find.widgetWithText(FilledButton, 'Create family'));
      await tester.pumpAndSettle();

      expect(find.text('ParentShell'), findsOneWidget);
    });

    test('Contract: SupabaseFamilyRepository sends only name (never owner_id) and rejects empty server id', () async {
      final edgeApi = _MockEdgeApi();
      final supabase = _MockSupabaseService();
      final repo = SupabaseFamilyRepository(supabase: supabase, edgeApi: edgeApi);

      when(() => edgeApi.invokeMap(
            'auth-bootstrap',
            action: 'create_family',
            body: {'name': 'My Family'},
          )).thenAnswer((_) async => {'id': '', 'name': 'My Family', 'owner_id': 'u-1'});

      await expectLater(
        () => repo.createFamily('  My Family  '),
        throwsA(isA<AppException>().having((e) => e.code, 'code', AppErrorCodes.unknown)),
      );

      verify(() => edgeApi.invokeMap(
            'auth-bootstrap',
            action: 'create_family',
            body: {'name': 'My Family'},
          )).called(1);
    });
  });
}
