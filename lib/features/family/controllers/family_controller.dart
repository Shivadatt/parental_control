import 'package:get/get.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/models/pairing.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';

/// Shows one family loaded from RLS-protected rows. Unlink is only considered
/// done after the Edge Function confirms it and the rows are reloaded.
class FamilyController extends GetxController {
  FamilyController({
    required this._familyRepository,
    required this._pairingRepository,
    required this._deviceRepository,
    required this._session,
    required this._connectivity,
  });

  final FamilyRepository _familyRepository;
  final PairingRepository _pairingRepository;
  final DeviceRepository _deviceRepository;
  final SessionService _session;
  final ConnectivityService _connectivity;

  final RxBool isLoading = false.obs;
  final RxBool isRefreshing = false.obs;
  final Rxn<AppException> error = Rxn<AppException>();
  final Rxn<AppException> actionError = Rxn<AppException>();
  final Rxn<Family> family = Rxn<Family>();
  final RxList<FamilyMember> members = <FamilyMember>[].obs;
  final RxBool isUnlinking = false.obs;

  /// Devices and pairing requests are auxiliary loads: a failure here must not
  /// blank the family rows that did load, so they carry their own state.
  final RxList<Device> devices = <Device>[].obs;
  final RxList<PairingRequest> pairingRequests = <PairingRequest>[].obs;
  final RxBool isAuxLoading = false.obs;
  final Rxn<AppException> auxError = Rxn<AppException>();

  String _familyId = '';
  int _generation = 0;
  bool _isClosed = false;
  bool _pendingRefresh = false;
  String? _pendingFamilyId;

  bool _isSessionValid(String startUserId) =>
      !_isClosed &&
      _session.isAuthenticated &&
      _session.userId.value == startUserId;

  bool _owns(int generation, String familyId, String startUserId) =>
      generation == _generation &&
      _familyId == familyId &&
      _isSessionValid(startUserId);

  @override
  void onClose() {
    _isClosed = true;
    super.onClose();
  }

  String get familyId => _familyId;
  bool get isOnline => _connectivity.isOnline.value;
  bool get hasFamily => family.value != null;
  bool get isEmpty => family.value == null;

  List<FamilyMember> get guardians =>
      members.where((member) => !member.isChild).toList(growable: false);
  List<FamilyMember> get children =>
      members.where((member) => member.isChild).toList(growable: false);

  List<Device> get activeDevices =>
      devices.where((device) => !device.isRevoked).toList(growable: false);

  List<Device> devicesForChild(String childUserId) => devices
      .where((device) =>
          device.childUserId == childUserId && !device.isRevoked)
      .toList(growable: false);

  int get pendingPairingCount => pairingRequests.length;

  bool isOwner(Family value) => value.ownerId == _session.userId.value;
  bool isCurrentUser(FamilyMember member) =>
      member.userId == _session.userId.value;

  FamilyMember? guardianFor(Family value) {
    for (final member in members) {
      if (member.userId == value.ownerId) return member;
    }
    return null;
  }

  void clearActionError() => actionError.value = null;

  Future<void> start(String? familyId) async {
    final nextId = familyId?.trim() ?? '';
    if (isLoading.value || isRefreshing.value) {
      if (nextId != _familyId) {
        _pendingFamilyId = nextId;
        _pendingRefresh = true;
      }
      return;
    }
    if (nextId != _familyId) {
      _generation++;
      family.value = null;
      members.clear();
      devices.clear();
      pairingRequests.clear();
      auxError.value = null;
      error.value = null;
    }
    _familyId = nextId;
    actionError.value = null;
    if (_familyId.isEmpty) {
      error.value = const AppException(
        AppErrorCodes.validation,
        'No family was selected. Go back and open the family again.',
      );
      return;
    }
    await load(refresh: family.value != null);
  }

  Future<void> load({bool refresh = false, bool forceQueue = false}) async {
    if (_familyId.isEmpty) {
      error.value = const AppException(
        AppErrorCodes.validation,
        'No family was selected. Go back and open the family again.',
      );
      return;
    }
    if (isLoading.value || isRefreshing.value) {
      if (forceQueue) _pendingRefresh = true;
      return;
    }
    if (!_session.isAuthenticated || _session.userId.value.isEmpty) {
      const expired = AppException(
        AppErrorCodes.sessionExpired,
        'Your session expired. Sign in again.',
      );
      if (family.value == null) {
        error.value = expired;
      } else {
        actionError.value = expired;
      }
      return;
    }
    if (!_connectivity.isOnline.value) {
      final offline = AppException.network();
      if (family.value == null) {
        error.value = offline;
      } else {
        actionError.value = offline;
      }
      return;
    }
    final startUserId = _session.userId.value;
    final requestedFamilyId = _familyId;
    final generation = ++_generation;
    if (refresh) {
      isRefreshing.value = true;
    } else {
      isLoading.value = true;
    }
    error.value = null;
    actionError.value = null;
    try {
      final loadedFamily =
          await _familyRepository.fetchFamily(requestedFamilyId);
      if (!_owns(generation, requestedFamilyId, startUserId)) return;
      if (loadedFamily == null) {
        family.value = null;
        members.clear();
        devices.clear();
        pairingRequests.clear();
        error.value = const AppException(
          AppErrorCodes.notFound,
          'This family was not found or is no longer visible to this account.',
        );
        return;
      }
      final loadedMembers =
          await _familyRepository.fetchMembers(requestedFamilyId);
      if (!_owns(generation, requestedFamilyId, startUserId)) return;
      family.value = loadedFamily;
      members.assignAll(loadedMembers);
      _session.setActiveFamily(loadedFamily);
      await _loadAuxiliary(
        requestedFamilyId,
        generation: generation,
        startUserId: startUserId,
      );
    } on AppException catch (exception) {
      if (!_owns(generation, requestedFamilyId, startUserId)) return;
      if (family.value == null) {
        error.value = exception;
      } else {
        actionError.value = exception;
      }
    } catch (exception) {
      if (!_owns(generation, requestedFamilyId, startUserId)) return;
      final mapped = AppException.from(exception);
      if (family.value == null) {
        error.value = mapped;
      } else {
        actionError.value = mapped;
      }
    } finally {
      if (!_isClosed) {
        isLoading.value = false;
        isRefreshing.value = false;
      }
    }
    if (_pendingRefresh && _isSessionValid(startUserId)) {
      _pendingRefresh = false;
      final nextFamilyId = _pendingFamilyId;
      _pendingFamilyId = null;
      if (nextFamilyId != null) {
        await start(nextFamilyId);
      } else {
        await load(refresh: true);
      }
    } else if (_pendingRefresh) {
      _pendingRefresh = false;
      _pendingFamilyId = null;
    }
  }

  @override
  Future<void> refresh() => load(refresh: true);

  AppException? _auxFailure;

  /// Runs one auxiliary fetch. A failure is recorded but does not discard the
  /// rows that did load, so the family page never blanks itself.
  Future<T?> _guarded<T>(Future<T> Function() run) async {
    try {
      return await run();
    } catch (exception) {
      _auxFailure ??=
          exception is AppException ? exception : AppException.from(exception);
      return null;
    }
  }

  Future<void> _loadAuxiliary(
    String familyId, {
    int? generation,
    String? startUserId,
  }) async {
    if (!_connectivity.isOnline.value || _isClosed || !_session.isAuthenticated) {
      return;
    }
    final activeUserId = startUserId ?? _session.userId.value;
    final activeGeneration = generation ?? _generation;
    isAuxLoading.value = true;
    _auxFailure = null;
    auxError.value = null;
    try {
      final loadedDevices =
          await _guarded(() => _deviceRepository.fetchDevices(familyId));
      if (!_owns(activeGeneration, familyId, activeUserId)) return;
      if (loadedDevices != null) {
        devices.assignAll(loadedDevices);
      }

      final loadedRequests =
          await _guarded(() => _pairingRepository.fetchForFamily(familyId));
      if (!_owns(activeGeneration, familyId, activeUserId)) return;
      if (loadedRequests != null) {
        pairingRequests
            .assignAll(loadedRequests.where((request) => request.isPending));
      }
    } finally {
      if (!_isClosed) {
        auxError.value = _owns(activeGeneration, familyId, activeUserId)
            ? _auxFailure
            : null;
        isAuxLoading.value = false;
      }
    }
  }

  Future<void> retryAuxiliary() async {
    final currentFamilyId = _familyId;
    if (currentFamilyId.isEmpty) return;
    await _loadAuxiliary(currentFamilyId);
  }

  Future<bool> unlink(FamilyMember member) async {
    final currentFamily = family.value;
    if (currentFamily == null || _familyId.isEmpty) {
      actionError.value = const AppException(
        AppErrorCodes.notFound,
        'This family is not loaded. Refresh before removing a child.',
      );
      return false;
    }
    if (!member.isChild || !member.isActive) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'Only an active child account can be unlinked.',
      );
      return false;
    }
    if (isUnlinking.value) return false;
    if (!_connectivity.isOnline.value) {
      actionError.value = AppException.network();
      return false;
    }

    isUnlinking.value = true;
    actionError.value = null;
    try {
      await _pairingRepository.unlink(
        familyId: currentFamily.id,
        childUserId: member.userId,
      );
      // Only the reloaded rows are presented; no optimistic removal.
      await load(refresh: true, forceQueue: true);
      return true;
    } on AppException catch (exception) {
      actionError.value = exception;
      return false;
    } catch (exception) {
      actionError.value = AppException.from(exception);
      return false;
    } finally {
      isUnlinking.value = false;
    }
  }
}
