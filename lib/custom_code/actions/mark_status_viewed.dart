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

/// Stories this person has seen (filled when stories load, and as they view).
final Set<String> viewedStoryIds = <String>{};

/// Goes up each time a story is seen anywhere (Simplified, For You), so
/// Home and the Stories lists refresh their "viewed" rings.
final ValueNotifier<int> storyViewedTick = ValueNotifier<int>(0);

/// Moves a person from "Recent" to "Viewed" as soon as all their stories
/// have been seen, without waiting for a reload.
void _refreshViewedGroups(String statusId) {
  try {
    final list = FFAppState().friendsStoriesList;
    final i = list.indexWhere((g) => g.items.any((it) => it.id == statusId));
    if (i < 0) return;
    final g = list[i];
    final allSeen = g.items.every((it) => viewedStoryIds.contains(it.id));
    if (allSeen && g.hasUnviewed) {
      FFAppState().update(() {
        FFAppState().updateFriendsStoriesListAtIndex(
            i, (e) => e..hasUnviewed = false);
      });
    }
  } catch (_) {}
}

Future<void> markStatusViewed(String statusId, String viewerId) async {
  final isNew = viewedStoryIds.add(statusId);
  _refreshViewedGroups(statusId);
  try {
    await SupaFlow.client.from('status_views').upsert(
      {
        'status_id': statusId,
        'viewer_id': viewerId,
      },
      onConflict: 'status_id,viewer_id',
      ignoreDuplicates: true,
    );
  } catch (_) {}
  if (isNew) storyViewedTick.value++;
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
