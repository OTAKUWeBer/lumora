import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lumora/core/energy.dart';
import 'package:lumora/features/lyrics/lrc.dart';
import 'package:lumora/theme/themes.dart';

void main() {
  group('LRC parser', () {
    test('parses timestamps, sorts and finds the active line', () {
      final l = parseLrc('''
[ti:Song]
[00:12.50]Second
[00:01.00]First
[01:02.345]Third
''');
      expect(l.synced, isTrue);
      expect(l.lines.map((x) => x.text), ['First', 'Second', 'Third']);
      expect(l.lines[2].start, const Duration(minutes: 1, seconds: 2, milliseconds: 345));
      expect(l.indexAt(Duration.zero), -1);
      expect(l.indexAt(const Duration(seconds: 13)), 1);
      expect(l.indexAt(const Duration(minutes: 5)), 2);
    });

    test('repeated timestamps on one line make several lines', () {
      final l = parseLrc('[00:10.00][00:40.00]Chorus');
      expect(l.lines.length, 2);
      expect(l.lines.every((x) => x.text == 'Chorus'), isTrue);
    });

    test('offset tag shifts every line', () {
      final l = parseLrc('[offset:500]\n[00:02.00]Hi');
      expect(l.lines.single.start, const Duration(milliseconds: 1500));
    });

    test('enhanced LRC keeps word timings', () {
      final l = parseLrc('[00:05.00]<00:05.00>Hello <00:05.60>world');
      expect(l.lines.single.text, 'Hello world');
      expect(l.lines.single.words.length, 2);
      expect(l.lines.single.words[1].start, const Duration(milliseconds: 5600));
    });

    test('plain text becomes unsynced lyrics', () {
      final l = parseLrc('Just words\nNo times');
      expect(l.synced, isFalse);
      expect(l.lines.length, 2);
    });
  });

  test('theme catalogue has unique ids and covers every family', () {
    final ids = lumoraThemes.map((t) => t.id).toSet();
    expect(ids.length, lumoraThemes.length);
    expect(lumoraThemes.map((t) => t.family).toSet().length, 5);
    expect(themeById('nope').id, 'lumora');
  });

  test('energy map finds kick drums at 120 bpm', () {
    const rate = 8000, secs = 8;
    final pcm = ByteData(rate * secs * 2);
    for (var n = 0; n < rate * secs; n++) {
      final t = n / rate;
      final sinceKick = t % .5; // 120 bpm
      final kick = math.exp(-sinceKick * 18) * math.sin(2 * math.pi * 60 * sinceKick);
      final hat = .05 * math.sin(2 * math.pi * 3000 * t);
      pcm.setInt16(n * 2, ((kick * .8 + hat) * 32767).round(), Endian.little);
    }
    final header = Uint8List.fromList([...'RIFF'.codeUnits, 0, 0, 0, 0, ...'WAVEdata'.codeUnits, 0, 0, 0, 0]);
    final map = energyFromWav(Uint8List.fromList([...header, ...pcm.buffer.asUint8List()]))!;
    expect(map.length, closeTo(secs * 1000 / energyFrameMs, 2));
    final beats = [for (var f = 0; f < map.length; f++) if (map[f] & 0x80 != 0) f * energyFrameMs];
    expect(beats.length, inInclusiveRange(14, 17)); // 16 kicks in 8 s
    for (final ms in beats.skip(1)) {
      expect(ms % 500, anyOf(lessThan(90), greaterThan(450)), reason: 'beat at $ms ms is off the kick');
    }
  });
}
