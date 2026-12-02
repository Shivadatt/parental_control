import 'package:flutter_test/flutter_test.dart';
import 'package:parent_control/data/models/remote_session.dart';

void main() {
  group('RemoteSession Package 4A lease and health model', () {
    test('effectiveServerLeaseDeadline picks minimum of parent and child deadlines', () {
      final t1 = DateTime.utc(2026, 12, 2, 12, 1, 0);
      final t2 = DateTime.utc(2026, 12, 2, 12, 0, 30);

      final childEarlier = RemoteSession.fromJson({
        'id': 's-1',
        'family_id': 'f-1',
        'device_id': 'd-1',
        'parent_user_id': 'p-1',
        'child_user_id': 'c-1',
        'kind': 'video',
        'status': 'active',
        'requested_at': '2026-12-02T12:00:00Z',
        'lease_expires_at': t1.toIso8601String(),
        'child_health_expires_at': t2.toIso8601String(),
      });
      expect(childEarlier.leaseExpiresAt, t1.toLocal());
      expect(childEarlier.childHealthExpiresAt, t2.toLocal());
      expect(childEarlier.effectiveServerLeaseDeadline, t2.toLocal());

      final parentEarlier = RemoteSession(
        id: 's-2',
        familyId: 'f-1',
        deviceId: 'd-1',
        parentUserId: 'p-1',
        childUserId: 'c-1',
        kind: SessionKind.audio,
        status: RemoteSessionStatus.active,
        requestedAt: DateTime.utc(2026, 12, 2, 12, 0, 0),
        leaseExpiresAt: t2,
        childHealthExpiresAt: t1,
      );
      expect(parentEarlier.effectiveServerLeaseDeadline, t2);
    });

    test('effectiveServerLeaseDeadline returns null when unpopulated without fabrication', () {
      final unpopulated = RemoteSession.fromJson({
        'id': 's-3',
        'family_id': 'f-1',
        'device_id': 'd-1',
        'parent_user_id': 'p-1',
        'child_user_id': 'c-1',
        'kind': 'audio',
        'status': 'active',
        'requested_at': '2026-12-02T12:00:00Z',
      });
      expect(unpopulated.leaseExpiresAt, isNull);
      expect(unpopulated.childHealthExpiresAt, isNull);
      expect(unpopulated.effectiveServerLeaseDeadline, isNull);
    });

    test('MediaDomainHealth isolates audio and video states', () {
      const health = MediaDomainHealth(
        audio: TrackHealthStatus.healthy,
        video: TrackHealthStatus.stale,
        firstVideoFrameRendered: false,
      );
      expect(health.statusFor(SessionKind.audio), TrackHealthStatus.healthy);
      expect(health.statusFor(SessionKind.video), TrackHealthStatus.stale);
      expect(TrackHealthStatus.stale.isStaleOrUnavailable, isTrue);
      expect(TrackHealthStatus.stale.isHealthy, isFalse);
      expect(TrackHealthStatus.unavailable.isStaleOrUnavailable, isTrue);
    });
  });
}
