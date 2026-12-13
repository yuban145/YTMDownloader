import 'package:flutter/services.dart';

const bridge = MethodChannel('io.github.yuban145.vault/media');

String? youtubeLink(String input) {
  final uri = Uri.tryParse(input.trim());
  if (uri == null || !['http', 'https'].contains(uri.scheme)) return null;
  if (!{
    'youtube.com',
    'music.youtube.com',
    'm.youtube.com',
    'www.youtube.com',
    'youtu.be',
  }.contains(uri.host)) {
    return null;
  }
  final params = uri.queryParameters;
  final list = params['list'] ?? '';
  if (uri.path == '/playlist' &&
      RegExp(r'^[a-zA-Z0-9_-]{2,100}$').hasMatch(list)) {
    return 'https://www.youtube.com/playlist?list=$list';
  }
  final parts = uri.pathSegments;
  final id = uri.host == 'youtu.be'
      ? parts.firstOrNull
      : parts.length == 2 && ['shorts', 'live'].contains(parts.first)
      ? parts.last
      : params['v'];
  return id != null && RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(id)
      ? 'https://www.youtube.com/watch?v=$id'
      : null;
}

class Track {
  final String id, title, artist;
  const Track(this.id, this.title, this.artist);
  factory Track.fromMap(Map entry) =>
      Track(entry['id'], entry['title'], entry['artist']);
}

enum Format { mp3, flac, mkv }

enum Stage { waiting, running, done, failed, cancelled }

// One sequence for queue entries and library requests, even in the same clock tick.
int _nextKey = DateTime.now().microsecondsSinceEpoch;
String nextRequestKey() => (_nextKey++).toString();

class Job {
  final Track track;
  final Format format;
  final String key;
  Stage stage = Stage.waiting;
  double? progress;
  String? uri;
  Job(this.track, this.format) : key = nextRequestKey();
}

String? cookieJar(String value) {
  if (value.isEmpty) return '';
  if (value.contains(RegExp(r'[\x00-\x1f]'))) return null;
  final pairs = <String, String>{};
  for (final field
      in value
          .replaceFirst(RegExp(r'^cookie:\s*', caseSensitive: false), '')
          .split(';')) {
    final split = field.indexOf('=');
    if (split < 1) continue;
    final name = field.substring(0, split).trim();
    final data = field.substring(split + 1).trim();
    if (RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(name) && data.isNotEmpty) {
      pairs[name] = data;
    }
  }
  if (!pairs.containsKey('__Secure-3PAPISID')) return null;
  return '# Netscape HTTP Cookie File\n${pairs.entries.map((e) => '.youtube.com\tTRUE\t/\tTRUE\t0\t${e.key}\t${e.value}\n').join()}';
}
