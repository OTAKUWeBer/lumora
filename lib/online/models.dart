import 'dart:async';
import 'dart:io';

import '../core/paths.dart';

/// A song found online, before it is downloaded.
class OnlineTrack {
  const OnlineTrack({
    required this.url,
    required this.title,
    required this.artist,
    required this.album,
    required this.duration,
    required this.cover,
    required this.videoId,
  });

  /// Where the track was found: a Spotify or YouTube link.
  final String url;
  final String title;

  /// Artists, joined with ", ".
  final String artist;
  final String album;
  final double duration;

  /// Square cover image to embed, or '' to keep the video's thumbnail.
  final String cover;

  /// YouTube Music id, or '' for a Spotify track that is matched at download time.
  final String videoId;

  Map<String, Object> toJson() => {
    'url': url,
    'title': title,
    'artist': artist,
    'album': album,
    'duration': duration,
    'cover': cover,
    'videoId': videoId,
  };

  static OnlineTrack? fromJson(dynamic j) {
    if (j is! Map || j['url'] is! String || j['videoId'] is! String) return null;
    String text(String k) => j[k] is String ? j[k] as String : '';
    return OnlineTrack(
      url: text('url'),
      title: text('title'),
      artist: text('artist'),
      album: text('album'),
      duration: (j['duration'] as num?)?.toDouble() ?? 0,
      cover: text('cover'),
      videoId: text('videoId'),
    );
  }
}

class OnlineList {
  const OnlineList(this.name, this.tracks);
  final String name;
  final List<OnlineTrack> tracks;
}

/// How good an online song sounds, against how much data it takes.
enum StreamQuality {
  /// The best YouTube has (Opus around 130-160 kbps).
  best('Best', 'The best sound YouTube has. About 1.2 MB a minute.'),

  /// Close to 128 kbps.
  balanced('Balanced', 'Nearly as good, a little less data. About 1 MB a minute.'),

  /// The smallest copy (around 50 kbps): for mobile data.
  saver('Data saver', 'The smallest copy. Fine on a phone speaker. About 0.4 MB a minute.');

  const StreamQuality(this.label, this.about);
  final String label, about;

  static StreamQuality byName(String? name, StreamQuality fallback) => values.firstWhere((q) => q.name == name, orElse: () => fallback);
}

class Tools {
  const Tools({required this.ytDlp, required this.ffmpeg});
  final bool ytDlp;
  final bool ffmpeg;

  /// Phones have no ffmpeg: songs are saved there as the service sends them (.m4a).
  bool get ready => ytDlp && (ffmpeg || Platform.isAndroid);
}

/// An error whose message can be shown to the user as it is.
class FriendlyError implements Exception {
  const FriendlyError(this.message, {this.code = ''});
  final String message;

  /// 'MISSING' when a program was not found, 'TIMEOUT' when it took too long,
  /// 'OFFLINE' when the service could not be reached.
  final String code;

  @override
  String toString() => message;
}

String errorText(Object error) {
  if (error is FriendlyError) return error.message;
  if (error is TimeoutException) {
    return 'That took too long. Check the connection and try again.';
  }
  if (error is SocketException) {
    return 'Could not reach the service. Check the connection.';
  }
  return 'Something went wrong: $error';
}

/// yt-dlp and ffmpeg only exist for desktop systems.
final bool isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// Where the Online section exists: desktops run yt-dlp themselves, Android has it built in.
final bool onlineSupported = isDesktop || Platform.isAndroid;

Future<String> appDataDir() => dataDir();
Future<String> tempDir() async => Directory.systemTemp.path;
Future<bool> exists(String path) => FileSystemEntity.type(path).then((type) => type != FileSystemEntityType.notFound);
