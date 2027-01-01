// Automatic FlutterFlow imports
import '/custom_code/actions/get_friends_stories.dart' show mutualSavedContactIds;
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import '/custom_code/widgets/business_badges.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:math';

Future<List<StoryGroupStruct>> getForYouFeed(String currentUserId) async {
  final db = SupaFlow.client;
  Future<List<Map<String, dynamic>>> safe(Future<dynamic> q) async {
    try {
      return List<Map<String, dynamic>>.from(await q as List);
    } catch (_) {
      return const [];
    }
  }

  final nowIso = DateTime.now().toUtc().toIso8601String();

  // Round 1 (at once): the newest live stories and my hidden list.
  final r1 = await Future.wait([
    safe(db
        .from('statuses')
        .select()
        .neq('user_id', currentUserId)
        .gt('expires_at', nowIso)
        .order('created_at', ascending: false)
        .limit(400)),
    safe(db
        .from('story_hidden_users')
        .select('hidden_user_id')
        .eq('user_id', currentUserId)),
  ]);
  final statusRows = r1[0].reversed.toList();
  final hidden = r1[1].map((r) => r['hidden_user_id'] as String).toSet();
  // Only people who saved me with a name and whom I saved with a name.
  final mutual = await mutualSavedContactIds(currentUserId);
  statusRows.removeWhere((r) => !mutual.contains('${r['user_id']}'));
  // People whose stories this viewer chose to hide (story ⋮ → Hide).
  statusRows.removeWhere((r) => hidden.contains(r['user_id']));
  if (statusRows.isEmpty) return [];

  final posterIds =
      statusRows.map((row) => row['user_id'] as String).toSet().toList();

  // Round 2 (at once): privacy rules, names, photos and view history.
  final r2 = await Future.wait([
    safe(db
        .from('privacy_settings')
        .select('user_id, status_visibility')
        .inFilter('user_id', posterIds)),
    safe(db
        .from('contacts')
        .select('owner_id')
        .inFilter('owner_id', posterIds)
        .eq('contact_user_id', currentUserId)),
    safe(db
        .from('conversations')
        .select('user_a_id, user_b_id')
        .or('user_a_id.eq.$currentUserId,user_b_id.eq.$currentUserId')),
    safe(db
        .from('status_hidden_from')
        .select('owner_id')
        .eq('hidden_user_id', currentUserId)
        .inFilter('owner_id', posterIds)),
    safe(db
        .from('story_settings')
        .select('user_id, view_visibility')
        .inFilter('user_id', posterIds)),
    safe(db
        .from('story_custom_viewers')
        .select('owner_id')
        .inFilter('owner_id', posterIds)
        .eq('viewer_id', currentUserId)),
    safe(db
        .from('profiles')
        .select('id, full_name, username, avatar_url')
        .inFilter('id', posterIds)),
    safe(db
        .from('contacts')
        .select('contact_user_id, saved_name')
        .eq('owner_id', currentUserId)
        .inFilter('contact_user_id', posterIds)),
    safe(db
        .from('status_views')
        .select('status_id, statuses!inner(user_id)')
        .eq('viewer_id', currentUserId)
        .inFilter('statuses.user_id', posterIds)),
  ]);

  final privacyRows = r2[0];
  final hiddenUserIds = privacyRows
      .where((row) => row['status_visibility'] == 'nobody')
      .map((row) => row['user_id'] as String)
      .toSet();
  final contactsOnlyUserIds = privacyRows
      .where((row) => row['status_visibility'] == 'contacts')
      .map((row) => row['user_id'] as String)
      .toSet();
  final postersWhoSavedMe =
      r2[1].map((row) => row['owner_id'] as String).toSet();

  final contactsTierAllowedIds = <String>{
    ...postersWhoSavedMe.where(contactsOnlyUserIds.contains),
  };
  for (final row in r2[2]) {
    final a = row['user_a_id'] as String?;
    final b = row['user_b_id'] as String?;
    final otherId = a == currentUserId ? b : a;
    if (otherId != null && contactsOnlyUserIds.contains(otherId)) {
      contactsTierAllowedIds.add(otherId);
    }
  }

  final hiddenFromMeUserIds =
      r2[3].map((row) => row['owner_id'] as String).toSet();

  final visibilityByUser = {
    for (final row in r2[4])
      row['user_id'] as String:
          (row['view_visibility'] as String?) ?? 'everyone',
  };
  final phoneNumberUserIds = visibilityByUser.entries
      .where((e) => e.value == 'phone_number')
      .map((e) => e.key)
      .toSet();
  final customUserIds = visibilityByUser.entries
      .where((e) => e.value == 'custom')
      .map((e) => e.key)
      .toSet();
  final mutualPosterIds =
      postersWhoSavedMe.where(phoneNumberUserIds.contains).toSet();
  final allowedCustomPosterIds =
      r2[5].map((row) => row['owner_id'] as String).toSet();

  final profilesById = {
    for (final p in r2[6]) p['id'] as String: p,
  };

  // Same naming rule as the chats: saved name, then username, then full name.
  final savedNameById = <String, String>{};
  for (final r in r2[7]) {
    final n = ((r['saved_name'] as String?) ?? '').trim();
    final id = r['contact_user_id'] as String?;
    if (id != null && n.isNotEmpty) savedNameById[id] = n;
  }
  // Not saved: an active business shows its business name.
  await BusinessBadges.load(profilesById.keys);
  String nameFor(String id, Map<String, dynamic>? profile) {
    final saved = savedNameById[id];
    if (saved != null && saved.isNotEmpty) return saved;
    final biz = BusinessBadges.name(id);
    if (biz != null) return biz;
    final uname = ((profile?['username'] as String?) ?? '').trim();
    if (uname.isNotEmpty) return uname;
    return ((profile?['full_name'] as String?) ?? '').trim();
  }
  final viewHistory = r2[8];

  // Group by batch_id when one is present (checked images from one posting
  // session), otherwise each status stands alone as its own card.
  final Map<String, List<StoryItemStruct>> itemsByGroup = {};
  final Map<String, String> posterIdByGroup = {};
  for (final row in statusRows) {
    final userId = row['user_id'] as String;
    if (hiddenUserIds.contains(userId)) continue;
    if (hiddenFromMeUserIds.contains(userId)) continue;
    if (contactsOnlyUserIds.contains(userId) &&
        !contactsTierAllowedIds.contains(userId)) continue;
    if (phoneNumberUserIds.contains(userId) &&
        !mutualPosterIds.contains(userId)) continue;
    if (customUserIds.contains(userId) &&
        !allowedCustomPosterIds.contains(userId)) continue;

    final batchId = row['batch_id'] as String?;
    final groupKey = (batchId != null && batchId.isNotEmpty)
        ? 'batch:$userId:$batchId'
        : 'solo:${row['id']}';

    posterIdByGroup[groupKey] = userId;
    itemsByGroup.putIfAbsent(groupKey, () => []).add(
          StoryItemStruct(
            id: row['id'] as String,
            mediaUrl: (row['media_url'] as String?) ?? '',
            mediaType: (row['media_type'] as String?) ?? 'image',
            caption: (row['caption'] as String?) ?? '',
            backgroundColor: (row['background_color'] as String?) ?? '',
            createdAt: row['created_at'] != null
                ? DateTime.parse(row['created_at'] as String)
                : null,
            fontIndex: (row['text_font_index'] as int?) ?? 0,
          ),
        );
  }

  if (itemsByGroup.isEmpty) return [];

  final List<StoryGroupStruct> flattened = itemsByGroup.entries.map((entry) {
    final posterId = posterIdByGroup[entry.key]!;
    final profile = profilesById[posterId];
    return StoryGroupStruct(
      userId: posterId,
      fullName: nameFor(posterId, profile),
      avatarUrl: (profile?['avatar_url'] as String?) ?? '',
      hasUnviewed: true,
      items: entry.value,
    );
  }).toList();

  final Map<String, int> affinityByPoster = {};
  for (final row in viewHistory) {
    final statusData = row['statuses'];
    final posterId =
        statusData is Map ? statusData['user_id'] as String? : null;
    if (posterId == null) continue;
    affinityByPoster[posterId] = (affinityByPoster[posterId] ?? 0) + 1;
  }

  // Weighted random shuffle without replacement, weight = affinity + 1.
  // Every poster now appears exactly once in the pool (their stories are
  // merged into a single group), so no "avoid same poster twice" check is
  // needed any more.
  final random = Random();
  final pool = List<StoryGroupStruct>.from(flattened);
  final List<StoryGroupStruct> result = [];

  while (pool.isNotEmpty) {
    final weights =
        pool.map((g) => (affinityByPoster[g.userId] ?? 0) + 1).toList();
    final totalWeight = weights.fold<int>(0, (a, b) => a + b);
    var roll = random.nextInt(totalWeight);

    int pickIndex = 0;
    for (var i = 0; i < pool.length; i++) {
      roll -= weights[i];
      if (roll < 0) {
        pickIndex = i;
        break;
      }
    }

    result.add(pool.removeAt(pickIndex));
  }

  return result;
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
