// Automatic FlutterFlow imports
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

Future<List<StoryGroupStruct>> getFriendsStories(
  String currentUserId,
  bool? privateMode,
) async =>
    _friendsStoriesImpl(currentUserId, privateMode, false);

/// A contact counts only when saved with a real name (not just a number).
bool storyNameSaved(dynamic name) {
  final n = '${name ?? ''}'.trim();
  if (n.isEmpty || n.toLowerCase() == 'null') return false;
  return RegExp(r'[^0-9+\-() ]').hasMatch(n);
}

/// People who saved me with a name and whom I saved with a name.
Future<Set<String>> mutualSavedContactIds(String me) async {
  final db = SupaFlow.client;
  try {
    final r = await Future.wait([
      db
          .from('contacts')
          .select('contact_user_id, saved_name')
          .eq('owner_id', me)
          .not('contact_user_id', 'is', null),
      db
          .from('contacts')
          .select('owner_id, saved_name')
          .eq('contact_user_id', me)
          .not('owner_id', 'is', null),
    ]);
    final mine = {
      for (final x in r[0] as List)
        if (storyNameSaved(x['saved_name'])) '${x['contact_user_id']}'
    };
    final theirs = {
      for (final x in r[1] as List)
        if (storyNameSaved(x['saved_name'])) '${x['owner_id']}'
    };
    return mine.intersection(theirs);
  } catch (_) {
    return <String>{};
  }
}

Future<List<StoryGroupStruct>> _friendsStoriesImpl(
  String currentUserId,
  bool? privateMode,
  bool _onlyHiddenStories,
) async {
  final db = SupaFlow.client;
  Future<List<Map<String, dynamic>>> safe(Future<dynamic> q) async {
    try {
      return List<Map<String, dynamic>>.from(await q as List);
    } catch (_) {
      return const [];
    }
  }

  // Round 1 (all at once): friends, locked chats, my settings, hidden list.
  final r1 = await Future.wait([
    safe(db
        .from('contacts')
        .select('contact_user_id, saved_name')
        .eq('owner_id', currentUserId)
        .not('contact_user_id', 'is', null)),
    safe(db
        .from('contacts')
        .select('owner_id, saved_name')
        .eq('contact_user_id', currentUserId)
        .not('owner_id', 'is', null)),
    safe(db
        .from('chat_list_view')
        .select('other_user_id')
        .eq('is_locked', true)
        .neq('type', 'group')),
    safe(db
        .from('profiles')
        .select('show_locked_stories_in_normal')
        .eq('id', currentUserId)),
    safe(db
        .from('story_hidden_users')
        .select('hidden_user_id')
        .eq('user_id', currentUserId)),
    safe(db
        .from('story_settings')
        .select('sort_order')
        .eq('user_id', currentUserId)),
  ]);
  final addedByMeRows = r1[0], addedMeRows = r1[1];

  // Stories are shared only when BOTH people saved each other with a name.
  final iSaved = {
    for (final row in addedByMeRows)
      if (storyNameSaved(row['saved_name'])) '${row['contact_user_id']}'
  };
  final savedMe = {
    for (final row in addedMeRows)
      if (storyNameSaved(row['saved_name'])) '${row['owner_id']}'
  };
  final friendIds = iSaved.intersection(savedMe).toList();

  final lockedIds = r1[2]
      .map((r) => r['other_user_id'] as String?)
      .whereType<String>()
      .toSet();
  final showLockedInNormal = r1[3].isNotEmpty &&
      ((r1[3].first['show_locked_stories_in_normal'] as bool?) ?? false);
  final order = r1[5].isNotEmpty
      ? ((r1[5].first['sort_order'] as String?) ?? 'time')
      : 'time';

  if (privateMode == true) {
    // Inside Private Chat: only the locked contacts.
    friendIds.retainWhere(lockedIds.contains);
  } else if (!showLockedInNormal) {
    // Normal Stories: locked contacts stay hidden unless the toggle is on.
    friendIds.removeWhere(lockedIds.contains);
  }

  // People whose stories this viewer chose to hide (story ⋮ → Hide).
  final hidden = r1[4].map((r) => r['hidden_user_id'] as String).toSet();
  if (_onlyHiddenStories) {
    friendIds.retainWhere(hidden.contains);
  } else {
    friendIds.removeWhere(hidden.contains);
  }

  if (friendIds.isEmpty) return [];

  final nowIso = DateTime.now().toUtc().toIso8601String();

  // Round 2: the live stories.
  final statusRows = await safe(db
      .from('statuses')
      .select()
      .inFilter('user_id', friendIds)
      .gt('expires_at', nowIso)
      .order('created_at', ascending: true));

  if (statusRows.isEmpty) return [];

  final activeUserIds =
      statusRows.map((row) => row['user_id'] as String).toSet().toList();
  final statusIds = statusRows.map((r) => r['id'] as String).toList();

  // Round 3 (all at once): privacy, names, photos, views.
  final r3 = await Future.wait([
    safe(db
        .from('privacy_settings')
        .select('user_id, status_visibility')
        .inFilter('user_id', activeUserIds)),
    // Posters who have me saved (used by "contacts" and "phone number").
    safe(db
        .from('contacts')
        .select('owner_id')
        .inFilter('owner_id', activeUserIds)
        .eq('contact_user_id', currentUserId)),
    safe(db
        .from('conversations')
        .select('user_a_id, user_b_id')
        .or('user_a_id.eq.$currentUserId,user_b_id.eq.$currentUserId')),
    safe(db
        .from('status_hidden_from')
        .select('owner_id')
        .eq('hidden_user_id', currentUserId)
        .inFilter('owner_id', activeUserIds)),
    safe(db
        .from('story_settings')
        .select('user_id, view_visibility')
        .inFilter('user_id', activeUserIds)),
    safe(db
        .from('story_custom_viewers')
        .select('owner_id')
        .inFilter('owner_id', activeUserIds)
        .eq('viewer_id', currentUserId)),
    safe(db
        .from('profiles')
        .select('id, full_name, username, avatar_url')
        .inFilter('id', activeUserIds)),
    safe(db
        .from('contacts')
        .select('contact_user_id, saved_name')
        .eq('owner_id', currentUserId)
        .inFilter('contact_user_id', activeUserIds)),
    safe(db
        .from('status_views')
        .select('status_id')
        .eq('viewer_id', currentUserId)
        .inFilter('status_id', statusIds)),
  ]);

  final privacyRows = r3[0];
  final hiddenUserIds = privacyRows
      .where((row) => row['status_visibility'] == 'nobody')
      .map((row) => row['user_id'] as String)
      .toSet();
  final contactsOnlyUserIds = privacyRows
      .where((row) => row['status_visibility'] == 'contacts')
      .map((row) => row['user_id'] as String)
      .toSet();

  final postersWhoSavedMe =
      r3[1].map((row) => row['owner_id'] as String).toSet();

  // 'contacts' visibility: the poster has me saved, or we already chat.
  final contactsTierAllowedIds = <String>{
    ...postersWhoSavedMe.where(contactsOnlyUserIds.contains),
  };
  for (final row in r3[2]) {
    final a = row['user_a_id'] as String?;
    final b = row['user_b_id'] as String?;
    final otherId = a == currentUserId ? b : a;
    if (otherId != null && contactsOnlyUserIds.contains(otherId)) {
      contactsTierAllowedIds.add(otherId);
    }
  }

  final hiddenFromMeUserIds =
      r3[3].map((row) => row['owner_id'] as String).toSet();

  final visibilityByUser = {
    for (final row in r3[4])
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
  // 'phone_number': a mutual save. 'custom': I am on their allow-list.
  final mutualPosterIds =
      postersWhoSavedMe.where(phoneNumberUserIds.contains).toSet();
  final allowedCustomPosterIds =
      r3[5].map((row) => row['owner_id'] as String).toSet();

  final profilesById = {
    for (final p in r3[6]) p['id'] as String: p,
  };

  // Same naming rule as the chats: saved name, then username, then full name.
  final savedNameById = <String, String>{};
  for (final r in r3[7]) {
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

  final viewedStatusIds =
      r3[8].map((row) => row['status_id'] as String).toSet();
  viewedStoryIds.addAll(viewedStatusIds);

  final Map<String, List<StoryItemStruct>> itemsByUser = {};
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
    itemsByUser.putIfAbsent(userId, () => []).add(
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
            commentsEnabled: (row['comments_enabled'] as bool?) ?? true,
          ),
        );
  }

  // Story Settings > Stories Appearance: newest first ("Default by Time")
  // or mixed ("Default Randomly"; same mix all day so it doesn't jump).
  final entries = itemsByUser.entries.toList();
  DateTime latest(List<StoryItemStruct> l) => l
      .map((i) => i.createdAt ?? DateTime(2000))
      .fold(DateTime(2000), (a, b) => b.isAfter(a) ? b : a);
  if (order == 'random') {
    final now = DateTime.now();
    entries.shuffle(Random(now.year * 1000 + now.month * 50 + now.day));
  } else {
    entries.sort((a, b) => latest(b.value).compareTo(latest(a.value)));
  }

  return entries.map((entry) {
    final profile = profilesById[entry.key];
    final hasUnviewed =
        entry.value.any((item) => !viewedStatusIds.contains(item.id));
    return StoryGroupStruct(
      userId: entry.key,
      fullName: nameFor(entry.key, profile),
      avatarUrl: (profile?['avatar_url'] as String?) ?? '',
      hasUnviewed: hasUnviewed,
      items: entry.value,
    );
  }).toList();
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!

/// Stories of the people I chose to hide (story "..." > Hide), for the
/// "Hidden stories" section. Same rules as the normal list otherwise.
Future<List<StoryGroupStruct>> getHiddenStoryGroups(String currentUserId) async {
  return _friendsStoriesImpl(currentUserId, false, true);
}
