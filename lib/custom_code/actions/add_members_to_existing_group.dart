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

Future<bool> addMembersToExistingGroup(
  String conversationId,
  List<GroupMemberStructStruct> members,
) async {
  if (members.isEmpty) return false;
  // Server function (SQL 088): checks the group's "Add a member" setting
  // and skips people who blocked the group.
  await SupaFlow.client.rpc('add_group_members', params: {
    'p_conversation_id': conversationId,
    'p_user_ids': members.map((m) => m.memberId).toList(),
  });
  return true;
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
