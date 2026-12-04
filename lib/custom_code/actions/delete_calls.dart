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
  rememberHiddenCalls(callIds);
  await SupaFlow.client.rpc('hide_calls', params: {'p_call_ids': callIds});
}

/// Call ids the signed-in user removed from their history.
/// The server also adds every other row of a deleted group call (rows
/// saved when people joined later), so a deleted call never comes back.
/// The last good list is kept, so a network hiccup can't bring calls back.
Set<String> _lastHidden = <String>{};

Future<Set<String>> hiddenCallIds() async {
  try {
    final r = await SupaFlow.client.rpc('my_hidden_call_ids');
    if (r is List) {
      _lastHidden = {for (final x in r) x.toString()};
      return {..._lastHidden};
    }
  } catch (_) {}
  try {
    final rows = await SupaFlow.client
        .from('call_hidden')
        .select('call_id')
        .limit(1000);
    _lastHidden = {
      ..._lastHidden,
      for (final r in rows as List) r['call_id'].toString()
    };
  } catch (_) {}
  return {..._lastHidden};
}

/// Remembers ids deleted on this device straight away.
void rememberHiddenCalls(Iterable<String> ids) {
  _lastHidden = {..._lastHidden, ...ids};
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!


/// Removes calls I deleted. A group call can be saved as several rows (for
/// example when people join), so every row of the same group call (same
/// group, started within 2 minutes) is removed too, including rows that
/// were added after the call was deleted.
Future<void> removeHiddenCalls(List rows) async {
  if (rows.isEmpty) return;
  final hidden = await hiddenCallIds();
  if (hidden.isEmpty) return;
  final hiddenGroups = <String, List<DateTime>>{};
  void note(dynamic r) {
    if (r['is_group'] != true) return;
    final conv = (r['conversation_id'] ?? '').toString();
    final at = DateTime.tryParse((r['started_at'] ?? '').toString());
    if (conv.isEmpty || at == null) return;
    hiddenGroups.putIfAbsent(conv, () => []).add(at);
  }

  for (final r in rows) {
    if (hidden.contains(r['id'].toString())) note(r);
  }
  // Hidden group calls that are not in this page of results.
  final missing = hidden
      .where((id) => !rows.any((r) => r['id'].toString() == id))
      .take(200)
      .toList();
  if (missing.isNotEmpty) {
    try {
      final extra = await SupaFlow.client
          .from('calls')
          .select('id, is_group, conversation_id, started_at')
          .inFilter('id', missing)
          .eq('is_group', true);
      for (final r in extra as List) {
        note(r);
      }
    } catch (_) {}
  }

  rows.removeWhere((r) {
    if (hidden.contains(r['id'].toString())) return true;
    if (r['is_group'] != true) return false;
    final times = hiddenGroups[(r['conversation_id'] ?? '').toString()];
    final at = DateTime.tryParse((r['started_at'] ?? '').toString());
    if (times == null || at == null) return false;
    return times.any((t) => t.difference(at).inSeconds.abs() <= 120);
  });
}
