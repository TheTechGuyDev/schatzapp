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

  static const _crops = <double>[0, 1, 4 / 5, 16 / 9];

  String _cropLabel(double a) {
    if (a <= 0) return tr('Crop');
    if ((a - 1).abs() < 0.01) return '1:1';
    if ((a - 0.8).abs() < 0.01) return '4:5';
    return '16:9';
  }

  /// Crop: Original -> square -> 4:5 -> wide, then back to Original.
  void _crop() => setState(() {
        final i = _crops.indexWhere((x) => (x - _edit.cropAspect).abs() < 0.01);
        _edit.cropAspect = _crops[(i + 1) % _crops.length];
      });

  Future<void> _editText() async {
    final ctrl = TextEditingController(text: _edit.text);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Add text')),
        content: TextField(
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
                alignment: Alignment(0, _edit.textY * 2 - 1),
                child: GestureDetector(
                  onTap: _editText,
                  onVerticalDragUpdate: (d) => setState(() {
                    _edit.textY = (_edit.textY + d.delta.dy / box.maxHeight)
                        .clamp(0.05, 0.95);
                  }),
                  child: StoryTextLabel(
                      text: _edit.text, color: Color(_edit.textColor)),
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
                  _tool(Icons.crop_rounded, _cropLabel(_edit.cropAspect),
                      _crop,
                      active: _edit.cropAspect > 0),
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
        ),
      ),
    );
  }
}
