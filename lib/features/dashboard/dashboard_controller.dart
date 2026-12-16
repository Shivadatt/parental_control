import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:parent_control/core/errors/app_exception.dart';
import 'package:parent_control/data/models/account.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/data/repositories/repository_contracts.dart';
import 'package:parent_control/data/services/connectivity_service.dart';
import 'package:parent_control/data/services/session_service.dart';
import 'package:parent_control/features/devices/device_presentation.dart';

class DashboardController extends GetxController with WidgetsBindingObserver {
  DashboardController({
    required this._deviceRepository,
    required this._familyRepository,
    required this._policyRepository,
    required this._session,
    required this._connectivity,
    this.refreshInterval = const Duration(seconds: 60),
  });

  final DeviceRepository _deviceRepository;
  final FamilyRepository _familyRepository;
  final PolicyRepository _policyRepository;
  final SessionService _session;
  final ConnectivityService _connectivity;

  /// `null` disables the periodic refresh (used by controller tests).
  final Duration? refreshInterval;

  final RxBool isLoading = false.obs;
  final RxBool isRefreshing = false.obs;
  final Rxn<AppException> error = Rxn<AppException>();
  final Rxn<Family> family = Rxn<Family>();
  final RxList<FamilyMember> children = <FamilyMember>[].obs;
  final RxList<Device> devices = <Device>[].obs;
  final RxMap<String, DevicePolicy> policies = <String, DevicePolicy>{}.obs;
  final RxBool isOffline = false.obs;
  final Rxn<DateTime> lastRefreshedAt = Rxn<DateTime>();

  Timer? _refreshTimer;
  Worker? _connectivityWorker;

  /// Set when a load is requested while a fetch is already in flight, so the
  /// in-flight fetch hands over to a newer one instead of dropping the request.
  bool _reloadRequested = false;
  bool _isFetching = false;
  bool _isClosed = false;
  bool _isForeground = true;
  bool _observerRegistered = false;

  // Monotonic id of the newest fetch that owns the shared UI state; a fetch
  // whose id is no longer the newest must not write error/loading/reload.
  int _generation = 0;

  // Family id the currently-running fetch belongs to, so a reload for the same
  // family coalesces while a request for a different family supersedes it.
  String? _runningFamilyId;

  bool get hasFamily => family.value != null;
  bool get hasLinkedChildren => children.isNotEmpty;
  bool get hasDevices => devices.isNotEmpty;
  bool get isEmpty => family.value == null || (devices.isEmpty && children.isEmpty);
  String get familyName => family.value?.name ?? 'No family yet';
  String? get familyId => family.value?.id;

  @override
  void onInit() {
    super.onInit();
    _registerLifecycleObserver();
    unawaited(load());
    _connectivityWorker = ever<bool>(_connectivity.isOnline, (online) {
      if (_isClosed) return;
      isOffline.value = !online;
      if (online && _isForeground) unawaited(refresh());
    });
    _startRefreshTimer();
  }

  @override
  void onClose() {
    _isClosed = true;
    _stopRefreshTimer();
    _connectivityWorker?.dispose();
    _connectivityWorker = null;
    if (_observerRegistered) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {
        // Ignore if binding was torn down.
      }
      _observerRegistered = false;
    }
    super.onClose();
  }

  void _registerLifecycleObserver() {
    try {
      WidgetsBinding.instance.addObserver(this);
      _observerRegistered = true;
    } catch (_) {
      // In unit tests without a Flutter binding, observer registration is skipped.
    }
  }

  void _startRefreshTimer() {
    _stopRefreshTimer();
    final interval = refreshInterval;
    if (interval == null || _isClosed || !_isForeground) return;
    _refreshTimer = Timer.periodic(interval, (_) {
      if (_isClosed || !_isForeground) return;
      if (_connectivity.isOnline.value) unawaited(refresh());
    });
  }

  void _stopRefreshTimer() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isClosed) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _isForeground = false;
      _stopRefreshTimer();
      return;
    }
    if (state == AppLifecycleState.resumed && !_isForeground) {
      _isForeground = true;
      _startRefreshTimer();
      if (_connectivity.isOnline.value) {
        unawaited(refresh());
      }
    }
  }

  Future<void> load() => _fetch(showLoading: true);

  @override
  Future<void> refresh() => _fetch(showLoading: false);

  bool _isSessionValid(String startUserId) =>
      !_isClosed &&
      _session.isAuthenticated &&
      _session.userId.value == startUserId;

  /// True while the values being written still belong to this controller, the
  /// same authenticated user, and the family the fetch started for.
  bool _isStillCurrent(String? familyId, {required String startUserId}) =>
      _isSessionValid(startUserId) &&
      _session.activeFamily.value?.id == familyId;

  /// True only for the newest fetch started: a superseded fetch must not touch
  /// the shared error / loading / reload state on its way out.
  bool _owns(int generation) => !_isClosed && _generation == generation;

  Future<void> _fetch({required bool showLoading}) async {
    if (_isClosed) return;
    if (!_session.isAuthenticated) {
      isLoading.value = false;
      isRefreshing.value = false;
      return;
    }
    final startUserId = _session.userId.value;
    final requestedFamilyId = _session.activeFamily.value?.id;
    if (_isFetching && _runningFamilyId == requestedFamilyId) {
      _reloadRequested = true;
      return;
    }
    final generation = ++_generation;
    _runningFamilyId = requestedFamilyId;
    _isFetching = true;
    isOffline.value = !_connectivity.isOnline.value;
    if (!_connectivity.isOnline.value) {
      if (family.value == null && devices.isEmpty) {
        error.value = AppException.network();
      }
      isLoading.value = false;
      isRefreshing.value = false;
      _isFetching = false;
      return;
    }

    if (showLoading) {
      isLoading.value = true;
    } else {
      isRefreshing.value = true;
    }
    error.value = null;
    try {
      var activeFamily = _session.activeFamily.value;
      if (activeFamily == null) {
        final families = await _familyRepository.fetchMyFamilies();
        if (!_owns(generation) || !_isSessionValid(startUserId)) return;
        final resolved = families.isEmpty ? null : families.first;
        // Another path may have chosen a family while this fetch was in flight;
        // prefer what the session holds now instead of clobbering it with the
        // list this (possibly stale) request returned.
        activeFamily = _session.activeFamily.value ?? resolved;
        if (activeFamily != null && _session.activeFamily.value == null) {
          _session.setActiveFamily(activeFamily);
        }
      }
      final loadedFamilyId = activeFamily?.id;
      if (!_owns(generation) ||
          !_isStillCurrent(loadedFamilyId, startUserId: startUserId)) {
        return;
      }
      if (activeFamily == null) {
        family.value = null;
        children.clear();
        devices.clear();
        policies.clear();
        lastRefreshedAt.value = DateTime.now();
        return;
      }

      final members = await _familyRepository.fetchMembers(activeFamily.id);
      if (!_owns(generation) ||
          !_isStillCurrent(loadedFamilyId, startUserId: startUserId)) {
        return;
      }

      final loadedDevices = await _deviceRepository.fetchDevices(activeFamily.id);
      if (!_owns(generation) ||
          !_isStillCurrent(loadedFamilyId, startUserId: startUserId)) {
        return;
      }

      final resolvedPolicies = <String, DevicePolicy>{};
      for (final device in loadedDevices) {
        try {
          final policy = await _policyRepository.fetchLatestPolicy(device.id);
          if (policy != null) resolvedPolicies[device.id] = policy;
        } on AppException {
          // The card falls back to "status not available"; no value is invented.
        }
        if (!_owns(generation) ||
            !_isStillCurrent(loadedFamilyId, startUserId: startUserId)) {
          return;
        }
      }

      // Commit all state together after required fetches succeed so a partial
      // initial failure does not leave family.value set with empty children/devices.
      family.value = activeFamily;
      children.assignAll(
        members.where((member) => member.isActive && member.isChild),
      );
      devices.assignAll(loadedDevices);
      policies.assignAll(resolvedPolicies);
      lastRefreshedAt.value = DateTime.now();
    } on AppException catch (exception) {
      // Only the newest fetch may paint an error: a superseded request failing
      // after a newer one succeeded must leave the newer state intact.
      if (_owns(generation) && _isSessionValid(startUserId)) {
        error.value = exception;
      }
    } catch (exception) {
      if (_owns(generation) && _isSessionValid(startUserId)) {
        error.value = AppException.from(exception);
      }
    } finally {
      if (_owns(generation)) {
        isLoading.value = false;
        isRefreshing.value = false;
        _isFetching = false;
        isOffline.value = !_connectivity.isOnline.value;
        final retry = _reloadRequested;
        _reloadRequested = false;
        if (retry && !_isClosed && _session.isAuthenticated) {
          await _fetch(showLoading: false);
        }
      }
    }
  }

  String displayNameFor(Device device) {
    for (final child in children) {
      if (child.userId == device.childUserId) return child.displayName;
    }
    return device.displayName;
  }

  List<Device> get devicesWithoutChildren => devices
      .where((device) => !children.any((child) => child.userId == device.childUserId))
      .toList(growable: false);

  List<FamilyMember> get childrenWithoutDevice => children
      .where((child) => !devices.any((device) => device.childUserId == child.userId))
      .toList(growable: false);

  String policySummaryFor(Device device) => policySummary(
        devicePolicyVersion: device.policyVersion,
        policy: policies[device.id],
        enforcementAvailable: !appSuspensionUnsupported(device),
      );

  String enforcementLabelFor(Device device) =>
      enforcementModeLabel(device.enforcementMode);
}
