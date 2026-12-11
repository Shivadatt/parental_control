import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:mocktail/mocktail.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/features/child/controllers/child_shell_controller.dart';
import 'package:parent_control/features/child/tabs/child_home_tab.dart';

class _MockChildShellController extends GetxController
    with Mock
    implements ChildShellController {
  @override
  final RxBool isLoading = false.obs;

  @override
  final RxBool isRefreshing = false.obs;

  @override
  final Rxn<DateTime> lastLoadedAt = Rxn<DateTime>(DateTime.now());

  @override
  final Rxn<AppException> error = Rxn<AppException>();

  @override
  final Rxn<AppException> actionError = Rxn<AppException>();

  @override
  final RxnString actionMessage = RxnString();

  @override
  final Rxn<Family> family = Rxn<Family>();

  @override
  final Rxn<Device> device = Rxn<Device>();

  @override
  final Rxn<DevicePolicy> policy = Rxn<DevicePolicy>();

  @override
  final Rxn<DeviceCapabilities> capabilities = Rxn<DeviceCapabilities>();

  @override
  final Rxn<GuardianServiceStatus> guardian = Rxn<GuardianServiceStatus>();

  @override
  final RxList<PairingRequest> pendingPairings = <PairingRequest>[].obs;

  @override
  final Rxn<RemoteSession> activeSession = Rxn<RemoteSession>();

  @override
  final Rxn<AppException> pendingError = Rxn<AppException>();

  @override
  final RxBool locationSharingEnabled = false.obs;

  @override
  final RxBool isUpdatingLocation = false.obs;

  @override
  final RxBool isStartingGuardian = false.obs;

  @override
  final Rxn<AppException> backgroundError = Rxn<AppException>();

  @override
  final RxnString backgroundMessage = RxnString();

  @override
  final RxnString syncWarning = RxnString();

  @override
  bool isOnline = true;

  @override
  bool get hasFamily => false;

  @override
  bool get isEnrolled => false;

  @override
  String get familyName => 'My phone';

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
    'ChildHomeTab displays Refresh this phone, cadence helper text, and preserves refresh callback',
    (WidgetTester tester) async {
      final controller = _MockChildShellController();
      Get.put<ChildShellController>(controller);

      await tester.pumpWidget(const GetMaterialApp(home: ChildHomeTab()));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Refresh this phone'), findsOneWidget);
      expect(find.text('Updated Just now'), findsOneWidget);
      expect(
        find.text(
          'Refreshes phone and account status from HAVEN. Usage reports upload separately in the background, approximately every 60 minutes.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('Refresh this phone'));
      await tester.pumpAndSettle();

      expect(controller.refreshCalls, 1);
    },
  );
}
