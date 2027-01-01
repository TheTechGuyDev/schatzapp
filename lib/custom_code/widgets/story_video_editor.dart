// Automatic FlutterFlow imports
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart';
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:convert';
import 'package:video_player/video_player.dart';
import '/custom_code/actions/index.dart' show StoryVideoEdit, StoryVideoEdits, storyVideoFrame;
import 'draft_video_source.dart';
import 'story_draft_image_row.dart' show paintFirstFrame;

const Color _kPurple = Color(0xFF935CCC);

/// Text drawn on a video story (editor preview and story player).
class StoryTextLabel extends StatelessWidget {
  const StoryTextLabel({super.key, required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final dark = color.computeLuminance() > 0.5;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: (dark ? Colors.black : Colors.white).withOpacity(0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: color,
          fontSize: 24,
          fontWeight: FontWeight.w700,
          shadows: const [Shadow(color: Colors.black45, blurRadius: 4)],
        ),
      ),
    );
  }
}

/// Opens the video editor for a draft video. Edits are kept for posting.
Future<void> openStoryVideoEditor(
    BuildContext context, String base64Video) async {
  await Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => StoryVideoEditor(base64Video: base64Video),
  ));
}

class StoryVideoEditor extends StatefulWidget {
  const StoryVideoEditor({
    super.key,
    this.width,
    this.height,
    required this.base64Video,
  });

  final double? width;
  final double? height;
  final String base64Video;

  @override
  State<StoryVideoEditor> createState() => _StoryVideoEditorState();
}

class _StoryVideoEditorState extends State<StoryVideoEditor> {
  VideoPlayerController? _ctrl;
  bool _ready = false;
  bool _failed = false;
  late StoryVideoEdit _edit = StoryVideoEdits.draft(widget.base64Video);
  late final String _key = 'editor:${StoryVideoEdits.keyFor(widget.base64Video)}';

  static const _colors = [
    0xFFFFFFFF,
    0xFF000000,
    0xFFFFD60A,
    0xFFFF453A,
    0xFF30D158,
    0xFF0A84FF,
    0xFF935CCC,
  ];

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
      await c.setLooping(false);
      await c.setVolume(_edit.muted ? 0 : 1);
      await c.seekTo(Duration(milliseconds: _edit.trimStartMs));
      await paintFirstFrame(c, atMs: _edit.trimStartMs);
      await c.setVolume(_edit.muted ? 0 : 1);
      c.addListener(_onTick);
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  int get _durMs => _ctrl?.value.duration.inMilliseconds ?? 0;
  int get _endMs =>
      _edit.trimEndMs > 0 && _edit.trimEndMs <= _durMs ? _edit.trimEndMs : _durMs;

  // Plays only the trimmed part, over and over.
  void _onTick() {
    final c = _ctrl;
    if (c == null || !mounted) return;
    final pos = c.value.position.inMilliseconds;
    if (c.value.isPlaying && _durMs > 0 && pos >= _endMs - 30) {
      c.seekTo(Duration(milliseconds: _edit.trimStartMs));
    }
    setState(() {});
  }

  @override
  void dispose() {
    _ctrl?.removeListener(_onTick);
    _ctrl?.dispose();
    releaseDraftVideo(_key);
    super.dispose();
  }

  void _togglePlay() {
    final c = _ctrl;
    if (c == null || !_ready) return;
    if (c.value.isPlaying) {
      c.pause();
    } else {
      final pos = c.value.position.inMilliseconds;
      if (pos < _edit.trimStartMs || pos >= _endMs - 30) {
        c.seekTo(Duration(milliseconds: _edit.trimStartMs));
      }
      c.play();
    }
  }

  void _toggleMute() {
    setState(() => _edit.muted = !_edit.muted);
    _ctrl?.setVolume(_edit.muted ? 0 : 1);
  }

  void _rotate() => setState(() => _edit.quarterTurns = (_edit.quarterTurns + 1) % 4);

  /// Crop by hand: drag the corners or move the box, like cropping a photo.
  bool _cropping = false;
  double _baseScale = 1;

  void _crop() {
    _ctrl?.pause();
    setState(() {
      _cropping = true;
      // Older preset crops become a normal box the user can adjust.
      _edit.cropAspect = 0;
    });
  }

  void _resetCrop() => setState(() {
        _edit.cropL = 0;
        _edit.cropT = 0;
        _edit.cropR = 1;
        _edit.cropB = 1;
      });

  Future<void> _editText() async {
    final ctrl = TextEditingController(text: _edit.text);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Add text')),
        content: TextField(
  textCapitalization: TextCapitalization.sentences,
          controller: ctrl,
          autofocus: true,
          maxLength: 80,
          maxLines: 3,
          minLines: 1,
          decoration: InputDecoration(hintText: tr('Type something...')),
        ),
        actions: [
          if (_edit.text.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: Text(tr('Remove'),
                  style: const TextStyle(color: Color(0xFFDF1609))),
            ),
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: Text(tr('Done'),
                  style: const TextStyle(color: _kPurple))),
        ],
      ),
    );
    if (result != null && mounted) setState(() => _edit.text = result);
  }

  void _cycleColor() {
    final i = _colors.indexOf(_edit.textColor);
    setState(() => _edit.textColor = _colors[(i + 1) % _colors.length]);
  }

  void _done() {
    StoryVideoEdits.setDraft(widget.base64Video, _edit.copy());
    Navigator.of(context).pop();
  }

  String _fmt(int ms) {
    final s = (ms / 1000).round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _tool(IconData icon, String label, VoidCallback onTap,
      {bool active = false}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: active ? _kPurple : Colors.white12,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: Colors.white, size: 24),
            ),
            const SizedBox(height: 6),
            Text(label,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _preview() {
    final c = _ctrl;
    if (_failed) {
      return Center(
        child: Text(tr("Couldn't load this video"),
            style: const TextStyle(color: Colors.white70)),
      );
    }
    if (!_ready || c == null) {
      return const Center(
          child: CircularProgressIndicator(color: Colors.white));
    }
    final w = c.value.size.width > 0 ? c.value.size.width : 1.0;
    final h = c.value.size.height > 0 ? c.value.size.height : 1.0;
    if (_cropping) {
      final rw = _edit.quarterTurns.isOdd ? h : w;
      final rh = _edit.quarterTurns.isOdd ? w : h;
      return LayoutBuilder(builder: (context, box) {
        final k = (box.maxWidth / rw) < (box.maxHeight / rh)
            ? box.maxWidth / rw
            : box.maxHeight / rh;
        final dw = rw * k, dh = rh * k;
        return Center(
          child: SizedBox(
            width: dw,
            height: dh,
            child: Stack(
              fit: StackFit.expand,
              children: [
                FittedBox(
                  fit: BoxFit.fill,
                  child: storyVideoFrame(
                      edit: _edit,
                      w: w,
                      h: h,
                      video: VideoPlayer(c),
                      ignoreCrop: true),
                ),
                _CropBox(
                  width: dw,
                  height: dh,
                  edit: _edit,
                  onChanged: () => setState(() {}),
                ),
              ],
            ),
          ),
        );
      });
    }
    return LayoutBuilder(builder: (context, box) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _togglePlay,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FittedBox(
              fit: BoxFit.contain,
              child: storyVideoFrame(
                  edit: _edit, w: w, h: h, video: VideoPlayer(c)),
            ),
            if (_edit.text.trim().isNotEmpty)
              Align(
                alignment: Alignment(_edit.textX * 2 - 1, _edit.textY * 2 - 1),
                child: GestureDetector(
                  onTap: _editText,
                  // Drag to move anywhere, pinch to make bigger or smaller.
                  onScaleStart: (_) => _baseScale = _edit.textScale,
                  onScaleUpdate: (d) => setState(() {
                    _edit.textY = (_edit.textY +
                            d.focalPointDelta.dy / box.maxHeight)
                        .clamp(0.05, 0.95);
                    _edit.textX = (_edit.textX +
                            d.focalPointDelta.dx / box.maxWidth)
                        .clamp(0.0, 1.0);
                    if (d.pointerCount > 1) {
                      _edit.textScale =
                          (_baseScale * d.scale).clamp(0.3, 5.0);
                    }
                  }),
                  child: Transform.scale(
                    scale: _edit.textScale,
                    child: StoryTextLabel(
                        text: _edit.text, color: Color(_edit.textColor)),
                  ),
                ),
              ),
            if (!c.value.isPlaying)
              Center(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: const BoxDecoration(
                      color: Colors.black45, shape: BoxShape.circle),
                  child: const Icon(Icons.play_arrow_rounded,
                      color: Colors.white, size: 42),
                ),
              ),
          ],
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final dur = _durMs;
    final start = _edit.trimStartMs.clamp(0, dur).toDouble();
    final end = _endMs.clamp(0, dur).toDouble();
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, color: Colors.white),
                    style: IconButton.styleFrom(backgroundColor: Colors.white12),
                  ),
                  Expanded(
                    child: Text(tr('Edit video'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white70, fontSize: 16)),
                  ),
                  IconButton(
                    onPressed: _done,
                    icon: const Icon(Icons.check, color: Colors.white),
                    style: IconButton.styleFrom(backgroundColor: _kPurple),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Container(color: const Color(0xFF111111), child: _preview()),
                ),
              ),
            ),
            if (_ready && dur > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: Column(
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.content_cut_rounded,
                            color: Colors.white70, size: 18),
                        const SizedBox(width: 8),
                        Text(tr('Trim'),
                            style: const TextStyle(
                                color: Colors.white, fontWeight: FontWeight.w600)),
                        const Spacer(),
                        Text('${_fmt(start.toInt())} - ${_fmt(end.toInt())}',
                            style: const TextStyle(color: Colors.white70)),
                      ],
                    ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        activeTrackColor: _kPurple,
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                        overlayColor: _kPurple.withOpacity(0.2),
                      ),
                      child: RangeSlider(
                        min: 0,
                        max: dur.toDouble(),
                        values: RangeValues(start, end < start ? start : end),
                        onChanged: (v) {
                          if (v.end - v.start < 1000) return;
                          final startMoved = v.start.round() != start.round();
                          setState(() {
                            _edit.trimStartMs = v.start.round();
                            _edit.trimEndMs =
                                v.end.round() >= dur ? 0 : v.end.round();
                          });
                          _ctrl?.pause();
                          _ctrl?.seekTo(Duration(
                              milliseconds: startMoved
                                  ? v.start.round()
                                  : v.end.round()));
                        },
                      ),
                    ),
                  ],
                ),
              ),
            if (_cropping)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: _resetCrop,
                      child: Text(tr('Reset'),
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 15)),
                    ),
                    Expanded(
                      child: Text(tr('Drag the corners to crop'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white54, fontSize: 12.5)),
                    ),
                    ElevatedButton(
                      onPressed: () => setState(() => _cropping = false),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _kPurple,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(tr('Done')),
                    ),
                  ],
                ),
              )
            else ...[
            // Text size (also by pinching the text).
            if (_edit.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Row(children: [
                  const Icon(Icons.text_decrease,
                      color: Colors.white70, size: 18),
                  Expanded(
                    child: Slider(
                      value: _edit.textScale.clamp(0.3, 5.0),
                      min: 0.3,
                      max: 5.0,
                      activeColor: _kPurple,
                      onChanged: (v) => setState(() => _edit.textScale = v),
                    ),
                  ),
                  const Icon(Icons.text_increase,
                      color: Colors.white70, size: 18),
                ]),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 8, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _tool(
                      _edit.muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      _edit.muted ? tr('Sound off') : tr('Sound on'),
                      _toggleMute,
                      active: _edit.muted),
                  _tool(Icons.rotate_right_rounded, tr('Rotate'), _rotate,
                      active: _edit.quarterTurns != 0),
                  _tool(Icons.crop_rounded, tr('Crop'), _crop,
                      active: _edit.hasCropRect || _edit.cropAspect > 0),
                  _tool(Icons.text_fields_rounded, tr('Text'), _editText,
                      active: _edit.text.isNotEmpty),
                  if (_edit.text.isNotEmpty)
                    InkWell(
                      onTap: _cycleColor,
                      borderRadius: BorderRadius.circular(14),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                color: Color(_edit.textColor),
                                shape: BoxShape.circle,
                                border: Border.all(color: Colors.white, width: 3),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(tr('Color'),
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 12)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The crop box drawn over the whole video: drag inside to move it, drag a
/// corner to resize it. Outside the box is dimmed.
class _CropBox extends StatefulWidget {
  const _CropBox({
    required this.width,
    required this.height,
    required this.edit,
    required this.onChanged,
  });

  final double width;
  final double height;
  final StoryVideoEdit edit;
  final VoidCallback onChanged;

  @override
  State<_CropBox> createState() => _CropBoxState();
}

class _CropBoxState extends State<_CropBox> {
  static const _min = 0.15;
  // 0 move, 1 top-left, 2 top-right, 3 bottom-left, 4 bottom-right
  int _mode = 0;

  StoryVideoEdit get e => widget.edit;

  void _start(Offset p) {
    final x = p.dx / widget.width, y = p.dy / widget.height;
    const grab = 0.12;
    bool near(double a, double b) => (a - b).abs() < grab;
    if (near(x, e.cropL) && near(y, e.cropT)) {
      _mode = 1;
    } else if (near(x, e.cropR) && near(y, e.cropT)) {
      _mode = 2;
    } else if (near(x, e.cropL) && near(y, e.cropB)) {
      _mode = 3;
    } else if (near(x, e.cropR) && near(y, e.cropB)) {
      _mode = 4;
    } else {
      _mode = 0;
    }
  }

  void _move(Offset d) {
    final dx = d.dx / widget.width, dy = d.dy / widget.height;
    switch (_mode) {
      case 0:
        final w = e.cropR - e.cropL, h = e.cropB - e.cropT;
        final l = (e.cropL + dx).clamp(0.0, 1.0 - w);
        final t = (e.cropT + dy).clamp(0.0, 1.0 - h);
        e.cropL = l;
        e.cropT = t;
        e.cropR = l + w;
        e.cropB = t + h;
        break;
      case 1:
        e.cropL = (e.cropL + dx).clamp(0.0, e.cropR - _min);
        e.cropT = (e.cropT + dy).clamp(0.0, e.cropB - _min);
        break;
      case 2:
        e.cropR = (e.cropR + dx).clamp(e.cropL + _min, 1.0);
        e.cropT = (e.cropT + dy).clamp(0.0, e.cropB - _min);
        break;
      case 3:
        e.cropL = (e.cropL + dx).clamp(0.0, e.cropR - _min);
        e.cropB = (e.cropB + dy).clamp(e.cropT + _min, 1.0);
        break;
      case 4:
        e.cropR = (e.cropR + dx).clamp(e.cropL + _min, 1.0);
        e.cropB = (e.cropB + dy).clamp(e.cropT + _min, 1.0);
        break;
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.width, h = widget.height;
    final rect =
        Rect.fromLTRB(e.cropL * w, e.cropT * h, e.cropR * w, e.cropB * h);
    Widget corner(double x, double y) => Positioned(
          left: x - 14,
          top: y - 14,
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: _kPurple, width: 3),
            ),
          ),
        );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (d) => _start(d.localPosition),
      onPanUpdate: (d) => _move(d.delta),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Dim outside the box.
          Positioned(
              left: 0,
              top: 0,
              right: 0,
              height: rect.top,
              child: Container(color: Colors.black54)),
          Positioned(
              left: 0,
              top: rect.bottom,
              right: 0,
              bottom: 0,
              child: Container(color: Colors.black54)),
          Positioned(
              left: 0,
              top: rect.top,
              width: rect.left,
              height: rect.height,
              child: Container(color: Colors.black54)),
          Positioned(
              left: rect.right,
              top: rect.top,
              right: 0,
              height: rect.height,
              child: Container(color: Colors.black54)),
          Positioned.fromRect(
            rect: rect,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: 2),
                ),
              ),
            ),
          ),
          corner(rect.left, rect.top),
          corner(rect.right, rect.top),
          corner(rect.left, rect.bottom),
          corner(rect.right, rect.bottom),
        ],
      ),
    );
  }
}
