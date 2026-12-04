import 'package:flutter/widgets.dart';

/// Only used in the web build (see feed_web_video_web.dart).
const bool kFeedWebVideo = false;

class FeedWebVideo extends StatelessWidget {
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
  Widget build(BuildContext context) => const SizedBox.shrink();
}
