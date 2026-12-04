import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Web build: the browser's own <video> element.
const bool kFeedWebVideo = true;

/// A plain browser video for the For You feed on the web. It shows the
/// first frame straight away (no black box) and starts playing by itself
/// (browsers, Safari on iPhone included, allow this while muted). Sound
/// turns on when the user taps the speaker.
class FeedWebVideo extends StatefulWidget {
  const FeedWebVideo({
    super.key,
    required this.url,
    required this.playing,
    required this.muted,
  });

  final String url;
  final bool playing;
  final bool muted;

  @override
  State<FeedWebVideo> createState() => _FeedWebVideoState();
}

class _FeedWebVideoState extends State<FeedWebVideo> {
  web.HTMLVideoElement? _el;

  String get _src {
    // "#t=0.1" makes Safari show the first frame as the preview.
    final u = widget.url;
    return u.contains('#') ? u : '$u#t=0.1';
  }

  void _setUp(Object element) {
    final v = element as web.HTMLVideoElement;
    _el = v;
    v
      ..muted = true
      ..defaultMuted = true
      ..autoplay = false
      ..loop = true
      ..playsInline = true
      ..controls = false
      ..preload = 'auto'
      ..src = _src;
    v.setAttribute('playsinline', '');
    v.setAttribute('webkit-playsinline', '');
    v.setAttribute('muted', '');
    v.style
      ..width = '100%'
      ..height = '100%'
      ..objectFit = 'cover'
      ..backgroundColor = 'black'
      ..pointerEvents = 'none';
    v.load();
    _apply();
  }

  void _apply() {
    final v = _el;
    if (v == null) return;
    if (widget.playing) {
      v.muted = widget.muted;
      v.play().toDart.catchError((Object _) {
        // Sound not allowed yet: play muted instead.
        v.muted = true;
        return v.play().toDart.catchError((Object _) => null);
      });
    } else {
      v.pause();
      v.muted = true;
    }
  }

  @override
  void didUpdateWidget(covariant FeedWebVideo old) {
    super.didUpdateWidget(old);
    final v = _el;
    if (v != null && old.url != widget.url) {
      v.src = _src;
      v.load();
    }
    if (old.playing != widget.playing || old.muted != widget.muted) _apply();
  }

  @override
  void dispose() {
    final v = _el;
    if (v != null) {
      v.pause();
      v.removeAttribute('src');
      v.load();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return HtmlElementView.fromTagName(
      key: ValueKey(widget.url),
      tagName: 'video',
      onElementCreated: _setUp,
    );
  }
}
