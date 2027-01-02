// Automatic FlutterFlow imports
import 'package:flutter/services.dart';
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
import 'app_palette.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path_provider/path_provider.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'package:video_player/video_player.dart';
import 'draft_video_source.dart';

/// First-frame thumbnails for draft videos, keyed by the video's base64
/// length + index so each video is decoded only once.
final Map<String, Future<Uint8List?>> _draftVideoThumbs = {};

Future<Uint8List?> _thumbFor(String base64Video, int index) {
  final key = '$index:${base64Video.length}';
  return _draftVideoThumbs.putIfAbsent(key, () async {
    if (kIsWeb) return null;
    try {
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/story_draft_$index.mp4');
      await f.writeAsBytes(base64Decode(base64Video), flush: true);
      return await VideoThumbnail.thumbnailData(
        video: f.path,
        imageFormat: ImageFormat.JPEG,
        maxWidth: 720,
        quality: 80,
      );
    } catch (_) {
      return null;
    }
  });
}

/// Video preview in the draft: shows the first frame, tap to play/pause.
/// Works on Android/iOS (temp file) and web (Blob URL).
class _DraftVideoPreview extends StatefulWidget {
  const _DraftVideoPreview({required this.base64Video, required this.index});
  final String base64Video;
  final int index;

  @override
  State<_DraftVideoPreview> createState() => _DraftVideoPreviewState();
}

class _DraftVideoPreviewState extends State<_DraftVideoPreview> {
  VideoPlayerController? _ctrl;
  bool _ready = false;
  bool _failed = false;
  late final String _key =
      '${widget.index}:${widget.base64Video.length}:${widget.base64Video.hashCode}';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final c = await draftVideoController(
          base64Decode(widget.base64Video), _key);
      if (!mounted) {
        c.dispose();
        return;
      }
      _ctrl = c;
      await c.initialize();
      await c.setLooping(true);
      // Nudging the position makes Safari paint the first frame.
      await c.seekTo(const Duration(milliseconds: 1));
      await paintFirstFrame(c);
      c.addListener(_onTick);
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _onTick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl?.removeListener(_onTick);
    _ctrl?.dispose();
    releaseDraftVideo(_key);
    super.dispose();
  }

  void _toggle() {
    final c = _ctrl;
    if (c == null || !_ready) return;
    c.value.isPlaying ? c.pause() : c.play();
  }

  @override
  Widget build(BuildContext context) {
    final c = _ctrl;
    final playing = c != null && c.value.isPlaying;
    final edit = StoryVideoEdits.draft(widget.base64Video);
    if (c != null && _ready) {
      final vol = edit.muted ? 0.0 : 1.0;
      if (c.value.volume != vol) c.setVolume(vol);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggle,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Container(color: const Color(0xFF111B21)),
          if (!_ready)
            FutureBuilder<Uint8List?>(
              future: _thumbFor(widget.base64Video, widget.index),
              builder: (context, snap) {
                final data = snap.data;
                if (data == null || data.isEmpty) {
                  return const SizedBox.shrink();
                }
                return Image.memory(data,
                    fit: BoxFit.cover, gaplessPlayback: true);
              },
            ),
          if (_ready && c != null)
            FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: storyVideoFrame(
                edit: edit,
                w: c.value.size.width > 0 ? c.value.size.width : 1,
                h: c.value.size.height > 0 ? c.value.size.height : 1,
                video: VideoPlayer(c),
              ),
            ),
          if (edit.text.trim().isNotEmpty)
            IgnorePointer(
              child: Align(
                alignment: Alignment(edit.textX * 2 - 1, edit.textY * 2 - 1),
                child: FittedBox(
                  child: Transform.scale(
                    scale: edit.textScale,
                    child: StoryTextLabel(
                        text: edit.text, color: Color(edit.textColor)),
                  ),
                ),
              ),
            ),
          if (!_ready && !_failed)
            const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: Colors.white),
              ),
            )
          else if (!playing)
            Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.45),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                    _failed
                        ? Icons.videocam_off_outlined
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: _failed ? 28 : 36),
              ),
            ),
        ],
      ),
    );
  }
}

class StoryDraftImageRow extends StatefulWidget {
  const StoryDraftImageRow({
    super.key,
    this.width,
    this.height,
    required this.onImageTap,
  });

  final double? width;
  final double? height;
  final Future Function() onImageTap;

  @override
  State<StoryDraftImageRow> createState() => _StoryDraftImageRowState();
}

class _StoryDraftImageRowState extends State<StoryDraftImageRow> {
  late PageController _pageController;
  int _currentPage = 0;
  final Map<int, TextEditingController> _captionControllers = {};

  @override
  void initState() {
    super.initState();
    _pageController = PageController(viewportFraction: 0.88);
  }

  @override
  void dispose() {
    _pageController.dispose();
    for (final c in _captionControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(int index, String initialText) {
    return _captionControllers.putIfAbsent(
      index,
      () => TextEditingController(text: initialText),
    );
  }

  void _updateCaption(int index, String value) {
    final captions = List<String>.from(FFAppState().storyDraftCaptions);
    if (index < captions.length) {
      captions[index] = value;
      FFAppState().storyDraftCaptions = captions;
    }
  }

  /// Remove one photo/video from the post (asks first).
  Future<void> _deleteAt(int index) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('Remove this from your post?')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Remove'),
                  style: const TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    List<T> drop<T>(List<T> l) {
      final out = List<T>.from(l);
      if (index < out.length) out.removeAt(index);
      return out;
    }

    final app = FFAppState();
    final left = drop(app.storyDraftOriginalImages);
    app.storyDraftEditedImages = drop(app.storyDraftEditedImages);
    app.storyDraftMediaTypes = drop(app.storyDraftMediaTypes);
    app.storyDraftCaptions = drop(app.storyDraftCaptions);
    app.storyDraftCarousel = drop(app.storyDraftCarousel);
    app.storyDraftOriginalImages = left;
    // Caption boxes are keyed by position: rebuild them.
    for (final c in _captionControllers.values) {
      c.dispose();
    }
    _captionControllers.clear();
    if (_currentPage >= left.length) {
      _currentPage = left.isEmpty ? 0 : left.length - 1;
    }
    if (left.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {});
    if (_pageController.hasClients) _pageController.jumpToPage(_currentPage);
  }

  void _toggleCarousel(int index) {
    final flags = List<bool>.from(FFAppState().storyDraftCarousel);
    while (flags.length <= index) {
      flags.add(false);
    }
    flags[index] = !flags[index];
    // Redraw right away so the tick appears the moment it is tapped.
    setState(() => FFAppState().storyDraftCarousel = flags);
  }

  Widget _roundButton(
      {required IconData icon,
      required bool active,
      required VoidCallback onTap}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active
              ? const Color(0xFF935CCC)
              : Colors.black.withOpacity(0.45),
          border: Border.all(color: Colors.white, width: 1.5),
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 18),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([FFAppState(), StoryVideoEdits.changed]),
      builder: (context, _) {
        final originals = FFAppState().storyDraftOriginalImages;
        final edited = FFAppState().storyDraftEditedImages;
        final captions = FFAppState().storyDraftCaptions;
        final carousel = FFAppState().storyDraftCarousel;

        if (originals.isEmpty) {
          return SizedBox(width: widget.width, height: widget.height);
        }

        if (_currentPage >= originals.length) {
          _currentPage = 0;
        }

        final totalHeight = widget.height ?? 430.0;

        // The photo takes whatever the caption box leaves, so a 3-line
        // caption never runs into the options card below.
        return SizedBox(
          width: widget.width,
          height: totalHeight,
          child: Column(
            mainAxisSize: MainAxisSize.max,
            children: [
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: originals.length,
                  onPageChanged: (page) => setState(() => _currentPage = page),
                  itemBuilder: (context, i) {
                    final useEdited = i < edited.length && edited[i].isNotEmpty;
                    final base64Str = useEdited ? edited[i] : originals[i];
                    final mediaTypes = FFAppState().storyDraftMediaTypes;
                    final isVideo =
                        i < mediaTypes.length && mediaTypes[i] == 'video';
                    final bytes =
                        isVideo ? Uint8List(0) : base64Decode(base64Str);
                    final isInCarousel = i < carousel.length && carousel[i];

                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      child: InkWell(
                        onTap: () {
                          // The editor is for photos only.
                          if (isVideo) return;
                          FFAppState().storyDraftEditingIndex = i;
                          widget.onImageTap();
                        },
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: useEdited
                                  ? const Color(0xFF935CCC)
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                isVideo
                                    ? _DraftVideoPreview(
                                        base64Video: base64Str, index: i)
                                    : Image.memory(bytes, fit: BoxFit.cover),
                                Positioned(
                                  left: 10,
                                  bottom: 10,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withOpacity(0.55),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                            isVideo
                                                ? Icons.videocam_outlined
                                                : Icons.image_outlined,
                                            color: Colors.white,
                                            size: 14),
                                        const SizedBox(width: 4),
                                        Text(
                                          '${i + 1}/${originals.length}',
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                // Edit: photo editor for pictures, video
                                // editor (trim, rotate, text, sound) for videos.
                                Positioned(
                                  top: 8,
                                  right: 8,
                                  child: _roundButton(
                                    icon: Icons.edit_rounded,
                                    active: isVideo
                                        ? !StoryVideoEdits.draft(base64Str)
                                            .isEmpty
                                        : useEdited,
                                    onTap: () {
                                      if (isVideo) {
                                        openStoryVideoEditor(
                                            context, originals[i]);
                                        return;
                                      }
                                      FFAppState().storyDraftEditingIndex = i;
                                      widget.onImageTap();
                                    },
                                  ),
                                ),
                                // Delete this one from the post.
                                Positioned(
                                  right: 8,
                                  bottom: 8,
                                  child: _roundButton(
                                    icon: Icons.delete_outline_rounded,
                                    active: false,
                                    onTap: () => _deleteAt(i),
                                  ),
                                ),
                                if (isVideo)
                                  Positioned(
                                    right: 50,
                                    bottom: 8,
                                    child: _roundButton(
                                      icon: StoryVideoEdits.draft(
                                                  originals[i])
                                              .muted
                                          ? Icons.volume_off_rounded
                                          : Icons.volume_up_rounded,
                                      active: StoryVideoEdits.draft(
                                              originals[i])
                                          .muted,
                                      onTap: () {
                                        final e =
                                            StoryVideoEdits.draft(originals[i]);
                                        e.muted = !e.muted;
                                        StoryVideoEdits.setDraft(
                                            originals[i], e);
                                      },
                                    ),
                                  ),
                                // Group-into-carousel circle: only useful
                                // with 2+ stories, hidden for a single one.
                                if (originals.length > 1)
                                Positioned(
                                  top: 8,
                                  left: 8,
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () => _toggleCarousel(i),
                                    child: Container(
                                      width: 26,
                                      height: 26,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: isInCarousel
                                            ? const Color(0xFF935CCC)
                                            : Colors.black.withOpacity(0.35),
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2,
                                        ),
                                      ),
                                      alignment: Alignment.center,
                                      child: isInCarousel
                                          ? const Icon(Icons.check,
                                              color: Colors.white, size: 16)
                                          : null,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Container(
                  decoration: BoxDecoration(
                    color: AppPalette.c(0xFFF0F0F0),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: IndexedStack(
                    index: _currentPage,
                    children: List.generate(originals.length, (i) {
                      final initialText =
                          i < captions.length ? captions[i] : '';
                      return TextField(
  textCapitalization: TextCapitalization.sentences,
                        controller: _controllerFor(i, initialText),
                        onChanged: (value) => _updateCaption(i, value),
                        // Box grows from 1 to 3 lines, then scrolls.
                        keyboardType: TextInputType.multiline,
                        minLines: 1,
                        maxLines: 3,
                        // About 12 lines when shown under a post.
                        maxLength: kCaptionMaxChars,
                        inputFormatters: [_MaxLineBreaks(11)],
                        style: TextStyle(color: AppPalette.ink),
                        decoration: InputDecoration(
                          hintText: tr('Write a caption...'),
                          hintStyle: TextStyle(color: AppPalette.black45),
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 18, vertical: 12),
                        ),
                        // No character counter row: it left a big gap
                        // under the text. The 480 limit still applies.
                        buildCounter: (_,
                                {required currentLength,
                                required isFocused,
                                maxLength}) =>
                            null,
                      );
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 14),
            ],
          ),
        );
      },
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!

/// Caption limit: about 12 lines (40 characters a line on a phone).
const int kCaptionMaxChars = 480;

/// No more than [max] line breaks (so at most max + 1 lines).
class _MaxLineBreaks extends TextInputFormatter {
  _MaxLineBreaks(this.max);
  final int max;
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final breaks = '\n'.allMatches(newValue.text).length;
    return breaks > max ? oldValue : newValue;
  }
}

/// iPhone Safari does not draw a video's first frame until it has played a
/// little. Play it muted for a moment, then pause at the start.
Future<void> paintFirstFrame(VideoPlayerController c, {int atMs = 0}) async {
  if (!kIsWeb) return;
  try {
    final vol = c.value.volume;
    await c.setVolume(0);
    await c.play();
    await Future.delayed(const Duration(milliseconds: 220));
    await c.pause();
    await c.seekTo(Duration(milliseconds: atMs));
    await c.setVolume(vol);
  } catch (_) {}
}
