// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:google_fonts/google_fonts.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

class StoryPreviewCard extends StatefulWidget {
  const StoryPreviewCard({
    super.key,
    this.width,
    this.height,
    required this.item,
  });

  final double? width;
  final double? height;
  final StoryItemStruct item;

  @override
  State<StoryPreviewCard> createState() => _StoryPreviewCardState();
}

class _StoryPreviewCardState extends State<StoryPreviewCard> {
  TextStyle _fontStyle(int index,
      {required double size, required Color color}) {
    // 100+ means left-aligned (same font).
    switch (index % 100) {
      case 0:
        return GoogleFonts.roboto(
            fontSize: size, color: color, fontWeight: FontWeight.w600);
      case 1:
        return GoogleFonts.openSans(
            fontSize: size, color: color, fontWeight: FontWeight.w600);
      case 2:
        return GoogleFonts.lato(
            fontSize: size, color: color, fontWeight: FontWeight.w600);
      case 3:
        return GoogleFonts.montserrat(
            fontSize: size, color: color, fontWeight: FontWeight.w600);
      case 4:
        return GoogleFonts.poppins(
            fontSize: size, color: color, fontWeight: FontWeight.w300);
      case 5:
        return GoogleFonts.dancingScript(
            fontSize: size, color: color, fontWeight: FontWeight.w600);
      case 6:
        return GoogleFonts.greatVibes(fontSize: size, color: color);
      case 7:
        return GoogleFonts.pacifico(fontSize: size, color: color);
      case 8:
        return GoogleFonts.sacramento(fontSize: size, color: color);
      case 9:
        return GoogleFonts.satisfy(fontSize: size, color: color);
      default:
        return GoogleFonts.roboto(
            fontSize: size, color: color, fontWeight: FontWeight.w600);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget content;

    if (widget.item.mediaType == 'text') {
      content = Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: _parseGradientColors(widget.item.backgroundColor),
          ),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(16),
        child: Text(
          widget.item.caption,
          textAlign: TextAlign.center,
          style:
              _fontStyle(widget.item.fontIndex, size: 14, color: Colors.white),
        ),
      );
    } else if (widget.item.mediaType == 'video') {
      final url = widget.item.mediaUrl;
      final poster = _posterUrl(url);
      content = Stack(
        alignment: Alignment.center,
        fit: StackFit.expand,
        children: [
          Container(color: AppPalette.black87),
          if (poster.isNotEmpty)
            cachedNetworkImage(
              poster,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => _VideoFirstFrame(url: url),
            )
          else if (url.isNotEmpty)
            _VideoFirstFrame(url: url),
          const Center(
            child: Icon(Icons.play_circle_fill, color: Colors.white70, size: 40),
          ),
        ],
      );
    } else {
      content = widget.item.mediaUrl.isNotEmpty
          ? cachedNetworkImage(widget.item.mediaUrl, fit: BoxFit.cover)
          : Container(color: AppPalette.black26);
    }

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: content,
    );
  }

  // Picture saved beside phone-posted videos as "<name>_thumb.jpg".
  String _posterUrl(String url) {
    if (!url.contains('/status_media/')) return '';
    final dot = url.lastIndexOf('.');
    if (dot <= url.lastIndexOf('/')) return '';
    return '${url.substring(0, dot)}_thumb.jpg';
  }

  List<Color> _parseGradientColors(String? hex) {
    if (hex == null || hex.isEmpty) {
      return [Colors.deepPurple, Colors.deepPurple];
    }
    final parts = hex.split(',');
    Color parseOne(String h) {
      var value = h.trim().replaceAll('#', '');
      if (value.length == 6) value = 'FF$value';
      try {
        return Color(int.parse(value, radix: 16));
      } catch (_) {
        return Colors.deepPurple;
      }
    }

    if (parts.length >= 2) {
      return [parseOne(parts[0]), parseOne(parts[1])];
    }
    final single = parseOne(parts[0]);
    return [single, single];
  }
}


/// First frame of a video, for videos posted without a saved picture
/// (for example from the web).
class _VideoFirstFrame extends StatefulWidget {
  const _VideoFirstFrame({required this.url});
  final String url;

  @override
  State<_VideoFirstFrame> createState() => _VideoFirstFrameState();
}

class _VideoFirstFrameState extends State<_VideoFirstFrame> {
  VideoPlayerController? _c;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      // "#t=0.1" makes Safari draw a frame without playing.
      final c = VideoPlayerController.networkUrl(
          Uri.parse(kIsWeb ? '${widget.url}#t=0.1' : widget.url));
      _c = c;
      await c.initialize();
      await c.setVolume(0);
      await c.seekTo(const Duration(milliseconds: 100));
      if (mounted) setState(() => _ready = true);
    } catch (_) {}
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (!_ready || c == null) return const SizedBox.shrink();
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: c.value.size.width > 0 ? c.value.size.width : 1,
        height: c.value.size.height > 0 ? c.value.size.height : 1,
        child: VideoPlayer(c),
      ),
    );
  }
}
