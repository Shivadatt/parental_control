// ignore_for_file: prefer_initializing_formals

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:get/get.dart' hide navigator;

import '../../core/errors/app_exception.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/json_utils.dart';
import '../../data/models/remote_session.dart';
import '../../data/repositories/repository_contracts.dart';
import '../../data/services/device_admin_service.dart';
import '../../data/services/session_service.dart';
import 'remote_session_registry.dart';

typedef SpeakerphoneHandler = Future<void> Function(bool enabled);
typedef PeerConnectionFactory =
    Future<RTCPeerConnection> Function(Map<String, dynamic> configuration);
typedef UserMediaCapture =
    Future<MediaStream> Function(Map<String, dynamic> constraints);

/// What [RemoteSessionController.join] must do with media that may already
/// exist when it is asked to connect.
///
/// Extracted as a pure value so the single-peer guarantee can be tested without
/// a real `RTCPeerConnection`.
enum PeerJoinDecision {
  /// No peer and no local media: build a fresh connection.
  create,

  /// A previous peer and/or local stream survived an earlier attempt but no
  /// capture is live (for example an interrupted child share): release them
  /// first, then build.
  replace,

  /// A live peer already exists (or a parent peer that is never replaced):
  /// this join is a no-op and must not create a second connection.
  noOp,
}

/// Lifecycle state separating signaling/ICE from actual media readiness.
enum MediaReadinessState {
  idle,
  requesting,
  signalingConnected,
  mediaInitializing,
  mediaReady,
  blocked,
  unavailable,
  failed,
  ending,
  ended,
}

/// Truthful composite availability and remote-assistance lifecycle state.
///
/// Device reachability, background restrictions, pending requests, user action
/// requirements, and actual media flow remain strictly separate states.
enum BackgroundAvailabilityState {
  onlineActive,
  onlineBackground,
  backgroundRestricted,
  heartbeatStale,
  deviceUnreachable,
  sessionRequestPending,
  userActionRequired,
  audioStarting,
  audioLive,
  videoStarting,
  videoLive,
  mediaInterrupted,
  permissionDenied,
  permissionRevoked,
  serviceError;

  String get label => switch (this) {
        BackgroundAvailabilityState.onlineActive => 'Online (active)',
        BackgroundAvailabilityState.onlineBackground => 'Online (background)',
        BackgroundAvailabilityState.backgroundRestricted =>
          'Background restricted',
        BackgroundAvailabilityState.heartbeatStale => 'Heartbeat stale',
        BackgroundAvailabilityState.deviceUnreachable => 'Device unreachable',
        BackgroundAvailabilityState.sessionRequestPending =>
          'Request pending — waiting for child',
        BackgroundAvailabilityState.userActionRequired =>
          'User action required on child device',
        BackgroundAvailabilityState.audioStarting => 'Audio starting',
        BackgroundAvailabilityState.audioLive => 'Audio live',
        BackgroundAvailabilityState.videoStarting => 'Video starting',
        BackgroundAvailabilityState.videoLive => 'Video live',
        BackgroundAvailabilityState.mediaInterrupted => 'Media interrupted',
        BackgroundAvailabilityState.permissionDenied => 'Permission denied',
        BackgroundAvailabilityState.permissionRevoked => 'Permission revoked',
        BackgroundAvailabilityState.serviceError => 'Service error',
      };
}

/// Pure resolver for [BackgroundAvailabilityState]. Never infers live media
/// from a running service or an `accepted` server session row alone.
BackgroundAvailabilityState resolveBackgroundAvailabilityState({
  required SessionKind kind,
  required bool hasActivePeer,
  required bool isConnected,
  required bool isAudioFlowing,
  required bool isVideoFlowing,
  required bool hasFirstVideoFrame,
  required bool isLeaseUnconfirmed,
  required bool permissionDenied,
  required bool permissionRevoked,
  required bool serviceError,
  required bool userActionRequired,
  required bool backgroundRestricted,
  required bool sessionRequestPending,
  required bool isChildForeground,
  required bool isHeartbeatStale,
  required bool isDeviceUnreachable,
}) {
  if (permissionRevoked) return BackgroundAvailabilityState.permissionRevoked;
  if (permissionDenied) return BackgroundAvailabilityState.permissionDenied;
  if (serviceError) return BackgroundAvailabilityState.serviceError;
  if (userActionRequired) return BackgroundAvailabilityState.userActionRequired;

  if (hasActivePeer) {
    if (!isConnected || isLeaseUnconfirmed) {
      return BackgroundAvailabilityState.mediaInterrupted;
    }
    if (kind == SessionKind.video) {
      if (isVideoFlowing && hasFirstVideoFrame) {
        return BackgroundAvailabilityState.videoLive;
      }
      return BackgroundAvailabilityState.videoStarting;
    }
    if (isAudioFlowing) {
      return BackgroundAvailabilityState.audioLive;
    }
    return BackgroundAvailabilityState.audioStarting;
  }

  if (sessionRequestPending) {
    return BackgroundAvailabilityState.sessionRequestPending;
  }
  if (isDeviceUnreachable) return BackgroundAvailabilityState.deviceUnreachable;
  if (isHeartbeatStale) return BackgroundAvailabilityState.heartbeatStale;
  if (backgroundRestricted) {
    return BackgroundAvailabilityState.backgroundRestricted;
  }
  return isChildForeground
      ? BackgroundAvailabilityState.onlineActive
      : BackgroundAvailabilityState.onlineBackground;
}

/// Numeric, non-content media counters sampled from WebRTC statistics.
///
/// Only counters and timestamp deltas are kept; payloads, audio and any other
/// media content are never read or stored.
class MediaStatsSnapshot {
  const MediaStatsSnapshot({
    required this.sampledAt,
    this.packetsSent = 0,
    this.bytesSent = 0,
    this.packetsReceived = 0,
    this.bytesReceived = 0,
    this.rtpTimestamp,
    this.rtpTimestampDelta = 0,
    this.videoPacketsSent = 0,
    this.videoBytesSent = 0,
    this.videoPacketsReceived = 0,
    this.videoBytesReceived = 0,
    this.videoFramesSent = 0,
    this.videoFramesDecoded = 0,
    this.videoTimestampDelta = 0,
    this.audioHealthy = false,
    this.videoHealthy = false,
    this.audioStale = false,
    this.videoStale = false,
  });

  final DateTime sampledAt;
  final int packetsSent;
  final int bytesSent;
  final int packetsReceived;
  final int bytesReceived;

  /// Last RTP timestamp reported by the active audio reports, if any.
  final int? rtpTimestamp;
  final int rtpTimestampDelta;

  final int videoPacketsSent;
  final int videoBytesSent;
  final int videoPacketsReceived;
  final int videoBytesReceived;
  final int videoFramesSent;
  final int videoFramesDecoded;
  final int videoTimestampDelta;
  final bool audioHealthy;
  final bool videoHealthy;
  final bool audioStale;
  final bool videoStale;
}

/// One side of a consented assistance session.
///
/// The parent creates the offer; the child answers from its own visible screen.
/// Media is opened only from [join], which first verifies that the child has
/// accepted (or the session is already active) and has not expired. Nothing is
/// recorded, captured, or sent before that tap.
///
/// Capture ordering on the child device is strict: permissions (including the
/// Android 13 notification permission) and the microphone foreground service
/// are confirmed *before* `getUserMedia`, so audio can never run without the
/// visible microphone notification Android requires.
///
/// For audio assistance, the Parent is strictly receive-only: the Parent never
/// requests microphone permission or captures local audio. Incoming audio from
/// the Child is routed to the Parent loudspeaker.
class RemoteSessionController extends GetxController {
  RemoteSessionController({
    required RemoteSessionRepository remoteSessionRepository,
    required SessionService session,
    required DeviceAdminService deviceAdmin,
    required this.sessionId,
    required this.role,
    SpeakerphoneHandler? speakerphoneHandler,
    PeerConnectionFactory? peerConnectionFactory,
    UserMediaCapture? userMediaCapture,
    RemoteConsentRepository? remoteConsentRepository,
    RTCVideoRenderer? remoteRenderer,
    Duration serviceStartTimeout = const Duration(seconds: 5),
    Duration permissionPollInterval = const Duration(seconds: 2),
    Duration iceDisconnectGrace = const Duration(seconds: 3),
    List<Duration> iceRestartBackoff = const [
      Duration(seconds: 2),
      Duration(seconds: 5),
    ],
    Duration iceRestartAttemptCap = const Duration(seconds: 20),
    List<Duration> signalRetryBackoff = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
      Duration(seconds: 8),
      Duration(seconds: 16),
    ],
    Duration statsSampleInterval = const Duration(seconds: 5),
    Duration audioFlowGrace = const Duration(seconds: 12),
    Duration audioIdleTimeout = const Duration(seconds: 8),
    Duration mediaStartupTimeout = const Duration(seconds: 15),
    Duration captureHeartbeatInterval = const Duration(seconds: 10),
    Duration leaseRenewInterval = const Duration(seconds: 30),
    Duration childReadyCooldown = const Duration(seconds: 3),
    Duration rejoinDebounce = const Duration(seconds: 2),
    bool enableServerChildHeartbeat = false,
    bool suppressParentLeaseRenewForTest = false,
    Stream<List<ConnectivityResult>>? connectivityStream,
    AppLifecycleState? Function()? lifecycleStateProvider,
    Duration networkRecoveryDebounce = const Duration(seconds: 1),
    int maxNetworkRecoveryAttempts = 3,
  }) : _remoteSessionRepository = remoteSessionRepository,
       _remoteConsentRepository = remoteConsentRepository,
       _session = session,
       _deviceAdmin = deviceAdmin,
       _speakerphoneHandler = speakerphoneHandler,
       _peerConnectionFactory = peerConnectionFactory,
       _userMediaCapture = userMediaCapture,
       _serviceStartTimeout = serviceStartTimeout,
       _permissionPollInterval = permissionPollInterval,
       _iceDisconnectGrace = iceDisconnectGrace,
       _iceRestartBackoff = List<Duration>.unmodifiable(iceRestartBackoff),
       _iceRestartAttemptCap = iceRestartAttemptCap,
       _signalRetryBackoff = List<Duration>.unmodifiable(signalRetryBackoff),
       _statsSampleInterval = statsSampleInterval,
       _audioFlowGrace = audioFlowGrace,
       _audioIdleTimeout = audioIdleTimeout,
       _mediaStartupTimeout = mediaStartupTimeout,
       _captureHeartbeatInterval = captureHeartbeatInterval,
       _leaseRenewInterval = leaseRenewInterval,
       _childReadyCooldown = childReadyCooldown,
       _rejoinDebounce = rejoinDebounce,
       _enableServerChildHeartbeat = enableServerChildHeartbeat,
       _suppressParentLeaseRenewForTest =
           kDebugMode && suppressParentLeaseRenewForTest,
       _connectivityStream = connectivityStream,
       _lifecycleStateProvider =
           lifecycleStateProvider ?? _defaultLifecycleState,
       _networkRecoveryDebounce = networkRecoveryDebounce,
       _maxNetworkRecoveryAttempts = maxNetworkRecoveryAttempts,
       remoteRenderer = remoteRenderer ?? RTCVideoRenderer() {
    // Subscribe here as well as in [onInit]: tests and route transitions can
    // construct the controller without GetX calling onInit, and the service
    // start handshake must never miss its confirmation event.
    _subscribeNativeEvents();
  }

  final RemoteSessionRepository _remoteSessionRepository;
  final RemoteConsentRepository? _remoteConsentRepository;
  final SessionService _session;
  final DeviceAdminService _deviceAdmin;
  final SpeakerphoneHandler? _speakerphoneHandler;
  final PeerConnectionFactory? _peerConnectionFactory;
  final UserMediaCapture? _userMediaCapture;
  final String sessionId;
  final String role;

  final Duration _serviceStartTimeout;
  final Duration _permissionPollInterval;
  final Duration _iceDisconnectGrace;
  final List<Duration> _iceRestartBackoff;
  final Duration _iceRestartAttemptCap;
  final List<Duration> _signalRetryBackoff;
  final Duration _statsSampleInterval;
  final Duration _audioFlowGrace;
  final Duration _audioIdleTimeout;
  final Duration _mediaStartupTimeout;
  final Duration _captureHeartbeatInterval;
  final Duration _leaseRenewInterval;
  final Duration _childReadyCooldown;
  final bool _enableServerChildHeartbeat;
  final bool _suppressParentLeaseRenewForTest;
  final Stream<List<ConnectivityResult>>? _connectivityStream;
  final AppLifecycleState? Function() _lifecycleStateProvider;
  final Duration _networkRecoveryDebounce;
  final int _maxNetworkRecoveryAttempts;

  static AppLifecycleState? _defaultLifecycleState() {
    try {
      return WidgetsBinding.instance.lifecycleState;
    } catch (_) {
      return null;
    }
  }

  /// Minimum spacing between two child rejoin ("this phone is ready") offers.
  /// Recovery retries that are already spaced by [iceRestartBackoff] are
  /// normally outside this window; this guard exists so a flapping network
  /// cannot emit duplicate offers back to back.
  final Duration _rejoinDebounce;

  final Rxn<RemoteSession> session = Rxn<RemoteSession>();
  final RTCVideoRenderer remoteRenderer;
  final RxBool isLoading = true.obs;
  final Rxn<AppException> error = Rxn<AppException>();
  final Rxn<AppException> actionError = Rxn<AppException>();
  final Rxn<AppException> realtimeError = Rxn<AppException>();
  final Rxn<AppException> iceError = Rxn<AppException>();
  final Rxn<IceConfig> iceConfig = Rxn<IceConfig>();
  final RxBool isJoining = false.obs;
  final RxBool isResponding = false.obs;
  final RxBool isEnding = false.obs;
  final RxBool hasActivePeer = false.obs;
  final RxBool isConnected = false.obs;

  /// True only while audio RTP packets are actually moving (outbound on the
  /// child, inbound on the parent). ICE/DTLS "connected" is not proof that
  /// media flows, so every "live" label in the UI requires this.
  final RxBool isMediaFlowing = false.obs;
  final RxBool isAudioFlowing = false.obs;
  final RxBool isVideoFlowing = false.obs;
  final RxBool isRemoteVideoActive = false.obs;
  final RxBool hasFirstVideoFrame = false.obs;
  final Rx<MediaReadinessState> mediaReadiness = MediaReadinessState.idle.obs;
  final Rx<MediaReadinessState> audioReadiness = MediaReadinessState.idle.obs;
  final Rx<MediaReadinessState> videoReadiness = MediaReadinessState.idle.obs;
  final RxnString mediaBlockReason = RxnString();
  final RxBool userActionRequired = false.obs;
  final RxnString userActionReason = RxnString();
  final Rx<MediaDomainHealth> childCaptureHealth =
      const MediaDomainHealth().obs;
  final Rx<MediaDomainHealth> parentViewerHealth =
      const MediaDomainHealth().obs;
  final RxInt serverChildHeartbeatSeq = 0.obs;
  final RxBool isServerChildHeartbeatUnconfirmed = false.obs;
  final RxBool permissionDenied = false.obs;

  /// Mirrors the private capture flag for the UI. The microphone can be open
  /// while audio RTP has not started yet, so "mic on" must never be derived
  /// from [isMediaFlowing].
  final RxBool isCapturing = false.obs;

  /// True when Android reported that the assistance task was removed (Recents
  /// swipe, or the old `task_removed` stop reason) while the microphone
  /// foreground service kept running. The UI is gone but the consented session
  /// and capture are still live; this is not a termination signal.
  final RxBool childUiDetached = false.obs;

  final RxnString connectionWarning = RxnString();
  final Rx<DateTime> now = DateTime.now().obs;

  /// Last numeric media counters. Never contains media content.
  final Rx<MediaStatsSnapshot?> mediaStats = Rx<MediaStatsSnapshot?>(null);

  /// Truthful terminal error for a failed [endSession] or [withdrawConsent]
  /// server confirmation.
  final RxnString endErrorText = RxnString();

  /// True when a Parent active-lease renewal attempt failed or the required
  /// Package 6 server lifecycle state is unconfirmed.
  final RxBool isLeaseUnconfirmed = false.obs;
  final RxnString leaseWarning = RxnString();

  /// Number of Parent active-lease renewals intentionally suppressed by the
  /// debug/test-only hook. Never incremented in profile/release builds.
  final RxInt suppressedLeaseRenewCount = 0.obs;

  StreamSubscription<RemoteSession>? _sessionSubscription;
  StreamSubscription<List<WebRtcSignal>>? _signalSubscription;
  StreamSubscription<Map<String, dynamic>>? _nativeEventSubscription;
  RTCPeerConnection? _peer;
  MediaStream? _localStream;
  RTCSessionDescription? _pendingOffer;
  final List<RTCIceCandidate> _pendingIce = <RTCIceCandidate>[];
  bool _remoteDescriptionSet = false;
  Timer? _ticker;
  Timer? _permissionTimer;
  Timer? _statsTimer;
  Timer? _mediaStartupTimer;
  Timer? _iceGraceTimer;
  Timer? _iceRetryTimer;
  Timer? _iceAttemptTimer;
  Timer? _signalRetryTimer;
  final Set<String> _processedSignals = <String>{};
  bool _rendererInitialized = false;
  bool _rendererDisposed = false;
  bool _speakerphoneActive = false;
  bool _iceLoading = false;
  bool _isClosed = false;
  bool _nativeEventsSubscribed = false;
  int _joinToken = 0;
  int _signalGeneration = 0;
  int _signalRetryAttempt = 0;
  bool _signalTerminal = false;
  int _iceRestartAttempts = 0;
  bool _permissionCheckInFlight = false;
  bool _fatalCaptureFailure = false;
  bool _terminalLocked = false;
  bool _childStoppedSession = false;
  int _nativeGeneration = 0;
  Timer? _leaseRenewTimer;
  bool _leaseRenewInFlight = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  Timer? _networkRecoveryDebounceTimer;
  bool _hadUsableNetwork = true;
  bool _pendingNetworkRecovery = false;
  bool _pendingOfferRecovery = false;
  bool _networkRecoveryInFlight = false;
  int _networkRecoveryAttempts = 0;
  int _childOfferRecoveryAttempts = 0;

  bool get _isVideoSession =>
      (session.value?.kind ?? SessionKind.audio) == SessionKind.video;

  String get _mediaSubjectLabel =>
      _isVideoSession ? 'camera and microphone' : 'microphone';

  String get _mediaServiceLabel => _isVideoSession
      ? 'camera and microphone foreground service'
      : 'microphone foreground service';

  String get _mediaSubjectCapitalized =>
      _isVideoSession ? 'Camera and microphone' : 'Microphone';

  BackgroundAvailabilityState get availabilityState {
    final current = session.value;
    final code = actionError.value?.code;
    final isPermissionRevoked = code == 'permission_revoked';
    final isServiceError =
        code == 'microphone_service_failed' || code == 'video_service_failed';
    return resolveBackgroundAvailabilityState(
      kind: current?.kind ?? SessionKind.audio,
      hasActivePeer: hasActivePeer.value,
      isConnected: isConnected.value,
      isAudioFlowing: isAudioFlowing.value,
      isVideoFlowing: isVideoFlowing.value,
      hasFirstVideoFrame: hasFirstVideoFrame.value,
      isLeaseUnconfirmed: isLeaseUnconfirmed.value,
      permissionDenied: permissionDenied.value && !isPermissionRevoked,
      permissionRevoked: isPermissionRevoked,
      serviceError: isServiceError,
      userActionRequired: userActionRequired.value,
      backgroundRestricted: code == 'background_restricted',
      sessionRequestPending:
          current != null &&
          (current.status == RemoteSessionStatus.requested ||
              current.status == RemoteSessionStatus.accepted) &&
          !current.isExpired &&
          !hasActivePeer.value,
      isChildForeground:
          _lifecycleStateProvider() == AppLifecycleState.resumed,
      isHeartbeatStale: false,
      isDeviceUnreachable: false,
    );
  }

  /// True between sending an offer and applying its answer. An answer that
  /// arrives while no local offer is pending belongs to a previous negotiation
  /// (for example one replayed from the signaling table) and must not replace
  /// the current remote description.
  bool _localOfferPending = false;
  DateTime? _localOfferSentAt;

  /// Monotonic negotiation id carried in offer/answer payloads. Stored rows
  /// are replayed on every subscribe, so an answer must be matched to the
  /// offer it actually belongs to; timestamps would depend on clock skew.
  int _negotiationGeneration = 0;
  int? _pendingOfferGeneration;

  /// Signals created before this controller existed describe an earlier
  /// negotiation (a dead peer, a previous process). The signaling repository
  /// replays stored rows on every subscribe, so offers older than this horizon
  /// are ignored instead of being answered by a fresh peer. Ten seconds of
  /// slack absorbs small client/server clock differences.
  DateTime _signalHorizon = DateTime.now().subtract(
    const Duration(seconds: 10),
  );
  DateTime? _latestRemoteSignalAt;

  DateTime? _lastChildReadyAt;
  bool _childReadyRecoveryInFlight = false;
  int _recoveryJoinAttempts = 0;
  int _readyRestartAttempts = 0;
  static const int _maxRecoveryJoins = 6;
  static const int _maxReadyRestarts = 4;

  /// Monotonic elapsed clock for all local media-health deadlines.
  final Stopwatch _mediaClock = Stopwatch()..start();
  Duration? _connectedAtElapsed;
  Duration? _lastAudioPacketElapsed;
  Duration? _lastVideoPacketElapsed;
  bool _audioStale = false;
  bool _videoStale = false;
  bool _consentCheckInFlight = false;
  bool _checkedStaleAudioConsent = false;
  bool _checkedStaleVideoConsent = false;
  int? _lastRemoteOfferGen;
  Future<void>? _renegotiationChain;
  final RxBool isRenegotiating = false.obs;
  final RxnString renegotiationError = RxnString();
  static const String _networkInterruptedWarning =
      'Network connection interrupted. Attempting to reconnect...';

  @visibleForTesting
  int get negotiationGenerationForTest => _negotiationGeneration;

  @visibleForTesting
  int? get pendingOfferGenerationForTest => _pendingOfferGeneration;

  @visibleForTesting
  bool get localOfferPendingForTest => _localOfferPending;

  @visibleForTesting
  void setLocalOfferPendingForTest(bool value) => _localOfferPending = value;

  @visibleForTesting
  Future<void> applySignalForTest(RTCPeerConnection peer, WebRtcSignal signal) {
    _peer ??= peer;
    return _applySignal(peer, signal);
  }

  @visibleForTesting
  Future<void> revokeModalityConsentForTest(
    SessionKind kind, {
    RTCPeerConnection? peer,
    MediaStream? localStream,
  }) async {
    if (peer != null) _peer = peer;
    if (localStream != null) {
      _localStream = localStream;
      _captureActive = true;
    }
    await revokeModalityConsent(kind);
  }

  int _serverHeartbeatSequence = 0;
  int _nativeHeartbeatSequence = 0;
  bool _nativeInvalidationSent = false;
  bool _serverHeartbeatInFlight = false;
  Timer? _captureHeartbeatTimer;

  /// True only after Android confirmed the microphone foreground service.
  bool _serviceConfirmed = false;

  /// True from a confirmed native service start until it is stopped once.
  ///
  /// Teardown uses this snapshot to release the service exactly once, even when
  /// `_serviceConfirmed` was already cleared by the failure path that triggered
  /// the teardown.
  bool _nativeServiceRunning = false;

  /// Serializes [_teardownMedia] so a second caller awaits the first release
  /// instead of stopping the same tracks and peer twice.
  Future<void>? _teardownFuture;

  /// Child rejoin-offer debounce state. `_rejoinOfferInFlight` covers an offer
  /// whose `sendSignal` has not completed yet, so a duplicate cannot be queued
  /// behind it.
  bool _rejoinOfferInFlight = false;
  DateTime? _lastRejoinOfferAt;

  /// True while local capture tracks owned by this controller are running.
  bool _captureActive = false;

  Completer<bool>? _serviceStartCompleter;
  String? _serviceStartFailureReason;

  bool get hasContext => sessionId.isNotEmpty;

  /// Strict role checks. An empty/unknown role is treated as view-only and is
  /// never allowed to capture audio (fail closed).
  bool get isParentRole => role.trim().toLowerCase() == 'parent';
  bool get isChildRole => role.trim().toLowerCase() == 'child';
  bool get isValidRole => isParentRole || isChildRole;
  bool get isViewOnly => !isValidRole;

  bool get isExpired => session.value?.isExpired ?? false;
  bool get isAcceptedTimedOut =>
      session.value?.status == RemoteSessionStatus.accepted &&
      (session.value?.isAcceptedTimedOut ?? false);

  /// Pure single-peer decision for a `join`/`reconnect` request.
  ///
  /// - Nothing owned yet: [PeerJoinDecision.create].
  /// - A peer or local stream survived but no capture is live: the child may
  ///   rebuild, and the old media is released first
  ///   ([PeerJoinDecision.replace]).
  /// - Capture is still live, or this is the receive-only parent: never create a
  ///   second peer ([PeerJoinDecision.noOp]).
  static PeerJoinDecision decidePeerJoin({
    required bool hasPeer,
    required bool hasLocalMedia,
    required bool isChild,
    required bool captureActive,
  }) {
    if (!hasPeer && !hasLocalMedia) return PeerJoinDecision.create;
    if (captureActive) return PeerJoinDecision.noOp;
    if (!isChild) return PeerJoinDecision.noOp;
    return PeerJoinDecision.replace;
  }

  /// Consent withdrawn locally: the microphone/camera are off on this phone
  /// while the server session may still be open.
  final RxBool sharingStopped = false.obs;

  /// Transient media pause after ICE recovery exhaustion on an open,
  /// consented session (distinct from [sharingStopped] consent withdrawal).
  final RxBool pausedForConnectionLoss = false.obs;
  final RxBool cameraRevokedInSession = false.obs;
  final RxBool microphoneRevokedInSession = false.obs;

  bool get canJoin {
    final current = session.value;
    if (!isValidRole ||
        isJoining.value ||
        _terminalLocked ||
        _childStoppedSession ||
        sharingStopped.value ||
        current == null) {
      return false;
    }
    if (current.status == RemoteSessionStatus.requested) return false;
    if (current.status == RemoteSessionStatus.accepted &&
        current.isAcceptedTimedOut) {
      return false;
    }
    // Single-peer rule: parent never replaces a live peer; child can rebuild
    // only after a transient non-stop disconnect on an open session.
    return (!hasActivePeer.value || (isChildRole && !isCaptureActive)) &&
        (current.status == RemoteSessionStatus.accepted ||
            current.status == RemoteSessionStatus.active);
  }

  /// Ending the server session is the parent's authority. The child can only
  /// stop local capture ([withdrawConsent]).
  bool get canEnd {
    final current = session.value;
    return isParentRole && current != null && current.status.isOpen;
  }

  /// True for any consented session this child can withdraw consent from.
  ///
  /// The control must not disappear just because ICE recovery already tore the
  /// media down or because the peer was never established: the session stays
  /// open until the parent ends it, and the child must always be able to see
  /// and use its consent-withdrawal control. [withdrawConsent] is idempotent
  /// when nothing is capturing.
  bool get canStopSharing {
    final current = session.value;
    return isChildRole &&
        current != null &&
        (current.status == RemoteSessionStatus.accepted ||
            current.status == RemoteSessionStatus.active) &&
        !current.isExpired;
  }

  /// True only while local tracks are live *and* (on the child) Android has
  /// confirmed the microphone foreground service. The UI must use
  /// [isMediaFlowing] rather than this getter to claim that audio is live.
  bool get isMediaLive {
    if (isParentRole) return hasActivePeer.value && isConnected.value;
    if (!isChildRole) return false;
    return hasActivePeer.value &&
        _captureActive &&
        _serviceConfirmed &&
        _localStream != null;
  }

  /// True while this child phone owns live microphone (and camera) tracks.
  ///
  /// This is local capture state only: it is true as soon as `getUserMedia`
  /// returned and the microphone service is confirmed, even if no audio RTP
  /// has reached the parent yet. The UI must use this — never [isMediaFlowing]
  /// — to say whether the microphone is on.
  bool get isCaptureActive =>
      isChildRole && isCapturing.value && _serviceConfirmed;

  void _setCaptureActive(bool value) {
    _captureActive = value;
    if (isCapturing.value != value) isCapturing.value = value;
    _refreshDomainHealth();
  }

  /// ICE is up but no audio RTP has arrived yet, and the grace period has not
  /// elapsed (monotonic clock).
  bool get isCheckingAudio {
    if (!hasActivePeer.value || !isConnected.value || isAudioFlowing.value) {
      return false;
    }
    final since = _connectedAtElapsed;
    if (since == null) return true;
    return (_mediaClock.elapsed - since) < _audioFlowGrace;
  }

  /// ICE reports connected, the grace period elapsed, and still no audio RTP
  /// (monotonic clock).
  bool get audioUnavailable {
    if (!hasActivePeer.value || !isConnected.value || isAudioFlowing.value) {
      return false;
    }
    final since = _connectedAtElapsed;
    if (since == null) return false;
    return (_mediaClock.elapsed - since) >= _audioFlowGrace;
  }

  /// User-visible reason when the server could not confirm the end.
  String? get endError => endErrorText.value;

  /// Read-only numeric snapshot for diagnostics/tests.
  MediaStatsSnapshot? get mediaStatsSnapshot => mediaStats.value;

  /// What the status chip says.
  ///
  /// Only the branch for a server-active session can ever say anything that
  /// implies live media, and each of those labels requires
  /// [hasActivePeer] — a lone server status never reads as "live". A terminal
  /// server state always wins (it can only come from the server, never from a
  /// local reconnect in progress), so this never says "ended" while a
  /// reconnect window is still open, and never hides an end behind
  /// "Sharing stopped".
  String get statusLabel {
    final current = session.value;
    if (current == null) return 'Unknown';
    if (current.status == RemoteSessionStatus.requested && current.isExpired) {
      return 'Request expired';
    }
    if (current.status == RemoteSessionStatus.accepted &&
        current.isAcceptedTimedOut) {
      return 'Timed out';
    }
    if (current.status.isTerminal) return current.status.label;
    if (sharingStopped.value) return 'Sharing stopped';
    if (pausedForConnectionLoss.value) return 'Connection paused';
    if (current.status == RemoteSessionStatus.active) {
      if (isParentRole && isLeaseUnconfirmed.value) {
        return 'Lease unconfirmed';
      }
      if (isJoining.value) return 'Connecting';
      if (hasActivePeer.value) {
        final partialConsentRevoked =
            isParentRole &&
            (microphoneRevokedInSession.value != cameraRevokedInSession.value);
        if (!isConnected.value &&
            !(partialConsentRevoked && isMediaFlowing.value)) {
          return 'Reconnecting';
        }
        if (isMediaFlowing.value) return 'Active';
        return audioUnavailable ? 'Audio unavailable' : 'Checking audio…';
      }
      return 'Session active';
    }
    return current.status.label;
  }

  /// Lifetime of the session, worded per policy.
  ///
  /// Only pre-active (`requested` or `accepted`) states carry a timeout; once
  /// active, the session has no fixed maximum duration and runs until ended.
  String get sessionDurationLabel {
    final current = session.value;
    if (current == null) return '—';
    if (current.status == RemoteSessionStatus.requested) {
      final remaining = current.remaining;
      if (remaining == null || remaining == Duration.zero) return 'Expired';
      return 'Waiting for server activation (${formatDurationMs(remaining.inMilliseconds)} left)';
    }
    if (current.status == RemoteSessionStatus.accepted) {
      if (current.isAcceptedTimedOut) {
        return 'Timed out (2 min start window passed)';
      }
      final remaining = current.remaining;
      if (remaining != null) {
        return 'Waiting to start (${formatDurationMs(remaining.inMilliseconds)} left)';
      }
      return 'Waiting to start (2 min window)';
    }
    if (current.status == RemoteSessionStatus.active) {
      return isParentRole
          ? 'Until you end the session'
          : 'Until sharing stops or guardian ends the session';
    }
    return '—';
  }

  /// Informational elapsed time since consent. Never a termination trigger.
  String get elapsedLabel {
    final current = session.value;
    final start = current?.acceptedAt;
    if (start == null) return '—';
    final elapsed = now.value.difference(start);
    if (elapsed.isNegative) return '—';
    return formatDurationMs(elapsed.inMilliseconds);
  }

  String? get turnWarning {
    final config = iceConfig.value;
    if (config == null) return null;
    if (!config.turnConfigured) {
      return 'No TURN relay is configured. Audio/video may fail to connect on '
          'networks with strict firewalls or carrier NAT.';
    }
    final warning = config.warning;
    if (warning != null && warning.trim().isNotEmpty) return warning;
    return null;
  }

  @override
  void onInit() {
    super.onInit();
    _subscribeNativeEvents();
    load();
  }

  void _subscribeNativeEvents() {
    if (_nativeEventsSubscribed) return;
    _nativeEventsSubscribed = true;
    _nativeEventSubscription = _deviceAdmin.events.listen((event) {
      // The assistance service belongs to the child capture path only. A
      // parent/view-only screen must never react to (or end because of) local
      // service events.
      if (!isChildRole) return;
      final parsed = AssistanceNativeEvent.tryParse(event);
      if (parsed != null) {
        if (parsed.sessionId != null && parsed.sessionId != sessionId) {
          return;
        }
        final expectedKind = session.value?.kind;
        if (expectedKind != null && parsed.kind != expectedKind) {
          return;
        }
        if (parsed.generation > 0 && parsed.generation < _nativeGeneration) {
          return;
        }
        switch (parsed.type) {
          case AssistanceNativeEventType.started:
            if (parsed.generation > 0) {
              _nativeGeneration = parsed.generation;
              _nativeHeartbeatSequence = 0;
            }
            _nativeInvalidationSent = false;
            _handleServiceStarted(event);
            break;
          case AssistanceNativeEventType.startFailed:
            _handleServiceFailed(event);
            break;
          case AssistanceNativeEventType.stopped:
            _handleServiceStopped(event);
            break;
          case AssistanceNativeEventType.detached:
            _handleUiDetached(event);
            break;
        }
        return;
      }

      final type = jsonString(event['type']);
      switch (type) {
        case 'audio_assistance_started':
          _handleServiceStarted(event);
          break;
        case 'audio_assistance_start_failed':
          _handleServiceFailed(event);
          break;
        case 'audio_assistance_stopped':
          _handleServiceStopped(event);
          break;
        case 'audio_assistance_detached':
          _handleUiDetached(event);
          break;
      }
    });
  }

  /// The native side reports that the child's task was removed from Recents
  /// while the microphone foreground service (and capture) kept running. This
  /// must never end the session: only an explicit stop, a permission loss or a
  /// destroyed service may do that.
  void _handleUiDetached(Map<String, dynamic> event) {
    final eventSessionId = jsonString(event['sessionId']);
    if (eventSessionId != null &&
        eventSessionId.isNotEmpty &&
        eventSessionId != sessionId) {
      return;
    }
    childUiDetached.value = true;
  }

  void _handleServiceStarted(Map<String, dynamic> event) {
    final eventSessionId = jsonString(event['sessionId']);
    if (eventSessionId != null &&
        eventSessionId.isNotEmpty &&
        eventSessionId != sessionId) {
      return;
    }
    _nativeServiceRunning = true;
    final waiter = _serviceStartCompleter;
    if (waiter != null && !waiter.isCompleted) {
      _serviceConfirmed = true;
      waiter.complete(true);
      return;
    }
    // A late/unsolicited event must not make an aborted join look live.
    if (_captureActive) _serviceConfirmed = true;
  }

  void _handleServiceFailed(Map<String, dynamic> event) {
    _serviceConfirmed = false;
    _nativeServiceRunning = false;
    final reason = jsonString(event['reason']) ?? 'unknown';
    _serviceStartFailureReason = reason;
    final waiter = _serviceStartCompleter;
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(false);
      return;
    }
    if (!hasActivePeer.value && !isJoining.value && !_captureActive) return;
    unawaited(
      _terminateForFailure(
        code: _isVideoSession
            ? 'video_service_failed'
            : 'microphone_service_failed',
        message:
            'The $_mediaServiceLabel stopped ($reason), so sharing '
            'ended on this phone. The session stays open until your guardian '
            'ends it.',
      ),
    );
  }

  void _handleServiceStopped(Map<String, dynamic> event) {
    final reason = jsonString(event['reason']) ?? 'unknown';
    if (reason == 'task_removed') {
      // An older APK reports a Recents swipe as a service stop even though the
      // foreground service keeps running. That is a detached UI, never a
      // reason to end a live consented session or release media capture.
      childUiDetached.value = true;
      return;
    }
    _serviceConfirmed = false;
    final waiter = _serviceStartCompleter;
    if (waiter != null && !waiter.isCompleted) {
      // Abort the start handshake; no capture has begun yet.
      _serviceStartFailureReason = reason;
      waiter.complete(false);
      return;
    }
    if (!hasActivePeer.value && !isJoining.value && !_captureActive) return;

    final failureCode = _isVideoSession
        ? 'video_service_failed'
        : 'microphone_service_failed';
    switch (reason) {
      case 'permission_denied':
      case 'permission_revoked':
        unawaited(
          _terminateForFailure(
            code: 'permission_revoked',
            permission: true,
            message:
                '$_mediaSubjectCapitalized permission was revoked, so sharing '
                'stopped on this phone. The $_mediaSubjectLabel will not be '
                're-opened automatically; the session stays open until your '
                'guardian ends it.',
          ),
        );
        break;
      case 'service_destroyed':
        unawaited(
          _terminateForFailure(
            code: failureCode,
            message:
                'The $_mediaServiceLabel stopped unexpectedly, so '
                'sharing stopped on this phone. The session stays open until '
                'your guardian ends it.',
          ),
        );
        break;
      case 'capture_lost':
        unawaited(
          _terminateForFailure(
            code: failureCode,
            message:
                'The $_mediaServiceLabel stopped because this phone could no '
                'longer confirm live ${_isVideoSession ? 'video and audio' : 'audio'} '
                'capture. Sharing stopped; the session stays open until your '
                'guardian ends it.',
          ),
        );
        break;
      case 'child_stopped':
        _childStoppedSession = true;
        unawaited(
          _terminateForFailure(
            code: 'sharing_stopped',
            message: 'Sharing was stopped from the assistance notification.',
          ),
        );
        break;
      default:
        unawaited(
          _terminateForFailure(
            code: failureCode,
            message:
                'The $_mediaServiceLabel stopped ($reason), so '
                'sharing stopped on this phone. The session stays open until '
                'your guardian ends it.',
          ),
        );
        break;
    }
  }

  Future<void> load({bool showLoading = true}) async {
    if (!hasContext) {
      isLoading.value = false;
      error.value = const AppException(
        AppErrorCodes.validation,
        'This screen needs a session id. Open it from the assistance list.',
      );
      return;
    }
    if (showLoading) isLoading.value = true;
    error.value = null;
    _resetSignalRetry();
    try {
      final loaded = await _remoteSessionRepository.fetchById(sessionId);
      if (loaded == null) {
        error.value = const AppException(
          AppErrorCodes.notFound,
          'This assistance session no longer exists or you cannot read it.',
        );
        return;
      }
      _applyIncomingSession(loaded);
      // A successful read proves the server state is current; a banner left
      // over from an earlier channel error must not outlive it.
      realtimeError.value = null;
      _subscribeSession();
      _afterSessionChanged();
    } catch (caught) {
      error.value = AppException.from(caught);
    } finally {
      isLoading.value = false;
    }
  }

  void _applyIncomingSession(RemoteSession updated) {
    final existing = session.value;
    if (_terminalLocked ||
        (existing != null &&
            existing.status.isTerminal &&
            !updated.status.isTerminal)) {
      return;
    }
    if (updated.status.isTerminal) {
      _terminalLocked = true;
    }
    session.value = RemoteSession(
      id: updated.id,
      familyId: updated.familyId,
      deviceId: updated.deviceId,
      parentUserId: updated.parentUserId,
      childUserId: updated.childUserId,
      kind: updated.kind,
      status: updated.status,
      requestedAt: updated.requestedAt,
      expiresAt: updated.expiresAt,
      acceptedAt: updated.acceptedAt,
      leaseExpiresAt: updated.leaseExpiresAt,
      endedAt: updated.endedAt,
      endedReason: updated.endedReason,
      consentRecorded: updated.consentRecorded,
      parentDisplayName:
          updated.parentDisplayName ?? existing?.parentDisplayName,
      childDisplayName: updated.childDisplayName ?? existing?.childDisplayName,
      deviceName: updated.deviceName ?? existing?.deviceName,
    );
  }

  void _subscribeSession() {
    unawaited(_sessionSubscription?.cancel());
    _sessionSubscription = _remoteSessionRepository
        .watchSession(sessionId)
        .listen(
          (updated) {
            if (_terminalLocked) return;
            _applyIncomingSession(updated);
            realtimeError.value = null;
            _afterSessionChanged();
          },
          onError: (Object caught) {
            realtimeError.value = AppException.from(caught);
          },
        );
  }

  /// Legacy per-session child approval is disabled in Package 3.
  ///
  /// Under OD-AV-02.19-01, persistent Child consent replaces per-session
  /// Accept/Decline prompts; un-migrated `requested` sessions fail closed.
  Future<bool> respond({required bool accept}) async {
    actionError.value = const AppException(
      AppErrorCodes.unsupported,
      'Per-session approval is replaced by persistent consent in This phone settings.',
    );
    return false;
  }

  void _afterSessionChanged() {
    final current = session.value;
    if (current == null) return;
    if (current.status.isTerminal) {
      _terminalLocked = true;
      pausedForConnectionLoss.value = false;
      _stopLeaseRenewTimer();
      _stopConnectivityWatch();
      _stopSignalWatch();
      _stopTicker();
      _stopPermissionWatch();
      _stopStatsSampling();
      unawaited(_teardownMedia());
      return;
    }
    if (current.isExpired) {
      // Pre-active timeout (`requested` or 2-minute `accepted` window). Halts
      // local waiting/startup only; never mutates server status locally.
      pausedForConnectionLoss.value = false;
      _stopLeaseRenewTimer();
      _stopConnectivityWatch();
      _stopSignalWatch();
      _stopTicker();
      _stopPermissionWatch();
      _stopStatsSampling();
      unawaited(_teardownMedia());
      return;
    }
    _startTicker();
    if (current.status == RemoteSessionStatus.active && isParentRole) {
      _startLeaseRenewTimer();
    } else {
      _stopLeaseRenewTimer();
    }
    if ((current.status == RemoteSessionStatus.accepted ||
            current.status == RemoteSessionStatus.active) &&
        !_childStoppedSession) {
      _ensureSignalWatch();
      if (isParentRole || isChildRole) {
        _startConnectivityWatch();
      }
      unawaited(_prefetchIce());
    } else {
      _stopConnectivityWatch();
      _stopSignalWatch();
    }
  }

  Future<void> _prefetchIce() async {
    if (_iceLoading || iceConfig.value != null) return;
    _iceLoading = true;
    iceError.value = null;
    try {
      iceConfig.value = await _remoteSessionRepository.fetchIceConfig(
        sessionId,
      );
    } catch (caught) {
      iceError.value = AppException.from(caught);
    } finally {
      _iceLoading = false;
    }
  }

  /// Re-arms signaling after the bounded retry budget was exhausted.
  ///
  /// An explicit refresh or join is a user-initiated new attempt, so it must
  /// not stay blocked forever by the previous attempt's terminal state.
  void _resetSignalRetry() {
    if (!_signalTerminal && _signalRetryTimer == null) return;
    _signalRetryTimer?.cancel();
    _signalRetryTimer = null;
    _signalRetryAttempt = 0;
    _signalTerminal = false;
    _signalGeneration += 1;
    unawaited(_signalSubscription?.cancel());
    _signalSubscription = null;
  }

  /// Opens the signaling stream. A stream error is retried with exponential
  /// backoff; every subscription gets a generation so callbacks from a stale
  /// subscription cannot mutate current state.
  void _ensureSignalWatch() {
    if (_isClosed || _signalTerminal) return;
    if (_signalSubscription != null || _signalRetryTimer != null) return;
    _openSignalWatch();
  }

  void _openSignalWatch() {
    final generation = ++_signalGeneration;
    _signalSubscription = _remoteSessionRepository
        .watchSignals(sessionId)
        .listen(
          (signals) {
            if (_isClosed || generation != _signalGeneration) return;
            realtimeError.value = null;
            _signalRetryAttempt = 0;
            for (final signal in signals) {
              _handleSignal(signal);
            }
          },
          onError: (Object caught) {
            _onSignalError(generation, caught);
          },
        );
  }

  void _onSignalError(int generation, Object caught) {
    if (_isClosed || generation != _signalGeneration) return;
    unawaited(_signalSubscription?.cancel());
    _signalSubscription = null;
    realtimeError.value = AppException.from(caught);
    if (_signalRetryAttempt >= _signalRetryBackoff.length) {
      _signalTerminal = true;
      realtimeError.value = const AppException(
        AppErrorCodes.network,
        'Live session signaling could not be restored after 5 attempts. The '
        'session is still open on the server; refresh to retry, or let the '
        'parent end it.',
      );
      return;
    }
    final delay = _signalRetryBackoff[_signalRetryAttempt];
    _signalRetryAttempt += 1;
    _signalRetryTimer?.cancel();
    _signalRetryTimer = Timer(delay, () {
      _signalRetryTimer = null;
      if (_isClosed || _signalTerminal) return;
      _openSignalWatch();
    });
  }

  void _stopSignalWatch() {
    _signalRetryTimer?.cancel();
    _signalRetryTimer = null;
    _signalGeneration += 1;
    unawaited(_signalSubscription?.cancel());
    _signalSubscription = null;
  }

  void _handleSignal(WebRtcSignal signal) {
    if (_isClosed) return;
    final myUserId = _session.userId.value;
    if (myUserId.isNotEmpty && signal.fromUserId == myUserId) return;
    final key = signal.id.isEmpty
        ? '${signal.kind.wireName}:${signal.sequence}'
        : signal.id;
    if (!_processedSignals.add(key)) return;
    if (_latestRemoteSignalAt == null ||
        signal.createdAt.isAfter(_latestRemoteSignalAt!)) {
      _latestRemoteSignalAt = signal.createdAt;
    }
    if (signal.kind != SignalKind.ice &&
        signal.createdAt.isBefore(_signalHorizon)) {
      // Stored rows from an earlier negotiation (a dead peer, a previous
      // process). Answering them binds a fresh peer to a stale offer, and a
      // replayed "ready" row would ask the parent to negotiate again.
      return;
    }
    // An offer with no SDP is our cross-version "this phone is ready" request.
    // It asks the offerer to negotiate again and is never applied as SDP.
    if (_isReadyRequest(signal)) {
      if (isParentRole) unawaited(_handleChildReady());
      return;
    }
    final peer = _peer;
    if (peer == null) {
      // The child may still be starting capture when the parent's offer
      // arrives. Keep the newest offer so join() can answer it instead of
      // losing the negotiation.
      if (isChildRole && signal.kind == SignalKind.offer) {
        final sdp = jsonString(signal.payload['sdp']);
        final generation = jsonInt(signal.payload['gen']);
        if (sdp != null && sdp.isNotEmpty) {
          if (_pendingOffer != null &&
              generation != null &&
              _pendingOfferGeneration != null &&
              generation <= _pendingOfferGeneration!) {
            return;
          }
          _pendingOffer = RTCSessionDescription(
            sdp,
            jsonStringOr(signal.payload['type'], 'offer'),
          );
          _pendingOfferGeneration = generation;
          if (pausedForConnectionLoss.value &&
              !_childStoppedSession &&
              !sharingStopped.value &&
              !_terminalLocked &&
              !isJoining.value &&
              !_networkRecoveryInFlight &&
              _childOfferRecoveryAttempts < _maxNetworkRecoveryAttempts) {
            if (_lifecycleStateProvider() == AppLifecycleState.resumed) {
              _pendingOfferRecovery = false;
              unawaited(_recoverChildFromPendingOffer());
            } else {
              // Defer recovery until the app returns to resumed (for example,
              // after closing the Quick Settings shade) instead of stranding
              // the fresh Parent offer.
              _pendingOfferRecovery = true;
            }
          }
        }
      } else if (signal.kind == SignalKind.ice) {
        // Candidates can arrive before this side has a peer connection.
        // Dropping them would stall the connection on some networks.
        _bufferIce(signal.payload);
      }
      return;
    }
    unawaited(_applySignal(peer, signal));
  }

  static bool _isReadyRequest(WebRtcSignal signal) {
    if (signal.kind != SignalKind.offer) return false;
    if (signal.payload['ready'] != true) return false;
    final sdp = jsonString(signal.payload['sdp']);
    return sdp == null || sdp.isEmpty;
  }

  Future<void> _applySignal(RTCPeerConnection peer, WebRtcSignal signal) async {
    if (_isClosed || !identical(_peer, peer)) return;
    try {
      switch (signal.kind) {
        case SignalKind.answer:
          if (!_localOfferPending) return;
          final generation = jsonInt(signal.payload['gen']);
          if (generation != null &&
              _pendingOfferGeneration != null &&
              generation != _pendingOfferGeneration) {
            return;
          }
          final sdp = jsonString(signal.payload['sdp']);
          if (sdp == null || sdp.isEmpty) return;
          final type = jsonStringOr(signal.payload['type'], 'answer');
          await peer.setRemoteDescription(RTCSessionDescription(sdp, type));
          _localOfferPending = false;
          _localOfferSentAt = null;
          _remoteDescriptionSet = true;
          await _flushPendingIce(peer);
          break;
        case SignalKind.ice:
          if (!_remoteDescriptionSet) {
            _bufferIce(signal.payload);
            return;
          }
          final candidate = _iceFrom(signal.payload);
          if (candidate == null) return;
          await peer.addCandidate(candidate);
          break;
        case SignalKind.offer:
          final sdp = jsonString(signal.payload['sdp']);
          if (sdp == null || sdp.isEmpty) return;
          final generation = jsonInt(signal.payload['gen']);
          final isRenegotiate = signal.payload['renegotiate'] == true;
          if (generation != null &&
              _lastRemoteOfferGen != null &&
              generation <= _lastRemoteOfferGen!) {
            return;
          }
          // A healthy child ignores a replayed initial offer; renegotiation
          // with `renegotiate: true` is still accepted. Check before rollback
          // so an in-flight child offer is not clobbered.
          if (isChildRole &&
              !isRenegotiate &&
              _remoteDescriptionSet &&
              isConnected.value) {
            return;
          }
          if (_localOfferPending) {
            if (isParentRole && !isRenegotiate) {
              // The parent is the sole initial offerer. libwebrtc refuses a
              // remote offer while it holds a local one.
              return;
            }
            try {
              await peer.setLocalDescription(
                RTCSessionDescription('', 'rollback'),
              );
            } catch (_) {}
            _localOfferPending = false;
            _localOfferSentAt = null;
            _pendingOfferGeneration = null;
          }
          // Either role may renegotiate (ICE restart or modality revocation),
          // so both sides answer an inbound offer.
          _cancelIceRecovery();
          _localOfferPending = false;
          _localOfferSentAt = null;
          _pendingOfferGeneration = null;
          if (generation != null) {
            _lastRemoteOfferGen = generation;
          }
          if (isRenegotiate && isParentRole) {
            final revokedKind = jsonString(signal.payload['revoked_kind']);
            if (revokedKind == 'audio') {
              microphoneRevokedInSession.value = true;
              isAudioFlowing.value = false;
              _audioStale = true;
            } else if (revokedKind == 'video') {
              cameraRevokedInSession.value = true;
              isVideoFlowing.value = false;
              _videoStale = true;
            }
            if (connectionWarning.value == _networkInterruptedWarning) {
              connectionWarning.value = null;
            }
          }
          await _answerOffer(
            peer,
            RTCSessionDescription(
              sdp,
              jsonStringOr(signal.payload['type'], 'offer'),
            ),
            generation,
          );
          break;
      }
    } catch (_) {
      connectionWarning.value =
          'A WebRTC signal could not be applied. The session may not connect.';
    }
  }

  RTCIceCandidate? _iceFrom(Map<String, dynamic> payload) {
    final candidate = jsonString(payload['candidate']);
    if (candidate == null || candidate.isEmpty) return null;
    return RTCIceCandidate(
      candidate,
      jsonString(payload['sdpMid']),
      jsonInt(payload['sdpMLineIndex']),
    );
  }

  void _bufferIce(Map<String, dynamic> payload) {
    final candidate = _iceFrom(payload);
    if (candidate == null) return;
    if (_pendingIce.length >= 64) return;
    _pendingIce.add(candidate);
  }

  Future<void> _flushPendingIce(RTCPeerConnection peer) async {
    if (_pendingIce.isEmpty) return;
    final pending = List<RTCIceCandidate>.of(_pendingIce);
    _pendingIce.clear();
    for (final candidate in pending) {
      try {
        await peer.addCandidate(candidate);
      } catch (_) {
        connectionWarning.value =
            'Some network candidates could not be applied. The call may still '
            'connect on this network.';
      }
    }
  }

  Future<void> _answerOffer(
    RTCPeerConnection peer,
    RTCSessionDescription offer, [
    int? generation,
  ]) async {
    await peer.setRemoteDescription(offer);
    _remoteDescriptionSet = true;
    final answer = await peer.createAnswer();
    await peer.setLocalDescription(answer);
    await _remoteSessionRepository.sendSignal(
      sessionId: sessionId,
      kind: SignalKind.answer,
      payload: {
        'sdp': answer.sdp,
        'type': answer.type ?? 'answer',
        'gen': ?generation,
      },
    );
    await _flushPendingIce(peer);
  }

  /// Starts local media. The parent then sends the offer; the child answers the
  /// parent's offer. Must only be called from a visible action after [canJoin].
  Future<void> join() async {
    final current = session.value;
    if (current == null) {
      actionError.value = const AppException(
        AppErrorCodes.validation,
        'The session is still loading. Try again in a moment.',
      );
      return;
    }
    if (!isValidRole) {
      actionError.value = const AppException(
        AppErrorCodes.forbidden,
        'This screen has no valid assistance role, so the microphone and '
        'camera stay off. Return to the assistance list and open the session '
        'again.',
      );
      return;
    }
    if (_terminalLocked || current.status.isTerminal) {
      actionError.value = const AppException(
        'session_terminal',
        'This assistance session has already ended. Request a new session.',
      );
      return;
    }
    if (_childStoppedSession) {
      actionError.value = const AppException(
        'sharing_stopped',
        'Sharing was stopped for this session. Start a new request.',
      );
      return;
    }
    if (current.status != RemoteSessionStatus.accepted &&
        current.status != RemoteSessionStatus.active) {
      actionError.value = AppException(
        'consent_required',
        isParentRole
            ? 'This session is not activated on the server yet. Media stays '
                  'off until the child persistent consent activates it.'
            : 'Persistent consent is required before turning on your camera or '
                  'microphone.',
      );
      return;
    }
    if (current.status == RemoteSessionStatus.accepted &&
        current.isAcceptedTimedOut) {
      _afterSessionChanged();
      actionError.value = const AppException(
        'session_timed_out',
        'This accepted session timed out after 2 minutes before becoming active.',
      );
      return;
    }
    if (isJoining.value) return;
    // Single peer guarantee: a second join/reconnect while media exists either
    // replaces it (child rebuild after a stop) or is a no-op. It never creates
    // a second live peer or a second capture.
    final decision = decidePeerJoin(
      hasPeer: _peer != null,
      hasLocalMedia: _localStream != null,
      isChild: isChildRole,
      captureActive: _captureActive,
    );
    if (decision == PeerJoinDecision.noOp) return;
    final pendingTeardown = _teardownFuture;
    if (decision == PeerJoinDecision.replace || pendingTeardown != null) {
      isJoining.value = true;
      try {
        await (pendingTeardown ?? _teardownMedia());
      } catch (_) {
        isJoining.value = false;
        actionError.value = const AppException(
          'media_connection_failed',
          'The previous media connection could not be closed. Try again.',
        );
        return;
      }
      if (_isClosed || _terminalLocked || _childStoppedSession) {
        isJoining.value = false;
        return;
      }
    }

    final token = ++_joinToken;
    isJoining.value = true;
    permissionDenied.value = false;
    actionError.value = null;
    if (!_networkRecoveryInFlight) {
      connectionWarning.value = null;
      // A manual retry starts a new attempt; automatic network recovery keeps
      // recovery banners until actual media connectivity is confirmed.
      iceError.value = null;
    }
    _fatalCaptureFailure = false;
    _setCaptureActive(false);
    _serviceConfirmed = false;
    _resetAudioFlow();
    mediaBlockReason.value = null;
    mediaReadiness.value = MediaReadinessState.requesting;
    audioReadiness.value = MediaReadinessState.requesting;
    videoReadiness.value = (session.value?.kind == SessionKind.video)
        ? MediaReadinessState.requesting
        : MediaReadinessState.idle;
    sharingStopped.value = false;
    _resetSignalRetry();
    _ensureSignalWatch();

    MediaStream? local;
    RTCPeerConnection? peer;
    var serviceStarted = false;
    try {
      if (isChildRole) {
        final preflight = await _preflightChildCapture(token);
        if (!preflight) return;
        if (token != _joinToken || _isClosed) return;
        final serviceReady = await _startConfirmedAudioService(token);
        if (!serviceReady) return;
        serviceStarted = true;
        if (token != _joinToken || _isClosed) {
          await _cleanupFailedJoin(
            local: local,
            peer: peer,
            stopService: serviceStarted,
            token: token,
          );
          return;
        }
      }

      final config =
          iceConfig.value ??
          await _remoteSessionRepository.fetchIceConfig(sessionId);
      if (token != _joinToken || _isClosed) {
        await _cleanupFailedJoin(
          local: local,
          peer: peer,
          stopService: serviceStarted,
          token: token,
        );
        return;
      }
      iceConfig.value = config;
      if (config.iceServers.isEmpty) {
        throw const AppException(
          AppErrorCodes.unsupported,
          'The server returned no ICE servers, so a media connection cannot be '
          'established right now.',
        );
      }
      final latest = session.value;
      if (latest == null ||
          (latest.status != RemoteSessionStatus.accepted &&
              latest.status != RemoteSessionStatus.active)) {
        throw const AppException(
          'consent_required',
          'The session is no longer accepted. No camera or microphone was '
              'opened.',
        );
      }

      MediaStream? localStream;
      if (isChildRole) {
        final constraints = <String, dynamic>{
          'audio': {
            'echoCancellation': true,
            'noiseSuppression': true,
            'autoGainControl': true,
            'highpassFilter': true,
          },
          if (latest.kind == SessionKind.video)
            'video': {
              'facingMode': 'user',
              'width': {'ideal': 640},
              'height': {'ideal': 480},
            },
        };
        final stream = await _captureUserMedia(constraints);
        local = stream;
        if (token != _joinToken || _isClosed) {
          await _cleanupFailedJoin(
            local: local,
            peer: peer,
            stopService: serviceStarted,
            token: token,
          );
          return;
        }
        localStream = stream;
        _localStream = stream;
        if (!hasLiveLocalCaptureTracks()) {
          mediaBlockReason.value =
              'Local audio or video capture tracks are muted or unavailable.';
          mediaReadiness.value = MediaReadinessState.blocked;
          throw const AppException(
            'media_capture_unusable',
            'Camera or microphone capture started in an unusable state and was stopped.',
          );
        }
        _setCaptureActive(true);
        _startCaptureHeartbeat();
      }

      final peerConnection = await _createExclusivePeer({
        'iceServers': config.iceServers
            .map((server) => server.toWebRtcMap())
            .toList(),
      });
      if (token != _joinToken || _isClosed) {
        await _cleanupFailedJoin(
          local: local,
          peer: peerConnection,
          stopService: serviceStarted,
          token: token,
        );
        return;
      }
      peer = peerConnection;
      _peer = peerConnection;
      _localOfferPending = false;
      final callbackSessionId = sessionId;
      bool isStalePeerCallback() =>
          _isClosed ||
          _terminalLocked ||
          (session.value?.status.isTerminal ?? false) ||
          callbackSessionId != sessionId ||
          (session.value != null && session.value!.id != sessionId) ||
          !identical(_peer, peerConnection);

      peerConnection.onIceCandidate = (candidate) {
        if (candidate.candidate == null || isStalePeerCallback()) return;
        unawaited(_sendIce(peerConnection, candidate));
      };
      peerConnection.onIceConnectionState = (state) {
        if (isStalePeerCallback()) return;
        _handleIceConnectionState(state);
      };
      peerConnection.onTrack = (event) {
        if (isStalePeerCallback()) return;
        MediaStream? stream;
        if (event.streams.isNotEmpty) {
          stream = event.streams.first;
        } else {
          final remoteStreams = peerConnection.getRemoteStreams();
          if (remoteStreams.isNotEmpty) stream = remoteStreams.first;
        }
        if (stream != null) unawaited(_attachRemote(stream));
      };
      peerConnection.onConnectionState = (state) {
        if (isStalePeerCallback()) return;
        _handlePeerConnectionState(state);
      };

      if (localStream != null) {
        for (final track in localStream.getTracks()) {
          await peerConnection.addTrack(track, localStream);
        }
      }
      if (isParentRole) {
        final offerConstraints = <String, dynamic>{
          'mandatory': {
            'OfferToReceiveAudio': true,
            'OfferToReceiveVideo': latest.kind == SessionKind.video,
          },
          'optional': [],
        };
        final offer = await peerConnection.createOffer(offerConstraints);
        await peerConnection.setLocalDescription(offer);
        final generation = ++_negotiationGeneration;
        _localOfferPending = true;
        _localOfferSentAt = DateTime.now();
        _pendingOfferGeneration = generation;
        if (token != _joinToken || _isClosed) {
          await _cleanupFailedJoin(
            local: local,
            peer: peer,
            stopService: serviceStarted,
            token: token,
          );
          return;
        }
        await _remoteSessionRepository.sendSignal(
          sessionId: sessionId,
          kind: SignalKind.offer,
          payload: {
            'sdp': offer.sdp,
            'type': offer.type ?? 'offer',
            'gen': generation,
          },
        );
      } else {
        final pending = _pendingOffer;
        final pendingGeneration = _pendingOfferGeneration;
        _pendingOffer = null;
        _pendingOfferGeneration = null;
        if (pending != null) {
          await _answerOffer(peerConnection, pending, pendingGeneration);
        } else {
          // The child has capture and a peer but no offer to answer. Ask the
          // parent to negotiate now instead of waiting for a manual join on
          // both devices. Sent only after consent, capture and the visible
          // microphone service are all confirmed.
          unawaited(_announceChildReady(token));
        }
      }
      if (token != _joinToken || _isClosed) {
        await _cleanupFailedJoin(
          local: local,
          peer: peer,
          stopService: serviceStarted,
          token: token,
        );
        return;
      }
      hasActivePeer.value = true;
      pausedForConnectionLoss.value = false;
      _refreshDomainHealth();
      if (isChildRole) {
        _startPermissionWatch();
      }
      _startStatsSampling();
      if (isChildRole &&
          session.value?.status == RemoteSessionStatus.accepted) {
        unawaited(_markActiveStarted());
      }
    } catch (caught) {
      await _cleanupFailedJoin(
        local: local,
        peer: peer,
        stopService: serviceStarted,
        token: token,
      );
      final message = _mediaErrorMessage(caught);
      if (message == null) {
        final failure = AppException.from(caught);
        actionError.value = failure;
        mediaBlockReason.value ??= failure.message;
        if (mediaReadiness.value != MediaReadinessState.blocked) {
          mediaReadiness.value = MediaReadinessState.failed;
        }
      } else if (message == _permissionMessage) {
        permissionDenied.value = true;
        pausedForConnectionLoss.value = false;
        mediaBlockReason.value = message;
        mediaReadiness.value = MediaReadinessState.blocked;
      } else {
        actionError.value = AppException('media_failed', message);
        mediaBlockReason.value ??= message;
        if (mediaReadiness.value != MediaReadinessState.blocked) {
          mediaReadiness.value = MediaReadinessState.failed;
        }
      }
    } finally {
      isJoining.value = false;
    }
  }

  /// Child preflight: role is already validated, and no media may start until
  /// microphone permission, notification visibility and a non-one-time
  /// microphone grant are confirmed.
  Future<bool> _preflightChildCapture(int token) async {
    final current = session.value;
    final consentRepo = _remoteConsentRepository;
    if (consentRepo != null && current != null && current.deviceId.isNotEmpty) {
      try {
        final consents = await consentRepo.fetchForDevice(current.deviceId);
        if (token != _joinToken || _isClosed) return false;
        if (!consents.isConsented(current.kind)) {
          actionError.value = AppException(
            'consent_required',
            '${current.kind.label} consent is turned off in This phone settings.',
          );
          return false;
        }
      } catch (caught) {
        if (token != _joinToken || _isClosed) return false;
        actionError.value = AppException.from(caught);
        return false;
      }
    }

    // Recording permission is confirmed first. Only after the OS grant does
    // the API 33+ notification requirement matter, because the foreground
    // service cannot present its mandatory privacy indicator without it.
    final permitted = await _requestMediaPermissions(
      needsCamera: session.value?.kind == SessionKind.video,
    );
    if (token != _joinToken || _isClosed) return false;
    if (!permitted) {
      permissionDenied.value = true;
      pausedForConnectionLoss.value = false;
      actionError.value = const AppException(
        'permission_denied',
        _permissionMessage,
      );
      return false;
    }

    final notificationsGranted = await _notificationsGranted();
    if (token != _joinToken || _isClosed) return false;
    if (!notificationsGranted) {
      actionError.value = AppException(
        'notifications_required',
        'Notifications are turned off for this app, so Android cannot show '
            'the $_mediaSubjectLabel status notification. Allow notifications '
            'for Parent Control, then try joining again. The $_mediaSubjectLabel '
            'stays off.',
      );
      return false;
    }

    if (await _isOneTimeMicrophoneGrant()) {
      if (token != _joinToken || _isClosed) return false;
      actionError.value = AppException(
        'microphone_one_time',
        'Android allowed the microphone only for this one time. Open Android '
            'Settings > Apps > Parent Control > Permissions > Microphone and '
            'choose "While using the app" (not "Only this time"), then join '
            'again. No ${_isVideoSession ? 'video or audio' : 'audio'} was captured.',
      );
      return false;
    }
    return true;
  }

  /// Starts the microphone foreground service and waits for Android to confirm
  /// that it (and therefore the visible notification) is actually running.
  Future<bool> _startConfirmedAudioService(int token) async {
    if (Get.isRegistered<RemoteSessionRegistry>()) {
      await Get.find<RemoteSessionRegistry>().waitForPendingRelease();
      if (token != _joinToken || _isClosed) return false;
    }
    final previous = _serviceStartCompleter;
    if (previous != null && !previous.isCompleted) previous.complete(false);
    final completer = Completer<bool>();
    _serviceStartCompleter = completer;
    _serviceStartFailureReason = null;

    final targetKind = session.value?.kind ?? SessionKind.audio;
    bool started;
    try {
      started = await _deviceAdmin.startAssistanceService(
        sessionId: sessionId,
        kind: targetKind,
      );
    } catch (caught) {
      if (identical(_serviceStartCompleter, completer)) {
        _serviceStartCompleter = null;
      }
      await _stopAudioAssistanceService();
      final failure = AppException.from(caught);
      actionError.value = failure;
      if (failure.code == 'background_restricted') {
        userActionRequired.value = true;
        userActionReason.value = failure.message;
        mediaBlockReason.value = failure.message;
        mediaReadiness.value = MediaReadinessState.blocked;
        audioReadiness.value = MediaReadinessState.blocked;
        if (targetKind == SessionKind.video) {
          videoReadiness.value = MediaReadinessState.blocked;
        }
      }
      return false;
    }

    if (token != _joinToken || _isClosed) {
      if (identical(_serviceStartCompleter, completer)) {
        _serviceStartCompleter = null;
      }
      await _stopAudioAssistanceService();
      return false;
    }

    if (!started) {
      if (identical(_serviceStartCompleter, completer)) {
        _serviceStartCompleter = null;
      }
      await _stopAudioAssistanceService();
      actionError.value = AppException(
        targetKind == SessionKind.video
            ? 'video_service_failed'
            : 'microphone_service_failed',
        'Android could not start the $_mediaServiceLabel, so the '
            '$_mediaSubjectLabel stayed off. Check '
            '${targetKind == SessionKind.video ? 'camera, microphone' : 'microphone'} '
            'and notification permission, then try again.',
      );
      return false;
    }

    bool confirmed;
    try {
      confirmed = await completer.future.timeout(_serviceStartTimeout);
    } on TimeoutException {
      confirmed = false;
    } finally {
      if (identical(_serviceStartCompleter, completer)) {
        _serviceStartCompleter = null;
      }
    }

    if (token != _joinToken || _isClosed) {
      await _stopAudioAssistanceService();
      return false;
    }

    if (!confirmed) {
      await _stopAudioAssistanceService();
      final failure = _serviceStartFailureReason;
      actionError.value = AppException(
        targetKind == SessionKind.video
            ? 'video_service_failed'
            : 'microphone_service_failed',
        failure == null
            ? 'Android did not confirm the $_mediaSubjectLabel status notification, '
                  'so the $_mediaSubjectLabel stayed off. Check notification '
                  'permission and try again.'
            : 'Android could not start the $_mediaServiceLabel '
                  '($failure), so the $_mediaSubjectLabel stayed off.',
      );
      return false;
    }

    userActionRequired.value = false;
    userActionReason.value = null;
    _serviceConfirmed = true;
    _nativeServiceRunning = true;
    return true;
  }

  Future<void> _cleanupFailedJoin({
    required MediaStream? local,
    required RTCPeerConnection? peer,
    required bool stopService,
    int? token,
  }) async {
    // A cleanup that belongs to a superseded attempt must release only its own
    // objects; clearing the shared flags would blind a newer join that is
    // already running.
    final ownsState = token == null || token == _joinToken;
    if (ownsState) {
      _setCaptureActive(false);
      _serviceConfirmed = false;
      _stopCaptureHeartbeat();
      _stopPermissionWatch();
      _stopStatsSampling();
      _resetAudioFlow();
    }
    if (local != null) {
      await _stopTracks(local);
      if (identical(_localStream, local)) _localStream = null;
    }
    if (peer != null) {
      try {
        await peer.close();
      } catch (_) {
        // Connection already gone.
      }
      await _disposePeer(peer);
      if (identical(_peer, peer)) _peer = null;
    }
    if (stopService && ownsState) await _stopAudioServiceOnce();
    if (!ownsState) return;
    hasActivePeer.value = false;
    isConnected.value = false;
    _cancelIceRecovery();
    _pendingOffer = null;
    _pendingIce.clear();
    _remoteDescriptionSet = false;
    _localOfferPending = false;
  }

  static const _permissionMessage =
      'Camera or microphone permission was denied on this phone. Grant it in '
      'Android settings, then try joining again.';

  Future<bool> _notificationsGranted() async {
    // Newer native builds expose a dedicated check. When the bridge does not
    // have it yet, fall back to the capability snapshot, which already reports
    // the POST_NOTIFICATIONS state (and true on Android < 13).
    try {
      final dynamic admin = _deviceAdmin;
      final dynamic result = await admin.areNotificationsGranted();
      if (result is bool) return result;
    } on NoSuchMethodError {
      // Older bridge; use capabilities below.
    } catch (_) {
      // A native failure is not proof that notifications are blocked.
      return true;
    }
    try {
      final capabilities = await _deviceAdmin.getCapabilities();
      if (!capabilities.available) return true;
      return capabilities.notificationsGranted;
    } catch (_) {
      return true;
    }
  }

  Future<bool> _isOneTimeMicrophoneGrant() async {
    try {
      final dynamic admin = _deviceAdmin;
      final dynamic result = await admin.isMicrophoneOneTimeGrant();
      return result == true;
    } on NoSuchMethodError {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Records the child-side start on the server once media is open. The call
  /// itself keeps running if this bookkeeping fails.
  Future<void> _markActiveStarted() async {
    try {
      final updated = await _remoteSessionRepository.markActive(sessionId);
      if (_isClosed ||
          _fatalCaptureFailure ||
          _terminalLocked ||
          _childStoppedSession) {
        return;
      }
      _applyIncomingSession(updated);
      _afterSessionChanged();
    } catch (_) {
      connectionWarning.value =
          'The call is connected, but the server could not record that it '
          'started.';
    }
  }

  Future<MediaStream> _captureUserMedia(Map<String, dynamic> constraints) {
    final capture = _userMediaCapture;
    if (capture != null) return capture(constraints);
    return navigator.mediaDevices.getUserMedia(constraints);
  }

  Future<RTCPeerConnection> _createPeer(Map<String, dynamic> configuration) {
    final factory = _peerConnectionFactory;
    if (factory != null) return factory(configuration);
    return createPeerConnection(configuration);
  }

  /// Creates the one peer connection this controller may own.
  ///
  /// The join-level [decidePeerJoin] already released replaced media. This is
  /// the last line of the single-peer invariant: if a peer nevertheless survived
  /// an earlier attempt, it is closed and disposed *before* the new one is
  /// created, so two live connections can never coexist.
  Future<RTCPeerConnection> _createExclusivePeer(
    Map<String, dynamic> configuration,
  ) async {
    final previous = _peer;
    if (previous != null) {
      _peer = null;
      try {
        await previous.close();
      } catch (_) {
        // Connection already gone.
      }
      await _disposePeer(previous);
    }
    return _createPeer(configuration);
  }

  Future<void> _enableSpeakerphone(bool enable) async {
    try {
      final handler = _speakerphoneHandler;
      if (handler != null) {
        await handler(enable);
      } else {
        await Helper.setSpeakerphoneOn(enable);
      }
    } catch (_) {
      // Platform or device audio layer may not support speakerphone toggle.
    }
  }

  /// Asks Android for camera/microphone access before WebRTC opens either.
  ///
  /// For parent role, the parent is strictly receive-only, so no camera or
  /// microphone permissions are requested. An unknown role never reaches this
  /// method because [join] refuses it.
  ///
  /// An empty result means the native bridge is unavailable (for example on a
  /// test host); the media request is then left to report the real failure.
  Future<bool> _requestMediaPermissions({required bool needsCamera}) async {
    if (!isChildRole) return false;
    final result = await _deviceAdmin.requestPermissions(
      camera: needsCamera,
      microphone: true,
    );
    if (result.isEmpty) return true;
    final cameraOk = !needsCamera || result['camera'] == true;
    final microphoneOk = result['microphone'] == true;
    return cameraOk && microphoneOk;
  }

  String? _mediaErrorMessage(Object caught) {
    if (caught is AppException) return caught.message;
    final text = caught.toString().toLowerCase();
    if (text.contains('permission') ||
        text.contains('notallowed') ||
        text.contains('denied')) {
      return _permissionMessage;
    }
    if (text.contains('getusermedia')) {
      return 'Camera or microphone could not be started. Check that no other '
          'app is using them, then try again.';
    }
    return null;
  }

  Future<void> _attachRemote(MediaStream stream) async {
    if (_isClosed) return;
    try {
      if (stream.getVideoTracks().isNotEmpty) {
        if (!_rendererInitialized) {
          await remoteRenderer.initialize();
          _rendererInitialized = true;
        }
        if (_isClosed) return;
        hasFirstVideoFrame.value = false;
        final attachedSessionId = sessionId;
        remoteRenderer.onFirstFrameRendered = () {
          if (_isClosed ||
              _terminalLocked ||
              (session.value?.status.isTerminal ?? false) ||
              attachedSessionId != sessionId ||
              (session.value != null && session.value!.id != sessionId) ||
              !hasActivePeer.value ||
              !isRemoteVideoActive.value ||
              !identical(remoteRenderer.srcObject, stream)) {
            return;
          }
          hasFirstVideoFrame.value = true;
          if (_lastVideoPacketElapsed != null &&
              !_videoStale &&
              (mediaStats.value?.videoFramesDecoded ?? 0) > 0) {
            isVideoFlowing.value = true;
          }
          _refreshDomainHealth();
        };
        remoteRenderer.srcObject = stream;
        isRemoteVideoActive.value = true;
      } else {
        remoteRenderer.onFirstFrameRendered = null;
        hasFirstVideoFrame.value = false;
        isRemoteVideoActive.value = false;
      }
      _refreshDomainHealth();
      if (isParentRole && stream.getAudioTracks().isNotEmpty) {
        await _enableSpeakerphone(true);
        _speakerphoneActive = true;
      }
    } catch (_) {
      connectionWarning.value =
          'The remote media arrived but could not be displayed.';
    }
  }

  Future<void> _sendIce(
    RTCPeerConnection peer,
    RTCIceCandidate candidate,
  ) async {
    if (_isClosed || !identical(_peer, peer)) return;
    try {
      await _remoteSessionRepository.sendSignal(
        sessionId: sessionId,
        kind: SignalKind.ice,
        payload: candidate.toMap(),
      );
    } catch (_) {
      connectionWarning.value =
          'Some network candidates could not be shared. The call may struggle '
          'to connect on this network.';
    }
  }

  // ---------------------------------------------------------------------------
  // Network recovery
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Automatic recovery
  // ---------------------------------------------------------------------------

  /// Tells the other side that this phone has live capture but no negotiated
  /// media. It reuses the `offer` kind with no SDP so it stays inside the
  /// existing signaling schema and policy; a receiver treats it as a request
  /// to negotiate, never as an answerable offer.
  Future<void> _announceChildReady(int token) async {
    if (_isClosed ||
        token != _joinToken ||
        !isChildRole ||
        !((_captureActive && _serviceConfirmed) ||
            (pausedForConnectionLoss.value && !_terminalLocked)) ||
        _childStoppedSession ||
        sharingStopped.value) {
      return;
    }
    final current = session.value;
    if (current == null ||
        (current.status != RemoteSessionStatus.accepted &&
            current.status != RemoteSessionStatus.active)) {
      return;
    }
    // Rejoin debounce: a flapping network can trigger several recovery paths at
    // once. While one offer is still being sent, or inside the debounce window
    // of the last one, this request is dropped instead of duplicating the
    // payload. The signaling schema is unchanged: the same `offer` kind with an
    // empty SDP.
    if (_rejoinOfferInFlight) return;
    final now = DateTime.now();
    final last = _lastRejoinOfferAt;
    if (last != null && now.difference(last) < _rejoinDebounce) return;
    _lastRejoinOfferAt = now;
    _rejoinOfferInFlight = true;
    try {
      await _remoteSessionRepository.sendSignal(
        sessionId: sessionId,
        kind: SignalKind.offer,
        payload: const {'ready': true, 'sdp': '', 'type': 'offer'},
      );
    } catch (_) {
      connectionWarning.value =
          'The other device could not be told that this phone is ready. The '
          'session is still open.';
    } finally {
      _rejoinOfferInFlight = false;
    }
  }

  /// Parent-side answer to [_announceChildReady].
  ///
  /// The child only sends this after it has consent, capture and the
  /// microphone service, so negotiating again is authorized. Renegotiation is
  /// idempotent: a pending local offer is reused, and repeated requests are
  /// rate-limited and bounded.
  Future<void> _handleChildReady() async {
    if (_isClosed ||
        _terminalLocked ||
        !isParentRole ||
        _childReadyRecoveryInFlight) {
      return;
    }
    final current = session.value;
    if (current == null ||
        (current.status != RemoteSessionStatus.accepted &&
            current.status != RemoteSessionStatus.active) ||
        current.isExpired) {
      return;
    }
    final now = DateTime.now();
    final last = _lastChildReadyAt;
    if (last != null && now.difference(last) < _childReadyCooldown) return;
    _lastChildReadyAt = now;
    // The answer to an offer that is already in flight is the best response;
    // sending another offer in parallel would create two negotiations. An
    // offer that stayed unanswered for longer than a negotiation can take is
    // treated as lost, so a dead peer cannot hide the Join control forever.
    final offerSentAt = _localOfferSentAt;
    final offerStillPending =
        _localOfferPending &&
        offerSentAt != null &&
        now.difference(offerSentAt) < const Duration(seconds: 10);
    if (offerStillPending) return;
    _localOfferPending = false;

    _childReadyRecoveryInFlight = true;
    try {
      final peer = _peer;
      if (peer != null && hasActivePeer.value) {
        if (isMediaFlowing.value) return;
        if (_iceAttemptTimer != null || _iceRetryTimer != null) return;
        if (_readyRestartAttempts >= _maxReadyRestarts) {
          _exhaustIceRecovery();
          return;
        }
        _readyRestartAttempts += 1;
        // A restarted child is a new negotiation generation: give the ICE
        // restart a fresh bounded budget instead of inheriting the budget
        // spent on the dead peer.
        _iceRestartAttempts = 0;
        _cancelDisconnectGrace();
        if (_signalTerminal) {
          _resetSignalRetry();
          _ensureSignalWatch();
        }
        await _attemptIceRestart(force: true);
        return;
      }
      if (isJoining.value) return;
      if (_recoveryJoinAttempts >= _maxRecoveryJoins) {
        iceError.value = const AppException(
          'media_connection_failed',
          'The media connection could not be restored after several attempts. '
              'The session is still open; reconnect the network or reopen this '
              'screen to try again.',
        );
        return;
      }
      _recoveryJoinAttempts += 1;
      await join();
    } finally {
      _childReadyRecoveryInFlight = false;
    }
  }

  void _handleIceConnectionState(RTCIceConnectionState state) {
    if (_isClosed || _terminalLocked) return;
    switch (state) {
      case RTCIceConnectionState.RTCIceConnectionStateConnected:
      case RTCIceConnectionState.RTCIceConnectionStateCompleted:
        _onMediaConnected();
        break;
      case RTCIceConnectionState.RTCIceConnectionStateDisconnected:
        _onMediaDisconnected();
        break;
      case RTCIceConnectionState.RTCIceConnectionStateFailed:
        _onMediaFailed();
        break;
      case RTCIceConnectionState.RTCIceConnectionStateClosed:
        _cancelIceRecovery();
        _resetAudioFlow();
        isConnected.value = false;
        if (_peer != null || hasActivePeer.value) {
          unawaited(_teardownMedia());
        }
        break;
      case RTCIceConnectionState.RTCIceConnectionStateChecking:
      case RTCIceConnectionState.RTCIceConnectionStateNew:
      case RTCIceConnectionState.RTCIceConnectionStateCount:
        break;
    }
  }

  void _handlePeerConnectionState(RTCPeerConnectionState state) {
    if (_isClosed || _terminalLocked) return;
    switch (state) {
      case RTCPeerConnectionState.RTCPeerConnectionStateConnected:
        _onMediaConnected();
        break;
      case RTCPeerConnectionState.RTCPeerConnectionStateFailed:
        _onMediaFailed();
        break;
      case RTCPeerConnectionState.RTCPeerConnectionStateDisconnected:
        _onMediaDisconnected();
        break;
      case RTCPeerConnectionState.RTCPeerConnectionStateClosed:
        _cancelIceRecovery();
        _resetAudioFlow();
        isConnected.value = false;
        if (_peer != null || hasActivePeer.value) {
          unawaited(_teardownMedia());
        }
        break;
      case RTCPeerConnectionState.RTCPeerConnectionStateNew:
      case RTCPeerConnectionState.RTCPeerConnectionStateConnecting:
        isConnected.value = false;
        break;
    }
  }

  void _onMediaConnected() {
    if (_isClosed || _terminalLocked) return;
    _cancelIceRecovery();
    _networkRecoveryAttempts = 0;
    _childOfferRecoveryAttempts = 0;
    pausedForConnectionLoss.value = false;
    if (!isConnected.value) {
      // A new connection must prove media flow again before the UI claims
      // audio/video is live.
      _resetAudioFlow();
      _connectedAtElapsed = _mediaClock.elapsed;
    }
    isConnected.value = true;
    connectionWarning.value = null;
    // The failure banner describes the connection that was lost; once the peer
    // is connected again it must not outlive the failure.
    iceError.value = null;
    _refreshDomainHealth();
    _startMediaStartupTimer();
    unawaited(_sampleMediaStats());
  }

  void _startMediaStartupTimer() {
    if (_isClosed ||
        _terminalLocked ||
        !hasActivePeer.value ||
        isMediaFlowing.value ||
        _mediaStartupTimer != null) {
      return;
    }
    final expectedJoinToken = _joinToken;
    final expectedSessionId = sessionId;
    _mediaStartupTimer = Timer(_mediaStartupTimeout, () {
      _mediaStartupTimer = null;
      _onMediaStartupTimeout(
        expectedJoinToken: expectedJoinToken,
        expectedSessionId: expectedSessionId,
      );
    });
  }

  void _cancelMediaStartupTimer() {
    _mediaStartupTimer?.cancel();
    _mediaStartupTimer = null;
  }

  void _onMediaStartupTimeout({
    required int expectedJoinToken,
    required String expectedSessionId,
  }) {
    if (_isClosed ||
        _terminalLocked ||
        !hasActivePeer.value ||
        !isConnected.value ||
        isMediaFlowing.value ||
        expectedJoinToken != _joinToken ||
        expectedSessionId != sessionId) {
      return;
    }
    final isVideoSession =
        (session.value?.kind ?? SessionKind.audio) == SessionKind.video;

    if (audioReadiness.value != MediaReadinessState.mediaReady &&
        audioReadiness.value != MediaReadinessState.blocked) {
      audioReadiness.value = MediaReadinessState.unavailable;
    }
    if (isVideoSession &&
        videoReadiness.value != MediaReadinessState.mediaReady &&
        videoReadiness.value != MediaReadinessState.blocked) {
      videoReadiness.value = MediaReadinessState.unavailable;
    }

    final hasReadyOrBlockedModality =
        audioReadiness.value == MediaReadinessState.mediaReady ||
        audioReadiness.value == MediaReadinessState.blocked ||
        (isVideoSession &&
            (videoReadiness.value == MediaReadinessState.mediaReady ||
                videoReadiness.value == MediaReadinessState.blocked));
    if (!hasReadyOrBlockedModality) {
      mediaReadiness.value = MediaReadinessState.unavailable;
    }

    final anyModalityFlowing =
        isAudioFlowing.value || (isVideoSession && isVideoFlowing.value);
    if (anyModalityFlowing) {
      return;
    }

    mediaBlockReason.value ??=
        'Media failed to start within the startup timeout.';
    unawaited(_teardownMedia());
  }

  void _onMediaDisconnected() {
    _resetAudioFlow();
    isConnected.value = false;
    if (_isClosed || !hasActivePeer.value) return;
    connectionWarning.value = _networkInterruptedWarning;
    if (isParentRole &&
        session.value?.kind == SessionKind.video &&
        _remoteConsentRepository != null) {
      unawaited(_reconcileParentModalityConsent());
    }
    _startDisconnectGrace();
  }

  void _onMediaFailed() {
    _resetAudioFlow();
    isConnected.value = false;
    if (_isClosed || !hasActivePeer.value) return;
    connectionWarning.value =
        'The media connection failed. Trying to recover...';
    _cancelDisconnectGrace();
    _scheduleIceRecovery();
  }

  void _startDisconnectGrace() {
    if (_iceGraceTimer != null) return;
    _iceGraceTimer = Timer(_iceDisconnectGrace, () {
      _iceGraceTimer = null;
      if (_isClosed || isConnected.value || !hasActivePeer.value) return;
      _scheduleIceRecovery();
    });
  }

  void _cancelDisconnectGrace() {
    _iceGraceTimer?.cancel();
    _iceGraceTimer = null;
  }

  void _scheduleIceRecovery() {
    if (_isClosed || _peer == null || !hasActivePeer.value) return;
    if (isConnected.value) return;
    if (_iceRetryTimer != null || _iceAttemptTimer != null) return;
    if (_iceRestartAttempts >= _iceRestartBackoff.length) {
      _exhaustIceRecovery();
      return;
    }
    final delay = _iceRestartBackoff[_iceRestartAttempts];
    _iceRetryTimer = Timer(delay, () {
      _iceRetryTimer = null;
      if (_isClosed || isConnected.value || !hasActivePeer.value) return;
      if (isChildRole) {
        // Only the parent negotiates. Two simultaneous offers put both peers
        // in have-local-offer, and libwebrtc then rejects both remote SDPs.
        unawaited(_requestParentRenegotiation());
        return;
      }
      unawaited(_attemptIceRestart());
    });
  }

  /// Child-side recovery: ask the parent to negotiate again instead of
  /// creating a competing offer.
  Future<void> _requestParentRenegotiation() async {
    if (_isClosed || isConnected.value || !hasActivePeer.value) return;
    _iceRestartAttempts += 1;
    Timer? capTimer;
    capTimer = Timer(_iceRestartAttemptCap, () {
      if (!identical(_iceAttemptTimer, capTimer)) return;
      _iceAttemptTimer = null;
      if (_isClosed || isConnected.value) return;
      _scheduleIceRecovery();
    });
    _iceAttemptTimer = capTimer;
    await _announceChildReady(_joinToken);
  }

  Future<void> _attemptIceRestart({bool force = false}) async {
    final peer = _peer;
    if (!isParentRole ||
        peer == null ||
        _isClosed ||
        _terminalLocked ||
        !hasActivePeer.value ||
        (isConnected.value && !force)) {
      return;
    }
    _iceRestartAttempts += 1;
    Timer? capTimer;
    capTimer = Timer(_iceRestartAttemptCap, () {
      if (!identical(_iceAttemptTimer, capTimer)) return;
      _iceAttemptTimer = null;
      if (_isClosed || isConnected.value) return;
      _scheduleIceRecovery();
    });
    _iceAttemptTimer = capTimer;
    try {
      // TURN credentials are short-lived and independent of session lifetime.
      // Reissues them through the authorized backend before every restart so a
      // connection is never attempted with an expired credential.
      final iceServers = await _refreshIceServers();
      if (_isClosed ||
          _terminalLocked ||
          !hasActivePeer.value ||
          (isConnected.value && !force) ||
          !identical(_peer, peer)) {
        if (identical(_iceAttemptTimer, capTimer)) {
          _iceAttemptTimer = null;
        }
        capTimer.cancel();
        return;
      }
      if (iceServers != null && iceServers.isNotEmpty) {
        try {
          await peer.setConfiguration({'iceServers': iceServers});
        } catch (_) {
          // Older platform implementations may reject setConfiguration; the
          // restart below still uses the original servers.
        }
      }
      await peer.restartIce();
      final offer = await peer.createOffer(<String, dynamic>{
        'mandatory': {
          'OfferToReceiveAudio': !microphoneRevokedInSession.value,
          'OfferToReceiveVideo':
              session.value?.kind == SessionKind.video &&
              !cameraRevokedInSession.value,
        },
        'optional': [],
      });
      await peer.setLocalDescription(offer);
      if (_isClosed ||
          (isConnected.value && !force) ||
          !identical(_peer, peer)) {
        return;
      }
      final generation = ++_negotiationGeneration;
      _localOfferPending = true;
      _localOfferSentAt = DateTime.now();
      _pendingOfferGeneration = generation;
      await _remoteSessionRepository.sendSignal(
        sessionId: sessionId,
        kind: SignalKind.offer,
        payload: {
          'sdp': offer.sdp,
          'type': offer.type ?? 'offer',
          'gen': generation,
        },
      );
    } catch (_) {
      if (!identical(_iceAttemptTimer, capTimer)) return;
      capTimer.cancel();
      _iceAttemptTimer = null;
      if (_isClosed || isConnected.value) return;
      _scheduleIceRecovery();
    }
  }

  /// Connection loss is never a session termination. After the retry budget the
  /// device stops sharing (so no microphone stays open with a dead peer) and
  /// the server session stays open for the parent to end.
  void _exhaustIceRecovery() {
    _cancelIceRecovery();
    _cancelMediaStartupTimer();
    if (_isClosed) return;
    _localOfferPending = false;
    mediaBlockReason.value =
        'The media connection could not be restored after ICE recovery attempts.';
    mediaReadiness.value = MediaReadinessState.failed;
    iceError.value = const AppException(
      'media_connection_failed',
      'The media connection could not be restored. Sharing is paused on this '
          'device; the session stays open until the parent ends it. Reconnect to '
          'try again.',
    );
    connectionWarning.value =
        'The media connection could not be recovered. The session is still open.';
    unawaited(_pauseMediaAfterConnectionLoss());
  }

  Future<void> _pauseMediaAfterConnectionLoss() async {
    _serviceConfirmed = false;
    _setCaptureActive(false);
    if (isChildRole && !_childStoppedSession && !_fatalCaptureFailure) {
      pausedForConnectionLoss.value = true;
    }
    try {
      await _teardownMedia();
    } catch (_) {
      // Local release is best effort; the session record is unaffected.
    }
  }

  /// Returns ICE servers for a restart, reissuing credentials when the cached
  /// ones are missing or about to expire. A failed refresh falls back to the
  /// cached list; it never blocks the reconnect attempt or ends the session.
  Future<List<Map<String, dynamic>>?> _refreshIceServers() async {
    final cached = iceConfig.value;
    final expires = cached?.expiresAt;
    final needsRefresh =
        cached == null ||
        cached.iceServers.isEmpty ||
        (expires != null &&
            expires.isBefore(DateTime.now().add(const Duration(seconds: 30))));
    if (!needsRefresh) return _iceServersMap(cached);
    try {
      final fresh = await _remoteSessionRepository.fetchIceConfig(sessionId);
      if (fresh.iceServers.isEmpty) return _iceServersMap(cached);
      iceConfig.value = fresh;
      return _iceServersMap(fresh);
    } catch (_) {
      return _iceServersMap(cached);
    }
  }

  static List<Map<String, dynamic>>? _iceServersMap(IceConfig? config) {
    if (config == null || config.iceServers.isEmpty) return null;
    return config.iceServers.map((server) => server.toWebRtcMap()).toList();
  }

  void _cancelIceRecovery() {
    _cancelDisconnectGrace();
    _iceRetryTimer?.cancel();
    _iceRetryTimer = null;
    _iceAttemptTimer?.cancel();
    _iceAttemptTimer = null;
    _iceRestartAttempts = 0;
  }

  void _startConnectivityWatch() {
    if ((!isParentRole && !isChildRole) || _isClosed || _terminalLocked) {
      return;
    }
    if (_connectivitySubscription != null) return;
    try {
      final stream =
          _connectivityStream ?? Connectivity().onConnectivityChanged;
      _connectivitySubscription = stream.listen(
        _onConnectivityChanged,
        onError: (_) {},
      );
    } catch (_) {
      // Platform channel unavailable in pure unit tests without injected stream.
    }
  }

  void _stopConnectivityWatch() {
    _networkRecoveryDebounceTimer?.cancel();
    _networkRecoveryDebounceTimer = null;
    unawaited(_connectivitySubscription?.cancel());
    _connectivitySubscription = null;
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    if ((!isParentRole && !isChildRole) || _isClosed || _terminalLocked) {
      return;
    }
    final hasUsable = results.any((r) => r != ConnectivityResult.none);
    if (!hasUsable) {
      _hadUsableNetwork = false;
      _pendingNetworkRecovery = false;
      _networkRecoveryDebounceTimer?.cancel();
      _networkRecoveryDebounceTimer = null;
      return;
    }
    if (_hadUsableNetwork) return;
    _hadUsableNetwork = true;
    // A valid connectivity restoration re-arms signaling retries that were
    // exhausted during a long outage (> 31 s).
    _resetSignalRetry();
    if (_lifecycleStateProvider() != AppLifecycleState.resumed) {
      // Preserve the recovery edge while the app is inactive (for example,
      // while the Quick Settings shade is still open) so reconcileAfterResume()
      // triggers recovery as soon as the app resumes.
      _pendingNetworkRecovery = true;
      return;
    }
    _pendingNetworkRecovery = false;
    if (_networkRecoveryDebounceTimer != null) return;
    _networkRecoveryDebounceTimer = Timer(_networkRecoveryDebounce, () {
      _networkRecoveryDebounceTimer = null;
      unawaited(recoverAfterNetworkRestore());
    });
  }

  /// Foreground-only, bounded single-flight recovery after an explicit
  /// transition from no usable network to a usable network.
  Future<void> recoverAfterNetworkRestore() async {
    if ((!isParentRole && !isChildRole) ||
        _isClosed ||
        _terminalLocked ||
        _networkRecoveryInFlight) {
      return;
    }
    if (isChildRole &&
        (_childStoppedSession ||
            sharingStopped.value ||
            (!pausedForConnectionLoss.value &&
                !(hasActivePeer.value && !isConnected.value)))) {
      return;
    }
    if (_lifecycleStateProvider() != AppLifecycleState.resumed) {
      _pendingNetworkRecovery = true;
      return;
    }
    if (_networkRecoveryAttempts >= _maxNetworkRecoveryAttempts) return;
    if (isConnected.value && hasActivePeer.value) return;

    _pendingNetworkRecovery = false;
    _resetSignalRetry();
    _networkRecoveryInFlight = true;
    _networkRecoveryAttempts += 1;
    try {
      await load(showLoading: false);
      if (_isClosed || _terminalLocked || error.value != null) return;
      if (isChildRole && (_childStoppedSession || sharingStopped.value)) return;
      final refreshed = session.value;
      if (refreshed == null ||
          !refreshed.status.isOpen ||
          refreshed.isExpired) {
        return;
      }
      if (!hasActivePeer.value && !isJoining.value) {
        if (isChildRole) {
          if (_pendingOffer != null) {
            await join();
          } else {
            _ensureSignalWatch();
            await _announceChildReady(_joinToken);
            if (_pendingOffer != null &&
                !_isClosed &&
                !_terminalLocked &&
                !_childStoppedSession &&
                !sharingStopped.value &&
                !hasActivePeer.value &&
                !isJoining.value &&
                _lifecycleStateProvider() == AppLifecycleState.resumed) {
              await join();
            }
          }
        } else {
          await join();
        }
      } else if (hasActivePeer.value && !isConnected.value && _peer != null) {
        if (_iceRetryTimer == null && _iceAttemptTimer == null) {
          _iceRestartAttempts = 0;
          _scheduleIceRecovery();
        }
      }
    } finally {
      _networkRecoveryInFlight = false;
    }
  }

  /// Foreground-only, bounded Child recovery when a fresh Parent offer arrives
  /// after Child ICE exhaustion tore down the peer.
  Future<void> _recoverChildFromPendingOffer() async {
    if (!isChildRole ||
        _isClosed ||
        _terminalLocked ||
        _childStoppedSession ||
        sharingStopped.value ||
        !pausedForConnectionLoss.value ||
        _networkRecoveryInFlight ||
        isJoining.value ||
        hasActivePeer.value) {
      return;
    }
    if (_lifecycleStateProvider() != AppLifecycleState.resumed) return;
    if (_childOfferRecoveryAttempts >= _maxNetworkRecoveryAttempts) return;

    _networkRecoveryInFlight = true;
    _childOfferRecoveryAttempts += 1;
    try {
      await load(showLoading: false);
      if (_isClosed ||
          _terminalLocked ||
          _childStoppedSession ||
          sharingStopped.value ||
          error.value != null) {
        return;
      }
      if (_lifecycleStateProvider() != AppLifecycleState.resumed) return;
      final refreshed = session.value;
      if (refreshed == null ||
          !refreshed.status.isOpen ||
          refreshed.isExpired) {
        return;
      }
      if (!hasActivePeer.value && !isJoining.value) {
        await join();
      }
    } finally {
      _networkRecoveryInFlight = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Permission lifecycle
  // ---------------------------------------------------------------------------

  void _startPermissionWatch() {
    if (!isChildRole || _permissionTimer != null) return;
    _permissionTimer = Timer.periodic(_permissionPollInterval, (_) {
      unawaited(_checkMicrophoneStillGranted());
    });
  }

  void _stopPermissionWatch() {
    _permissionTimer?.cancel();
    _permissionTimer = null;
  }

  Future<void> _stopLocalTracksByKind(String kind) async {
    final stream = _localStream;
    final peer = _peer;
    if (peer != null) {
      try {
        final senders = await peer.getSenders();
        for (final sender in senders) {
          if (sender.track?.kind == kind) {
            try {
              await peer.removeTrack(sender);
            } catch (_) {
              try {
                await sender.replaceTrack(null);
              } catch (e, st) {
                debugPrint(
                  '_stopLocalTracksByKind($kind) sender.replaceTrack(null) error: $e\n$st',
                );
              }
            }
          }
        }
      } catch (e, st) {
        debugPrint(
          '_stopLocalTracksByKind($kind) peer.removeTrack error: $e\n$st',
        );
      }
    }
    if (stream != null) {
      final tracks = List<MediaStreamTrack>.of(
        kind == 'video' ? stream.getVideoTracks() : stream.getAudioTracks(),
      );
      for (final track in tracks) {
        try {
          track.enabled = false;
          await track.stop();
          await stream.removeTrack(track);
        } catch (e, st) {
          debugPrint('_stopLocalTracksByKind($kind) track.stop error: $e\n$st');
        }
      }
    }
    if (kind == 'audio' && peer != null) {
      try {
        await WebRTC.invokeMethod('stopLocalRecording');
      } catch (_) {}
    }
    _refreshDomainHealth();
  }

  Future<void> _renegotiateModalityRevocation(SessionKind kind) {
    final prev = _renegotiationChain ?? Future<void>.value();
    final next = prev.catchError((_) {}).then((_) async {
      final peer = _peer;
      final current = session.value;
      if (_isClosed ||
          peer == null ||
          !identical(_peer, peer) ||
          current == null ||
          !current.status.isOpen ||
          sharingStopped.value) {
        return;
      }
      isRenegotiating.value = true;
      renegotiationError.value = null;
      try {
        final generation = ++_negotiationGeneration;
        _localOfferPending = true;
        _localOfferSentAt = DateTime.now();
        _pendingOfferGeneration = generation;
        final offer = await peer.createOffer();
        if (_isClosed || !identical(_peer, peer)) {
          if (_pendingOfferGeneration == generation) {
            _localOfferPending = false;
            _localOfferSentAt = null;
            _pendingOfferGeneration = null;
          }
          return;
        }
        await peer.setLocalDescription(offer);
        if (_isClosed || !identical(_peer, peer)) {
          if (_pendingOfferGeneration == generation) {
            _localOfferPending = false;
            _localOfferSentAt = null;
            _pendingOfferGeneration = null;
          }
          return;
        }
        await _remoteSessionRepository.sendSignal(
          sessionId: sessionId,
          kind: SignalKind.offer,
          payload: {
            'sdp': offer.sdp,
            'type': offer.type ?? 'offer',
            'gen': generation,
            'renegotiate': true,
            'revoked_kind': kind.wireName,
          },
        );
      } catch (e) {
        _localOfferPending = false;
        _localOfferSentAt = null;
        _pendingOfferGeneration = null;
        renegotiationError.value = 'Media renegotiation failed: $e';
      } finally {
        isRenegotiating.value = false;
      }
    });
    _renegotiationChain = next;
    return next;
  }

  @visibleForTesting
  Future<void> checkPermissionsForTest({
    RTCPeerConnection? peer,
    MediaStream? localStream,
  }) async {
    if (peer != null) _peer = peer;
    if (localStream != null) {
      _localStream = localStream;
      _captureActive = true;
    }
    await _checkMicrophoneStillGranted();
  }

  Future<void> revokeModalityConsent(SessionKind kind) async {
    if (!isChildRole || _isClosed) return;
    final current = session.value;
    if (current == null || !current.status.isOpen) return;
    final isVideoSession = current.kind == SessionKind.video;

    if (!isVideoSession && kind == SessionKind.audio) {
      await _terminateForFailure(
        code: 'consent_revoked',
        message: 'Audio assistance consent turned off. Microphone released.',
      );
      return;
    }

    if (isVideoSession && kind == SessionKind.video) {
      if (microphoneRevokedInSession.value || !_captureActive) {
        await _terminateForFailure(
          code: 'consent_revoked',
          message: 'Video assistance consent turned off. All media released.',
        );
        return;
      }
      cameraRevokedInSession.value = true;
      await _stopLocalTracksByKind('video');
      await _renegotiateModalityRevocation(SessionKind.video);
      actionError.value = const AppException(
        'consent_revoked',
        'Video assistance consent turned off. Camera released; audio continues.',
      );
      return;
    }

    if (isVideoSession && kind == SessionKind.audio) {
      if (cameraRevokedInSession.value || !_captureActive) {
        await _terminateForFailure(
          code: 'consent_revoked',
          message: 'Audio assistance consent turned off. All media released.',
        );
        return;
      }
      microphoneRevokedInSession.value = true;
      await _stopLocalTracksByKind('audio');
      await _renegotiateModalityRevocation(SessionKind.audio);
      actionError.value = const AppException(
        'consent_revoked',
        'Audio assistance consent turned off. Microphone released; video continues.',
      );
    }
  }

  Future<void> _checkMicrophoneStillGranted() async {
    if (_isClosed || !_captureActive || _permissionCheckInFlight) return;
    _permissionCheckInFlight = true;
    try {
      final capabilities = await _deviceAdmin.getCapabilities();
      // An unavailable bridge is not proof of revocation; native service
      // events still cover permission loss.
      if (!capabilities.available) return;
      final isVideo =
          (session.value?.kind ?? SessionKind.audio) == SessionKind.video;
      final micMissing = !capabilities.microphoneGranted;
      final camMissing = isVideo && !capabilities.cameraGranted;

      if (micMissing && (!isVideo || camMissing)) {
        if (_captureActive && !_isClosed) {
          unawaited(
            _terminateForFailure(
              code: 'permission_revoked',
              permission: true,
              message: isVideo
                  ? 'Camera and microphone permissions are no longer granted, '
                        'so sharing stopped and all media resources were '
                        'released.'
                  : 'Microphone permission is no longer granted, so sharing '
                        'stopped and the microphone was released. It will not '
                        'be re-opened automatically; the session stays open '
                        'until your guardian ends it.',
            ),
          );
        }
        return;
      }

      if (camMissing &&
          !cameraRevokedInSession.value &&
          _captureActive &&
          !_isClosed) {
        cameraRevokedInSession.value = true;
        permissionDenied.value = true;
        await _stopLocalTracksByKind('video');
        await _renegotiateModalityRevocation(SessionKind.video);
        actionError.value = const AppException(
          'permission_revoked',
          'Camera permission revoked. Video stopped and camera released; '
              'audio continues.',
        );
        return;
      }

      if (micMissing &&
          !microphoneRevokedInSession.value &&
          _captureActive &&
          !_isClosed) {
        microphoneRevokedInSession.value = true;
        permissionDenied.value = true;
        await _stopLocalTracksByKind('audio');
        await _renegotiateModalityRevocation(SessionKind.audio);
        actionError.value = const AppException(
          'permission_revoked',
          'Microphone permission revoked. Audio stopped and microphone '
              'released; video continues.',
        );
        return;
      }
      if (!microphoneRevokedInSession.value) {
        final serviceRunning = await _deviceAdmin
            .probeAudioAssistanceServiceRunning();
        // A null probe means the bridge could not be read. Only an explicit
        // "not running" may terminate local capture.
        if (serviceRunning == false && _captureActive && !_isClosed) {
          unawaited(
            _terminateForFailure(
              code: _isVideoSession
                  ? 'video_service_failed'
                  : 'microphone_service_failed',
              message:
                  'The $_mediaServiceLabel is no longer running, so '
                  'sharing stopped on this phone. The session stays open until '
                  'your guardian ends it.',
            ),
          );
        }
      }
    } catch (_) {
      // A failed probe is not proof of revocation.
    } finally {
      _permissionCheckInFlight = false;
    }
  }

  /// Stops this phone's capture after a confirmed permission/capture failure.
  ///
  /// The server session is *not* ended: only the parent may do that, and a
  /// permission problem on one device is not proof that consent was withdrawn
  /// by the account. Re-opening requires a new visible action. Never
  /// re-acquires the microphone automatically.
  Future<void> _terminateForFailure({
    required String code,
    required String message,
    bool permission = false,
  }) async {
    if (_isClosed || _fatalCaptureFailure) return;
    _fatalCaptureFailure = true;
    _cancelMediaStartupTimer();
    _serviceConfirmed = false;
    _setCaptureActive(false);
    pausedForConnectionLoss.value = false;
    mediaBlockReason.value = message;
    mediaReadiness.value =
        (permission ||
            code == 'permission_revoked' ||
            code == 'consent_revoked' ||
            code == 'microphone_service_failed' ||
            code == 'background_restricted')
        ? MediaReadinessState.blocked
        : MediaReadinessState.failed;
    if (isChildRole) sharingStopped.value = true;
    _stopPermissionWatch();
    _stopStatsSampling();
    if (permission) permissionDenied.value = true;
    try {
      await _teardownMedia();
    } catch (_) {
      // Local release is best effort; the session record is unaffected.
    }
    if (permission) permissionDenied.value = true;
    actionError.value = AppException(code, message);
    _fatalCaptureFailure = false;
  }

  /// Child "Stop sharing": releases this phone's camera and microphone and
  /// requests server session termination via `child_stop_sharing`.
  ///
  /// Local capture and the native service stop immediately regardless of
  /// network state, and the session is locked locally so it never restarts.
  /// Server termination fails closed: only a server-confirmed terminal row
  /// marks the session ended.
  Future<bool> withdrawConsent() async {
    if (!isChildRole) {
      actionError.value = const AppException(
        AppErrorCodes.forbidden,
        'Only the child device can stop sharing.',
      );
      return false;
    }
    final current = session.value;
    if (current == null || _terminalLocked || current.status.isTerminal) {
      return false;
    }
    _childStoppedSession = true;
    _fatalCaptureFailure = true;
    _serviceConfirmed = false;
    _setCaptureActive(false);
    pausedForConnectionLoss.value = false;
    sharingStopped.value = true;
    endErrorText.value = null;
    actionError.value = null;
    _stopPermissionWatch();
    _stopStatsSampling();
    try {
      if (_captureActive || hasActivePeer.value || _nativeServiceRunning) {
        await _teardownMedia();
      } else {
        await _stopAudioAssistanceService();
      }
    } catch (_) {
      await _stopAudioAssistanceService();
    } finally {
      _fatalCaptureFailure = false;
    }
    connectionWarning.value = null;
    iceError.value = null;

    try {
      final updated = await _remoteSessionRepository.childStopSharing(
        sessionId: sessionId,
      );
      _applyIncomingSession(updated);
      _afterSessionChanged();
      return true;
    } catch (caught) {
      final failure = AppException.from(caught);
      if (failure.code == 'parent_only' ||
          failure.code == AppErrorCodes.forbidden) {
        // Under FN-06.05, Parent-only session authority keeps the server row
        // open while local capture remains stopped. Never pretend the server
        // ended the session, and report the actual policy outcome clearly.
        const msg =
            'Sharing stopped on this phone. Only your guardian can end this '
            'session.';
        endErrorText.value = msg;
        actionError.value = const AppException('parent_only', msg);
        return false;
      }
      endErrorText.value = failure.message;
      actionError.value = failure;
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // Parent active-lease renewal (90-second lease window)
  // ---------------------------------------------------------------------------

  void _startLeaseRenewTimer() {
    if (!isParentRole || _isClosed || _terminalLocked) return;
    _leaseRenewTimer ??= Timer.periodic(_leaseRenewInterval, (_) {
      unawaited(renewLease());
    });
  }

  void _stopLeaseRenewTimer() {
    _leaseRenewTimer?.cancel();
    _leaseRenewTimer = null;
  }

  /// Renews the Parent's active 90-second session lease on the server.
  ///
  /// Fails closed when the Package 6 `renew` endpoint is unavailable or errors:
  /// marks [isLeaseUnconfirmed] true so active UI never claims confirmed state.
  Future<bool> renewLease() async {
    if (!isParentRole || _isClosed || _terminalLocked || _leaseRenewInFlight) {
      return false;
    }
    final current = session.value;
    if (current == null || current.status != RemoteSessionStatus.active) {
      return false;
    }
    if (_suppressParentLeaseRenewForTest) {
      suppressedLeaseRenewCount.value += 1;
      debugPrint(
        '[TEST_HOOK] Parent lease renewal suppressed '
        '(count=${suppressedLeaseRenewCount.value}).',
      );
      return false;
    }
    _leaseRenewInFlight = true;
    try {
      final updated = await _remoteSessionRepository.renew(
        sessionId: sessionId,
      );
      _applyIncomingSession(updated);
      if (updated.status.isTerminal) {
        _afterSessionChanged();
        return false;
      }
      isLeaseUnconfirmed.value = false;
      leaseWarning.value = null;
      return true;
    } catch (caught) {
      final failure = AppException.from(caught);
      isLeaseUnconfirmed.value = true;
      leaseWarning.value = failure.message;
      return false;
    } finally {
      _leaseRenewInFlight = false;
    }
  }

  // ---------------------------------------------------------------------------
  // Capture heartbeat
  // ---------------------------------------------------------------------------

  /// Verifies that live local capture tracks exist for the active session
  /// modality (Audio track for audio sessions; BOTH Audio & Video tracks for
  /// `SessionKind.video`, enforcing P4-02 no silent downgrade).
  bool hasLiveLocalCaptureTracks() {
    final stream = _localStream;
    if (stream == null) return false;
    final isVideo =
        (session.value?.kind ?? SessionKind.audio) == SessionKind.video;
    var hasAnyLive = false;
    if (!microphoneRevokedInSession.value) {
      final audioTracks = stream.getAudioTracks();
      if (audioTracks.isEmpty) return false;
      for (final track in audioTracks) {
        if (!_isLocalTrackActive(track)) return false;
      }
      hasAnyLive = true;
    }
    if (isVideo && !cameraRevokedInSession.value) {
      final videoTracks = stream.getVideoTracks();
      if (videoTracks.isEmpty) return false;
      for (final track in videoTracks) {
        if (!_isLocalTrackActive(track)) return false;
      }
      hasAnyLive = true;
    }
    return hasAnyLive;
  }

  bool _isLocalTrackActive(MediaStreamTrack track) {
    try {
      if (!track.enabled) return false;
    } on UnimplementedError {
      // Legacy Fake tracks in unit tests only implement stop().
    } catch (_) {
      return false;
    }
    try {
      if (track.muted == true) return false;
    } on UnimplementedError {
      // Legacy Fake tracks in unit tests omit muted.
    } catch (_) {
      return false;
    }
    return true;
  }

  /// True when Child capture tracks and non-stale outbound media permit sending
  /// the 10s native FGS liveness heartbeat.
  bool get canSendCaptureHeartbeat {
    if (_isClosed ||
        !isChildRole ||
        !_captureActive ||
        !_serviceConfirmed ||
        _terminalLocked ||
        _childStoppedSession) {
      return false;
    }
    if (!hasLiveLocalCaptureTracks()) return false;
    if (_audioStale) return false;
    if ((session.value?.kind ?? SessionKind.audio) == SessionKind.video &&
        _videoStale) {
      return false;
    }
    return true;
  }

  void _startCaptureHeartbeat() {
    if (!isChildRole || _captureHeartbeatTimer != null) return;
    _sendCaptureHeartbeat();
    _captureHeartbeatTimer = Timer.periodic(
      _captureHeartbeatInterval,
      (_) => _sendCaptureHeartbeat(),
    );
  }

  bool _hasLiveTracksFor(List<MediaStreamTrack> tracks) {
    if (tracks.isEmpty) return false;
    for (final track in tracks) {
      if (!_isLocalTrackActive(track)) return false;
    }
    return true;
  }

  void _sendCaptureHeartbeat() {
    if (!canSendCaptureHeartbeat) {
      _refreshDomainHealth();
      _sendNativeTrackInvalidationIfNeeded();
      return;
    }
    final targetKind = session.value?.kind ?? SessionKind.audio;
    final nextSeq = ++_nativeHeartbeatSequence;
    unawaited(
      _deviceAdmin.notifyCaptureHeartbeat(
        sessionId: sessionId,
        kind: targetKind,
        generation: _nativeGeneration,
        sequence: nextSeq,
        audioTrackLive: true,
        videoTrackLive: targetKind == SessionKind.video ? true : null,
        invalidate: false,
      ),
    );
    if (_enableServerChildHeartbeat) {
      unawaited(sendGatedServerChildHeartbeat());
    }
  }

  void _sendNativeTrackInvalidationIfNeeded() {
    if (_nativeInvalidationSent ||
        _isClosed ||
        !isChildRole ||
        !_captureActive ||
        !_serviceConfirmed ||
        _terminalLocked ||
        _childStoppedSession) {
      return;
    }
    _nativeInvalidationSent = true;
    final targetKind = session.value?.kind ?? SessionKind.audio;
    final stream = _localStream;
    final audioOk =
        stream != null &&
        _hasLiveTracksFor(stream.getAudioTracks()) &&
        !_audioStale;
    final videoOk = targetKind == SessionKind.video
        ? (stream != null &&
              _hasLiveTracksFor(stream.getVideoTracks()) &&
              !_videoStale)
        : null;
    final nextSeq = ++_nativeHeartbeatSequence;
    unawaited(
      _deviceAdmin.invalidateCaptureHeartbeat(
        sessionId: sessionId,
        kind: targetKind,
        generation: _nativeGeneration,
        sequence: nextSeq,
        audioTrackLive: audioOk,
        videoTrackLive: videoOk,
      ),
    );
  }

  /// Dedicated device-authenticated Child heartbeat (P4-03: gated until D06
  /// addendum & Package 6 deployment). Never fabricates server confirmation.
  Future<bool> sendGatedServerChildHeartbeat() async {
    if (!_enableServerChildHeartbeat ||
        _isClosed ||
        !isChildRole ||
        _terminalLocked ||
        _childStoppedSession ||
        _serverHeartbeatInFlight) {
      return false;
    }
    final current = session.value;
    if (current == null || current.status.isTerminal) return false;
    if (!canSendCaptureHeartbeat) return false;

    _serverHeartbeatInFlight = true;
    final nextSeq = ++_serverHeartbeatSequence;
    serverChildHeartbeatSeq.value = nextSeq;
    try {
      final isVideo = current.kind == SessionKind.video;
      final updated = await _remoteSessionRepository.sendChildHeartbeat(
        sessionId: sessionId,
        sequence: nextSeq,
        generation: _nativeGeneration,
        kind: current.kind,
        audioHealthy: !_audioStale && hasLiveLocalCaptureTracks(),
        videoHealthy: isVideo
            ? (!_videoStale && hasLiveLocalCaptureTracks())
            : null,
      );
      _applyIncomingSession(updated);
      isServerChildHeartbeatUnconfirmed.value = false;
      if (updated.status.isTerminal) {
        _afterSessionChanged();
        return false;
      }
      return true;
    } catch (caught) {
      isServerChildHeartbeatUnconfirmed.value = true;
      connectionWarning.value ??= AppException.from(caught).message;
      return false;
    } finally {
      _serverHeartbeatInFlight = false;
    }
  }

  void _stopCaptureHeartbeat() {
    _captureHeartbeatTimer?.cancel();
    _captureHeartbeatTimer = null;
  }

  // ---------------------------------------------------------------------------
  // Statistics
  // ---------------------------------------------------------------------------

  void _startStatsSampling() {
    if (_statsTimer != null) return;
    // A baseline sample now makes the next periodic delta meaningful within
    // one interval instead of two.
    unawaited(_sampleMediaStats());
    _statsTimer = Timer.periodic(_statsSampleInterval, (_) {
      unawaited(_sampleMediaStats());
    });
  }

  void _stopStatsSampling() {
    _statsTimer?.cancel();
    _statsTimer = null;
  }

  @visibleForTesting
  Future<void> sampleMediaStatsForTest(RTCPeerConnection peer) async {
    final prev = _peer;
    _peer = peer;
    try {
      await _sampleMediaStats();
    } finally {
      _peer = prev;
    }
  }

  Future<void> _reconcileParentModalityConsent() async {
    final consentRepo = _remoteConsentRepository;
    final current = session.value;
    if (_isClosed ||
        !isParentRole ||
        consentRepo == null ||
        current == null ||
        current.kind != SessionKind.video ||
        current.deviceId.isEmpty ||
        _consentCheckInFlight) {
      return;
    }
    _consentCheckInFlight = true;
    try {
      final consents = await consentRepo.fetchForDevice(current.deviceId);
      if (_isClosed || !consents.isServerConfirmed) return;
      final audioRevoked = !consents.audioConsented;
      final videoRevoked = !consents.videoConsented;
      microphoneRevokedInSession.value = audioRevoked;
      cameraRevokedInSession.value = videoRevoked;
      if (audioRevoked != videoRevoked) {
        if (connectionWarning.value == _networkInterruptedWarning) {
          connectionWarning.value = null;
        }
        if (_peer != null) {
          unawaited(_sampleMediaStats());
        }
      }
    } catch (_) {
      // Network/server error: fail closed and keep normal recovery active.
    } finally {
      _consentCheckInFlight = false;
    }
  }

  @visibleForTesting
  Future<void> reconcileDisconnectWithConsentForTest() =>
      _reconcileParentModalityConsent();

  @visibleForTesting
  void onMediaDisconnectedForTest() => _onMediaDisconnected();

  @visibleForTesting
  void onMediaConnectedForTest() => _onMediaConnected();

  @visibleForTesting
  bool get hasMediaStartupTimerForTest => _mediaStartupTimer?.isActive ?? false;

  /// Clears media-flow evidence on disconnect/teardown so a stale sample never
  /// survives onto a rebuilt peer. Uses monotonic elapsed clock only.
  void _resetAudioFlow() {
    isMediaFlowing.value = false;
    isAudioFlowing.value = false;
    isVideoFlowing.value = false;
    hasFirstVideoFrame.value = false;
    remoteRenderer.onFirstFrameRendered = null;
    _connectedAtElapsed = null;
    _lastAudioPacketElapsed = null;
    _lastVideoPacketElapsed = null;
    _audioStale = false;
    _videoStale = false;
    // Counters belong to the connection that just went away. Keeping them
    // would let a new peer's cumulative totals read as a positive delta.
    mediaStats.value = null;
    _refreshDomainHealth();
  }

  Future<void> _sampleMediaStats() async {
    final peer = _peer;
    if (peer == null || _isClosed) return;
    try {
      final reports = await peer.getStats();
      if (_isClosed || !identical(_peer, peer)) return;
      var audioPacketsSent = 0;
      var audioBytesSent = 0;
      var audioPacketsReceived = 0;
      var audioBytesReceived = 0;
      var videoPacketsSent = 0;
      var videoBytesSent = 0;
      var videoPacketsReceived = 0;
      var videoBytesReceived = 0;
      var videoFramesSent = 0;
      var videoFramesDecoded = 0;

      for (final report in reports) {
        final kind = report.values['kind']?.toString().toLowerCase();
        if (kind == null || kind == 'audio') {
          if (report.type == 'outbound-rtp') {
            audioPacketsSent += _statInt(report.values['packetsSent']);
            audioBytesSent += _statInt(report.values['bytesSent']);
          } else if (report.type == 'inbound-rtp') {
            audioPacketsReceived += _statInt(report.values['packetsReceived']);
            audioBytesReceived += _statInt(report.values['bytesReceived']);
          }
        } else if (kind == 'video') {
          if (report.type == 'outbound-rtp') {
            videoPacketsSent += _statInt(report.values['packetsSent']);
            videoBytesSent += _statInt(report.values['bytesSent']);
            videoFramesSent += _statInt(report.values['framesSent']);
          } else if (report.type == 'inbound-rtp') {
            videoPacketsReceived += _statInt(report.values['packetsReceived']);
            videoBytesReceived += _statInt(report.values['bytesReceived']);
            videoFramesDecoded += _statInt(report.values['framesDecoded']);
          }
        }
      }

      final previous = mediaStats.value;
      final audioSentDelta = previous == null
          ? 0
          : audioPacketsSent - previous.packetsSent;
      final audioReceivedDelta = previous == null
          ? 0
          : audioPacketsReceived - previous.packetsReceived;
      final relevantAudioDelta = isParentRole
          ? audioReceivedDelta
          : audioSentDelta;

      final videoSentDelta = previous == null
          ? 0
          : videoPacketsSent - previous.videoPacketsSent;
      final videoReceivedDelta = previous == null
          ? 0
          : videoPacketsReceived - previous.videoPacketsReceived;
      final videoFrameDelta = previous == null
          ? 0
          : (isParentRole
                ? videoFramesDecoded - previous.videoFramesDecoded
                : videoFramesSent - previous.videoFramesSent);
      final relevantVideoDelta =
          (isParentRole ? videoReceivedDelta : videoSentDelta) +
          (videoFrameDelta > 0 ? videoFrameDelta : 0);

      final nowElapsed = _mediaClock.elapsed;
      final sampledAt = DateTime.now();

      final isVideoSession =
          (session.value?.kind ?? SessionKind.audio) == SessionKind.video;
      final partialConsentRevoked =
          isParentRole &&
          isVideoSession &&
          (microphoneRevokedInSession.value != cameraRevokedInSession.value);

      if (isConnected.value || partialConsentRevoked) {
        final childAudioCaptureReady =
            !isChildRole ||
            (_captureActive &&
                _serviceConfirmed &&
                hasLiveLocalCaptureTracks() &&
                !microphoneRevokedInSession.value);
        final parentAudioNotRevoked =
            !isParentRole || !microphoneRevokedInSession.value;

        if (relevantAudioDelta > 0 &&
            childAudioCaptureReady &&
            parentAudioNotRevoked) {
          if (!isMediaFlowing.value) {
            _recoveryJoinAttempts = 0;
            _readyRestartAttempts = 0;
          }
          isAudioFlowing.value = true;
          _lastAudioPacketElapsed = nowElapsed;
          _audioStale = false;
          _checkedStaleAudioConsent = false;
        } else {
          if (!childAudioCaptureReady || !parentAudioNotRevoked) {
            isAudioFlowing.value = false;
            if (isChildRole && _captureActive && !hasLiveLocalCaptureTracks()) {
              mediaBlockReason.value ??=
                  'Child audio capture is muted or unavailable.';
            }
          }
          final lastAudio = _lastAudioPacketElapsed;
          if (lastAudio != null &&
              (nowElapsed - lastAudio) > _audioIdleTimeout) {
            isAudioFlowing.value = false;
            _audioStale = true;
            if (isParentRole && isVideoSession && !_checkedStaleAudioConsent) {
              _checkedStaleAudioConsent = true;
              unawaited(_reconcileParentModalityConsent());
            }
          }
        }

        if (isVideoSession) {
          if (isParentRole &&
              isRemoteVideoActive.value &&
              !hasFirstVideoFrame.value &&
              videoFramesDecoded > 0) {
            hasFirstVideoFrame.value = true;
          }
          if (relevantVideoDelta > 0) {
            _lastVideoPacketElapsed = nowElapsed;
            _videoStale = false;
            _checkedStaleVideoConsent = false;
            isVideoFlowing.value = isParentRole
                ? (hasFirstVideoFrame.value && videoFramesDecoded > 0)
                : (_captureActive &&
                      _serviceConfirmed &&
                      hasLiveLocalCaptureTracks() &&
                      !cameraRevokedInSession.value);
          } else {
            final lastVideo = _lastVideoPacketElapsed;
            if (lastVideo != null &&
                (nowElapsed - lastVideo) > _audioIdleTimeout) {
              isVideoFlowing.value = false;
              _videoStale = true;
              if (isParentRole && !_checkedStaleVideoConsent) {
                _checkedStaleVideoConsent = true;
                unawaited(_reconcileParentModalityConsent());
              }
            }
          }
        } else {
          isVideoFlowing.value = false;
          _videoStale = false;
        }

        final videoLive = isParentRole
            ? (isVideoFlowing.value && hasFirstVideoFrame.value)
            : isVideoFlowing.value;
        isMediaFlowing.value =
            isAudioFlowing.value || (isVideoSession && videoLive);
        if (isMediaFlowing.value) {
          _cancelMediaStartupTimer();
          mediaBlockReason.value = null;
        }
      }

      mediaStats.value = MediaStatsSnapshot(
        sampledAt: sampledAt,
        packetsSent: audioPacketsSent,
        bytesSent: audioBytesSent,
        packetsReceived: audioPacketsReceived,
        bytesReceived: audioBytesReceived,
        rtpTimestampDelta: relevantAudioDelta > 0 ? relevantAudioDelta : 0,
        videoPacketsSent: videoPacketsSent,
        videoBytesSent: videoBytesSent,
        videoPacketsReceived: videoPacketsReceived,
        videoBytesReceived: videoBytesReceived,
        videoFramesSent: videoFramesSent,
        videoFramesDecoded: videoFramesDecoded,
        videoTimestampDelta: relevantVideoDelta > 0 ? relevantVideoDelta : 0,
        audioHealthy: isAudioFlowing.value && !_audioStale,
        videoHealthy: isVideoFlowing.value && !_videoStale,
        audioStale: _audioStale,
        videoStale: _videoStale,
      );
      _refreshDomainHealth();
      if (isChildRole &&
          _captureActive &&
          _serviceConfirmed &&
          !canSendCaptureHeartbeat) {
        _sendNativeTrackInvalidationIfNeeded();
      }
    } catch (_) {
      // Statistics are diagnostic only; never affect the call.
    }
  }

  void _refreshDomainHealth() {
    final isVideo =
        (session.value?.kind ?? SessionKind.audio) == SessionKind.video;
    final elapsedNow = _mediaClock.elapsed;
    final connectedSince = _connectedAtElapsed;
    final beyondGrace =
        connectedSince != null &&
        (elapsedNow - connectedSince) >= _audioFlowGrace;

    if (isChildRole) {
      final hasTracks = hasLiveLocalCaptureTracks();
      TrackHealthStatus audioStatus;
      if (!_captureActive ||
          !_serviceConfirmed ||
          _terminalLocked ||
          _childStoppedSession) {
        audioStatus = TrackHealthStatus.stopped;
      } else if (!hasTracks) {
        audioStatus = TrackHealthStatus.unavailable;
      } else if (_audioStale) {
        audioStatus = TrackHealthStatus.stale;
      } else if (isAudioFlowing.value || !isConnected.value) {
        // Live local tracks before ICE connects remain capturing locally cleanly.
        audioStatus = isAudioFlowing.value
            ? TrackHealthStatus.healthy
            : TrackHealthStatus.checking;
      } else if (beyondGrace) {
        audioStatus = TrackHealthStatus.unavailable;
      } else {
        audioStatus = TrackHealthStatus.checking;
      }

      TrackHealthStatus videoStatus = TrackHealthStatus.stopped;
      if (isVideo) {
        if (!_captureActive ||
            !_serviceConfirmed ||
            _terminalLocked ||
            _childStoppedSession) {
          videoStatus = TrackHealthStatus.stopped;
        } else if (!hasTracks) {
          videoStatus = TrackHealthStatus.unavailable;
        } else if (_videoStale) {
          videoStatus = TrackHealthStatus.stale;
        } else if (isVideoFlowing.value) {
          videoStatus = TrackHealthStatus.healthy;
        } else if (isConnected.value && beyondGrace) {
          videoStatus = TrackHealthStatus.unavailable;
        } else {
          videoStatus = TrackHealthStatus.checking;
        }
      }
      childCaptureHealth.value = MediaDomainHealth(
        audio: audioStatus,
        video: videoStatus,
        firstVideoFrameRendered: false,
      );
    } else if (isParentRole) {
      TrackHealthStatus audioStatus;
      if (!hasActivePeer.value || _terminalLocked) {
        audioStatus = TrackHealthStatus.stopped;
      } else if (_audioStale) {
        audioStatus = TrackHealthStatus.stale;
      } else if (isAudioFlowing.value) {
        audioStatus = TrackHealthStatus.healthy;
      } else if (isConnected.value && beyondGrace) {
        audioStatus = TrackHealthStatus.unavailable;
      } else {
        audioStatus = TrackHealthStatus.checking;
      }

      TrackHealthStatus videoStatus = TrackHealthStatus.stopped;
      if (isVideo) {
        if (!hasActivePeer.value || _terminalLocked) {
          videoStatus = TrackHealthStatus.stopped;
        } else if (_videoStale) {
          videoStatus = TrackHealthStatus.stale;
        } else if (isVideoFlowing.value && hasFirstVideoFrame.value) {
          videoStatus = TrackHealthStatus.healthy;
        } else if (isConnected.value &&
            beyondGrace &&
            !hasFirstVideoFrame.value) {
          videoStatus = TrackHealthStatus.unavailable;
        } else {
          videoStatus = TrackHealthStatus.checking;
        }
      }
      parentViewerHealth.value = MediaDomainHealth(
        audio: audioStatus,
        video: videoStatus,
        firstVideoFrameRendered: hasFirstVideoFrame.value,
      );
    }
    _syncReadinessStates(isVideo: isVideo, beyondGrace: beyondGrace);
  }

  void _syncReadinessStates({
    required bool isVideo,
    required bool beyondGrace,
  }) {
    if (_terminalLocked || (session.value?.status.isTerminal ?? false)) {
      mediaReadiness.value = MediaReadinessState.ended;
      audioReadiness.value = MediaReadinessState.ended;
      videoReadiness.value = MediaReadinessState.ended;
      return;
    }
    if (isEnding.value) {
      mediaReadiness.value = MediaReadinessState.ending;
      audioReadiness.value = MediaReadinessState.ending;
      videoReadiness.value = MediaReadinessState.ending;
      return;
    }
    if (mediaBlockReason.value != null &&
        !hasActivePeer.value &&
        !isJoining.value &&
        (mediaReadiness.value == MediaReadinessState.blocked ||
            mediaReadiness.value == MediaReadinessState.unavailable ||
            mediaReadiness.value == MediaReadinessState.failed)) {
      return;
    }

    if (microphoneRevokedInSession.value || permissionDenied.value) {
      audioReadiness.value = MediaReadinessState.blocked;
    } else if (isAudioFlowing.value) {
      audioReadiness.value = MediaReadinessState.mediaReady;
    } else if (_audioStale || (isConnected.value && beyondGrace)) {
      audioReadiness.value = MediaReadinessState.unavailable;
    } else if (hasActivePeer.value || isConnected.value) {
      audioReadiness.value = MediaReadinessState.mediaInitializing;
    } else if (isJoining.value) {
      audioReadiness.value = MediaReadinessState.requesting;
    } else {
      audioReadiness.value = MediaReadinessState.idle;
    }

    if (!isVideo) {
      videoReadiness.value = MediaReadinessState.idle;
    } else if (cameraRevokedInSession.value || permissionDenied.value) {
      videoReadiness.value = MediaReadinessState.blocked;
    } else if (isVideoFlowing.value &&
        (isChildRole || hasFirstVideoFrame.value)) {
      videoReadiness.value = MediaReadinessState.mediaReady;
    } else if (_videoStale || (isConnected.value && beyondGrace)) {
      videoReadiness.value = MediaReadinessState.unavailable;
    } else if (hasActivePeer.value || isConnected.value) {
      videoReadiness.value = MediaReadinessState.mediaInitializing;
    } else if (isJoining.value) {
      videoReadiness.value = MediaReadinessState.requesting;
    } else {
      videoReadiness.value = MediaReadinessState.idle;
    }

    if (isMediaFlowing.value) {
      mediaReadiness.value = MediaReadinessState.mediaReady;
    } else if (audioReadiness.value == MediaReadinessState.blocked &&
        (!isVideo || videoReadiness.value == MediaReadinessState.blocked)) {
      mediaReadiness.value = MediaReadinessState.blocked;
    } else if (audioReadiness.value == MediaReadinessState.unavailable &&
        (!isVideo || videoReadiness.value == MediaReadinessState.unavailable)) {
      mediaReadiness.value = MediaReadinessState.unavailable;
    } else if (isConnected.value) {
      mediaReadiness.value = hasActivePeer.value
          ? MediaReadinessState.mediaInitializing
          : MediaReadinessState.signalingConnected;
    } else if (hasActivePeer.value) {
      mediaReadiness.value = MediaReadinessState.mediaInitializing;
    } else if (isJoining.value) {
      mediaReadiness.value = MediaReadinessState.requesting;
    } else {
      mediaReadiness.value = MediaReadinessState.idle;
    }
  }

  int _statInt(Object? raw) => _statIntOrNull(raw) ?? 0;

  int? _statIntOrNull(Object? raw) {
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw);
    return null;
  }

  /// Retrieves WebRTC stats (jitter, packet loss, RTT) for audio connection.
  Future<Map<String, dynamic>> getMediaStats() async {
    final peer = _peer;
    if (peer == null) return const {};
    try {
      final reports = await peer.getStats();
      final result = <String, dynamic>{
        'timestamp': DateTime.now().toIso8601String(),
        'reportsCount': reports.length,
      };
      for (final report in reports) {
        if (report.type == 'inbound-rtp' ||
            report.type == 'outbound-rtp' ||
            report.type == 'candidate-pair') {
          result[report.id] = report.values;
        }
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  // ---------------------------------------------------------------------------
  // Termination
  // ---------------------------------------------------------------------------

  /// Ends the session locally and on the server.
  ///
  /// Parent-only: the requesting parent is the single authority that ends a
  /// server session. The child's control is [withdrawConsent], which only stops
  /// capture on its own phone. The end reason is chosen by the server, so no
  /// caller string is sent.
  ///
  /// Returns `true` only when the server confirmed the end (or the session was
  /// already terminal). Local teardown failure never skips the server call;
  /// when the server end fails, [endError] stays populated, the local state is
  /// not presented as ended, and `false` is returned.
  Future<bool> endSession() async {
    if (!isParentRole) {
      actionError.value = const AppException(
        AppErrorCodes.forbidden,
        'Only the parent who requested this session can end it. On the child '
        'device, Stop sharing turns off the camera and microphone.',
      );
      return false;
    }
    if (isEnding.value) return false;
    final alreadyTerminal = session.value?.status.isTerminal ?? false;
    isEnding.value = true;
    endErrorText.value = null;
    actionError.value = null;
    _fatalCaptureFailure = true;
    _stopSignalWatch();
    _stopTicker();
    _stopPermissionWatch();
    _stopStatsSampling();
    try {
      await _teardownMedia();
    } catch (_) {
      // Local teardown errors must not prevent the server termination attempt.
    }
    if (alreadyTerminal) {
      isEnding.value = false;
      return true;
    }
    try {
      await _remoteSessionRepository.end(sessionId: sessionId);
    } catch (caught) {
      final failure = AppException.from(caught);
      endErrorText.value = failure.message;
      actionError.value = failure;
      isEnding.value = false;
      return false;
    }
    _applyLocalEnded('ended_by_parent');
    // The end RPC succeeded, so a loaded session must be terminal locally too.
    // This guards against a UI that would otherwise keep presenting it live.
    final endedSession = session.value;
    if (endedSession != null && endedSession.status.isTerminal != true) {
      endErrorText.value =
          'The server accepted the end, but this screen could not confirm the '
          'session state. Refresh before continuing.';
      actionError.value = AppException(
        AppErrorCodes.unknown,
        endErrorText.value!,
      );
      isEnding.value = false;
      return false;
    }
    isEnding.value = false;
    return true;
  }

  void _applyLocalEnded(String reason) {
    final current = session.value;
    if (current == null || !current.status.isOpen) return;
    session.value = RemoteSession(
      id: current.id,
      familyId: current.familyId,
      deviceId: current.deviceId,
      parentUserId: current.parentUserId,
      childUserId: current.childUserId,
      kind: current.kind,
      status: RemoteSessionStatus.ended,
      requestedAt: current.requestedAt,
      expiresAt: current.expiresAt,
      acceptedAt: current.acceptedAt,
      endedAt: DateTime.now(),
      endedReason: reason,
      consentRecorded: current.consentRecorded,
      parentDisplayName: current.parentDisplayName,
      childDisplayName: current.childDisplayName,
      deviceName: current.deviceName,
    );
  }

  /// Deterministic, idempotent release of everything this controller owns.
  ///
  /// One routine: timers and signaling buffers, the peer connection, the local
  /// audio/video tracks, the native microphone service, the speakerphone and the
  /// remote renderer. The controller's local media state is terminal afterwards
  /// ([hasActivePeer], [isConnected], [isMediaFlowing] and [isCapturing] are all
  /// false) while the server session is untouched.
  ///
  /// Concurrent calls await the same release; a later call finds nothing to
  /// release. Tracks and the peer are detached synchronously before the first
  /// `await`, so each is stopped/disposed exactly once. The native service is
  /// stopped only when this controller had a confirmed start, and at most once.
  Future<void> _teardownMedia() {
    final inFlight = _teardownFuture;
    if (inFlight != null) return inFlight;
    final future = _teardownMediaOnce();
    _teardownFuture = future;
    return future.whenComplete(() {
      if (identical(_teardownFuture, future)) _teardownFuture = null;
    });
  }

  Future<void> _teardownMediaOnce() async {
    _cancelIceRecovery();
    _cancelMediaStartupTimer();
    _stopPermissionWatch();
    _stopStatsSampling();
    _stopCaptureHeartbeat();
    _serviceConfirmed = false;
    _setCaptureActive(false);
    hasActivePeer.value = false;
    isConnected.value = false;
    _resetAudioFlow();
    cameraRevokedInSession.value = false;
    microphoneRevokedInSession.value = false;
    _checkedStaleAudioConsent = false;
    _checkedStaleVideoConsent = false;
    _lastRemoteOfferGen = null;
    final teardownHorizon = DateTime.now().subtract(
      const Duration(seconds: 2),
    );
    if (teardownHorizon.isAfter(_signalHorizon)) {
      _signalHorizon = teardownHorizon;
    }
    final latestSeen = _latestRemoteSignalAt;
    if (latestSeen != null) {
      final afterLatest = latestSeen.add(const Duration(microseconds: 1));
      if (afterLatest.isAfter(_signalHorizon)) {
        _signalHorizon = afterLatest;
      }
    }
    _renegotiationChain = null;
    isRenegotiating.value = false;
    renegotiationError.value = null;
    final waiter = _serviceStartCompleter;
    if (waiter != null && !waiter.isCompleted) waiter.complete(false);
    _serviceStartCompleter = null;
    _joinToken += 1;
    isRemoteVideoActive.value = false;
    _pendingOffer = null;
    _pendingOfferGeneration = null;
    _pendingOfferRecovery = false;
    _pendingIce.clear();
    _remoteDescriptionSet = false;
    _localOfferPending = false;
    _localOfferSentAt = null;
    // A rebuilt media path is a new attempt: its readiness offer may be sent
    // without waiting out the previous attempt's debounce window.
    _lastRejoinOfferAt = null;
    // Detach first so a second call (or an event callback) cannot see, or
    // release, the same objects twice.
    final peer = _peer;
    _peer = null;
    final local = _localStream;
    _localStream = null;
    final releaseService = _nativeServiceRunning;
    _nativeServiceRunning = false;
    if (peer != null) {
      peer.onIceCandidate = null;
      peer.onIceConnectionState = null;
      peer.onTrack = null;
      peer.onConnectionState = null;
      try {
        await peer.close();
      } catch (_) {
        // Connection already gone.
      }
      await _disposePeer(peer);
    }
    // Tracks are the microphone itself: release them before the (possibly
    // slow) platform service call, so a hung binder cannot keep capture alive.
    await _stopTracks(local);
    if (isChildRole && releaseService) {
      await _stopAudioAssistanceService();
    }
    if (_speakerphoneActive) {
      _speakerphoneActive = false;
      await _enableSpeakerphone(false);
    }
    if (_rendererInitialized) {
      try {
        remoteRenderer.srcObject = null;
      } catch (_) {
        // Renderer may already be disposed.
      }
    }
  }

  /// Stops the native microphone service at most once per confirmed start.
  Future<void> _stopAudioServiceOnce() async {
    if (!_nativeServiceRunning) return;
    _nativeServiceRunning = false;
    await _stopAudioAssistanceService();
  }

  Future<void> _stopAudioAssistanceService() async {
    if (!isChildRole) return;
    // Every stop path goes through here, so the local mirror of the native
    // state is cleared even when the call below is scoped out.
    _nativeServiceRunning = false;
    try {
      // A teardown belonging to a replaced controller must not stop the
      // foreground service of a newer session.
      final activeSession = await _deviceAdmin
          .getActiveAudioSessionId()
          .timeout(const Duration(seconds: 5));
      if (activeSession != null &&
          activeSession.isNotEmpty &&
          activeSession != sessionId) {
        return;
      }
      await _deviceAdmin
          .stopAssistanceService(
            sessionId: sessionId,
            kind: session.value?.kind,
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // Service already stopped, bridge unavailable, or a slow binder.
    }
  }

  Future<void> _disposePeer(RTCPeerConnection? peer) async {
    if (peer == null) return;
    try {
      await peer.dispose();
    } catch (_) {
      // Already closed.
    }
  }

  Future<void> _stopTracks(MediaStream? stream) async {
    if (stream == null) return;
    for (final track in stream.getTracks()) {
      try {
        await track.stop();
      } catch (_) {
        // Track already ended.
      }
    }
    try {
      await stream.dispose();
    } catch (_) {
      // Stream already released.
    }
  }

  /// Drives the informational clock only. Elapsed time never ends a session:
  /// a pending request expires on the server, and a consented session lasts
  /// until the parent ends it.
  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      now.value = DateTime.now();
      final current = session.value;
      if (current != null &&
          current.status == RemoteSessionStatus.accepted &&
          current.isAcceptedTimedOut) {
        _afterSessionChanged();
      }
    });
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  /// Detaches this controller from UI-driven timers and subscriptions.
  ///
  /// It deliberately does NOT stop the microphone foreground service, dispose
  /// the peer connection or end the server session: ordinary route/controller
  /// disposal must not interrupt an authorized session. Explicit account
  /// teardown (logout/unlink/session replacement) calls
  /// [releaseNativeResources] first.
  @override
  void onClose() {
    _isClosed = true;
    _stopLeaseRenewTimer();
    _stopConnectivityWatch();
    _cancelIceRecovery();
    _cancelMediaStartupTimer();
    _stopPermissionWatch();
    _stopStatsSampling();
    _stopCaptureHeartbeat();
    _signalRetryTimer?.cancel();
    _signalRetryTimer = null;
    unawaited(_nativeEventSubscription?.cancel());
    _nativeEventSubscription = null;
    _nativeEventsSubscribed = false;
    unawaited(_sessionSubscription?.cancel());
    _sessionSubscription = null;
    _stopSignalWatch();
    _stopTicker();
    super.onClose();
  }

  /// Explicit local release for logout, unlinking or replacing the session.
  ///
  /// Stops this phone's capture, the microphone foreground service, signaling
  /// and the renderer. It never ends the server session: only the parent may.
  Future<void> releaseNativeResources() async {
    _stopLeaseRenewTimer();
    _stopConnectivityWatch();
    _stopCaptureHeartbeat();
    _stopPermissionWatch();
    _stopStatsSampling();
    _stopTicker();
    _stopSignalWatch();
    unawaited(_nativeEventSubscription?.cancel());
    _nativeEventSubscription = null;
    _nativeEventsSubscribed = false;
    unawaited(_sessionSubscription?.cancel());
    _sessionSubscription = null;
    await _shutdown();
  }

  /// Re-reads the server session and the true native state after the UI
  /// returns, then resumes an authorized connection without a manual join on
  /// the other device.
  ///
  /// It never creates a server session and never re-opens the microphone after
  /// a consent withdrawal or a permission loss. A child whose capture is still
  /// live in this process rebuilds a lost peer; a parent resumes receiving.
  Future<void> reconcileAfterResume() async {
    if (_isClosed) return;
    // A foreground return is a new attempt: signaling that hit its retry
    // budget must not stay blocked for the rest of the process.
    _resetSignalRetry();
    final current = session.value;
    if (current == null) {
      await load(showLoading: false);
      return;
    }
    if (!current.status.isOpen || current.isExpired) return;
    _ensureSignalWatch();
    if (_pendingNetworkRecovery) {
      await recoverAfterNetworkRestore();
      if (_isClosed || hasActivePeer.value) return;
    }
    if (_pendingOfferRecovery && _pendingOffer != null) {
      _pendingOfferRecovery = false;
      await _recoverChildFromPendingOffer();
      if (_isClosed || hasActivePeer.value) return;
    }
    if (!hasActivePeer.value) {
      await load(showLoading: false);
      if (_isClosed) return;
      final refreshed = session.value;
      if (refreshed == null ||
          !refreshed.status.isOpen ||
          refreshed.isExpired) {
        return;
      }
      if (isJoining.value) return;
      final canRebuild =
          refreshed.status == RemoteSessionStatus.accepted ||
          refreshed.status == RemoteSessionStatus.active;
      if (!canRebuild) return;
      if (isChildRole) {
        // Only a capture that was already live in this process (or paused
        // solely due to connection loss without consent withdrawal) may be
        // rebuilt. A closed UI or a previous process needs the visible join.
        if ((_captureActive || pausedForConnectionLoss.value) &&
            !_childStoppedSession &&
            !sharingStopped.value &&
            _peer == null) {
          _recoveryJoinAttempts += 1;
          if (_recoveryJoinAttempts > _maxRecoveryJoins) return;
          if (_captureActive || _pendingOffer != null) {
            await join();
          } else {
            await _announceChildReady(_joinToken);
            if (_pendingOffer != null &&
                !_isClosed &&
                !_terminalLocked &&
                !_childStoppedSession &&
                !sharingStopped.value &&
                !hasActivePeer.value &&
                !isJoining.value &&
                _lifecycleStateProvider() == AppLifecycleState.resumed) {
              await join();
            }
          }
        }
        return;
      }
      // Parent media is receive-only and the child already consented, so
      // re-subscribing needs no local permission and no manual join.
      _recoveryJoinAttempts += 1;
      if (_recoveryJoinAttempts > _maxRecoveryJoins) return;
      await join();
      return;
    }
    if (!isConnected.value) {
      // The app was not alive to run the bounded retries. Give the current
      // peer a fresh budget before falling back to a readiness handshake.
      _iceRestartAttempts = 0;
      _scheduleIceRecovery();
    }
    if (!isChildRole) return;
    bool? running;
    try {
      running = await _deviceAdmin.probeAudioAssistanceServiceRunning();
    } catch (_) {
      running = null;
    }
    if (_isClosed || !_captureActive) return;
    if (running == false) {
      await _terminateForFailure(
        code: _isVideoSession
            ? 'video_service_failed'
            : 'microphone_service_failed',
        message:
            'The $_mediaServiceLabel is no longer running, so '
            'sharing stopped on this phone. The session stays open until your '
            'guardian ends it.',
      );
    }
  }

  Future<void> _shutdown() async {
    await _teardownMedia();
    if (_rendererDisposed) return;
    _rendererDisposed = true;
    try {
      await remoteRenderer.dispose();
    } catch (_) {
      // Renderer already disposed by a previous release.
    }
  }
}
