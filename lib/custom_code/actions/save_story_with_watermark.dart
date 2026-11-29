// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ffmpeg_kit_flutter_new_min/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min/return_code.dart';

/// Saves a story to the phone's gallery with a SchatzApp watermark
/// (logo + "SchatzApp", bottom-right), like TikTok.
/// - image: watermark drawn on the photo
/// - text: the text story is rendered to an image, then watermarked
/// - video: watermark burned in with FFmpeg
/// Returns a short message for a SnackBar.
Future<String> saveStoryWithWatermark(
  String mediaUrl,
  String mediaType,
  String? text,
  String? backgroundColor,
) async {
  if (kIsWeb) return 'Saving is available in the SchatzApp mobile app.';
  try {
    if (!await Gal.hasAccess(toAlbum: true)) {
      if (!await Gal.requestAccess(toAlbum: true)) {
        return 'Allow photo access to save stories.';
      }
    }

    if (mediaType == 'video') {
      final src = await DefaultCacheManager().getSingleFile(mediaUrl);
      final out = await _watermarkVideo(src.path);
      await Gal.putVideo(out ?? src.path, album: 'SchatzApp');
      return 'Saved to your gallery';
    }

    ui.Image base;
    if (mediaType == 'text') {
      base = await _renderTextStory(text ?? '', backgroundColor);
    } else {
      final file = await DefaultCacheManager().getSingleFile(mediaUrl);
      base = await _decode(await file.readAsBytes());
    }
    final png = await _stampImage(base);
    await Gal.putImageBytes(png,
        album: 'SchatzApp',
        name: 'SchatzApp_${DateTime.now().millisecondsSinceEpoch}');
    return 'Saved to your gallery';
  } catch (e) {
    return 'Could not save this story. Try again.';
  }
}

Future<ui.Image> _decode(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  return (await codec.getNextFrame()).image;
}

/// Watermark pill: [logo] SchatzApp, white text on a soft dark pill.
Future<ui.Image> _watermark(double targetWidth) async {
  final logo = await _decode((await rootBundle
          .load('assets/images/schatzapp_watermark_logo.png'))
      .buffer
      .asUint8List());

  final h = (targetWidth * 0.26).clamp(40.0, 220.0);
  final pad = h * 0.18;
  final logoH = h - pad * 2;
  final logoW = logoH * logo.width / logo.height;

  final tp = TextPainter(
    text: TextSpan(
      text: 'SchatzApp',
      style: TextStyle(
        color: Colors.white,
        fontSize: logoH * 0.62,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
        shadows: const [
          Shadow(color: Color(0x66000000), blurRadius: 4),
        ],
      ),
    ),
    textDirection: ui.TextDirection.ltr,
  )..layout();

  final w = pad + logoW + pad * 0.7 + tp.width + pad * 1.2;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRRect(
    RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), Radius.circular(h / 2)),
    Paint()..color = const Color(0x59000000),
  );
  paintImage(
    canvas: c,
    rect: Rect.fromLTWH(pad, pad, logoW, logoH),
    image: logo,
    filterQuality: FilterQuality.high,
  );
  tp.paint(c, Offset(pad + logoW + pad * 0.7, (h - tp.height) / 2));
  return rec.endRecording().toImage(w.ceil(), h.ceil());
}

Future<Uint8List> _stampImage(ui.Image base) async {
  final wm = await _watermark(base.width * 0.42);
  final margin = base.width * 0.035;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawImage(base, Offset.zero, Paint());
  c.drawImage(
    wm,
    Offset(base.width - wm.width - margin, base.height - wm.height - margin),
    Paint()..filterQuality = FilterQuality.high,
  );
  final out = await rec.endRecording().toImage(base.width, base.height);
  final data = await out.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

List<Color> _gradient(String? raw) {
  final colors = <Color>[];
  for (final part in (raw ?? '').split(RegExp(r'[,| ]+'))) {
    final hex = part.replaceAll('#', '').replaceAll('0x', '').trim();
    if (hex.length == 6 || hex.length == 8) {
      final v = int.tryParse(hex.length == 6 ? 'FF$hex' : hex, radix: 16);
      if (v != null) colors.add(Color(v));
    }
  }
  if (colors.isEmpty) return const [Color(0xFF935CCC), Color(0xFF39D2C0)];
  if (colors.length == 1) return [colors.first, colors.first];
  return colors;
}

Future<ui.Image> _renderTextStory(String text, String? bg) async {
  const w = 1080.0, h = 1920.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(
    const Rect.fromLTWH(0, 0, w, h),
    Paint()
      ..shader = ui.Gradient.linear(
        Offset.zero,
        const Offset(w, h),
        _gradient(bg),
      ),
  );
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(
          color: Colors.white, fontSize: 64, fontWeight: FontWeight.w700),
    ),
    textAlign: TextAlign.center,
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: w - 160);
  tp.paint(c, Offset((w - tp.width) / 2, (h - tp.height) / 2));
  return rec.endRecording().toImage(w.toInt(), h.toInt());
}

/// Burns the watermark into the video (bottom-right, ~42% of width).
/// Returns the new file path, or null if FFmpeg failed (the original is
/// saved instead so the user still gets their video).
Future<String?> _watermarkVideo(String input) async {
  final dir = await getTemporaryDirectory();
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final wmPath = '${dir.path}/schatz_wm_$stamp.png';
  final outPath = '${dir.path}/SchatzApp_$stamp.mp4';

  // Watermark drawn at a fixed size; FFmpeg scales it to the video.
  final wm = await _watermark(900);
  final data = await wm.toByteData(format: ui.ImageByteFormat.png);
  await File(wmPath).writeAsBytes(data!.buffer.asUint8List(), flush: true);

  final cmd = [
    '-y',
    '-i', '"$input"',
    '-i', '"$wmPath"',
    '-filter_complex',
    '"[1:v][0:v]scale2ref=w=iw*0.42:h=ow/mdar[wm][base];'
        '[base][wm]overlay=W-w-W*0.035:H-h-W*0.035"',
    '-c:v', 'mpeg4', '-q:v', '3',
    '-c:a', 'copy',
    '"$outPath"',
  ].join(' ');

  final session = await FFmpegKit.execute(cmd);
  final rc = await session.getReturnCode();
  if (ReturnCode.isSuccess(rc) && await File(outPath).exists()) return outPath;
  return null;
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
