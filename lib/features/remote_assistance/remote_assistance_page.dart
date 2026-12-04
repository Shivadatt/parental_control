import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../app/routes/app_routes.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../core/widgets/widgets.dart';
import '../../data/models/device.dart';
import '../../data/models/remote_session.dart';
import '../../data/services/connectivity_service.dart';
import 'remote_assistance_controller.dart';

/// Feature gate for Parent-initiated Video assistance UI entry points.
const bool kVideoAssistanceEnabled = false;

/// Title for the session initiation description / confirmation.
String requestDialogTitle(SessionKind kind) =>
    'Start ${kind == SessionKind.video ? 'video' : 'audio'} assistance?';

/// Copy explaining Package 3 persistent-consent one-tap initiation.
String requestDialogMessage(SessionKind kind) {
  final childMedia = kind == SessionKind.video
      ? 'camera and microphone open'
      : 'microphone opens';
  return 'The child enabled persistent ${kind.label.toLowerCase()} consent. '
      'If the child app is in the foreground and OS permissions check out, '
      'the child\'s $childMedia while the app shows a visible service '
      'notification. This phone\'s camera and microphone are never opened. '
      'Unstarted accepted sessions time out in 2 minutes.';
}

class RemoteAssistancePage extends GetView<RemoteAssistanceController> {
  const RemoteAssistancePage({super.key});

  @override
  Widget build(BuildContext context) {
    final connectivity = Get.find<ConnectivityService>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Remote assistance'),
        actions: [
          Obx(
            () => IconButton(
              tooltip: 'Refresh',
              onPressed: controller.isRefreshing.value
                  ? null
                  : () => controller.load(refresh: true),
              icon: const Icon(Icons.refresh),
            ),
          ),
        ],
      ),
      body: Obx(() {
        if (controller.isLoading.value) {
          return const LoadingState(label: 'Loading assistance sessions…');
        }
        final fatalError = controller.error.value;
        if (fatalError != null) {
          return ErrorState(
            error: fatalError,
            onRetry: () => controller.load(refresh: true),
          );
        }
        return RefreshIndicator(
          onRefresh: () => controller.load(refresh: true),
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.only(top: 8, bottom: 32),
            children: [
              Obx(
                () => connectivity.isOnline.value
                    ? const SizedBox.shrink()
                    : const PageSection(
                        child: InfoBanner(
                          tone: BannerTone.warning,
                          title: 'Offline',
                          message:
                              'A consent request cannot be sent while offline. '
                              'Reconnect before starting an assistance session.',
                        ),
                      ),
              ),
              const PageSection(
                child: SectionCard(
                  title: 'Persistent-consent assistance',
                  child: Text(
                    kVideoAssistanceEnabled
                        ? 'Only the child phone can turn Audio or Video consent on '
                              'or off. When a modality is enabled and the child app is '
                              'in the foreground, starting a session here uses the '
                              'child\'s pre-granted consent after live Android OS and '
                              'notification checks pass. This phone\'s camera and '
                              'microphone are never opened. Nothing is recorded, and no '
                              'screenshots or screen capture are taken.'
                        : 'Only the child phone can turn Audio consent on or off. '
                              'When Audio is enabled and the child app is in the '
                              'foreground, starting a session here uses the child\'s '
                              'pre-granted consent after live Android OS and '
                              'notification checks pass. This phone\'s microphone is '
                              'never opened. Nothing is recorded, and no screenshots '
                              'or screen capture are taken.',
                    style: TextStyle(height: 1.45),
                  ),
                ),
              ),
              PageSection(
                child: _ChildConsentStatusCard(controller: controller),
              ),
              Obx(
                () => controller.actionError.value == null
                    ? const SizedBox.shrink()
                    : PageSection(
                        child: InfoBanner(
                          tone: BannerTone.danger,
                          title: 'Initiation failed',
                          message: controller.actionError.value!.message,
                        ),
                      ),
              ),
              PageSection(
                child: Obx(() {
                  final online = connectivity.isOnline.value;
                  final audioBlocked = controller.initiationBlockReason(
                    SessionKind.audio,
                  );
                  final videoBlocked = controller.initiationBlockReason(
                    SessionKind.video,
                  );
                  final openSession = controller.openSessionForDevice;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (openSession != null) ...[
                        InfoBanner(
                          tone: BannerTone.info,
                          title: 'Open session in progress',
                          message:
                              '${openSession.kind.label} is currently '
                              '${controller.statusLabel(openSession).toLowerCase()}. '
                              'Open it to monitor or end it before starting a new one.',
                          actionLabel: 'Open',
                          onAction: () => _openSession(context, openSession),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: AppButton(
                              label: 'Start audio',
                              icon: Icons.mic_none_outlined,
                              outlined: true,
                              isLoading:
                                  controller.requestingKind.value ==
                                  SessionKind.audio,
                              onPressed: !online || audioBlocked != null
                                  ? null
                                  : () => _startSession(
                                      context,
                                      SessionKind.audio,
                                    ),
                            ),
                          ),
                          if (kVideoAssistanceEnabled) ...[
                            const SizedBox(width: 10),
                            Expanded(
                              child: AppButton(
                                label: 'Start video',
                                icon: Icons.videocam_outlined,
                                isLoading:
                                    controller.requestingKind.value ==
                                    SessionKind.video,
                                onPressed: !online || videoBlocked != null
                                    ? null
                                    : () => _startSession(
                                        context,
                                        SessionKind.video,
                                      ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (online &&
                          openSession == null &&
                          (audioBlocked != null ||
                              (kVideoAssistanceEnabled &&
                                  videoBlocked != null))) ...[
                        const SizedBox(height: 8),
                        Text(
                          [
                            if (audioBlocked != null) 'Audio: $audioBlocked',
                            if (kVideoAssistanceEnabled && videoBlocked != null)
                              'Video: $videoBlocked',
                          ].join('\n'),
                          style: const TextStyle(
                            color: AppColors.muted,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ],
                  );
                }),
              ),
              const PageSection(
                child: Text(
                  kVideoAssistanceEnabled
                      ? 'Audio and video come from the child device only, while this '
                            'app is open on the child phone and OS permissions pass. '
                            'This phone\'s camera and microphone are never opened.'
                      : 'Audio comes from the child device only, while this app '
                            'is open on the child phone and OS permissions pass. '
                            'This phone\'s microphone is never opened.',
                  style: TextStyle(color: AppColors.muted, fontSize: 12),
                ),
              ),
              PageSection(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Recent sessions',
                        style: Theme.of(context)
                            .textTheme
                            .titleMedium
                            ?.copyWith(fontWeight: FontWeight.w700),
                      ),
                    ),
                    Text(
                      '${controller.sessions.length}',
                      style: const TextStyle(color: AppColors.muted),
                    ),
                  ],
                ),
              ),
              if (controller.sessions.isEmpty)
                const PageSection(
                  child: SectionCard(
                    child: EmptyState(
                      icon: Icons.support_agent,
                      title: 'No assistance sessions',
                      message:
                          'Sessions requested from this family appear here with '
                          'their server status.',
                    ),
                  ),
                )
              else
                ...controller.sessions.map(
                  (session) => PageSection(
                    child: _SessionCard(
                      session: session,
                      statusLabel: controller.statusLabel(session),
                      expiryLabel: controller.expiryLabel(session),
                      onOpen: () => _openSession(context, session),
                    ),
                  ),
                ),
            ],
          ),
        );
      }),
    );
  }

  Future<void> _startSession(BuildContext context, SessionKind kind) async {
    final created = await controller.requestSession(kind);
    if (!context.mounted || created == null) return;
    await Get.toNamed(
      AppRoutes.remoteSession,
      arguments: {'sessionId': created.id, 'role': 'parent'},
    );
    if (!context.mounted) return;
    await controller.load(refresh: true);
  }

  Future<void> _openSession(BuildContext context, RemoteSession session) async {
    await Get.toNamed(
      AppRoutes.remoteSession,
      arguments: {'sessionId': session.id, 'role': 'parent'},
    );
    if (!context.mounted) return;
    await controller.load(refresh: true);
  }
}

class _ChildConsentStatusCard extends StatelessWidget {
  const _ChildConsentStatusCard({required this.controller});

  final RemoteAssistanceController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final consents = controller.childConsents.value;
      final device = controller.targetDevice.value;
      final failure = controller.consentError.value;
      final audioLabel = consents.statusLabel(SessionKind.audio);
      final videoLabel = consents.statusLabel(SessionKind.video);
      return SectionCard(
        title: 'Child consent status',
        subtitle: 'Read-only: only the child phone can turn these on or off.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (failure != null) ...[
              InfoBanner(
                tone: BannerTone.warning,
                title: 'Consent state unavailable',
                message: failure.message,
              ),
              const SizedBox(height: 10),
            ],
            KeyValueRow(
              label: 'Audio assistance',
              value: audioLabel,
              valueColor: consents.audioConsented
                  ? AppColors.success
                  : AppColors.muted,
            ),
            KeyValueRow(
              label: 'Video assistance',
              value: videoLabel,
              valueColor: consents.videoConsented
                  ? AppColors.success
                  : AppColors.muted,
            ),
            KeyValueRow(
              label: 'OS permissions',
              value: _telemetryPermissionsSummary(device, controller),
            ),
            KeyValueRow(
              label: 'Telemetry updated',
              value: controller.telemetryFreshnessLabel,
            ),
            if (controller.telemetryWarningLabel != null) ...[
              const SizedBox(height: 10),
              InfoBanner(
                tone: BannerTone.warning,
                title: 'Telemetry status unverified',
                message: controller.telemetryWarningLabel!,
              ),
            ],
          ],
        ),
      );
    });
  }

  static String _telemetryPermissionsSummary(
    Device? device,
    RemoteAssistanceController controller,
  ) {
    if (device == null) return 'Unavailable';
    final stale = controller.hasStaleOrUnavailableTelemetry;
    String state(bool? value) {
      if (value == null) return 'Unavailable';
      if (value == false) return 'Denied';
      return stale ? 'Last reported On (stale)' : 'Granted';
    }

    return 'Mic: ${state(device.microphoneGranted)} · '
        'Cam: ${state(device.cameraGranted)} · '
        'Notif: ${state(device.notificationsGranted)}';
  }
}

class _SessionCard extends StatelessWidget {
  const _SessionCard({
    required this.session,
    required this.statusLabel,
    required this.expiryLabel,
    required this.onOpen,
  });

  final RemoteSession session;
  final String statusLabel;
  final String expiryLabel;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  session.kind == SessionKind.video
                      ? Icons.videocam_outlined
                      : Icons.mic_none_outlined,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    session.kind.label,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                StatusChip(
                  label: statusLabel,
                  tone: _tone(session, statusLabel),
                ),
              ],
            ),
            const SizedBox(height: 10),
            KeyValueRow(
              label: 'Device',
              value: session.deviceName ?? 'Unknown device',
            ),
            if (session.childDisplayName != null)
              KeyValueRow(label: 'Child', value: session.childDisplayName!),
            KeyValueRow(label: 'Media', value: session.mediaNote),
            KeyValueRow(
              label: 'Requested',
              value:
                  '${formatDateTime(session.requestedAt)} · ${relativeTime(session.requestedAt)}',
            ),
            if (session.status.isOpen && !session.isExpired)
              KeyValueRow(
                label: session.isParentControlled
                    ? 'Session duration'
                    : 'Expires',
                value: expiryLabel,
              ),
            const SizedBox(height: 6),
            const Text(
              'Tap to open the session screen',
              style: TextStyle(color: AppColors.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  static StatusTone _tone(RemoteSession session, String statusLabel) {
    if (statusLabel.endsWith('expired')) return StatusTone.warning;
    switch (session.status) {
      case RemoteSessionStatus.requested:
        return StatusTone.info;
      case RemoteSessionStatus.accepted:
        return StatusTone.info;
      case RemoteSessionStatus.active:
        // Server state only. A success tone would imply healthy live media,
        // which this screen cannot know.
        return StatusTone.info;
      case RemoteSessionStatus.declined:
      case RemoteSessionStatus.expired:
        return StatusTone.warning;
      case RemoteSessionStatus.ended:
        return StatusTone.neutral;
      case RemoteSessionStatus.failed:
        return StatusTone.danger;
    }
  }
}
