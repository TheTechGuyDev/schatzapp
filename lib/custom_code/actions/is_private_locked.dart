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

/// Last known lock state, so profile screens can hide instantly on revisit.
final Map<String, bool> privateLockByConversation = {};
final Map<String, bool> privateLockByPeer = {};
final Map<String, String> peerByConversation = {};

void rememberPrivateLock(String conversationId, bool locked) {
  if (conversationId.isEmpty) return;
  privateLockByConversation[conversationId] = locked;
  final peer = peerByConversation[conversationId];
  if (peer != null && peer.isNotEmpty) privateLockByPeer[peer] = locked;
}

Future<bool> isPrivateLocked(String conversationId) async {
  try {
    final rows = await SupaFlow.client
        .from('conversation_participants')
        .select('user_id')
        .eq('conversation_id', conversationId)
        .eq('private_lock', true)
        .isFilter('left_at', null)
        .limit(1);
    final locked = (rows as List).isNotEmpty;
    rememberPrivateLock(conversationId, locked);
    return locked;
  } catch (_) {
    return privateLockByConversation[conversationId] ?? false;
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
