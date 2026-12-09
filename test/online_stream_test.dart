import 'package:flutter_test/flutter_test.dart';
import 'package:lumora/online/controller.dart';

void main() {
  test('stream address expiry', () {
    final now = DateTime.fromMillisecondsSinceEpoch(1800000000 * 1000);
    expect(streamIsFresh('https://x.googlevideo.com/videoplayback?expire=1800003600&id=1', now: now), true);
    expect(streamIsFresh('https://x.googlevideo.com/videoplayback?expire=1800000060&id=1', now: now), false); // under two minutes left
    expect(streamIsFresh('https://x.googlevideo.com/videoplayback?expire=1799990000', now: now), false);
    expect(streamIsFresh('https://example.com/song', now: now), true); // nothing says it expires
    expect(streamExpiry('not a url %%'), null);
  });
}
