import 'package:flutter_test/flutter_test.dart';
import 'package:lumora/online/finder.dart';
import 'package:lumora/online/models.dart';

/// YouTube's usual audio copies of a song.
const _copies = <AudioOption>[
  (url: 'opus160', kbps: 152, opus: true, mp4: false), // 251
  (url: 'opus70', kbps: 70, opus: true, mp4: false), // 250
  (url: 'opus50', kbps: 52, opus: true, mp4: false), // 249
  (url: 'aac128', kbps: 129, opus: false, mp4: true), // 140
  (url: 'aac48', kbps: 48, opus: false, mp4: true), // 139
];

void main() {
  test('best picks the richest copy, Opus counting a little more', () {
    expect(pickAudio(_copies, StreamQuality.best)?.url, 'opus160');
    // AAC 129 against Opus 110: 110 × 1.25 wins.
    expect(pickAudio(const [(url: 'aac', kbps: 129, opus: false, mp4: true), (url: 'opus', kbps: 110, opus: true, mp4: false)], StreamQuality.best)?.url, 'opus');
  });

  test('balanced stays near 128 kbps', () {
    expect(pickAudio(_copies, StreamQuality.balanced)?.url, 'aac128');
    // Nothing in range: the closest to 128.
    expect(pickAudio(const [(url: 'a', kbps: 60, opus: true, mp4: false), (url: 'b', kbps: 250, opus: true, mp4: false)], StreamQuality.balanced)?.url, 'a');
  });

  test('data saver takes the smallest copy that still sounds like music', () {
    expect(pickAudio(_copies, StreamQuality.saver)?.url, 'aac48');
    expect(pickAudio(const [(url: 'tiny', kbps: 24, opus: true, mp4: false), (url: 'ok', kbps: 50, opus: true, mp4: false)], StreamQuality.saver)?.url, 'ok');
    expect(pickAudio(const [(url: 'tiny', kbps: 24, opus: true, mp4: false)], StreamQuality.saver)?.url, 'tiny');
  });

  test('beats come from the smallest AAC copy', () {
    expect(pickForBeats(_copies)?.url, 'aac48');
    expect(pickForBeats(const [(url: 'opus', kbps: 50, opus: true, mp4: false)]), isNull);
  });

  test('no copies, no choice', () {
    for (final q in StreamQuality.values) {
      expect(pickAudio(const [], q), isNull);
    }
  });

  test('a stored quality name reads back, anything else falls back', () {
    expect(StreamQuality.byName('saver', StreamQuality.best), StreamQuality.saver);
    expect(StreamQuality.byName('loud', StreamQuality.balanced), StreamQuality.balanced);
    expect(StreamQuality.byName(null, StreamQuality.best), StreamQuality.best);
  });
}
