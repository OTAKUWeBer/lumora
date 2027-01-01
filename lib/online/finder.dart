/*
 * The quick way to find an online song's audio: YouTube's own answer, read inside the app
 * (youtube_explode_dart). No program to start, so it takes about a second even on a phone,
 * where yt-dlp first has to start a whole Python. yt-dlp stays as the backup: it keeps up
 * with YouTube's changes faster (see streamUrl in online.dart).
 */
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'models.dart';

/// One audio-only copy of a song.
typedef AudioOption = ({String url, double kbps, bool opus, bool mp4});

/// Which copy to play at [quality], or null when there is none.
AudioOption? pickAudio(List<AudioOption> options, StreamQuality quality) {
  if (options.isEmpty) return null;
  // Opus holds more of the music than AAC at the same rate.
  double worth(AudioOption o) => o.kbps * (o.opus ? 1.25 : 1);
  switch (quality) {
    case StreamQuality.best:
      return options.reduce((a, b) => worth(b) > worth(a) ? b : a);
    case StreamQuality.balanced:
      final near = options.where((o) => o.kbps >= 90 && o.kbps <= 145).toList();
      if (near.isNotEmpty) return near.reduce((a, b) => worth(b) > worth(a) ? b : a);
      return options.reduce((a, b) => (b.kbps - 128).abs() < (a.kbps - 128).abs() ? b : a);
    case StreamQuality.saver:
      // The smallest that still sounds like music, or else simply the smallest.
      final usable = options.where((o) => o.kbps >= 40).toList();
      final from = usable.isNotEmpty ? usable : options;
      return from.reduce((a, b) => b.kbps < a.kbps ? b : a);
  }
}

/// The smallest AAC copy, which every platform's decoder reads, for finding the beats.
AudioOption? pickForBeats(List<AudioOption> options) {
  final aac = options.where((o) => o.mp4).toList();
  if (aac.isEmpty) return null;
  return aac.reduce((a, b) => b.kbps < a.kbps ? b : a);
}

/// Kept for the app's lifetime: its connection to YouTube is reused from song to song.
YoutubeExplode? _yt;

/// The song's audio addresses (to play, and a small copy for the beats), or null when
/// YouTube gave this way nothing usable.
Future<({String play, String analyse})?> quickStreams(String videoId, StreamQuality quality) async {
  final yt = _yt ??= YoutubeExplode();
  final StreamManifest manifest;
  try {
    manifest = await yt.videos.streamsClient.getManifest(videoId).timeout(const Duration(seconds: 12));
  } catch (_) {
    // A stuck connection would hold up the next song too: start afresh next time.
    _yt = null;
    yt.close();
    rethrow;
  }
  final options = <AudioOption>[
    for (final a in manifest.audioOnly)
      // The song as released: no dubbed or described tracks in other languages.
      if (a.audioTrack == null || a.audioTrack!.audioIsDefault)
        (
          url: a.url.toString(),
          kbps: a.bitrate.kiloBitsPerSecond,
          opus: a.audioCodec.toLowerCase().contains('opus'),
          mp4: a.container == StreamContainer.mp4,
        ),
  ];
  final play = pickAudio(options, quality);
  if (play == null) return null;
  return (play: play.url, analyse: pickForBeats(options)?.url ?? '');
}
