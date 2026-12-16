import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumora/online/models.dart';
import 'package:lumora/online/tools.dart';

void main() {
  group('yt-dlp errors read as plain words', () {
    test('a bot check asks to wait, without ids or command-line advice', () {
      final e = friendlyToolError(
        "B5KjwuD3hEg: Sign in to confirm you’re not a bot. This helps protect our community. Use --cookies-from-browser or --cookies for the authentication.",
      );
      expect(e.code, 'REFUSED');
      expect(e.message, contains('Wait a while'));
      expect(e.message, isNot(contains('--cookies')));
    });

    test('too many requests counts as the same refusal', () {
      expect(friendlyToolError('ERROR: [youtube] abcdefghijk: HTTP Error 429: Too Many Requests').code, 'REFUSED');
    });

    test('a removed or private video says so', () {
      expect(friendlyToolError('ERROR: [youtube] abcdefghijk: Video unavailable').message, contains('not on YouTube any more'));
      expect(friendlyToolError('ERROR: [youtube] abcdefghijk: Private video. Sign in if you have been granted access').code, 'REFUSED');
    });

    test('age and country limits are told apart', () {
      expect(friendlyToolError('Sign in to confirm your age. This video may be inappropriate for some users.').message, contains('adults'));
      expect(friendlyToolError('The uploader has not made this video available in your country').message, contains('your country'));
    });

    test('no internet stays OFFLINE, so playback waits for it', () {
      expect(
        friendlyToolError(
          'ERROR: [youtube] abcdefghijk: Unable to download webpage: <urlopen error [Errno 7] No address associated with hostname>',
        ).code,
        'OFFLINE',
      );
    });

    test('anything else keeps its words, without the ERROR and id prefix', () {
      final e = friendlyToolError('ERROR: [youtube] abcdefghijk: Requested format is not available');
      expect(e.message, 'Requested format is not available');
      expect(e.code, isNot('REFUSED'));
    });
  });

  group('Cancel', () {
    test('ends a running program at once, and the run reports CANCELLED', () async {
      final (program, args) = Platform.isWindows ? (r'C:\Windows\System32\PING.EXE', ['-n', '30', '127.0.0.1']) : ('/bin/sleep', ['30']);
      final c = Cancel();
      final watch = Stopwatch()..start();
      final running = run(program, args, const Duration(minutes: 1), cancel: c);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      c.stop();
      await expectLater(running, throwsA(isA<FriendlyError>().having((e) => e.code, 'code', 'CANCELLED')));
      expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
    });

    test('a run asked to stop before it starts never starts', () async {
      final c = Cancel()..stop();
      await expectLater(run('does-not-matter', [], const Duration(seconds: 5), cancel: c), throwsA(isA<FriendlyError>()));
    });

    test('check passes until stopped, then throws CANCELLED; stopping twice is harmless', () {
      final c = Cancel();
      expect(c.check, returnsNormally);
      c.stop();
      c.stop();
      expect(c.stopped, isTrue);
      expect(c.check, throwsA(isA<FriendlyError>().having((e) => e.code, 'code', 'CANCELLED')));
    });
  });
}
