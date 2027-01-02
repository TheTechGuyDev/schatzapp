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
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:image/image.dart' as imglib;
import '/custom_code/actions/index.dart';

const List<double> _identityMatrix = [
  1, 0, 0, 0, 0, //
  0, 1, 0, 0, 0, //
  0, 0, 1, 0, 0, //
  0, 0, 0, 1, 0, //
];

class _FilterOption {
  const _FilterOption(this.name, this.matrix, {this.isBeauty = false});
  final String name;
  final List<double>? matrix;
  final bool isBeauty;
}

const List<_FilterOption> _filterOptions = [
  _FilterOption('Normal', null),
  _FilterOption('B&W', [
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0.2126,
    0.7152,
    0.0722,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]),
  _FilterOption('Vivid', [
    1.3,
    0,
    0,
    0,
    -20,
    0,
    1.3,
    0,
    0,
    -20,
    0,
    0,
    1.3,
    0,
    -20,
    0,
    0,
    0,
    1,
    0,
  ]),
  _FilterOption('Warm', [
    1.15,
    0,
    0,
    0,
    10,
    0,
    1.0,
    0,
    0,
    0,
    0,
    0,
    0.85,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ]),
  _FilterOption('Cool', [
    0.85,
    0,
    0,
    0,
    0,
    0,
    1.0,
    0,
    0,
    0,
    0,
    0,
    1.2,
    0,
    10,
    0,
    0,
    0,
    1,
    0,
  ]),
  _FilterOption('Beauty', null, isBeauty: true),
];

const List<String> _stickerEmojis = [
  // The neon arrow and hands first, to point at things.
  kNeonArrow, '👆', '👇', '👈', '👉',
  '😂',
  '❤️',
  '🔥',
  '😍',
  '👍',
  '🎉',
  '😢',
  '👏',
  '😎',
  '🥳'
];

class _StickerInstance {
  _StickerInstance(
      {required this.emoji,
      required this.offset,
      this.scale = 1.0,
      this.isText = false});
  final String emoji;
  Offset offset;
  double scale;
  double gestureBaseScale = 1.0;

  /// Written text (has a colour and font) instead of an emoji.
  final bool isText;
  Color color = Colors.white;
  int font = 0;

  /// Turn, in radians (two-finger twist), and its value when a twist began.
  double rotation = 0;
  double gestureBaseRotation = 0;

  bool get isArrow => emoji == kNeonArrow;
}

const List<Color> _storyTextColors = [
  Colors.white,
  Colors.black,
  Colors.redAccent,
  Colors.orangeAccent,
  Colors.yellowAccent,
  Colors.greenAccent,
  Colors.blueAccent,
  Color(0xFF935CCC),
  Color(0xFFD946EF),
  Colors.pinkAccent,
];

enum _BrushStyle { pen, marker, highlighter, neon }

class _BrushOption {
  const _BrushOption(this.style, this.icon, this.label);
  final _BrushStyle style;
  final IconData icon;
  final String label;
}

const List<_BrushOption> _brushOptions = [
  _BrushOption(_BrushStyle.pen, Icons.edit, 'Pen'),
  _BrushOption(_BrushStyle.marker, Icons.brush, 'Marker'),
  _BrushOption(_BrushStyle.highlighter, Icons.format_color_fill, 'Highlighter'),
  _BrushOption(_BrushStyle.neon, Icons.auto_awesome, 'Neon'),
];

class _Stroke {
  _Stroke({required this.color, required this.style}) : points = [];
  final Color color;
  final _BrushStyle style;
  final List<Offset> points;
}

class _DrawingPainter extends CustomPainter {
  _DrawingPainter(this.strokes);
  final List<_Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.length < 2) continue;
      final path = Path()
        ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
      for (final p in stroke.points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }

      double width;
      double opacity;
      switch (stroke.style) {
        case _BrushStyle.pen:
          width = 5;
          opacity = 1.0;
          break;
        case _BrushStyle.marker:
          width = 14;
          opacity = 1.0;
          break;
        case _BrushStyle.highlighter:
          width = 22;
          opacity = 0.35;
          break;
        case _BrushStyle.neon:
          width = 8;
          opacity = 1.0;
          break;
      }

      if (stroke.style == _BrushStyle.neon) {
        final glowPaint = Paint()
          ..color = stroke.color.withOpacity(0.5)
          ..strokeWidth = width * 3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
        canvas.drawPath(path, glowPaint);
      }

      final mainPaint = Paint()
        ..color = stroke.color.withOpacity(opacity)
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      canvas.drawPath(path, mainPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _DrawingPainter oldDelegate) => true;
}

/// Beauty filter: smooths skin only (softens pimples and blemishes) while
/// keeping eyes, lips, hair and edges sharp, then brightens a little.
/// Works on a copy no larger than 1280 px so it is quick.
Uint8List _beautyProcessBytes(Uint8List inputBytes) {
  var src = imglib.decodeImage(inputBytes);
  if (src == null) return inputBytes;
  src = imglib.bakeOrientation(src);
  const maxSide = 1280;
  if (src.width > maxSide || src.height > maxSide) {
    src = src.width >= src.height
        ? imglib.copyResize(src,
            width: maxSide, interpolation: imglib.Interpolation.average)
        : imglib.copyResize(src,
            height: maxSide, interpolation: imglib.Interpolation.average);
  }
  final shortSide = src.width < src.height ? src.width : src.height;
  final radius = (shortSide / 90).round().clamp(4, 14);
  final blur = imglib.gaussianBlur(imglib.Image.from(src), radius: radius);
  final out = imglib.Image.from(src);

  for (final p in out) {
    final r = p.r.toDouble(), g = p.g.toDouble(), bl = p.b.toDouble();
    // Skin tone test in YCbCr (works across light and dark skin).
    final cb = 128 - 0.168736 * r - 0.331264 * g + 0.5 * bl;
    final cr = 128 + 0.5 * r - 0.418688 * g - 0.081312 * bl;
    final dCb = (cb - 104) / 30, dCr = (cr - 152) / 26;
    final d = dCb * dCb + dCr * dCr;
    final skin = d <= 1 ? 1.0 : (d >= 2 ? 0.0 : 2 - d);
    if (skin <= 0) continue;
    final q = blur.getPixel(p.x, p.y);
    // Big differences are real detail (eyes, lips, edges): keep them.
    final diff = ((r - q.r).abs() + (g - q.g).abs() + (bl - q.b).abs()) / 3;
    final keep = (diff / 42).clamp(0.0, 1.0);
    final w = 0.88 * skin * (1 - keep);
    p.setRgb(
      (r * (1 - w) + q.r * w).round().clamp(0, 255),
      (g * (1 - w) + q.g * w).round().clamp(0, 255),
      (bl * (1 - w) + q.b * w).round().clamp(0, 255),
    );
  }

  imglib.adjustColor(out,
      brightness: 1.05, saturation: 1.06, contrast: 1.04, gamma: 0.96);
  return Uint8List.fromList(imglib.encodeJpg(out, quality: 92));
}

class MultiImageEditPost extends StatefulWidget {
  const MultiImageEditPost({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
    required this.taggedUserIds,
    required this.onClose,
    required this.onPosted,
  });

  final double? width;
  final double? height;
  final String currentUserId;
  final List<String> taggedUserIds;
  final Future Function() onClose;
  final Future Function() onPosted;

  @override
  State<MultiImageEditPost> createState() => _MultiImageEditPostState();
}

class _MultiImageEditPostState extends State<MultiImageEditPost> {
  Uint8List _sourceBytes = Uint8List(0);
  int _filterIndex = 0;
  List<_StickerInstance> _stickers = [];
  bool _showStickerPicker = false;

  /// Text being coloured / resized (shows the text tools).
  _StickerInstance? _selectedText;

  Future<void> _addText() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: Text(tr('Add text'), style: const TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
              hintText: tr('Type something...'),
              hintStyle: const TextStyle(color: Colors.white54)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr('Cancel'),
                  style: const TextStyle(color: Colors.white70))),
          TextButton(
              onPressed: () => Navigator.pop(c, controller.text.trim()),
              child: Text(tr('Add'))),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    final t = _StickerInstance(
        emoji: text, offset: const Offset(40, 170), isText: true);
    setState(() {
      _stickers.add(t);
      _selectedText = t;
      _showStickerPicker = false;
    });
  }

  Widget _textTools(_StickerInstance t) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
      decoration: BoxDecoration(
          color: Colors.white10, borderRadius: BorderRadius.circular(16)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final c in _storyTextColors)
              GestureDetector(
                onTap: () => setState(() => t.color = c),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: t.color == c ? 28 : 22,
                  height: t.color == c ? 28 : 22,
                  decoration: BoxDecoration(
                    color: c,
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: t.color == c ? Colors.white : Colors.white54,
                        width: t.color == c ? 2.5 : 1),
                  ),
                ),
              ),
          ]),
        ),
        if (!t.isArrow) const SizedBox(height: 6),
        if (!t.isArrow)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (var i = 0; i < kImageTextFonts.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                // Dark pill in both light and dark mode (the editor is dark).
                child: GestureDetector(
                  onTap: () => setState(() => t.font = i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: t.font == i
                          ? const Color(0xFF935CCC)
                          : const Color(0xFF2C2C2E),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(kImageTextFonts[i],
                        style: imageTextStyle(i, 13,
                                t.font == i ? Colors.white : Colors.white70)
                            .copyWith(shadows: const [])),
                  ),
                ),
              ),
          ]),
        ),
        Row(children: [
          const Icon(Icons.text_decrease, color: Colors.white70, size: 18),
          Expanded(
            child: Slider(
              value: t.scale.clamp(0.3, 5.0),
              min: 0.3,
              max: 5.0,
              activeColor: const Color(0xFF935CCC),
              onChanged: (v) => setState(() => t.scale = v),
            ),
          ),
          const Icon(Icons.text_increase, color: Colors.white70, size: 18),
          IconButton(
            icon: const Icon(Icons.check, color: Colors.white),
            onPressed: () => setState(() => _selectedText = null),
          ),
        ]),
      ]),
    );
  }
  bool _capturing = false;

  Uint8List? _beautyBytes;
  bool _beautyProcessing = false;

  /// Beauty is chosen and still being prepared.
  bool get _beautyBusy =>
      _beautyProcessing && _filterOptions[_filterIndex].isBeauty;

  final GlobalKey _previewKey = GlobalKey();

  // Crop state
  bool _cropping = false;
  bool _imageReady = false;
  double _imgNaturalW = 0;
  double _imgNaturalH = 0;
  Rect _cropRect = Rect.zero;
  double _displayScale = 1;
  Offset _displayOffset = Offset.zero;

  // Draw state
  bool _drawing = false;
  List<_Stroke> _strokes = [];
  List<_Stroke> _strokesSnapshotBeforeDraw = [];
  Color _currentColor = Colors.red;
  _BrushStyle _currentBrushStyle = _BrushStyle.pen;

  @override
  void initState() {
    super.initState();
    final index = FFAppState().storyDraftEditingIndex;
    final originals = FFAppState().storyDraftOriginalImages;
    final edited = FFAppState().storyDraftEditedImages;

    final useEdited =
        index >= 0 && index < edited.length && edited[index].isNotEmpty;
    final source = useEdited
        ? edited[index]
        : (index >= 0 && index < originals.length ? originals[index] : '');

    _sourceBytes = source.isNotEmpty ? base64Decode(source) : Uint8List(0);
    _loadImageSize();
  }

  Future<void> _loadImageSize() async {
    if (_sourceBytes.isEmpty) return;
    final completer = Completer<ui.Image>();
    ui.decodeImageFromList(_sourceBytes, completer.complete);
    final image = await completer.future;
    if (!mounted) return;
    setState(() {
      _imgNaturalW = image.width.toDouble();
      _imgNaturalH = image.height.toDouble();
      _imageReady = true;
    });
    // Phones: prepare Beauty in the background so choosing it is instant.
    if (!kIsWeb) _applyBeauty();
  }

  void _addSticker(String emoji) {
    final s = _StickerInstance(emoji: emoji, offset: const Offset(90, 170));
    if (s.isArrow) s.color = const Color(0xFFD946EF);
    setState(() {
      _stickers.add(s);
      _showStickerPicker = false;
      // The arrow can be coloured: show its tools right away.
      if (s.isArrow) _selectedText = s;
    });
  }

  Future<void> _selectFilter(int i) async {
    setState(() => _filterIndex = i);
    if (_filterOptions[i].isBeauty) {
      await _applyBeauty();
    }
  }

  Future<void> _applyBeauty() async {
    if (_beautyBytes != null || _beautyProcessing) return;
    setState(() => _beautyProcessing = true);
    final src = _sourceBytes;
    final bytes = await compute(_beautyProcessBytes, src);
    if (!mounted) return;
    if (!identical(src, _sourceBytes)) {
      // The photo was cropped meanwhile: prepare again if still chosen.
      setState(() => _beautyProcessing = false);
      if (_filterOptions[_filterIndex].isBeauty) _applyBeauty();
      return;
    }
    setState(() {
      _beautyBytes = bytes;
      _beautyProcessing = false;
    });
  }

  Widget _filteredImage({BoxFit fit = BoxFit.contain}) {
    final option = _filterOptions[_filterIndex];

    if (option.isBeauty) {
      if (_beautyBytes != null) {
        return Image.memory(_beautyBytes!, fit: fit, gaplessPlayback: true);
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.memory(_sourceBytes, fit: fit),
          if (_beautyProcessing)
            Container(
              color: Colors.black38,
              alignment: Alignment.center,
              child: const CircularProgressIndicator(color: Colors.white),
            ),
        ],
      );
    }

    // Same widget tree for every colour filter, so switching is instant.
    return ColorFiltered(
      colorFilter: ColorFilter.matrix(option.matrix ?? _identityMatrix),
      child: Image.memory(_sourceBytes, fit: fit, gaplessPlayback: true),
    );
  }

  Future<Uint8List?> _capturePreview() async {
    final ctx = _previewKey.currentContext;
    if (ctx == null) return null;
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    return byteData.buffer.asUint8List();
  }

  void _startCrop() {
    if (!_imageReady) return;
    setState(() {
      _cropping = true;
      _drawing = false;
      _showStickerPicker = false;
      _cropRect = Rect.zero;
    });
  }

  void _cancelCrop() {
    setState(() {
      _cropRect = Rect.zero;
      _cropping = false;
    });
  }

  Future<void> _confirmCrop() async {
    if (_displayScale == 0 || _cropRect == Rect.zero) {
      setState(() => _cropping = false);
      return;
    }

    final decoded = imglib.decodeImage(_sourceBytes);
    if (decoded == null) {
      setState(() => _cropping = false);
      return;
    }

    final x =
        (_cropRect.left / _displayScale).round().clamp(0, decoded.width - 1);
    final y =
        (_cropRect.top / _displayScale).round().clamp(0, decoded.height - 1);
    final w =
        (_cropRect.width / _displayScale).round().clamp(1, decoded.width - x);
    final h =
        (_cropRect.height / _displayScale).round().clamp(1, decoded.height - y);

    final cropped = imglib.copyCrop(decoded, x: x, y: y, width: w, height: h);
    final newBytes = Uint8List.fromList(imglib.encodePng(cropped));

    if (!mounted) return;
    setState(() {
      _sourceBytes = newBytes;
      _imgNaturalW = w.toDouble();
      _imgNaturalH = h.toDouble();
      _cropRect = Rect.zero;
      _stickers.clear();
      _strokes.clear();
      _beautyBytes = null;
      _cropping = false;
    });
  }

  void _startDraw() {
    setState(() {
      _drawing = true;
      _cropping = false;
      _showStickerPicker = false;
      _strokesSnapshotBeforeDraw = List<_Stroke>.from(_strokes);
    });
  }

  void _cancelDraw() {
    setState(() {
      _strokes = List<_Stroke>.from(_strokesSnapshotBeforeDraw);
      _drawing = false;
    });
  }

  void _confirmDraw() {
    setState(() => _drawing = false);
  }

  void _pickColorAt(double y, double height) {
    final clampedY = y.clamp(0.0, height);
    final t = clampedY / height;
    final stops = [
      Colors.white,
      Colors.red,
      Colors.orange,
      Colors.yellow,
      Colors.green,
      Colors.cyan,
      Colors.blue,
      Colors.purple,
      Colors.pink,
      Colors.black,
    ];
    final segment = t * (stops.length - 1);
    final index = segment.floor().clamp(0, stops.length - 2);
    final localT = segment - index;
    final color = Color.lerp(stops[index], stops[index + 1], localT)!;
    setState(() => _currentColor = color);
  }

  Widget _colorSlider() {
    const sliderHeight = 220.0;
    return Container(
      width: 28,
      height: sliderHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white, width: 2),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white,
            Colors.red,
            Colors.orange,
            Colors.yellow,
            Colors.green,
            Colors.cyan,
            Colors.blue,
            Colors.purple,
            Colors.pink,
            Colors.black,
          ],
        ),
      ),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (details) =>
            _pickColorAt(details.localPosition.dy, sliderHeight),
        onTapDown: (details) =>
            _pickColorAt(details.localPosition.dy, sliderHeight),
        child: const SizedBox.expand(),
      ),
    );
  }

  Widget _cropOverlay() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth;
        final maxH = constraints.maxHeight;
        if (_imgNaturalW == 0 || _imgNaturalH == 0) {
          return const SizedBox.shrink();
        }

        _displayScale = math.min(maxW / _imgNaturalW, maxH / _imgNaturalH);
        final dispW = _imgNaturalW * _displayScale;
        final dispH = _imgNaturalH * _displayScale;
        _displayOffset = Offset((maxW - dispW) / 2, (maxH - dispH) / 2);

        if (_cropRect == Rect.zero) {
          const inset = 24.0;
          final safeInsetW = math.min(inset, dispW / 4);
          final safeInsetH = math.min(inset, dispH / 4);
          _cropRect = Rect.fromLTWH(
            safeInsetW,
            safeInsetH,
            dispW - safeInsetW * 2,
            dispH - safeInsetH * 2,
          );
        }

        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: _displayOffset.dx,
              top: _displayOffset.dy,
              width: dispW,
              height: dispH,
              child: Image.memory(_sourceBytes, fit: BoxFit.fill),
            ),
            Positioned(
              left: _displayOffset.dx + _cropRect.left,
              top: _displayOffset.dy + _cropRect.top,
              width: _cropRect.width,
              height: _cropRect.height,
              child: GestureDetector(
                onPanUpdate: (details) {
                  setState(() {
                    var newLeft = _cropRect.left + details.delta.dx;
                    var newTop = _cropRect.top + details.delta.dy;
                    newLeft = newLeft.clamp(0.0, dispW - _cropRect.width);
                    newTop = newTop.clamp(0.0, dispH - _cropRect.height);
                    _cropRect = Rect.fromLTWH(
                        newLeft, newTop, _cropRect.width, _cropRect.height);
                  });
                },
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                ),
              ),
            ),
            Positioned(
              left: _displayOffset.dx + _cropRect.right - 22,
              top: _displayOffset.dy + _cropRect.bottom - 22,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (details) {
                  setState(() {
                    final newW = (_cropRect.width + details.delta.dx)
                        .clamp(40.0, dispW - _cropRect.left);
                    final newH = (_cropRect.height + details.delta.dy)
                        .clamp(40.0, dispH - _cropRect.top);
                    _cropRect = Rect.fromLTWH(
                        _cropRect.left, _cropRect.top, newW, newH);
                  });
                },
                child: Container(
                  width: 44,
                  height: 44,
                  color: Colors.transparent,
                  alignment: Alignment.center,
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: const Color(0xFF935CCC),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _next() async {
    if (_capturing || _beautyBusy || _sourceBytes.isEmpty) return;

    // IMPORTANT: capture the preview WHILE it is still on screen, before
    // switching to the loading spinner. If we flip `_capturing` first,
    // the RepaintBoundary is removed from the tree and capture silently
    // falls back to the plain, unedited source bytes.
    // Drop the text selection frame so it is not in the picture.
    if (_selectedText != null) {
      setState(() => _selectedText = null);
      await WidgetsBinding.instance.endOfFrame;
    }
    final captured = await _capturePreview();

    setState(() => _capturing = true);

    final bytesToSave = captured ?? _sourceBytes;
    final base64Str = base64Encode(bytesToSave);

    final index = FFAppState().storyDraftEditingIndex;
    final edited = List<String>.from(FFAppState().storyDraftEditedImages);
    if (index >= 0 && index < edited.length) {
      edited[index] = base64Str;
      FFAppState().storyDraftEditedImages = edited;
    }

    if (!mounted) return;
    setState(() => _capturing = false);
    widget.onPosted();
  }

  @override
  Widget build(BuildContext context) {
    if (_sourceBytes.isEmpty) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: Container(
          color: Colors.black,
          alignment: Alignment.center,
          child: Text(tr('No image selected'),
              style: TextStyle(color: Colors.white70)),
        ),
      );
    }

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Container(
        color: Colors.black,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: _cropping
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          InkWell(
                            onTap: _cancelCrop,
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(
                                color: Colors.white24,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              alignment: Alignment.center,
                              child: const Icon(Icons.close,
                                  color: Colors.white, size: 20),
                            ),
                          ),
                          Text(tr('Crop'),
                              style: TextStyle(
                                  color: Colors.white70, fontSize: 14)),
                          InkWell(
                            onTap: _confirmCrop,
                            child: Container(
                              width: 36,
                              height: 36,
                              decoration: const BoxDecoration(
                                color: Color(0xFF935CCC),
                                shape: BoxShape.circle,
                              ),
                              alignment: Alignment.center,
                              child: const Icon(Icons.check,
                                  color: Colors.white, size: 20),
                            ),
                          ),
                        ],
                      )
                    : _drawing
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              InkWell(
                                onTap: _cancelDraw,
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.close,
                                      color: Colors.white, size: 20),
                                ),
                              ),
                              Text(tr('Draw'),
                                  style: TextStyle(
                                      color: Colors.white70, fontSize: 14)),
                              Row(mainAxisSize: MainAxisSize.min, children: [
                              // Undo: removes only the last stroke.
                              InkWell(
                                onTap: _strokes.length >
                                        _strokesSnapshotBeforeDraw.length
                                    ? () => setState(() {
                                          _strokes = List<_Stroke>.from(
                                              _strokes)
                                            ..removeLast();
                                        })
                                    : null,
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(Icons.undo_rounded,
                                      color: _strokes.length >
                                              _strokesSnapshotBeforeDraw.length
                                          ? Colors.white
                                          : Colors.white38,
                                      size: 20),
                                ),
                              ),
                              const SizedBox(width: 12),
                              InkWell(
                                onTap: _confirmDraw,
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: const BoxDecoration(
                                    color: Color(0xFF935CCC),
                                    shape: BoxShape.circle,
                                  ),
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.check,
                                      color: Colors.white, size: 20),
                                ),
                              ),
                              ]),
                            ],
                          )
                        : Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              InkWell(
                                onTap: () => widget.onClose(),
                                child: Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: Colors.white24,
                                    borderRadius: BorderRadius.circular(18),
                                  ),
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.close,
                                      color: Colors.white, size: 20),
                                ),
                              ),
                              Text(tr('Edit photo'),
                                  style: TextStyle(
                                      color: Colors.white70, fontSize: 14)),
                              Row(
                                children: [
                                  InkWell(
                                    onTap: _addText,
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white24,
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      alignment: Alignment.center,
                                      child: const Icon(Icons.text_fields,
                                          color: Colors.white, size: 20),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  InkWell(
                                    onTap: _startCrop,
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white24,
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      alignment: Alignment.center,
                                      child: const Icon(Icons.crop,
                                          color: Colors.white, size: 20),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  InkWell(
                                    onTap: _startDraw,
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: Colors.white24,
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      alignment: Alignment.center,
                                      child: const Icon(Icons.edit_outlined,
                                          color: Colors.white, size: 20),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  InkWell(
                                    onTap: () => setState(() =>
                                        _showStickerPicker =
                                            !_showStickerPicker),
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: _showStickerPicker
                                            ? const Color(0xFF935CCC)
                                            : Colors.white24,
                                        borderRadius: BorderRadius.circular(18),
                                      ),
                                      alignment: Alignment.center,
                                      child: const Icon(
                                          Icons.emoji_emotions_outlined,
                                          color: Colors.white,
                                          size: 20),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
              ),
              Expanded(
                child: _capturing
                    ? const Center(
                        child: CircularProgressIndicator(color: Colors.white),
                      )
                    : _cropping
                        ? Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 28, vertical: 28),
                            child: _cropOverlay(),
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Stack(
                              children: [
                                RepaintBoundary(
                                  key: _previewKey,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(16),
                                    child: Stack(
                                      fit: StackFit.passthrough,
                                      children: [
                                        _filteredImage(),
                                        Positioned.fill(
                                          child: CustomPaint(
                                            painter: _DrawingPainter(_strokes),
                                          ),
                                        ),
                                        ..._stickers.map(
                                          (s) => Positioned(
                                            left: s.offset.dx,
                                            top: s.offset.dy,
                                            child: GestureDetector(
                                              behavior:
                                                  HitTestBehavior.translucent,
                                              onTap: (s.isText || s.isArrow)
                                                  ? () => setState(() =>
                                                      _selectedText = s)
                                                  : null,
                                              onScaleStart: (details) {
                                                s.gestureBaseScale = s.scale;
                                                s.gestureBaseRotation =
                                                    s.rotation;
                                              },
                                              onScaleUpdate: (details) {
                                                setState(() {
                                                  s.offset +=
                                                      details.focalPointDelta;
                                                  if (details.pointerCount >
                                                      1) {
                                                    s.scale =
                                                        (s.gestureBaseScale *
                                                                details.scale)
                                                            .clamp(0.3, 5.0);
                                                    // Twist to turn (360°).
                                                    s.rotation =
                                                        s.gestureBaseRotation +
                                                            details.rotation;
                                                  }
                                                });
                                              },
                                              onLongPress: () {
                                                setState(() {
                                                  _stickers.remove(s);
                                                  if (identical(
                                                      _selectedText, s)) {
                                                    _selectedText = null;
                                                  }
                                                });
                                              },
                                              child: Transform.rotate(
                                                angle: s.rotation,
                                                child: s.isArrow
                                                    ? Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .all(10),
                                                        child: neonArrow(
                                                            s.color,
                                                            120 * s.scale),
                                                      )
                                                    : s.isText
                                                  ? Container(
                                                      padding:
                                                          const EdgeInsets.all(
                                                              6),
                                                      decoration: BoxDecoration(
                                                        border: identical(
                                                                _selectedText,
                                                                s)
                                                            ? Border.all(
                                                                color: Colors
                                                                    .white70)
                                                            : null,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(6),
                                                      ),
                                                      child: Text(
                                                        s.emoji,
                                                        style: imageTextStyle(
                                                            s.font,
                                                            28 * s.scale,
                                                            s.color),
                                                      ),
                                                    )
                                                  : SizedBox(
                                                      width: 120 *
                                                          s.scale.clamp(
                                                              1.0, 5.0),
                                                      height: 120 *
                                                          s.scale.clamp(
                                                              1.0, 5.0),
                                                      child: Center(
                                                        child: Text(
                                                          s.emoji,
                                                          style: TextStyle(
                                                              fontSize:
                                                                  40 * s.scale),
                                                        ),
                                                      ),
                                                    )),
                                            ),
                                          ),
                                        ),
                                        if (_drawing)
                                          Positioned.fill(
                                            child: GestureDetector(
                                              behavior: HitTestBehavior.opaque,
                                              onPanStart: (details) {
                                                setState(() {
                                                  _strokes = List<_Stroke>.from(
                                                      _strokes)
                                                    ..add(_Stroke(
                                                        color: _currentColor,
                                                        style:
                                                            _currentBrushStyle));
                                                  _strokes.last.points.add(
                                                      details.localPosition);
                                                });
                                              },
                                              onPanUpdate: (details) {
                                                setState(() {
                                                  _strokes.last.points.add(
                                                      details.localPosition);
                                                });
                                              },
                                              child: const SizedBox.expand(),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (_drawing)
                                  Positioned(
                                    right: 8,
                                    top: 20,
                                    child: _colorSlider(),
                                  ),
                              ],
                            ),
                          ),
              ),
              if (!_cropping && !_drawing && _selectedText != null)
                _textTools(_selectedText!),
              if (!_cropping &&
                  !_drawing &&
                  _showStickerPicker &&
                  _selectedText == null)
                SizedBox(
                  height: 56,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _stickerEmojis.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, i) => InkWell(
                      onTap: () => _addSticker(_stickerEmojis[i]),
                      child: Center(
                        child: _stickerEmojis[i] == kNeonArrow
                            ? neonArrow(const Color(0xFFD946EF), 40)
                            : Text(
                                _stickerEmojis[i],
                                style: const TextStyle(fontSize: 32),
                              ),
                      ),
                    ),
                  ),
                ),
              if (!_cropping && !_drawing) const SizedBox(height: 12),
              if (!_cropping && !_drawing)
                SizedBox(
                  height: 76,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: _filterOptions.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (context, i) {
                      final option = _filterOptions[i];
                      final selected = i == _filterIndex;
                      return InkWell(
                        onTap: () => _selectFilter(i),
                        borderRadius: BorderRadius.circular(12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 48,
                              height: 48,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: selected
                                      ? const Color(0xFF935CCC)
                                      : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: option.isBeauty
                                    ? Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Image.memory(_sourceBytes,
                                              fit: BoxFit.cover,
                                              cacheWidth: 160),
                                          Container(
                                            color: Colors.black26,
                                            alignment: Alignment.center,
                                            child: const Icon(
                                                Icons.auto_awesome,
                                                color: Colors.white,
                                                size: 18),
                                          ),
                                        ],
                                      )
                                    : option.matrix == null
                                        ? Image.memory(_sourceBytes,
                                            fit: BoxFit.cover,
                                            cacheWidth: 160)
                                        : ColorFiltered(
                                            colorFilter: ColorFilter.matrix(
                                                option.matrix!),
                                            child: Image.memory(_sourceBytes,
                                                fit: BoxFit.cover,
                                                cacheWidth: 160),
                                          ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              option.name,
                              style: TextStyle(
                                color: selected
                                    ? const Color(0xFF935CCC)
                                    : Colors.white70,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              if (_drawing)
                SizedBox(
                  height: 64,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: _brushOptions.map((opt) {
                      final selected = _currentBrushStyle == opt.style;
                      return InkWell(
                        onTap: () =>
                            setState(() => _currentBrushStyle = opt.style),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: selected
                                ? const Color(0xFF935CCC)
                                : Colors.white24,
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Icon(opt.icon, color: Colors.white, size: 20),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              if (!_cropping) const SizedBox(height: 16),
              if (!_cropping && !_drawing)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: InkWell(
                    onTap: (_capturing || _beautyBusy) ? null : _next,
                    borderRadius: BorderRadius.circular(28),
                    child: Container(
                      width: double.infinity,
                      height: 52,
                      decoration: BoxDecoration(
                        color: const Color(0xFF935CCC),
                        borderRadius: BorderRadius.circular(28),
                      ),
                      alignment: Alignment.center,
                      child: (_capturing || _beautyBusy)
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : Text(tr('Next'),
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 16)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
