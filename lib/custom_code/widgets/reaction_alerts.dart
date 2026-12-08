// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// Unseen reactions to my messages, per chat (newest first).
class ReactionAlert {
  ReactionAlert(Map<String, dynamic> r)
      : conversationId = '${r['conversation_id'] ?? ''}',
        messageId = '${r['message_id'] ?? ''}',
        emoji = '${r['emoji'] ?? ''}',
        reactorName = '${r['reactor_name'] ?? ''}',
        count = (r['unseen_count'] as num?)?.toInt() ?? 1,
        snippet = '${r['message_snippet'] ?? ''}',
        messageType = '${r['message_type'] ?? ''}',
        deletedForMe = r['deleted_for_me'] == true,
        newerCount = (r['newer_count'] as num?)?.toInt() ?? 0,
        messageAt = DateTime.tryParse('${r['message_created_at'] ?? ''}'),
        reactedAt = DateTime.tryParse('${r['reacted_at'] ?? ''}');

  final String conversationId;
  final String messageId;
  final String emoji;
  final String reactorName;
  final int count;
  final String snippet;
  final String messageType;
  final bool deletedForMe;
  final int newerCount;
  final DateTime? messageAt;
  final DateTime? reactedAt;

  /// Jump to the message only when it is recent: within the last 25
  /// messages, not older than 30 days, and not deleted on my side.
  bool get canJump =>
      !deletedForMe &&
      newerCount <= 25 &&
      messageAt != null &&
      DateTime.now().difference(messageAt!).inDays <= 30;

  String get preview {
    if (deletedForMe) return 'Reacted $emoji to a deleted message';
    final what = switch (messageType) {
      'image' || 'image_group' => 'a photo',
      'video' => 'a video',
      'voice_note' => 'a voice message',
      'document' => 'a document',
      _ => snippet.trim().isEmpty ? 'your message' : '"${snippet.trim()}"',
    };
    return 'Reacted $emoji to $what';
  }
}

class ReactionAlerts {
  ReactionAlerts._();
  static final ValueNotifier<Map<String, ReactionAlert>> byChat =
      ValueNotifier<Map<String, ReactionAlert>>({});

  /// Message to jump to when a chat opens from a reaction (one-shot).
  static final Map<String, String> pendingJump = {};

  static int get totalUnseen =>
      byChat.value.values.fold(0, (a, b) => a + b.count);

  static Future<void> refresh() async {
    try {
      final rows = await SupaFlow.client.rpc('get_reaction_alerts');
      final map = <String, ReactionAlert>{};
      for (final r in (rows as List)) {
        final a = ReactionAlert(Map<String, dynamic>.from(r as Map));
        if (a.conversationId.isNotEmpty) map[a.conversationId] = a;
      }
      byChat.value = map;
    } catch (_) {}
  }

  /// Called when a chat is opened: its reaction alerts are seen.
  static Future<void> markSeen(String conversationId) async {
    if (conversationId.isEmpty) return;
    if (byChat.value.containsKey(conversationId)) {
      byChat.value = Map.of(byChat.value)..remove(conversationId);
    }
    try {
      await SupaFlow.client.rpc('mark_reaction_alerts_seen',
          params: {'p_conversation_id': conversationId});
    } catch (_) {}
  }

  static String? takeJump(String conversationId) =>
      pendingJump.remove(conversationId);
}
