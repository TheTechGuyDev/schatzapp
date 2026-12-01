// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

Future<void> shareStoryToContact(
  String currentUserId,
  String contactId,
  String storyMediaUrl,
  String storyMediaType, {
  String caption = '',
}) async {
  final conversationId =
      await findOrCreateConversation(currentUserId, contactId);

  // Text stories have no media: send their words. Voice stories go as voice
  // notes, photos and videos as media.
  final hasMedia = storyMediaUrl.trim().isNotEmpty;
  final messageType = !hasMedia
      ? 'text'
      : storyMediaType == 'video'
          ? 'video'
          : storyMediaType == 'voice'
              ? 'voice'
              : 'image';
  final text = caption.trim();

  await SupaFlow.client.from('messages').insert({
    'conversation_id': conversationId,
    'sender_id': currentUserId,
    'message_type': messageType,
    if (hasMedia) 'media_url': storyMediaUrl,
    'content': hasMedia
        ? (text.isEmpty ? 'Shared a status' : text)
        : (text.isEmpty ? 'Shared a status' : 'Status: $text'),
  });
}
