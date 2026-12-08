import 'package:flutter_test/flutter_test.dart';
import 'package:parent_control/core/widgets/widgets.dart';
import 'package:parent_control/data/models/device.dart';
import 'package:parent_control/features/devices/device_presentation.dart';

void main() {
  DevicePolicy buildPolicy(PolicyEnforcementStatus status) => DevicePolicy(
        id: 'pol-1',
        deviceId: 'dev-1',
        version: 1,
        payload: const PolicyPayload(dailyScreenTimeLimitMinutes: 105),
        createdAt: DateTime(2026, 12, 8),
        status: status,
        acknowledgedAt: status == PolicyEnforcementStatus.pending
            ? null
            : DateTime(2026, 12, 8),
      );

  test('BUG-002: policyStatusLabel separates acknowledgement from enforcement',
      () {
    expect(
      policyStatusLabel(
        PolicyEnforcementStatus.enforced,
        enforcementAvailable: false,
      ),
      'Acknowledged by device',
    );
    expect(
      policyStatusLabel(
        PolicyEnforcementStatus.enforced,
        enforcementAvailable: true,
      ),
      'Enforced on device',
    );
    expect(
      policyStatusLabel(
        PolicyEnforcementStatus.pending,
        enforcementAvailable: false,
      ),
      'Waiting for device',
    );
    expect(
      policyStatusLabel(
        PolicyEnforcementStatus.failed,
        enforcementAvailable: false,
      ),
      'Enforcement failed',
    );
    expect(
      policyStatusLabel(
        PolicyEnforcementStatus.unsupported,
        enforcementAvailable: false,
      ),
      'Advisory on this device',
    );
  });

  test('BUG-002: policyStatusTone avoids success green when enforcement inactive',
      () {
    expect(
      policyStatusTone(
        PolicyEnforcementStatus.enforced,
        enforcementAvailable: false,
      ),
      StatusTone.info,
    );
    expect(
      policyStatusTone(
        PolicyEnforcementStatus.enforced,
        enforcementAvailable: true,
      ),
      StatusTone.success,
    );
  });

  test('BUG-002: policySummary reflects enforcement availability consistently',
      () {
    final acknowledged = buildPolicy(PolicyEnforcementStatus.enforced);
    expect(
      policySummary(
        devicePolicyVersion: 1,
        policy: acknowledged,
        enforcementAvailable: false,
      ),
      'Policy v1 · Acknowledged by device',
    );
    expect(
      policySummary(
        devicePolicyVersion: 1,
        policy: acknowledged,
        enforcementAvailable: true,
      ),
      'Policy v1 · Enforced on device',
    );
  });
}
