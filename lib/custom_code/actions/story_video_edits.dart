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
    this.textColor = 0xFFFFFFFF,
  });

  bool muted;
  int trimStartMs;

  /// 0 means "to the end".
  int trimEndMs;
  int quarterTurns;
  String text;

  /// Vertical place of the text, 0 (top) to 1 (bottom).
  double textY;
  int textColor;

  bool get isEmpty =>
      !muted &&
      trimStartMs <= 0 &&
      trimEndMs <= 0 &&
      quarterTurns % 4 == 0 &&
      text.trim().isEmpty;

  StoryVideoEdit copy() => StoryVideoEdit(
        muted: muted,
        trimStartMs: trimStartMs,
        trimEndMs: trimEndMs,
        quarterTurns: quarterTurns,
        text: text,
        textY: textY,
        textColor: textColor,
      );

  Map<String, dynamic> toJson() => {
        'muted': muted,
        'trim_start_ms': trimStartMs,
        'trim_end_ms': trimEndMs,
        'quarter_turns': quarterTurns % 4,
        'text': text.trim(),
        'text_y': textY,
        'text_color': textColor,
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
      textColor: j['text_color'] == null ? 0xFFFFFFFF : i(j['text_color']),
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
