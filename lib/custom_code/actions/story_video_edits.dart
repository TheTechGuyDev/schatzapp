// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import 'package:flutter/material.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// Edits made to a draft video story: sound off, trim, rotation and a line
/// of text. They are saved with the story (statuses.media_edits) and the
/// story player applies them, so they work the same on phone and web.
class StoryVideoEdit {
  StoryVideoEdit({
    this.muted = false,
    this.trimStartMs = 0,
    this.trimEndMs = 0,
    this.quarterTurns = 0,
    this.text = '',
    this.textY = 0.75,
    this.textX = 0.5,
    this.textColor = 0xFFFFFFFF,
    this.cropAspect = 0,
    this.cropL = 0,
    this.cropT = 0,
    this.cropR = 1,
    this.cropB = 1,
    this.textScale = 1,
  });

  bool muted;
  int trimStartMs;

  /// 0 means "to the end".
  int trimEndMs;
  int quarterTurns;
  String text;

  /// Vertical place of the text, 0 (top) to 1 (bottom).
  double textY;

  /// Side-to-side place of the text, 0 (left) to 1 (right).
  double textX;
  int textColor;

  /// Crop shape as width / height (1 = square, 0.8 = 4:5, 16/9 = wide).
  /// 0 keeps the whole video.
  double cropAspect;

  /// Hand-made crop: the kept part of the (rotated) video, as fractions
  /// from the left/top (0) to the right/bottom (1).
  double cropL, cropT, cropR, cropB;

  bool get hasCropRect =>
      cropL > 0.001 || cropT > 0.001 || cropR < 0.999 || cropB < 0.999;

  /// Text size (pinch on the text to change it).
  double textScale;

  bool get isEmpty =>
      !muted &&
      trimStartMs <= 0 &&
      trimEndMs <= 0 &&
      quarterTurns % 4 == 0 &&
      cropAspect <= 0 &&
      !hasCropRect &&
      text.trim().isEmpty;

  StoryVideoEdit copy() => StoryVideoEdit(
        muted: muted,
        trimStartMs: trimStartMs,
        trimEndMs: trimEndMs,
        quarterTurns: quarterTurns,
        text: text,
        textY: textY,
        textX: textX,
        textColor: textColor,
        cropAspect: cropAspect,
        cropL: cropL,
        cropT: cropT,
        cropR: cropR,
        cropB: cropB,
        textScale: textScale,
      );

  Map<String, dynamic> toJson() => {
        'muted': muted,
        'trim_start_ms': trimStartMs,
        'trim_end_ms': trimEndMs,
        'quarter_turns': quarterTurns % 4,
        'text': text.trim(),
        'text_y': textY,
        'text_x': textX,
        'text_color': textColor,
        'crop_aspect': cropAspect,
        'crop_l': cropL,
        'crop_t': cropT,
        'crop_r': cropR,
        'crop_b': cropB,
        'text_scale': textScale,
      };

  static StoryVideoEdit fromJson(dynamic j) {
    if (j is! Map) return StoryVideoEdit();
    int i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    double d(dynamic v, double f) =>
        v is num ? v.toDouble() : double.tryParse('$v') ?? f;
    return StoryVideoEdit(
      muted: j['muted'] == true,
      trimStartMs: i(j['trim_start_ms']),
      trimEndMs: i(j['trim_end_ms']),
      quarterTurns: i(j['quarter_turns']) % 4,
      text: (j['text'] ?? '').toString(),
      textY: d(j['text_y'], 0.75).clamp(0.05, 0.95),
      textX: d(j['text_x'], 0.5).clamp(0.0, 1.0),
      textColor: j['text_color'] == null ? 0xFFFFFFFF : i(j['text_color']),
      cropAspect: d(j['crop_aspect'], 0).clamp(0.0, 4.0),
      cropL: d(j['crop_l'], 0).clamp(0.0, 1.0),
      cropT: d(j['crop_t'], 0).clamp(0.0, 1.0),
      cropR: d(j['crop_r'], 1).clamp(0.0, 1.0),
      cropB: d(j['crop_b'], 1).clamp(0.0, 1.0),
      textScale: d(j['text_scale'], 1).clamp(0.3, 5.0),
    );
  }
}

class StoryVideoEdits {
  static final Map<String, StoryVideoEdit> _drafts = {};

  /// Bumps whenever a draft edit changes, so previews redraw.
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  static String keyFor(String base64Video) =>
      '${base64Video.length}:${base64Video.hashCode}';

  static StoryVideoEdit draft(String base64Video) =>
      _drafts[keyFor(base64Video)]?.copy() ?? StoryVideoEdit();

  static void setDraft(String base64Video, StoryVideoEdit edit) {
    _drafts[keyFor(base64Video)] = edit;
    changed.value++;
  }

  static void clearDrafts() {
    _drafts.clear();
    changed.value++;
  }

  static final Map<String, Future<StoryVideoEdit>> _posted = {};

  /// Edits saved on a posted story (cached).
  static Future<StoryVideoEdit> forStatus(String statusId) {
    if (statusId.isEmpty) return Future.value(StoryVideoEdit());
    return _posted.putIfAbsent(statusId, () async {
      try {
        final r = await SupaFlow.client
            .from('statuses')
            .select('media_edits')
            .eq('id', statusId)
            .maybeSingle()
            .timeout(const Duration(seconds: 4));
        return StoryVideoEdit.fromJson(r?['media_edits']);
      } catch (_) {
        _posted.remove(statusId);
        return StoryVideoEdit();
      }
    });
  }
}

/// The video with its rotation and crop applied. [w] x [h] is the video's
/// own size; the result is the cropped size (centre part kept).
Widget storyVideoFrame({
  required StoryVideoEdit edit,
  required double w,
  required double h,
  required Widget video,
  bool ignoreCrop = false,
}) {
  final rotated = RotatedBox(
    quarterTurns: edit.quarterTurns,
    child: SizedBox(width: w, height: h, child: video),
  );
  if (ignoreCrop) return rotated;
  final rw = edit.quarterTurns.isOdd ? h : w;
  final rh = edit.quarterTurns.isOdd ? w : h;
  // Hand-made crop rectangle.
  if (edit.hasCropRect) {
    final l = edit.cropL.clamp(0.0, 1.0), t = edit.cropT.clamp(0.0, 1.0);
    final r = edit.cropR.clamp(l + 0.05, 1.0), b = edit.cropB.clamp(t + 0.05, 1.0);
    return SizedBox(
      width: (r - l) * rw,
      height: (b - t) * rh,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: rw,
          maxWidth: rw,
          minHeight: rh,
          maxHeight: rh,
          child: Transform.translate(
            offset: Offset(-l * rw, -t * rh),
            child: rotated,
          ),
        ),
      ),
    );
  }
  final a = edit.cropAspect;
  if (a <= 0) return rotated;
  var cw = rw;
  var ch = rw / a;
  if (ch > rh) {
    ch = rh;
    cw = rh * a;
  }
  return SizedBox(
    width: cw,
    height: ch,
    child: ClipRect(
      child: OverflowBox(
        minWidth: rw,
        maxWidth: rw,
        minHeight: rh,
        maxHeight: rh,
        child: rotated,
      ),
    ),
  );
}
