// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// Removes calls from MY call history only (1:1 and group calls alike).
/// The call record itself stays, so the other people keep their history.
Future<void> deleteCalls(List<String> callIds) async {
  if (callIds.isEmpty) return;
  await SupaFlow.client.rpc('hide_calls', params: {'p_call_ids': callIds});
}

/// Call ids the signed-in user removed from their history.
Future<Set<String>> hiddenCallIds() async {
  try {
    final rows = await SupaFlow.client
        .from('call_hidden')
        .select('call_id')
        .limit(1000);
    return {for (final r in rows as List) r['call_id'].toString()};
  } catch (_) {
    return <String>{};
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
