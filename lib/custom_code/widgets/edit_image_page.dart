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

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crop_your_image/crop_your_image.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/rendering.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:gal/gal.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

class _TextLayer {
  _TextLayer({
    required this.id,
    required this.text,
    required this.position,
    this.color = Colors.white,
    this.fontSize = 28.0,
    this.font = 0,
    this.emoji = false,
    this.arrow = false,
  });

  final String id;
  String text;
  Offset position;
  Color color;
  double fontSize;
  int font;

  /// Emoji/sticker layer (no colour or font, only size and place).
  final bool emoji;

  /// Neon arrow (colour, size, place and turn).
  final bool arrow;

  /// Turn, in radians (two-finger twist).
  double rotation = 0;
}

/// Fonts for text on images.
const List<String> kImageTextFonts = [
  'Default',
  'Serif',
  'Script',
  'Mono',
  'Bold',
];

TextStyle imageTextStyle(int font, double size, Color color) {
  final base = TextStyle(
    color: color,
    fontSize: size,
    fontWeight: FontWeight.bold,
    shadows: const [
      Shadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 1)),
    ],
  );
  switch (font) {
    case 1:
      return GoogleFonts.playfairDisplay(textStyle: base);
    case 2:
      return GoogleFonts.dancingScript(textStyle: base);
    case 3:
      return GoogleFonts.robotoMono(textStyle: base);
    case 4:
      return GoogleFonts.bebasNeue(
          textStyle: base.copyWith(fontWeight: FontWeight.w400));
    default:
      return base;
  }
}

/// Marker for the neon arrow in emoji lists.
const String kNeonArrow = '__arrow__';

/// Emojis to put on an image (the neon arrow and hands first, to point).
const List<String> kImageEmojis = [
  kNeonArrow, '👆', '👇', '👈', '👉', '⭕', '❌', '✅', '⬛', '⬜', '🟥', '🟪', '⭐', '❤️',
  '🔥', '😂', '😍', '👍', '🎉', '😢', '👏', '😎', '🙈', '💯', '⚠️', '📍',
];

/// A thin glowing arrow pointing up (turn it with two fingers).
class NeonArrowPainter extends CustomPainter {
  NeonArrowPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final head = w * 0.9;
    final path = Path()
      ..moveTo(w / 2, h - 2)
      ..lineTo(w / 2, 4)
      ..moveTo(w / 2 - head / 2, head * 0.55)
      ..lineTo(w / 2, 4)
      ..lineTo(w / 2 + head / 2, head * 0.55);
    final stroke = (w * 0.09).clamp(2.0, 14.0);
    // Outer glow, coloured tube, bright core.
    canvas.drawPath(
        path,
        Paint()
          ..color = color.withOpacity(0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 2.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, stroke * 1.2));
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 1.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
    canvas.drawPath(
        path,
        Paint()
          ..color = Colors.white.withOpacity(0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke * 0.45
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(NeonArrowPainter old) => old.color != color;
}

/// The neon arrow at a given height.
Widget neonArrow(Color color, double height) => SizedBox(
      width: height * 0.38,
      height: height,
      child: CustomPaint(painter: NeonArrowPainter(color)),
    );

class _Stroke {
  _Stroke(this.color, this.width) : points = [];
  final Color color;
  final double width;
  final List<Offset> points;
}

class _DrawPainter extends CustomPainter {
  _DrawPainter(this.strokes);
  final List<_Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;
      for (var i = 0; i < stroke.points.length - 1; i++) {
        canvas.drawLine(stroke.points[i], stroke.points[i + 1], paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DrawPainter oldDelegate) => true;
}

Uint8List _rotateBytes90(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  final rotated = img.copyRotate(decoded, angle: 90);
  return Uint8List.fromList(img.encodeJpg(rotated, quality: 92));
}

/// Full-screen image editor.
///
/// Pushed directly with Navigator.push from other custom widgets (the
/// multi-image preview screen, and the sent-image viewer) - it is never
/// placed on a Canvas page.
///
/// [imageBytes] must already be resolved to bytes by the caller (from a local
/// file, a gallery asset, or a downloaded network image).
///
/// [mode] is either: - 'batchPreview': shows a checkmark. Saves the edit and
/// hands it back to the caller via [onSaved] - no network call happens here.
/// - 'resend': shows a paper-plane. Uploads and sends a brand new message
/// directly to [conversationId] as [currentUserId].
class EditImagePage extends StatefulWidget {
  const EditImagePage({
    super.key,
    this.width,
    this.height,
    required this.imageBytes,
    required this.mode,
    this.conversationId,
    this.currentUserId,
    this.initialCaption = '',
    this.onSaved,
  });

  final double? width;
  final double? height;
  final dynamic imageBytes;
  final String mode;
  final String? conversationId;
  final String? currentUserId;
  final String initialCaption;

  /// Required when mode == 'batchPreview'.
  final Future Function(
    dynamic editedBytes,
    String caption,
    String? voiceNotePath,
    int voiceNoteSeconds,
  )? onSaved;

  @override
  State<EditImagePage> createState() => _EditImagePageState();
}

class _EditImagePageState extends State<EditImagePage> {
  double _scaleBase = 28;
  late Uint8List _baseImage;
  double? _imgWidth;
  double? _imgHeight;

  final GlobalKey _boundaryKey = GlobalKey();
  final CropController _cropController = CropController();
  late final TextEditingController _captionController;

  bool _cropping = false;
  bool _drawMode = false;
  bool _recordingVoice = false;
  bool _rotating = false;
  bool _saving = false;

  Color _drawColor = Colors.redAccent;

  static const List<Color> _drawColorChoices = [
    Colors.redAccent,
    Colors.orangeAccent,
    Colors.yellowAccent,
    Colors.greenAccent,
    Colors.blueAccent,
    Colors.white,
    Colors.black,
  ];

  String? _voiceNotePath;
  int _voiceNoteSeconds = 0;

  final List<_TextLayer> _textLayers = [];
  final List<_Stroke> _strokes = [];
  _Stroke? _activeStroke;

  /// Text or emoji being moved / resized / coloured.
  _TextLayer? _selected;
  double _rotBase = 0;

  /// Added text, emojis and drawings, newest last (for Undo).
  final List<Object> _history = [];

  static const List<Color> _textColors = [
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

  void _undo() {
    if (_history.isEmpty) return;
    setState(() {
      final last = _history.removeLast();
      if (last is _TextLayer) {
        _textLayers.remove(last);
        if (identical(_selected, last)) _selected = null;
      } else if (last is _Stroke) {
        _strokes.remove(last);
      } else if (last is Uint8List) {
        // A crop or rotate: go back to the image before it.
        _baseImage = last;
        _decodeDimensions();
      }
    });
  }

  void _removeLayer(_TextLayer t) {
    setState(() {
      _textLayers.remove(t);
      _history.remove(t);
      if (identical(_selected, t)) _selected = null;
    });
  }

  Future<void> _addEmoji() async {
    final e = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
          child: GridView.count(
            shrinkWrap: true,
            crossAxisCount: 8,
            children: [
              for (final em in kImageEmojis)
                InkWell(
                  onTap: () => Navigator.pop(c, em),
                  child: Center(
                      child: em == kNeonArrow
                          ? neonArrow(const Color(0xFFD946EF), 34)
                          : Text(em, style: const TextStyle(fontSize: 28))),
                ),
            ],
          ),
        ),
      ),
    );
    if (e == null) return;
    final isArrow = e == kNeonArrow;
    final layer = _TextLayer(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: isArrow ? '' : e,
      position: const Offset(80, 160),
      fontSize: isArrow ? 140 : 64,
      emoji: !isArrow,
      arrow: isArrow,
      color: isArrow ? const Color(0xFFD946EF) : Colors.white,
    );
    setState(() {
      _drawMode = false;
      _textLayers.add(layer);
      _history.add(layer);
      _selected = layer;
    });
  }

  bool get _hasEdits =>
      _history.isNotEmpty ||
      _textLayers.isNotEmpty ||
      _strokes.isNotEmpty ||
      _voiceNotePath != null ||
      _captionController.text.trim().isNotEmpty ||
      !identical(_baseImage, widget.imageBytes);

  @override
  void initState() {
    super.initState();
    _baseImage = widget.imageBytes as Uint8List;
    _captionController = TextEditingController(text: widget.initialCaption);
    _decodeDimensions();
  }

  @override
  void dispose() {
    _captionController.dispose();
    super.dispose();
  }

  Future<void> _decodeDimensions() async {
    final descriptor = await ui.instantiateImageCodec(_baseImage);
    final frame = await descriptor.getNextFrame();
    if (!mounted) return;
    setState(() {
      _imgWidth = frame.image.width.toDouble();
      _imgHeight = frame.image.height.toDouble();
    });
  }

  Future<void> _rotate() async {
    setState(() => _rotating = true);
    final rotated = await compute(_rotateBytes90, _baseImage);
    if (!mounted) return;
    setState(() {
      _history.add(_baseImage);
      _baseImage = rotated;
      _rotating = false;
    });
    await _decodeDimensions();
  }

  Future<void> _addTextLayer() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(tr('Add text'), style: TextStyle(color: Colors.white)),
        content: TextField(
  textCapitalization: TextCapitalization.sentences,
          controller: controller,
          autofocus: true,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: tr('Type something...'),
            hintStyle: TextStyle(color: Colors.white54),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child:
                Text(tr('Cancel'), style: TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: Text(tr('Add')),
          ),
        ],
      ),
    );
    if (text == null || text.isEmpty) return;
    final layer = _TextLayer(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: text,
      position: const Offset(60, 200),
    );
    setState(() {
      _drawMode = false;
      _textLayers.add(layer);
      _history.add(layer);
      _selected = layer;
    });
  }

  Future<bool> _confirmDiscard() async {
    if (!_hasEdits) return true;
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: const Color(0xFF1E1E1E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(tr('Discard changes?'),
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFE05C6E)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30)),
                  ),
                  child: Text(tr('Discard'),
                      style: TextStyle(
                          color: Color(0xFFE05C6E),
                          fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(height: 10),
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: Text(tr('Keep editing'),
                    style: TextStyle(color: Colors.white70)),
              ),
            ],
          ),
        ),
      ),
    );
    return result ?? false;
  }

  Future<Uint8List> _composeFinalImage() async {
    if (_selected != null) {
      setState(() => _selected = null);
      await WidgetsBinding.instance.endOfFrame;
    }
    final boundary = _boundaryKey.currentContext!.findRenderObject()
        as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  }

  Future<void> _download() async {
    if (kIsWeb) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Download isn't available on web yet.")),
      );
      return;
    }
    final bytes = await _composeFinalImage();
    try {
      await Gal.putImageBytes(bytes);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Saved to your gallery.'))));
    } on GalException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.type.message)));
    }
  }

  Future<void> _handleDone() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final finalBytes = await _composeFinalImage();
      final caption = _captionController.text.trim();

      if (widget.mode == 'batchPreview') {
        await widget.onSaved?.call(
          finalBytes,
          caption,
          _voiceNotePath,
          _voiceNoteSeconds,
        );
        if (mounted) Navigator.pop(context);
        return;
      }

      // resend mode: upload and send directly.
      final fileName = '${DateTime.now().millisecondsSinceEpoch}.jpg';
      final path = 'chat_media/$fileName';
      await SupaFlow.client.storage.from('chat-media').uploadBinary(
            path,
            finalBytes,
            fileOptions: const FileOptions(upsert: true),
          );
      final url = SupaFlow.client.storage.from('chat-media').getPublicUrl(path);

      await sendStagedImageMessages(
        widget.conversationId!,
        widget.currentUserId!,
        [url],
        caption,
        null,
        null,
        false,
      );

      if (_voiceNotePath != null) {
        final voiceUrl = await uploadVoiceNote(_voiceNotePath!);
        if (voiceUrl != null && voiceUrl.isNotEmpty) {
          await MessagesTable().insert({
            'conversation_id': widget.conversationId,
            'sender_id': widget.currentUserId,
            'message_type': 'voice_note',
            'media_url': voiceUrl,
            'duration_seconds': _voiceNoteSeconds,
          });
        }
      }

      if (mounted) {
        // resend mode is opened from the sent-image full-screen viewer, which
        // was itself pushed on top of the chat page. Pop both routes so the
        // user lands back on the chat page immediately, not the viewer.
        Navigator.of(context)
          ..pop()
          ..pop();
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// Colour, font and size for the chosen text (size only for emojis).
  Widget _textTools(_TextLayer t) {
    Widget dot(Color c) => GestureDetector(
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
        );
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
          color: Colors.black54, borderRadius: BorderRadius.circular(16)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (!t.emoji)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [for (final c in _textColors) dot(c)]),
          ),
        if (!t.emoji && !t.arrow) ...[
          const SizedBox(height: 6),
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
        ],
        Row(children: [
          const Icon(Icons.text_decrease, color: Colors.white70, size: 18),
          Expanded(
            child: Slider(
              value: t.fontSize.clamp(10.0, 400.0),
              min: 10,
              max: 400,
              activeColor: const Color(0xFF935CCC),
              onChanged: (v) => setState(() => t.fontSize = v),
            ),
          ),
          const Icon(Icons.text_increase, color: Colors.white70, size: 18),
          IconButton(
            tooltip: 'Remove',
            icon: const Icon(Icons.delete_outline, color: Colors.white70),
            onPressed: () => _removeLayer(t),
          ),
        ]),
      ]),
    );
  }

  Widget _iconCircle({required Widget icon, required VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        width: 40.0,
        height: 40.0,
        decoration: BoxDecoration(
          color: FlutterFlowTheme.of(context).primaryBackground,
          shape: BoxShape.circle,
        ),
        child: Center(child: icon),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _imgWidth != null && _imgHeight != null;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: WillPopScope(
        onWillPop: () async {
          if (_cropping) {
            setState(() => _cropping = false);
            return false;
          }
          return _confirmDiscard();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: !ready
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.white))
                : Column(
                    mainAxisSize: MainAxisSize.max,
                    children: [
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: _cropping
                                  ? Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 24.0, vertical: 40.0),
                                      child: Crop(
                                        controller: _cropController,
                                        image: _baseImage,
                                        onCropped: (result) {
                                          switch (result) {
                                            case CropSuccess(
                                                :final croppedImage
                                              ):
                                              setState(() {
                                                _history.add(_baseImage);
                                                _baseImage = croppedImage;
                                                _cropping = false;
                                              });
                                              _decodeDimensions();
                                            case CropFailure():
                                              setState(() => _cropping = false);
                                          }
                                        },
                                      ),
                                    )
                                  : Center(
                                      child: AspectRatio(
                                        aspectRatio: _imgWidth! / _imgHeight!,
                                        child: RepaintBoundary(
                                          key: _boundaryKey,
                                          child: Stack(
                                            children: [
                                              Positioned.fill(
                                                child: Image.memory(_baseImage,
                                                    fit: BoxFit.cover),
                                              ),
                                              Positioned.fill(
                                                child: CustomPaint(
                                                  painter: _DrawPainter([
                                                    ..._strokes,
                                                    if (_activeStroke != null)
                                                      _activeStroke!,
                                                  ]),
                                                ),
                                              ),
                                              if (_drawMode)
                                                Positioned.fill(
                                                  child: GestureDetector(
                                                    onPanStart: (details) {
                                                      _activeStroke = _Stroke(
                                                          _drawColor, 5.0)
                                                        ..points.add(details
                                                            .localPosition);
                                                      setState(() {});
                                                    },
                                                    onPanUpdate: (details) {
                                                      _activeStroke?.points.add(
                                                          details
                                                              .localPosition);
                                                      setState(() {});
                                                    },
                                                    onPanEnd: (_) {
                                                      if (_activeStroke !=
                                                          null) {
                                                        _strokes.add(
                                                            _activeStroke!);
                                                        _history.add(
                                                            _activeStroke!);
                                                        _activeStroke = null;
                                                      }
                                                      setState(() {});
                                                    },
                                                  ),
                                                ),
                                              // Move / pinch the chosen text
                                              // or emoji from anywhere on the
                                              // picture; tap empty space to
                                              // let go of it.
                                              if (!_drawMode)
                                                Positioned.fill(
                                                  child: GestureDetector(
                                                    behavior: HitTestBehavior
                                                        .translucent,
                                                    onTap: () => setState(
                                                        () => _selected = null),
                                                    onScaleStart: (_) {
                                                      final t = _selected;
                                                      if (t != null) {
                                                        _scaleBase = t.fontSize;
                                                        _rotBase = t.rotation;
                                                      }
                                                    },
                                                    onScaleUpdate: (d) {
                                                      final t = _selected;
                                                      if (t == null) return;
                                                      setState(() {
                                                        t.position +=
                                                            d.focalPointDelta;
                                                        if (d.pointerCount > 1) {
                                                          t.fontSize =
                                                              (_scaleBase *
                                                                      d.scale)
                                                                  .clamp(10.0,
                                                                      400.0);
                                                          // Twist to turn.
                                                          t.rotation =
                                                              _rotBase +
                                                                  d.rotation;
                                                        }
                                                      });
                                                    },
                                                  ),
                                                ),
                                              ..._textLayers.map(
                                                (t) => Positioned(
                                                  left: t.position.dx,
                                                  top: t.position.dy,
                                                  child: GestureDetector(
                                                    onTap: () => setState(
                                                        () => _selected = t),
                                                    onScaleStart: (_) {
                                                      _selected = t;
                                                      _scaleBase = t.fontSize;
                                                      _rotBase = t.rotation;
                                                      setState(() {});
                                                    },
                                                    onScaleUpdate: (details) {
                                                      setState(() {
                                                        t.position += details
                                                            .focalPointDelta;
                                                        if (details
                                                                .pointerCount >
                                                            1) {
                                                          t.fontSize =
                                                              (_scaleBase *
                                                                      details
                                                                          .scale)
                                                                  .clamp(10.0,
                                                                      400.0);
                                                          t.rotation =
                                                              _rotBase +
                                                                  details
                                                                      .rotation;
                                                        }
                                                      });
                                                    },
                                                    onLongPress: () =>
                                                        _removeLayer(t),
                                                    child: Container(
                                                      padding:
                                                          const EdgeInsets.all(
                                                              4),
                                                      decoration: BoxDecoration(
                                                        border: identical(
                                                                _selected, t)
                                                            ? Border.all(
                                                                color: Colors
                                                                    .white70,
                                                                width: 1)
                                                            : null,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(6),
                                                      ),
                                                      child: Transform.rotate(
                                                        angle: t.rotation,
                                                        child: t.arrow
                                                            ? neonArrow(
                                                                t.color,
                                                                t.fontSize)
                                                            : Text(
                                                                t.text,
                                                                style: t.emoji
                                                                    ? TextStyle(
                                                                        fontSize:
                                                                            t.fontSize)
                                                                    : imageTextStyle(
                                                                        t.font,
                                                                        t.fontSize,
                                                                        t.color),
                                                              ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                            ),
                            Positioned(
                              top: 10.0,
                              left: 16.0,
                              right: 16.0,
                              child: _cropping
                                  ? Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        _iconCircle(
                                          icon: const Icon(Icons.close,
                                              color: Colors.black),
                                          onTap: () =>
                                              setState(() => _cropping = false),
                                        ),
                                        Row(
                                          children: [
                                            _rotating
                                                ? const SizedBox(
                                                    width: 40,
                                                    height: 40,
                                                    child: Padding(
                                                      padding:
                                                          EdgeInsets.all(10),
                                                      child:
                                                          CircularProgressIndicator(
                                                              strokeWidth: 2),
                                                    ),
                                                  )
                                                : _iconCircle(
                                                    icon: const Icon(
                                                        Icons.rotate_right,
                                                        color: Colors.black),
                                                    onTap: _rotate,
                                                  ),
                                            const SizedBox(width: 15.0),
                                            _iconCircle(
                                              icon: const Icon(Icons.check,
                                                  color: Colors.black),
                                              onTap: () =>
                                                  _cropController.crop(),
                                            ),
                                          ],
                                        ),
                                      ],
                                    )
                                  : Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        _iconCircle(
                                          icon: Icon(Icons.arrow_back,
                                              color:
                                                  FlutterFlowTheme.of(context)
                                                      .primaryText,
                                              size: 24.0),
                                          onTap: () async {
                                            if (await _confirmDiscard()) {
                                              if (mounted) {
                                                Navigator.pop(context);
                                              }
                                            }
                                          },
                                        ),
                                        Row(
                                          children: [
                                            _iconCircle(
                                              icon: Icon(
                                                  Icons.download_outlined,
                                                  color: FlutterFlowTheme.of(
                                                          context)
                                                      .primaryText,
                                                  size: 24.0),
                                              onTap: _download,
                                            ),
                                            const SizedBox(width: 10.0),
                                            _iconCircle(
                                              icon: Icon(Icons.crop_rotate,
                                                  color: FlutterFlowTheme.of(
                                                          context)
                                                      .primaryText,
                                                  size: 24.0),
                                              onTap: () => setState(
                                                  () => _cropping = true),
                                            ),
                                            const SizedBox(width: 10.0),
                                            _iconCircle(
                                              icon: Icon(Icons.abc_rounded,
                                                  color: FlutterFlowTheme.of(
                                                          context)
                                                      .primaryText,
                                                  size: 26.0),
                                              onTap: _addTextLayer,
                                            ),
                                            const SizedBox(width: 10.0),
                                            _iconCircle(
                                              icon: Icon(
                                                  Icons.emoji_emotions_outlined,
                                                  color: FlutterFlowTheme.of(
                                                          context)
                                                      .primaryText,
                                                  size: 24.0),
                                              onTap: _addEmoji,
                                            ),
                                            const SizedBox(width: 10.0),
                                            _iconCircle(
                                              icon: Icon(Icons.edit,
                                                  color: _drawMode
                                                      ? const Color(0xFF935CCC)
                                                      : FlutterFlowTheme.of(
                                                              context)
                                                          .primaryText,
                                                  size: 24.0),
                                              onTap: () => setState(() {
                                                _drawMode = !_drawMode;
                                                _selected = null;
                                              }),
                                            ),
                                            if (_history.isNotEmpty) ...[
                                              const SizedBox(width: 10.0),
                                              _iconCircle(
                                                icon: Icon(Icons.undo_rounded,
                                                    color: FlutterFlowTheme.of(
                                                            context)
                                                        .primaryText,
                                                    size: 24.0),
                                                onTap: _undo,
                                              ),
                                            ],
                                          ],
                                        ),
                                      ],
                                    ),
                            ),
                            // Send (or done) when the box shows the mic.
                            if (!_cropping &&
                                !_recordingVoice &&
                                _captionController.text.trim().isEmpty &&
                                _voiceNotePath == null)
                              Positioned(
                                right: 16,
                                bottom: 12,
                                child: _saving
                                    ? const SizedBox(
                                        width: 48,
                                        height: 48,
                                        child: Padding(
                                          padding: EdgeInsets.all(12),
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white),
                                        ),
                                      )
                                    : Material(
                                        color: const Color(0xFF935CCC),
                                        shape: const CircleBorder(),
                                        child: InkWell(
                                          customBorder: const CircleBorder(),
                                          onTap: _handleDone,
                                          child: Padding(
                                            padding: const EdgeInsets.all(12),
                                            child: Icon(
                                                widget.mode == 'batchPreview'
                                                    ? Icons.check
                                                    : Icons.send_rounded,
                                                color: Colors.white,
                                                size: 24),
                                          ),
                                        ),
                                      ),
                              ),
                            if (!_drawMode &&
                                !_cropping &&
                                _selected != null)
                              Positioned(
                                top: 60.0,
                                left: 12.0,
                                right: 12.0,
                                child: _textTools(_selected!),
                              ),
                            if (_drawMode && !_cropping)
                              Positioned(
                                top: 60.0,
                                left: 16.0,
                                right: 16.0,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: _drawColorChoices.map((color) {
                                    final selected = color == _drawColor;
                                    return Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6.0),
                                      child: GestureDetector(
                                        onTap: () =>
                                            setState(() => _drawColor = color),
                                        child: Container(
                                          width: selected ? 30.0 : 24.0,
                                          height: selected ? 30.0 : 24.0,
                                          decoration: BoxDecoration(
                                            color: color,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: selected
                                                  ? Colors.white
                                                  : Colors.white54,
                                              width: selected ? 2.5 : 1.0,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (!_cropping)
                        Padding(
                          padding: const EdgeInsetsDirectional.fromSTEB(
                              15.0, 5.0, 15.0, 10.0),
                          child: Material(
                            color: Colors.transparent,
                            elevation: 0.0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(30.0),
                            ),
                            child: Container(
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: FlutterFlowTheme.of(context)
                                    .secondaryBackground,
                                borderRadius: BorderRadius.circular(30.0),
                                border: Border.all(
                                  color: FlutterFlowTheme.of(context)
                                      .primaryBackground,
                                  width: 2.0,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(6.0),
                                child: _recordingVoice
                                    ? VoiceRecorderBar(
                                        width: double.infinity,
                                        height: 56.0,
                                        onCancel: () async {
                                          setState(
                                              () => _recordingVoice = false);
                                        },
                                        onSend:
                                            (filePath, durationSeconds) async {
                                          setState(() {
                                            _voiceNotePath = filePath;
                                            _voiceNoteSeconds = durationSeconds;
                                            _recordingVoice = false;
                                          });
                                        },
                                      )
                                    : Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (_voiceNotePath != null)
                                            Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                      10, 4, 10, 4),
                                              child: Row(
                                                children: [
                                                  Icon(Icons.mic,
                                                      size: 16.0,
                                                      color:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .primary),
                                                  const SizedBox(width: 6.0),
                                                  Text(
                                                    'Voice note (${_voiceNoteSeconds}s) attached',
                                                    style: FlutterFlowTheme.of(
                                                            context)
                                                        .bodySmall,
                                                  ),
                                                  const Spacer(),
                                                  InkWell(
                                                    onTap: () => setState(() {
                                                      _voiceNotePath = null;
                                                      _voiceNoteSeconds = 0;
                                                    }),
                                                    child: const Icon(
                                                        Icons.close,
                                                        size: 16.0),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          Padding(
                                            padding: const EdgeInsetsDirectional
                                                .fromSTEB(9.0, 0.0, 9.0, 0.0),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.max,
                                              mainAxisAlignment:
                                                  MainAxisAlignment.start,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.end,
                                              children: [
                                                Expanded(
                                                  child: TextFormField(
  textCapitalization: TextCapitalization.sentences,
                                                    controller:
                                                        _captionController,
                                                    autofocus: false,
                                                    onChanged: (_) =>
                                                        setState(() {}),
                                                    decoration: InputDecoration(
                                                      isDense: true,
                                                      border: InputBorder.none,
                                                      hintText:
                                                          tr('Add a caption...'),
                                                      hintStyle:
                                                          FlutterFlowTheme.of(
                                                                  context)
                                                              .labelMedium,
                                                    ),
                                                    style: FlutterFlowTheme.of(
                                                            context)
                                                        .bodyMedium,
                                                    maxLines: 5,
                                                    minLines: 1,
                                                  ),
                                                ),
                                                // Like the chat box: mic
                                                // until something is typed,
                                                // then send.
                                                Padding(
                                                  padding:
                                                      const EdgeInsetsDirectional
                                                          .fromSTEB(
                                                          6.0, 0.0, 0.0, 6.0),
                                                  child: _saving
                                                      ? const SizedBox(
                                                          width: 26,
                                                          height: 26,
                                                          child:
                                                              CircularProgressIndicator(
                                                                  strokeWidth:
                                                                      2),
                                                        )
                                                      : (_captionController.text
                                                                  .trim()
                                                                  .isEmpty &&
                                                              _voiceNotePath ==
                                                                  null)
                                                          ? InkWell(
                                                              onTap: () =>
                                                                  setState(() =>
                                                                      _recordingVoice =
                                                                          true),
                                                              child: Icon(
                                                                  Icons
                                                                      .mic_none,
                                                                  color: FlutterFlowTheme.of(
                                                                          context)
                                                                      .primaryText,
                                                                  size: 26.0),
                                                            )
                                                          : InkWell(
                                                              onTap:
                                                                  _handleDone,
                                                              child: Icon(
                                                                widget.mode ==
                                                                        'batchPreview'
                                                                    ? Icons
                                                                        .check
                                                                    : Icons
                                                                        .send_rounded,
                                                                color: const Color(
                                                                    0xFF935CCC),
                                                                size: 26.0,
                                                              ),
                                                            ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
