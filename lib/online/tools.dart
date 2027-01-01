/*
 * yt-dlp and ffmpeg: found on the PATH, or installed by the app into its own folder.
 * They run on Windows, macOS and Linux; phones and tablets cannot run them.
 */
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'models.dart';

enum ToolName { ytDlp, ffmpeg }

extension on ToolName {
  String get command => this == ToolName.ytDlp ? 'yt-dlp' : 'ffmpeg';
}

const _unsupported = 'yt-dlp and ffmpeg run on Windows, macOS and Linux, so this is not available on this device.';

/// Stops a long job from outside: [stop] ends the program running for it at once, and the
/// job calls [check] between its steps.
class Cancel {
  bool _stopped = false;
  void Function()? _end;

  bool get stopped => _stopped;

  void stop() {
    if (_stopped) return;
    _stopped = true;
    _end?.call();
  }

  /// Throws when stopped.
  void check() {
    if (_stopped) throw const FriendlyError('Cancelled.', code: 'CANCELLED');
  }
}

/// Runs a program without a shell, so nothing in the arguments is interpreted. Fails with its last line.
Future<String> run(String program, List<String> args, Duration timeout, {void Function(IOSink stdin)? feed, Cancel? cancel}) async {
  cancel?.check();
  final process = await Process.start(program, args, runInShell: false);
  final out = StringBuffer();
  final err = StringBuffer();
  final outDone = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(out.write).asFuture<void>();
  final errDone = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(err.write).asFuture<void>();
  if (feed != null) feed(process.stdin);
  void end() {
    // The program may have started others underneath it: on Windows the whole tree has to be ended.
    if (Platform.isWindows) {
      Process.run(p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'System32', 'taskkill.exe'), ['/pid', '${process.pid}', '/T', '/F']);
    } else {
      process.kill();
    }
  }

  var timedOut = false;
  final timer = Timer(timeout, () {
    timedOut = true;
    end();
  });
  cancel?._end = end;
  if (cancel?.stopped ?? false) end(); // stopped while it was starting
  final code = await process.exitCode;
  cancel?._end = null;
  timer.cancel();
  await Future.wait([outDone, errDone]).catchError((_) => <void>[]);
  cancel?.check();
  if (timedOut) {
    throw const FriendlyError('That took too long and was stopped. Check the connection and try again.', code: 'TIMEOUT');
  }
  if (code != 0) {
    final lines = '$out\n$err'.split(RegExp(r'\r?\n')).map((line) => line.trim()).where((line) => line.isNotEmpty).toList();
    final last = lines.isEmpty ? '$program failed ($code).' : lines.last;
    throw _toolError(last.length > 200 ? last.substring(0, 200) : last);
  }
  return out.toString();
}

bool _isMissing(Object error) =>
    error is ProcessException && (error.errorCode == 2 || error.errorCode == 0 && error.message.contains('No such file'));

Future<String> _toolsDir() async => p.join(await appDataDir(), 'tools');
String _exe(String name) => Platform.isWindows ? '$name.exe' : name;

/// Where the app keeps its own copy of a tool.
Future<String> ownCopy(ToolName name) async => p.join(await _toolsDir(), _exe(name.command));

/// Where a tool can be run from, as a full path: on the PATH, or the app's own copy.
final _found = <ToolName, String>{};

/// A program on the PATH, as a full path. Run by bare name, Windows would look in the
/// current folder first, where anything could be waiting (a Downloads folder, say).
String? _onPath(String command) {
  for (final dir in (Platform.environment['PATH'] ?? '').split(Platform.isWindows ? ';' : ':')) {
    final d = dir.trim().replaceAll('"', '');
    if (d.isEmpty || !p.isAbsolute(d)) continue;
    final f = p.join(d, _exe(command));
    if (File(f).existsSync()) return f;
  }
  return null;
}

Future<String?> toolPath(ToolName name) async {
  if (Platform.isAndroid) return name == ToolName.ytDlp && await _phoneOn() ? 'built in' : null;
  if (!isDesktop) return null;
  final known = _found[name];
  if (known != null) return known;
  final found = await _lookUp(name);
  if (found != null) _found[name] = found;
  return found;
}

Future<String?> _lookUp(ToolName name) async {
  final onPath = _onPath(name.command);
  if (onPath != null) {
    try {
      final r = await Process.run(onPath, [name == ToolName.ffmpeg ? '-version' : '--version']).timeout(const Duration(seconds: 15));
      if (r.exitCode == 0) return onPath;
    } catch (_) {
      // There, but won't run: use the app's own copy.
    }
  }
  final own = await ownCopy(name);
  if (await exists(own)) return own;
  return null;
}

/// Runs yt-dlp or ffmpeg from wherever it is found.
Future<String> tool(ToolName name, List<String> args, Duration timeout, {void Function(IOSink stdin)? feed, Cancel? cancel}) async {
  if (Platform.isAndroid && name == ToolName.ytDlp) return _phoneRun(args, timeout, cancel);
  if (!isDesktop) throw const FriendlyError(_unsupported, code: 'UNSUPPORTED');
  final program = await toolPath(name);
  if (program == null) {
    throw FriendlyError('${name.command} was not found.', code: 'MISSING');
  }
  var full = args;
  if (name == ToolName.ytDlp) {
    // Point yt-dlp at the very ffmpeg found here, not whatever its own search turns up.
    final ffmpeg = await toolPath(ToolName.ffmpeg);
    if (ffmpeg != null) {
      full = ['--ffmpeg-location', p.dirname(ffmpeg), ...full];
    }
    // Config files in the user's folders could add options (an --exec, say): use only what is passed here.
    full = ['--ignore-config', ...full];
  }
  try {
    return await run(program, full, timeout, feed: feed, cancel: cancel);
  } on ProcessException catch (error) {
    if (_isMissing(error)) {
      throw FriendlyError('${name.command} was not found.', code: 'MISSING');
    }
    rethrow;
  }
}

/// Whether yt-dlp or ffmpeg can be run here.
Future<bool> hasTool(ToolName name) async => await toolPath(name) != null;

Future<Tools> checkTools() async {
  final found = await Future.wait([hasTool(ToolName.ytDlp), hasTool(ToolName.ffmpeg)]);
  return Tools(ytDlp: found[0], ffmpeg: found[1]);
}

const _ytDlpRelease = 'https://github.com/yt-dlp/yt-dlp/releases/latest/download';
const _ffmpegRelease = 'https://github.com/yt-dlp/FFmpeg-Builds/releases/download/latest';

/// The official builds for this system: yt-dlp's own, and the ffmpeg builds the yt-dlp project publishes.
({String ytDlp, String? ffmpeg})? _builds() {
  final arm = Platform.version.contains('arm64') || Platform.version.contains('aarch64');
  if (Platform.isWindows) {
    return (ytDlp: 'yt-dlp.exe', ffmpeg: 'ffmpeg-master-latest-win64-gpl.zip');
  }
  if (Platform.isLinux) {
    return arm
        ? (ytDlp: 'yt-dlp_linux_aarch64', ffmpeg: 'ffmpeg-master-latest-linuxarm64-gpl.tar.xz')
        : (ytDlp: 'yt-dlp_linux', ffmpeg: 'ffmpeg-master-latest-linux64-gpl.tar.xz');
  }
  // No ffmpeg build is published for macOS there: it has to come from the system (for example Homebrew).
  if (Platform.isMacOS) return (ytDlp: 'yt-dlp_macos', ffmpeg: null);
  return null;
}

/// Downloads a release file, checks it against the release's published SHA-256 list, and resolves to its path.
Future<String> _download(String release, String file, String sums, String folder, void Function(String) report) async {
  final client = http.Client();
  try {
    final listed = await client.get(Uri.parse('$release/$sums')).timeout(const Duration(seconds: 30));
    if (listed.statusCode != 200) {
      throw FriendlyError('Could not read the checksums for $file.');
    }
    String? wanted;
    for (final line in listed.body.split(RegExp(r'\r?\n'))) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length >= 2 && parts[1].replaceFirst(RegExp(r'^\*'), '') == file) {
        wanted = parts[0].toLowerCase();
        break;
      }
    }
    if (wanted == null) {
      throw FriendlyError("$file is not in its release's checksum list.");
    }

    final response = await client.send(http.Request('GET', Uri.parse('$release/$file'))).timeout(const Duration(seconds: 60));
    if (response.statusCode != 200) {
      throw FriendlyError('Could not download $file (${response.statusCode}).');
    }
    final total = response.contentLength ?? 0;
    int megabytes(int bytes) => (bytes / 1048576).round();
    final target = p.join(folder, file);
    final out = File(target).openWrite();
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    var done = 0;
    var shown = -1;
    try {
      await for (final chunk in response.stream.timeout(const Duration(seconds: 60))) {
        hash.add(chunk);
        out.add(chunk);
        done += chunk.length;
        if (megabytes(done) != shown) {
          shown = megabytes(done);
          report('Downloading $file: $shown${total > 0 ? ' of ${megabytes(total)}' : ''} MB');
        }
      }
    } finally {
      await out.close();
    }
    hash.close();
    if (digest.value.toString() != wanted) {
      await File(target).delete().catchError((_) => File(target));
      throw FriendlyError('$file did not match its published checksum, so it was not installed.');
    }
    return target;
  } on TimeoutException {
    throw const FriendlyError('That took too long and was stopped. Check the connection and try again.', code: 'TIMEOUT');
  } on SocketException {
    throw const FriendlyError('Could not reach the service. Check the connection.');
  } finally {
    client.close();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

Future<String?> _findFile(Directory folder, String name) async {
  await for (final entry in folder.list(recursive: true, followLinks: false)) {
    if (entry is File && p.basename(entry.path) == name) return entry.path;
  }
  return null;
}

Future<void>? _installing;

/// Puts yt-dlp and ffmpeg into the app's own folder when they are not already on this computer.
/// With [update], also replaces the app's own yt-dlp with the newest release.
Future<void> installTools(void Function(String) report, {bool update = false}) {
  return _installing ??= () async {
    try {
      if (Platform.isAndroid) return await _phoneSetUp(report, update: update);
      if (!isDesktop) {
        throw const FriendlyError(_unsupported, code: 'UNSUPPORTED');
      }
      _found.clear();
      final builds = _builds();
      if (builds == null) {
        throw const FriendlyError(
          'There are no ready-made yt-dlp and ffmpeg builds for this system. Install them yourself and put them on the PATH.',
        );
      }
      await Directory(await _toolsDir()).create(recursive: true);
      final temp = await Directory(await tempDir()).createTemp('lumora-tools-');
      try {
        final ownYtDlp = await ownCopy(ToolName.ytDlp);
        if (!await hasTool(ToolName.ytDlp) || (update && await exists(ownYtDlp))) {
          final file = await _download(_ytDlpRelease, builds.ytDlp, 'SHA2-256SUMS', temp.path, report);
          await File(file).copy(ownYtDlp);
          if (!Platform.isWindows) {
            await Process.run('chmod', ['755', ownYtDlp]);
          }
        }
        if (!await hasTool(ToolName.ffmpeg)) {
          if (builds.ffmpeg == null) {
            throw const FriendlyError('yt-dlp is installed. ffmpeg has no ready-made build for macOS here: install it with "brew install ffmpeg".');
          }
          final archive = await _download(_ffmpegRelease, builds.ffmpeg!, 'checksums.sha256', temp.path, report);
          report('Unpacking ffmpeg…');
          // Windows ships a tar that reads zip files; a tar found on the PATH might not.
          final tar = Platform.isWindows ? p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'System32', 'tar.exe') : 'tar';
          final unpacked = await Directory(p.join(temp.path, 'ffmpeg')).create();
          await run(tar, ['-xf', archive, '-C', unpacked.path], const Duration(minutes: 5));
          final found = await _findFile(unpacked, _exe('ffmpeg'));
          if (found == null) {
            throw const FriendlyError('The ffmpeg download did not contain ffmpeg.');
          }
          final own = await ownCopy(ToolName.ffmpeg);
          await File(found).copy(own);
          if (!Platform.isWindows) await Process.run('chmod', ['755', own]);
        }
        report('');
      } finally {
        await temp.delete(recursive: true).catchError((_) => temp);
      }
    } finally {
      _found.clear();
      _installing = null;
    }
  }();
}

// ---------- Android: yt-dlp runs inside the app (see OnlineEngine.kt) ----------

const _phone = MethodChannel('lumora/online');
int _phoneRuns = 0;

/// Online mode on a phone is off until the user turns it on; this file remembers that.
Future<File> _phoneMarker() async => File(p.join(await _toolsDir(), 'online_on'));
Future<bool> _phoneOn() async => (await _phoneMarker()).exists();

/// Whether the phone is on mobile data (or any connection Android calls metered). Always
/// false on a computer.
Future<bool> onMeteredNetwork() async {
  if (!Platform.isAndroid) return false;
  try {
    return await _phone.invokeMethod<bool>('metered').timeout(const Duration(seconds: 2)) ?? false;
  } catch (_) {
    return false;
  }
}

Future<void> _phoneSetUp(void Function(String) report, {bool update = false}) async {
  try {
    report('Unpacking the online engine…');
    await _phone.invokeMethod<String>('init').timeout(const Duration(minutes: 3));
    report('Getting the latest yt-dlp…');
    try {
      await _phone.invokeMethod<String>('update').timeout(const Duration(minutes: 3));
    } catch (_) {
      // The copy that ships with the app still works; a manual update is the only one that must succeed.
      if (update) rethrow;
    }
    final marker = await _phoneMarker();
    await marker.parent.create(recursive: true);
    await marker.writeAsString('on');
  } on PlatformException catch (e) {
    throw FriendlyError(_phoneError(e, 'Online mode could not be set up.'));
  }
}

Future<String> _phoneRun(List<String> args, Duration timeout, [Cancel? cancel]) async {
  cancel?.check();
  final id = 'run${++_phoneRuns}';
  cancel?._end = () => _phone.invokeMethod('kill', {'id': id}).catchError((_) => null);
  try {
    // Python starts slowly on a phone: allow twice the desktop time.
    final out = await _phone
        .invokeMethod<String>('run', {
          'args': ['--ignore-config', ...args],
          'id': id,
        })
        .timeout(timeout * 2);
    cancel?.check();
    return out ?? '';
  } on TimeoutException {
    await _phone.invokeMethod('kill', {'id': id}).catchError((_) => null);
    rethrow;
  } on PlatformException catch (e) {
    cancel?.check(); // ended on purpose, not a failure
    throw _toolError(_phoneError(e, 'yt-dlp could not do that.'));
  } finally {
    cancel?._end = null;
  }
}

final _offline = RegExp(
  r'getaddrinfo|resolve|name resolution|No address associated|Network is unreachable|urlopen error|Connection (refused|reset)|timed out',
  caseSensitive: false,
);

FriendlyError _toolError(String text) => friendlyToolError(text);

/// YouTube turning a request away, in words a person can act on.
final _refusals = [
  (
    RegExp(r'not a bot|Too Many Requests|HTTP Error 429', caseSensitive: false),
    'YouTube is turning away requests from this network for now. Wait a while, then try again.',
  ),
  (
    RegExp(r'confirm your age|age.restricted|inappropriate for some users', caseSensitive: false),
    'YouTube only plays this one for signed-in adults. Try another result.',
  ),
  (
    RegExp(r'available in your country|geo.?restrict|blocked it in your country', caseSensitive: false),
    'This song is not available in your country. Try another result.',
  ),
  (
    RegExp(r'Private video|Video unavailable|has been removed|no longer available|account .* terminated', caseSensitive: false),
    'This song is not on YouTube any more. Try another result.',
  ),
];

/// yt-dlp's last error line as a message: YouTube's usual refusals in plain words, marked
/// 'OFFLINE' when the internet could not be reached, anything else in yt-dlp's own words
/// without its `ERROR: [youtube] <id>:` prefix.
FriendlyError friendlyToolError(String text) {
  for (final (pattern, message) in _refusals) {
    if (pattern.hasMatch(text)) return FriendlyError(message, code: 'REFUSED');
  }
  if (_offline.hasMatch(text)) return const FriendlyError('Could not reach the service. Check the connection.', code: 'OFFLINE');
  final plain = text.replaceFirst(RegExp(r'^ERROR:\s*(\[[^\]]+\]\s*)?'), '').replaceFirst(RegExp(r'^[\w-]{11}:\s*'), '');
  return FriendlyError(plain.isEmpty ? text : plain);
}

/// The last "ERROR:" line yt-dlp printed, or a plain fallback.
String _phoneError(PlatformException e, String fallback) {
  final lines = (e.message ?? '').split(RegExp(r'\r?\n')).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  final error = lines.lastWhere((l) => l.startsWith('ERROR:'), orElse: () => lines.isEmpty ? '' : lines.last);
  if (error.isEmpty) return fallback;
  final text = error.replaceFirst(RegExp(r'^ERROR:\s*(\[[^\]]+\]\s*)?'), '');
  return text.length > 200 ? '${text.substring(0, 200)}…' : text;
}
