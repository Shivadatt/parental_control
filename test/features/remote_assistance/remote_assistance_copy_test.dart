import 'package:flutter_test/flutter_test.dart';
import 'package:parent_control/data/models/remote_session.dart';
import 'package:parent_control/features/remote_assistance/remote_assistance_page.dart';

void main() {
  group('persistent-consent initiation copy', () {
    test('describes persistent consent and foreground OS/notification checks', () {
      for (final kind in SessionKind.values) {
        final message = requestDialogMessage(kind);
        expect(message, contains('persistent'));
        expect(message, contains('in the foreground'));
        expect(message, contains('visible service notification'));
      }
    });

    test('never claims the parent device opens its own camera or microphone', () {
      for (final kind in SessionKind.values) {
        final message = requestDialogMessage(kind);
        expect(
          message,
          contains("This phone's camera and microphone are never opened"),
        );
        expect(message, isNot(contains('The child must accept it')));
      }
    });

    test('distinguishes audio microphone access from video camera+mic access',
        () {
      expect(
        requestDialogMessage(SessionKind.audio),
        contains("the child's microphone opens"),
      );
      expect(
        requestDialogMessage(SessionKind.video),
        contains("the child's camera and microphone open"),
      );
    });

    test('names the 2-minute accepted-to-active timeout', () {
      expect(
        requestDialogMessage(SessionKind.audio),
        contains('time out in 2 minutes'),
      );
    });

    test('titles name the requested media', () {
      expect(requestDialogTitle(SessionKind.audio), contains('audio'));
      expect(requestDialogTitle(SessionKind.video), contains('video'));
    });
  });
}
