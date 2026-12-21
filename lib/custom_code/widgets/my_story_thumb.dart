// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// "My Stories" picture on the Stories tab: the newest story I posted.
/// A text story shows "Aa" on its background colour; a photo or video
/// shows itself; with no story, my profile picture.
class MyStoryThumb extends StatelessWidget {
  const MyStoryThumb({
    super.key,
    this.width,
    this.height,
    required this.group,
  });

  final double? width;
  final double? height;
  final StoryGroupStruct group;

  static List<Color> _colors(String raw) {
    Color one(String h) {
      var v = h.trim().replaceAll('#', '');
      if (v.length == 6) v = 'FF$v';
      return Color(int.tryParse(v, radix: 16) ?? 0xFF673AB7);
    }

    if (raw.trim().isEmpty) return const [Color(0xFF673AB7), Color(0xFF673AB7)];
    final p = raw.split(',');
    return p.length >= 2 ? [one(p[0]), one(p[1])] : [one(p[0]), one(p[0])];
  }

  @override
  Widget build(BuildContext context) {
    final size = width ?? 60.0;
    final items = group.items;
    Widget child;
    if (items.isEmpty) {
      final a = group.avatarUrl;
      child = !isNoPhotoUrl(a)
          ? Image.network(a,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  Container(color: AppPalette.c(0xFFEFEBF2)))
          : Container(
              color: AppPalette.c(0xFFEFEBF2),
              child: Icon(Icons.person_outline, color: const Color(0xFF935CCC), size: size * 0.55),
            );
    } else {
      final last = items.last;
      if (last.mediaType == 'text') {
        final c = _colors(last.backgroundColor);
        child = Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: c,
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Text(
            'Aa',
            style: TextStyle(
              color: Colors.white,
              fontSize: size * 0.34,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      } else {
        child = StoryPreviewCard(width: size, height: size, item: last);
      }
    }
    return ClipOval(
      child: SizedBox(width: size, height: height ?? size, child: child),
    );
  }
}

/// Round profile picture, or a person icon when there is none (instead of
/// a stock photo).
class PersonAvatar extends StatelessWidget {
  const PersonAvatar({super.key, required this.url, this.size = 40});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final u = (url ?? '').trim();
    final icon = Container(
      color: AppPalette.c(0xFFEFEBF2),
      alignment: Alignment.center,
      child: Icon(Icons.person_outline, color: const Color(0xFF935CCC), size: size * 0.55),
    );
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: isNoPhotoUrl(u)
            ? icon
            : Image.network(u, fit: BoxFit.cover, errorBuilder: (_, __, ___) => icon),
      ),
    );
  }
}
