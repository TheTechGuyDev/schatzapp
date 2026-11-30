import 'dart:js_interop';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';
import 'package:web/web.dart' as web;

final Map<String, String> _urls = {};

String _mimeFor(Uint8List b) {
  // iPhone videos are usually QuickTime (.mov): "ftypqt" at byte 4.
  if (b.length > 12 &&
      b[4] == 0x66 && b[5] == 0x74 && b[6] == 0x79 && b[7] == 0x70 &&
      b[8] == 0x71 && b[9] == 0x74) {
    return 'video/quicktime';
  }
  if (b.length > 4 && b[0] == 0x1A && b[1] == 0x45 && b[2] == 0xDF) {
    return 'video/webm';
  }
  return 'video/mp4';
}

Future<VideoPlayerController> draftVideoController(
    Uint8List bytes, String key) async {
  final url = _urls.putIfAbsent(key, () {
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: _mimeFor(bytes)),
    );
    return web.URL.createObjectURL(blob);
  });
  return VideoPlayerController.networkUrl(Uri.parse(url));
}

void releaseDraftVideo(String key) {
  final url = _urls.remove(key);
  if (url != null) web.URL.revokeObjectURL(url);
}
