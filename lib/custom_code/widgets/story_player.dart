// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'dart:ui' as ui;
import 'package:video_player/video_player.dart';
import 'package:just_audio/just_audio.dart';
import 'package:google_fonts/google_fonts.dart';
import '/custom_code/actions/index.dart';

class StoryPlayer extends StatefulWidget {
  const StoryPlayer({
    Key? key,
    this.width,
    this.height,
    required this.items,
    required this.viewerId,
    required this.onFinishedGroup,
    required this.onExitToPrevious,
    this.startIndex = 0,
    this.isOwnStory = false,
    this.onIndexChanged,
  }) : super(key: key);

  final double? width;
  final double? height;
  final List<StoryItemStruct> items;
  final String viewerId;
  final Future Function() onFinishedGroup;
  final Future Function() onExitToPrevious;
  final int startIndex;
  final bool isOwnStory;
  final Future Function(int index)? onIndexChanged;

  /// Set to true by the page while the user writes a comment or has the
  /// ⋮ menu open: the story pauses on the current post until it is false.
  static final ValueNotifier<bool> hold = ValueNotifier<bool>(false);

  /// True while the user presses and holds the story: the page hides the
  /// name, avatar, time and caption until the finger is lifted.
  static final ValueNotifier<bool> chromeHidden = ValueNotifier<bool>(false);

  @override
  State<StoryPlayer> createState() => _StoryPlayerState();
}

class _StoryPlayerState extends State<StoryPlayer>
    with SingleTickerProviderStateMixin {
  late int _index;
  late AnimationController _controller;
  VideoPlayerController? _videoController;
  AudioPlayer? _audioController;
  bool _paused = false;
  bool _videoFailed = false;
  bool _fingerDown = false;
  bool _ready = false;
  StoryVideoEdit _edit = StoryVideoEdit();
  DateTime? _downAt;
  Offset? _downPos;
  Timer? _holdTimer;

  void _endHold() {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (StoryPlayer.chromeHidden.value) StoryPlayer.chromeHidden.value = false;
  }

  static const _imageDuration = Duration(seconds: 5);
  static const _voiceFallbackDuration = Duration(seconds: 5);
  static const _maxVideoDuration = Duration(minutes: 3);

  StoryItemStruct get _current => widget.items[_index];

  @override
  void initState() {
    super.initState();
    if (widget.items.isEmpty) {
      _index = 0;
    } else {
      _index = widget.startIndex.clamp(0, widget.items.length - 1);
    }
    _controller = AnimationController(vsync: this)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) _advance();
      });
    StoryPlayer.hold.addListener(_onHold);
    if (widget.items.isNotEmpty) _start();
  }

  /// Opens on the first post this viewer has not seen yet (WhatsApp style).
  /// If everything was seen, starts from the beginning.
  Future<void> _start() async {
    if (!widget.isOwnStory &&
        widget.startIndex == 0 &&
        widget.items.length > 1 &&
        widget.viewerId.isNotEmpty) {
      try {
        final ids = widget.items.map((e) => e.id).toList();
        final rows = await SupaFlow.client
            .from('status_views')
            .select('status_id')
            .eq('viewer_id', widget.viewerId)
            .inFilter('status_id', ids)
            .timeout(const Duration(seconds: 4));
        final seen = {for (final r in rows as List) '${r['status_id']}'};
        final firstUnseen =
            widget.items.indexWhere((e) => !seen.contains(e.id));
        if (firstUnseen > 0) _index = firstUnseen;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _ready = true);
    _loadCurrent();
    widget.onIndexChanged?.call(_index);
  }

  void _onHold() {
    if (StoryPlayer.hold.value) {
      _pause();
    } else if (!_fingerDown) {
      _resume();
    }
  }

  /// Called when a post finished loading: stays paused if the user is
  /// holding the screen, typing a comment or has the menu open.
  void _keepPausedIfHeld() {
    if (_fingerDown || StoryPlayer.hold.value) {
      _paused = false;
      _pause();
    }
  }

  @override
  void dispose() {
    _endHold();
    StoryPlayer.hold.removeListener(_onHold);
    _controller.dispose();
    _videoController?.dispose();
    _audioController?.dispose();
    super.dispose();
  }

  Future<void> _loadCurrent() async {
    _videoController?.dispose();
    _videoController = null;
    _audioController?.dispose();
    _audioController = null;
    _controller.stop();
    _controller.reset();

    if (!widget.isOwnStory) {
      markStatusViewed(_current.id, widget.viewerId);
    }

    _videoFailed = false;
    _edit = StoryVideoEdit();
    if (_current.mediaType == 'video' && _current.mediaUrl.isNotEmpty) {
      final loadingIndex = _index;
      // Mute / trim / rotate / text saved with this video.
      final edit = await StoryVideoEdits.forStatus(_current.id);
      if (!mounted || _index != loadingIndex) return;
      _edit = edit;
      VideoPlayerController? vc;
      // Videos uploaded without "fast start" can take a while to open on a
      // mobile connection, so wait up to 30 seconds and try twice.
      for (var attempt = 0; attempt < 2; attempt++) {
        final candidate = cachedVideoController(_current.mediaUrl);
        _videoController = candidate;
        try {
          await candidate.initialize().timeout(const Duration(seconds: 30));
          vc = candidate;
          break;
        } catch (_) {
          candidate.dispose();
          if (_videoController == candidate) _videoController = null;
          if (!mounted || _index != loadingIndex) return;
        }
      }
      if (!mounted || _index != loadingIndex) return;
      if (vc == null) {
        _videoFailed = true;
        _controller.duration = const Duration(seconds: 3);
        setState(() {});
        _controller.forward();
        _keepPausedIfHeld();
        return;
      }
      final full = vc.value.duration;
      var start = Duration(milliseconds: _edit.trimStartMs);
      if (start < Duration.zero || start >= full) start = Duration.zero;
      var end = _edit.trimEndMs > 0
          ? Duration(milliseconds: _edit.trimEndMs)
          : full;
      if (end > full || end <= start) end = full;
      if (_edit.muted) await vc.setVolume(0);
      if (start > Duration.zero) await vc.seekTo(start);
      if (!mounted || _index != loadingIndex) return;
      var videoDuration = end - start;
      if (videoDuration > _maxVideoDuration) videoDuration = _maxVideoDuration;
      if (videoDuration <= Duration.zero) {
        videoDuration = const Duration(seconds: 1);
      }
      _controller.duration = videoDuration;
      vc.play();
      setState(() {});
      _controller.forward();
      _keepPausedIfHeld();
    } else if (_current.mediaType == 'voice' && _current.mediaUrl.isNotEmpty) {
      final ac = AudioPlayer();
      _audioController = ac;
      try {
        final audioDuration = await ac
            .setUrl(_current.mediaUrl)
            .timeout(const Duration(seconds: 8));
        if (!mounted) return;
        final effectiveDuration =
            (audioDuration != null && audioDuration > Duration.zero)
                ? (audioDuration > _maxVideoDuration
                    ? _maxVideoDuration
                    : audioDuration)
                : _voiceFallbackDuration;
        _controller.duration = effectiveDuration;
        ac.play();
        setState(() {});
        _controller.forward();
        _keepPausedIfHeld();
      } catch (_) {
        if (!mounted) return;
        _audioController?.dispose();
        _audioController = null;
        _controller.duration = _voiceFallbackDuration;
        setState(() {});
        _controller.forward();
        _keepPausedIfHeld();
      }
    } else {
      _controller.duration = _imageDuration;
      setState(() {});
      _controller.forward();
      _keepPausedIfHeld();
    }
  }

  void _advance() {
    if (_index < widget.items.length - 1) {
      setState(() => _index++);
      widget.onIndexChanged?.call(_index);
      _loadCurrent();
    } else {
      widget.onFinishedGroup();
    }
  }

  void _rewind() {
    if (_index > 0) {
      setState(() => _index--);
      widget.onIndexChanged?.call(_index);
      _loadCurrent();
    } else {
      widget.onExitToPrevious();
    }
  }

  /// Press = pause right away. A quick tap then moves on (left side goes
  /// back); holding just pauses, and letting go resumes the same post.
  Widget _touchArea({required bool back}) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (e) {
          _fingerDown = true;
          _downAt = DateTime.now();
          _downPos = e.position;
          _pause();
          // Held (not a tap): hide the name, time and caption.
          _holdTimer?.cancel();
          _holdTimer = Timer(const Duration(milliseconds: 250), () {
            if (_fingerDown) StoryPlayer.chromeHidden.value = true;
          });
        },
        onPointerUp: (e) {
          _fingerDown = false;
          _endHold();
          final held = _downAt == null
              ? 999
              : DateTime.now().difference(_downAt!).inMilliseconds;
          final moved =
              _downPos == null ? 0.0 : (e.position - _downPos!).distance;
          if (held < 250 && moved < 20) {
            _paused = false;
            back ? _rewind() : _advance();
          } else if (!StoryPlayer.hold.value) {
            _resume();
          }
        },
        onPointerCancel: (_) {
          _fingerDown = false;
          _endHold();
          if (!StoryPlayer.hold.value) _resume();
        },
        child: const SizedBox.expand(),
      );

  void _pause() {
    if (_paused) return;
    _paused = true;
    _controller.stop();
    _videoController?.pause();
    _audioController?.pause();
  }

  void _resume() {
    if (!_paused) return;
    _paused = false;
    _controller.forward();
    _videoController?.play();
    _audioController?.play();
  }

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

  String _posterUrl(String url) {
    if (!url.contains('/status_media/')) return '';
    final dot = url.lastIndexOf('.');
    if (dot <= url.lastIndexOf('/')) return '';
    return '${url.substring(0, dot)}_thumb.jpg';
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: Container(
          color: Colors.black,
          alignment: Alignment.center,
          child: Text(tr('No stories to show'),
              style: TextStyle(color: Colors.white70)),
        ),
      );
    }
    if (!_ready) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: const ColoredBox(
          color: Colors.black,
          child: Center(child: CircularProgressIndicator(color: Colors.white)),
        ),
      );
    }

    final item = _current;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        children: [
          Positioned.fill(
            child: Container(
              color: Colors.black,
              child: item.mediaType == 'video'
                  ? (_videoController != null &&
                          _videoController!.value.isInitialized
                      ? _blurFit(
                          background: _posterUrl(item.mediaUrl).isNotEmpty
                              ? _blurredImage(_posterUrl(item.mediaUrl))
                              : null,
                          child: FittedBox(
                          fit: BoxFit.contain,
                          child: storyVideoFrame(
                            edit: _edit,
                            w: _videoController!.value.size.width,
                            h: _videoController!.value.size.height,
                            video: VideoPlayer(_videoController!),
                          ),
                        ))
                      : (_videoFailed
                          ? const Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.videocam_off,
                                      color: Colors.white54, size: 44),
                                  SizedBox(height: 10),
                                  Text(
                                    "Couldn't load this video",
                                    style: TextStyle(
                                        color: Colors.white70, fontSize: 14),
                                  ),
                                ],
                              ),
                            )
                          : Stack(
                              fit: StackFit.expand,
                              children: [
                                // First frame saved beside the video, shown
                                // while the video itself loads.
                                if (_posterUrl(item.mediaUrl).isNotEmpty)
                                  cachedNetworkImage(
                                    _posterUrl(item.mediaUrl),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        const SizedBox.shrink(),
                                  ),
                                const Center(
                                  child: CircularProgressIndicator(
                                      color: Colors.white),
                                ),
                              ],
                            )))
                  : item.mediaType == 'text'
                      ? Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors:
                                  _parseGradientColors(item.backgroundColor),
                            ),
                          ),
                          alignment: Alignment.center,
                          // Room above for the name and time, and below
                          // for the reply bar, so text never sits under them.
                          padding:
                              const EdgeInsets.fromLTRB(24, 110, 24, 110),
                          // Stories with a link draw their text and card
                          // in a tappable layer further down.
                          child: StoryLinkPreview.firstLink(item.caption) !=
                                  null
                              ? const SizedBox.shrink()
                              // Full width; font steps down to fit.
                              // Only the first 180 words are shown.
                              : Center(
                                  child: FitStoryText(
                                    text: storyTextLimit(item.caption),
                                    textAlign: storyTextAlign(item.fontIndex),
                                    styleFor: (sz) => _fontStyle(item.fontIndex,
                                        size: sz, color: Colors.white),
                                  ),
                                ),
                        )
                      : item.mediaType == 'voice'
                          ? Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: _parseGradientColors(
                                      item.backgroundColor),
                                ),
                              ),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 96,
                                    height: 96,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Colors.white.withOpacity(0.15),
                                    ),
                                    alignment: Alignment.center,
                                    child: Icon(
                                      _audioController == null
                                          ? Icons.mic
                                          : (_paused
                                              ? Icons.pause
                                              : Icons.graphic_eq),
                                      color: Colors.white,
                                      size: 44,
                                    ),
                                  ),
                                  if (item.caption.isNotEmpty) ...[
                                    const SizedBox(height: 20),
                                    Text(
                                      item.caption,
                                      textAlign: TextAlign.center,
                                      style: _fontStyle(item.fontIndex,
                                          size: 18, color: Colors.white),
                                    ),
                                  ],
                                ],
                              ),
                            )
                          : (item.mediaUrl.isNotEmpty
                              ? _blurFit(
                                  background: _blurredImage(item.mediaUrl),
                                  child: cachedNetworkImage(
                                  item.mediaUrl,
                                  fit: BoxFit.contain,
                                  loadingBuilder:
                                      (context, child, loadingProgress) {
                                    if (loadingProgress == null) return child;
                                    return const Center(
                                      child: CircularProgressIndicator(
                                          color: Colors.white),
                                    );
                                  },
                                  errorBuilder: (context, error, stackTrace) {
                                    return const Center(
                                      child: Icon(Icons.broken_image,
                                          color: Colors.white54, size: 40),
                                    );
                                  },
                                ))
                              : const SizedBox.shrink()),
            ),
          ),
          if (item.mediaType == 'video' && _edit.text.trim().isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: Align(
                  alignment: Alignment(_edit.textX * 2 - 1, _edit.textY * 2 - 1),
                  child: Transform.scale(
                    scale: _edit.textScale,
                    child: StoryTextLabel(
                        text: _edit.text, color: Color(_edit.textColor)),
                  ),
                ),
              ),
            ),
          Positioned.fill(
            child: Row(
              children: [
                Expanded(child: _touchArea(back: true)),
                Expanded(flex: 2, child: _touchArea(back: false)),
              ],
            ),
          ),
          if (item.mediaType == 'text' &&
              StoryLinkPreview.firstLink(item.caption) != null)
            Positioned.fill(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (StoryLinkPreview.withoutLink(item.caption)
                          .isNotEmpty) ...[
                        IgnorePointer(
                          child: Text(
                            StoryLinkPreview.withoutLink(item.caption),
                            textAlign: TextAlign.center,
                            style: _fontStyle(item.fontIndex,
                                size: 22, color: Colors.white),
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                      StoryLinkPreview(
                        url: StoryLinkPreview.firstLink(item.caption)!,
                        onOpen: _pause,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Positioned(
            top: 12,
            left: 8,
            right: 8,
            child: ValueListenableBuilder<bool>(
              valueListenable: StoryPlayer.chromeHidden,
              builder: (_, hidden, child) => AnimatedOpacity(
                  opacity: hidden ? 0 : 1,
                  duration: const Duration(milliseconds: 150),
                  child: child),
              child: Row(
              children: List.generate(widget.items.length, (i) {
                return Expanded(
                  child: Container(
                    height: 3,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: Colors.white30,
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedBuilder(
                        animation: _controller,
                        builder: (context, _) {
                          final fraction = i < _index
                              ? 1.0
                              : i == _index
                                  ? _controller.value
                                  : 0.0;
                          return FractionallySizedBox(
                            widthFactor: fraction,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                );
              }),
            )),
          ),
        ],
      ),
    );
  }

  /// Shows the whole photo or video in the middle; the space above and
  /// below is filled with a blurred copy (WhatsApp style). Tall 9:16 media
  /// still fills the screen.
  Widget _blurFit({Widget? background, required Widget child}) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (background != null) background,
        Container(color: Colors.black.withOpacity(0.25)),
        Center(child: child),
      ],
    );
  }

  Widget _blurredImage(String url) {
    return ClipRect(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
        child: cachedNetworkImage(
          url,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      ),
    );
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
/// Text stories show at most 180 words.
const int kStoryTextMaxWords = 180;

/// Text story words at full width: the biggest font size (22 down to 15)
/// that fits the space. Unlike scaling the whole box, the text keeps the
/// full screen width, so long stories stay readable.
class FitStoryText extends StatelessWidget {
  const FitStoryText({
    super.key,
    required this.text,
    required this.textAlign,
    required this.styleFor,
    this.maxSize = 22,
    this.minSize = 15,
  });

  final String text;
  final TextAlign textAlign;
  final TextStyle Function(double size) styleFor;
  final double maxSize;
  final double minSize;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final scaler = MediaQuery.textScalerOf(context);
        double size = maxSize;
        while (size > minSize) {
          final tp = TextPainter(
            text: TextSpan(text: text, style: styleFor(size)),
            textAlign: textAlign,
            textDirection: Directionality.of(context),
            textScaler: scaler,
          )..layout(maxWidth: box.maxWidth);
          final fits = tp.height <= box.maxHeight;
          tp.dispose();
          if (fits) break;
          size -= 1;
        }
        return SizedBox(
          width: box.maxWidth,
          child: Text(
            text,
            textAlign: textAlign,
            style: styleFor(size),
            overflow: TextOverflow.fade,
          ),
        );
      });
}

/// Text stories: font index + 100 = left-aligned (new default);
/// below 100 = centred (older stories and the centre option).
TextAlign storyTextAlign(int fontIndex) =>
    fontIndex >= 100 ? TextAlign.left : TextAlign.center;

String storyTextLimit(String text) {
  final words = RegExp(r'\S+').allMatches(text).toList();
  if (words.length <= kStoryTextMaxWords) return text;
  return text.substring(0, words[kStoryTextMaxWords - 1].end);
}

// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
