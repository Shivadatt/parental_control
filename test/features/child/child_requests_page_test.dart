import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/features/child/child_requests_page.dart';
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
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => const <PairingRequest>[]);
    controller = ChildRequestsController(
      pairingRepository: pairing,
      connectivity: connectivity,
    );
    Get.put<ChildRequestsController>(controller);
  });

  tearDown(Get.reset);

  testWidgets(
      'preserves ordinary Linking requests while rendering zero Assistance request cards',
      (tester) async {
    final pending = testPairingRequest(childUserId: 'child-1');
    when(() => pairing.fetchPendingForChild())
        .thenAnswer((_) async => [pending]);

    await controller.load();
    await tester.pumpWidget(const GetMaterialApp(home: ChildRequestsPage()));
    await tester.pumpAndSettle();

    expect(find.text('Linking requests'), findsOneWidget);
    expect(find.text(pending.familyName), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Decline'), findsOneWidget);
    expect(find.text('Assistance requests'), findsNothing);
    expect(find.text('Accept'), findsNothing);
  });

  testWidgets('empty inbox describes linking requests only', (tester) async {
    await controller.load();
    await tester.pumpWidget(const GetMaterialApp(home: ChildRequestsPage()));
    await tester.pumpAndSettle();

    expect(find.text('No pending requests'), findsOneWidget);
    expect(
      find.textContaining('Family linking requests appear here'),
      findsOneWidget,
    );
    expect(find.text('Assistance requests'), findsNothing);
  });
}
