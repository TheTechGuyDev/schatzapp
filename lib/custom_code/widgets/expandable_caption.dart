// Story caption: 3 lines with "... See more". Tapping See more shows the
// whole caption (scrollable if very long); tapping again folds it back.
// Give it a new key for each post so it starts folded again.
import 'package:flutter/material.dart';

import 'story_player.dart';

class ExpandableCaption extends StatefulWidget {
  const ExpandableCaption({
    super.key,
    required this.text,
    required this.style,
    this.textAlign = TextAlign.start,
    this.maxLines = 3,
    this.pauseStoryWhileOpen = false,
    this.moreColor,
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;
  final int maxLines;

  /// In the story viewer: keep the post paused while the caption is open.
  final bool pauseStoryWhileOpen;
  final Color? moreColor;

  @override
  State<ExpandableCaption> createState() => _ExpandableCaptionState();
}

class _ExpandableCaptionState extends State<ExpandableCaption> {
  bool _open = false;

  void _set(bool v) {
    setState(() => _open = v);
    if (widget.pauseStoryWhileOpen) StoryPlayer.hold.value = v;
  }

  @override
  void didUpdateWidget(covariant ExpandableCaption old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text && _open) _set(false);
  }

  @override
  void dispose() {
    if (_open && widget.pauseStoryWhileOpen) StoryPlayer.hold.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final more = widget.style.copyWith(
      fontWeight: FontWeight.w700,
      color: widget.moreColor ?? widget.style.color,
    );
    if (_open) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _set(false),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.45),
          child: SingleChildScrollView(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: widget.text, style: widget.style),
                TextSpan(text: '  See less', style: more),
              ]),
              textAlign: widget.textAlign,
            ),
          ),
        ),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final dir = Directionality.of(context);
      final scaler = MediaQuery.textScalerOf(context);
      final full = TextPainter(
        text: TextSpan(text: widget.text, style: widget.style),
        maxLines: widget.maxLines,
        textDirection: dir,
        textScaler: scaler,
      )..layout(maxWidth: box.maxWidth);
      if (!full.didExceedMaxLines) {
        return Text(widget.text,
            style: widget.style, textAlign: widget.textAlign);
      }
      // Find how much text fits in the lines with "... See more" at the end.
      final tail = TextSpan(text: '... See more', style: more);
      var lo = 0, hi = widget.text.length;
      while (lo < hi) {
        final mid = (lo + hi + 1) ~/ 2;
        final tp = TextPainter(
          text: TextSpan(children: [
            TextSpan(text: widget.text.substring(0, mid).trimRight(),
                style: widget.style),
            tail,
          ]),
          maxLines: widget.maxLines,
          textDirection: dir,
          textScaler: scaler,
        )..layout(maxWidth: box.maxWidth);
        if (tp.didExceedMaxLines) {
          hi = mid - 1;
        } else {
          lo = mid;
        }
      }
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _set(true),
        child: Text.rich(
          TextSpan(children: [
            TextSpan(
                text: widget.text.substring(0, lo).trimRight(),
                style: widget.style),
            tail,
          ]),
          maxLines: widget.maxLines,
          textAlign: widget.textAlign,
        ),
      );
    });
  }
}
