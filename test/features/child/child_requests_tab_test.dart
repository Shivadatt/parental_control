import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/app/routes/app_pages.dart';
import 'package:parent_control/app/routes/app_routes.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/child_requests_page.dart';
import 'package:parent_control/features/child/tabs/child_requests_tab.dart';

class _MockChildShellController extends GetxController
    with Mock
    implements ChildShellController {
  @override
  final RxBool isLoading = false.obs;

  @override
  final Rxn<DateTime> lastLoadedAt = Rxn<DateTime>(DateTime.now());

  @override
  final Rxn<AppException> pendingError = Rxn<AppException>();

  @override
  final RxList<PairingRequest> pendingPairings = <PairingRequest>[].obs;

  @override
  bool isOnline = true;

  @override
  int get pendingCount => pendingPairings.length;

  int refreshCalls = 0;

  @override
  Future<void> refresh() async {
    refreshCalls += 1;
    lastLoadedAt.value = DateTime.now();
  }
}

void main() {
  setUp(() {
    Get.testMode = true;
    Get.reset();
  });

  tearDown(() {
    Get.reset();
  });

  testWidgets(
    'Requests tab empty state omits Open requests CTA, keeps bottom nav, and refreshes cleanly',
    (WidgetTester tester) async {
      final controller = _MockChildShellController();
      Get.put<ChildShellController>(controller);

      await tester.pumpWidget(
        GetMaterialApp(
          home: Scaffold(
            body: const ChildRequestsTab(),
            bottomNavigationBar: NavigationBar(
              selectedIndex: 2,
              onDestinationSelected: (_) {},
              destinations: const [
                NavigationDestination(icon: Icon(Icons.home), label: 'Home'),
                NavigationDestination(icon: Icon(Icons.shield), label: 'Rules'),
                NavigationDestination(icon: Icon(Icons.forum), label: 'Requests'),
                NavigationDestination(icon: Icon(Icons.tune), label: 'Settings'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No pending requests'), findsOneWidget);
      expect(
        find.text(
          'Family linking requests appear here. Approving a family link is always your choice.',
        ),
        findsOneWidget,
      );
      expect(find.text('Open requests'), findsNothing);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.byTooltip('Back'), findsNothing);
      expect(find.text('Requests refreshed Just now'), findsOneWidget);

      await tester.tap(find.byTooltip('Refresh requests'));
      await tester.pumpAndSettle();

      expect(controller.refreshCalls, 1);
      expect(find.byType(NavigationBar), findsOneWidget);
      expect(find.text('Open requests'), findsNothing);
    },
  );

  test('AppRoutes.childRequests remains registered for standalone navigation', () {
    final matching = AppPages.routes.where(
      (page) => page.name == AppRoutes.childRequests,
    );
    expect(matching, hasLength(1));
    expect(matching.single.page(), isA<ChildRequestsPage>());
  });
}
