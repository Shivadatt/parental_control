import 'package:flutter/material.dart';
import 'package:parent_control/core/widgets/widgets.dart';
import 'package:parent_control/data/models/device.dart';

/// Pure presentation helpers shared by the parent device screens. They never
/// invent a state: unknown values stay explicitly unknown.
String enforcementModeLabel(String? mode) {
  switch (mode) {
    case 'device_owner':
      return 'Fully managed (Device Owner)';
    case 'device_admin':
      return 'Device admin only';
    case 'none':
      return 'Not enforced';
    default:
      return 'Not reported';
  }
}

bool appSuspensionUnsupported(Device device) =>
    device.enforcementMode != 'device_owner';

String policyErrorLabel(String raw) {
  final normalized = raw.trim();
  switch (normalized) {
    case 'device_owner_required':
      return 'Device Owner setup is required to suspend or block apps on this phone.';
    case 'permission_denied':
      return 'Required Android permission was denied on the child device.';
    default:
      return normalized.replaceAll('_', ' ');
  }
}

String policyStatusLabel(
  PolicyEnforcementStatus status, {
  required bool enforcementAvailable,
}) {
  if (status == PolicyEnforcementStatus.enforced && !enforcementAvailable) {
    return 'Acknowledged by device';
  }
  if (status == PolicyEnforcementStatus.unsupported) {
    return 'Advisory on this device';
  }
  return status.label;
}

StatusTone policyStatusTone(
  PolicyEnforcementStatus status, {
  required bool enforcementAvailable,
}) {
  if (status == PolicyEnforcementStatus.enforced && !enforcementAvailable) {
    return StatusTone.info;
  }
  return policyTone(status);
}

String policySummary({
  required int? devicePolicyVersion,
  required DevicePolicy? policy,
  bool enforcementAvailable = true,
}) {
  final version = policy?.version ?? devicePolicyVersion;
  if (version == null || version <= 0) return 'No policy applied yet';
  if (policy == null) return 'Policy v$version · status not available';
  if (policy.status == PolicyEnforcementStatus.unsupported) {
    return 'Policy v$version · Advisory (Unmanaged)';
  }
  final label = policyStatusLabel(
    policy.status,
    enforcementAvailable: enforcementAvailable,
  );
  return 'Policy v$version · $label';
}

/// The presence chip every device screen shows, so a device cannot be
/// described one way on the dashboard and another way in the device list.
Widget presenceChip(Device device) => StatusChip(
      label: device.statusLabel,
      tone: presenceTone(device),
      icon: device.isSyncStalled ? Icons.sync_problem : null,
    );

/// Presence colour for every device screen, parent and child alike.
///
/// A device that is not enrolled or has stopped heartbeating is never tinted
/// as healthy, so a second screen cannot invent a friendlier tone for the same
/// row.
StatusTone presenceTone(Device device) {
  if (device.isRevoked) return StatusTone.danger;
  if (!device.isActive) return StatusTone.warning;
  switch (device.syncHealth) {
    case DeviceSyncHealth.healthy:
      return StatusTone.success;
    case DeviceSyncHealth.stalled:
    case DeviceSyncHealth.offline:
      return StatusTone.warning;
  }
}

StatusTone policyTone(PolicyEnforcementStatus status) {
  switch (status) {
    case PolicyEnforcementStatus.pending:
      return StatusTone.warning;
    case PolicyEnforcementStatus.enforced:
      return StatusTone.success;
    case PolicyEnforcementStatus.failed:
      return StatusTone.danger;
    case PolicyEnforcementStatus.unsupported:
      return StatusTone.info;
  }
}

/// Permission gaps meaningful for parental controls. Unknown values are not
/// reported as gaps, because the device may not have reported yet.
List<String> permissionGapsFor(Device device) {
  final gaps = <String>[];
  if (device.usageAccessGranted == false) gaps.add('Usage access');
  if (device.locationGranted == false) gaps.add('Location');
  if (device.backgroundLocationGranted == false) {
    gaps.add('Background location');
  }
  if (device.notificationsGranted == false) gaps.add('Notifications');
  return gaps;
}
