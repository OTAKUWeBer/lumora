import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';

import 'package:path/path.dart' as p;

class LyricWord {
  const LyricWord(this.start, this.text);
  final Duration start;
  final String text;
}

class LyricLine {
  const LyricLine(this.start, this.text, [this.words = const []]);
  final Duration start;
  final String text;

  /// Word timings from enhanced LRC (`<mm:ss.xx>word`), empty otherwise.
  final List<LyricWord> words;
}

class Lyrics {
  const Lyrics(this.lines, {this.synced = true});
  final List<LyricLine> lines;
  final bool synced;

  /// Index of the line playing at [pos], or -1 before the first line.
  int indexAt(Duration pos) {
    var lo = 0, hi = lines.length - 1, ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (lines[mid].start <= pos) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans;
  }
}

final _time = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final _word = RegExp(r'<(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?>');
final _offset = RegExp(r'^\[offset:\s*([+-]?\d+)\s*\]', caseSensitive: false);

Duration _dur(String m, String s, String? frac) {
  var ms = 0;
  if (frac != null) ms = int.parse(frac.padRight(3, '0').substring(0, 3));
  return Duration(minutes: int.parse(m), seconds: int.parse(s), milliseconds: ms);
}

/// Parses LRC and enhanced LRC. Plain text without timestamps becomes unsynced lyrics.
Lyrics parseLrc(String src) {
  var offset = Duration.zero;
  final out = <LyricLine>[];
  final plain = <String>[];
  for (final raw in src.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final off = _offset.firstMatch(line);
    if (off != null) {
      offset = Duration(milliseconds: (int.tryParse(off.group(1)!) ?? 0).clamp(-600000, 600000));
      continue;
    }
    final stamps = _time.allMatches(line).toList();
    if (stamps.isEmpty) {
      if (!line.startsWith('[')) plain.add(line);
      continue;
    }
    var body = line.substring(stamps.last.end).trim();
    final words = <LyricWord>[];
    final wm = _word.allMatches(body).toList();
    if (wm.isNotEmpty) {
      for (var i = 0; i < wm.length; i++) {
        final end = i + 1 < wm.length ? wm[i + 1].start : body.length;
        final w = body.substring(wm[i].end, end);
        if (w.trim().isNotEmpty) words.add(LyricWord(_dur(wm[i].group(1)!, wm[i].group(2)!, wm[i].group(3)) - offset, w));
      }
      body = body.replaceAll(_word, '').replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    for (final s in stamps) {
      out.add(LyricLine(_dur(s.group(1)!, s.group(2)!, s.group(3)) - offset, body, words));
    }
  }
  if (out.isEmpty) return Lyrics([for (final l in plain) LyricLine(Duration.zero, l)], synced: false);
  out.sort((a, b) => a.start.compareTo(b.start));
  return Lyrics(out);
}

/// Lyrics for a song: a sidecar `song.lrc` / `song.txt` next to it first,
/// then lyrics embedded in the file's tags.
Future<Lyrics?> loadLyrics(String trackPath) async {
  final side = await loadSidecarLyrics(trackPath);
  if (side != null) return side;
  try {
    final text = await Isolate.run(() => readMetadata(File(trackPath), getImage: false).lyrics);
    if (text == null || text.trim().isEmpty) return null;
    final l = parseLrc(text);
    return l.lines.isEmpty ? null : l;
  } catch (_) {
    return null;
  }
}

/// Looks for `song.lrc` next to `song.flac` (also `.txt`), in any letter case, then in
/// a `lyrics/` folder beside the song (the layout many lyric downloaders use).
Future<Lyrics?> loadSidecarLyrics(String trackPath) async {
  final dir = p.dirname(trackPath), name = p.basenameWithoutExtension(trackPath);
  for (final f in [
    for (final sub in const ['', 'lyrics', 'Lyrics', 'LRC', 'lrc'])
      for (final ext in const ['.lrc', '.LRC', '.Lrc', '.txt', '.TXT']) File(p.join(dir, sub, '$name$ext')),
  ]) {
    try {
      if (!await f.exists()) continue;
      if (await f.length() > 2 * 1024 * 1024) continue; // not a lyrics file
      final l = parseLrc(decodeText(await f.readAsBytes()));
      if (l.lines.isNotEmpty) return l;
    } catch (_) {
      continue; // unreadable: try the next candidate
    }
  }
  return null;
}

/// Text files come in every encoding. Honour a BOM, try UTF-8, then fall back to
/// Latin-1 (never throws, so an odd file still shows its lyrics instead of nothing).
String decodeText(List<int> b) {
  if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) return utf8.decode(b.sublist(3), allowMalformed: true);
  if (b.length >= 2 && ((b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF))) {
    final le = b[0] == 0xFF;
    final units = <int>[for (var i = 2; i + 1 < b.length; i += 2) le ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1]];
    return String.fromCharCodes(units);
  }
  try {
    return utf8.decode(b);
  } on FormatException {
    return latin1.decode(b);
  }
}
