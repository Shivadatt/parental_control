import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/core/utils/validators.dart';
import 'package:parent_control/core/widgets/widgets.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/pairing/controllers/pairing_redeem_controller.dart';
import 'package:parent_control/features/pairing/pairing_qr_payload.dart';
import 'package:parent_control/features/pairing/pairing_redeem_page.dart';

class _MockPairingRepository extends Mock implements PairingRepository {}

class _FakeConnectivityService extends GetxService
    with Mock
    implements ConnectivityService {
  @override
  final RxBool isOnline = true.obs;

  @override
  Future<ConnectivityService> init() async => this;
}

void main() {
  late _MockPairingRepository pairingRepository;
  late _FakeConnectivityService connectivity;
  late PairingRedeemController controller;

  setUp(() {
    Get.testMode = true;
    pairingRepository = _MockPairingRepository();
    connectivity = _FakeConnectivityService();
    controller = PairingRedeemController(
      pairingRepository: pairingRepository,
      connectivity: connectivity,
      statusPollInterval: null,
    );
    Get.put<ConnectivityService>(connectivity);
    Get.put<PairingRedeemController>(controller);
  });

  tearDown(() {
    Get.reset();
  });

  Widget buildPage() {
    return GetMaterialApp(
      initialRoute: '/redeem',
      getPages: [
        GetPage(
          name: '/redeem',
          page: () => const PairingRedeemPage(),
        ),
      ],
    );
  }

  Future<void> openPage(WidgetTester tester) async {
    await tester.pumpWidget(buildPage());
    // Pass familyId argument via controller.start after initial mount if needed.
    controller.start('fam-0654');
    await tester.pump();
  }

  Future<void> tapSubmit(WidgetTester tester) async {
    final button = find.widgetWithText(AppButton, 'Send pairing request');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pump();
  }

  testWidgets('AV092-TEST-001: empty input shows required validation', (
    tester,
  ) async {
    await openPage(tester);

    await tapSubmit(tester);

    expect(find.text('Enter a Child ID or linking code.'), findsOneWidget);
    verifyNever(
      () => pairingRepository.inviteChild(
        childId: any(named: 'childId'),
        familyId: any(named: 'familyId'),
      ),
    );
    verifyNever(
      () => pairingRepository.redeemLinkingCode(
        code: any(named: 'code'),
        familyId: any(named: 'familyId'),
      ),
    );
  });

  testWidgets(
    'AV092-TEST-002 & AV092-TEST-006: INVALID99 shows inline error and skips API',
    (tester) async {
      await openPage(tester);

      await tester.enterText(find.byType(TextFormField), 'INVALID99');
      await tester.pump();
      await tapSubmit(tester);

      expect(
        find.text(
          'Invalid Child ID or pairing code. Check the code and try again.',
        ),
        findsOneWidget,
      );
      expect(find.text('INVALID99'), findsOneWidget);
      verifyNever(
        () => pairingRepository.inviteChild(
          childId: any(named: 'childId'),
          familyId: any(named: 'familyId'),
        ),
      );
      verifyNever(
        () => pairingRepository.redeemLinkingCode(
          code: any(named: 'code'),
          familyId: any(named: 'familyId'),
        ),
      );
    },
  );

  testWidgets('AV092-TEST-003: editing invalid input clears previous error', (
    tester,
  ) async {
    await openPage(tester);

    await tester.enterText(find.byType(TextFormField), 'INVALID99');
    await tester.pump();
    await tapSubmit(tester);

    expect(
      find.text(
        'Invalid Child ID or pairing code. Check the code and try again.',
      ),
      findsOneWidget,
    );

    await tester.enterText(find.byType(TextFormField), 'INVALID9');
    await tester.pump();

    expect(
      find.text(
        'Invalid Child ID or pairing code. Check the code and try again.',
      ),
      findsNothing,
    );
  });

  testWidgets(
    'AV092-TEST-004: repeated invalid submissions keep one stable error',
    (tester) async {
      await openPage(tester);

      await tester.enterText(find.byType(TextFormField), 'INVALID99');
      await tester.pump();
      await tapSubmit(tester);
      await tapSubmit(tester);
      await tapSubmit(tester);

      expect(
        find.text(
          'Invalid Child ID or pairing code. Check the code and try again.',
        ),
        findsOneWidget,
      );
      expect(find.byType(InfoBanner), findsOneWidget); // Only info banner at bottom
    },
  );

  testWidgets(
    'AV092-TEST-005: entering valid-format input clears local validation error',
    (tester) async {
      await openPage(tester);

      await tester.enterText(find.byType(TextFormField), 'INVALID99');
      await tester.pump();
      await tapSubmit(tester);

      expect(
        find.text(
          'Invalid Child ID or pairing code. Check the code and try again.',
        ),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextFormField), 'PC-7K4M2QRX');
      await tester.pump();

      expect(
        find.text(
          'Invalid Child ID or pairing code. Check the code and try again.',
        ),
        findsNothing,
      );
    },
  );

  testWidgets('AV092-TEST-007: server-side failure still shows error banner', (
    tester,
  ) async {
    when(
      () => pairingRepository.inviteChild(
        childId: 'PC7K4M2QRX',
        familyId: 'fam-0654',
      ),
    ).thenThrow(
      const AppException('invalid_code', 'Server did not find that Child ID.'),
    );

    await openPage(tester);

    await tester.enterText(find.byType(TextFormField), 'PC-7K4M2QRX');
    await tester.pump();
    await tapSubmit(tester);
    await tester.pump();

    expect(find.text('Child ID or code not recognised'), findsOneWidget);
    verify(
      () => pairingRepository.inviteChild(
        childId: 'PC7K4M2QRX',
        familyId: 'fam-0654',
      ),
    ).called(1);
  });

  testWidgets(
    'AV092-TEST-008: loading and submit button disable while request in flight',
    (tester) async {
      final completer = Completer<PairingRequest>();
      when(
        () => pairingRepository.inviteChild(
          childId: 'PC7K4M2QRX',
          familyId: 'fam-0654',
        ),
      ).thenAnswer((_) => completer.future);

      await openPage(tester);

      await tester.enterText(find.byType(TextFormField), 'PC-7K4M2QRX');
      await tester.pump();
      await tapSubmit(tester);

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      final button = tester.widget<AppButton>(find.byType(AppButton));
      expect(button.isLoading, isTrue);
      expect(button.onPressed, isNull);

      completer.completeError(
        const AppException('invalid_code', 'Not found'),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
    },
  );

  testWidgets(
    'AV092-TEST-009: QR and manual fallback sections and validators remain intact',
    (tester) async {
      await openPage(tester);

      expect(find.text('Scan the child’s QR code'), findsOneWidget);
      expect(find.text('Or enter the Child ID or linking code'), findsOneWidget);

      expect(Validators.pairingCode('INVALID99'), isNotNull);
      expect(Validators.pairingCode('PC-7K4M2QRX'), isNull);
      expect(Validators.pairingCode('4K9M2QRT'), isNull);
      expect(
        PairingQrPayload.tryParse('parentcontrol://pair?id=PC-7K4M2QRX&v=2')
            ?.value,
        'PC7K4M2QRX',
      );
    },
  );
}
