import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';

Future<VideoPlayerController> draftVideoController(
    Uint8List bytes, String key) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/story_draft_${key.hashCode.abs()}.mp4');
  if (!await f.exists() || await f.length() != bytes.length) {
    await f.writeAsBytes(bytes, flush: true);
  }
  return VideoPlayerController.file(f);
}

void releaseDraftVideo(String key) {}
