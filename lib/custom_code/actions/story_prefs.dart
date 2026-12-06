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

import 'dart:convert';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

/// Story Settings of a person, as others need them: may their stories be
/// saved, and may people reply. Cached for a few minutes.
class StoryOwnerPrefs {
  StoryOwnerPrefs._();

  static final Map<String, Map<String, bool>> _cache = {};
  static final Map<String, DateTime> _at = {};

  /// Notifies screens when a person's settings arrive.
  static final ValueNotifier<int> tick = ValueNotifier<int>(0);

  static Map<String, bool> _get(String ownerId) {
    final hit = _cache[ownerId];
    final at = _at[ownerId];
    if (hit == null ||
        at == null ||
        DateTime.now().difference(at) > const Duration(minutes: 3)) {
      _fetch(ownerId);
    }
    return hit ?? const {'download': true, 'replies': true};
  }

  static bool allowsDownload(String ownerId) =>
      ownerId.isEmpty ? true : _get(ownerId)['download'] ?? true;
  static bool allowsReplies(String ownerId) =>
      ownerId.isEmpty ? true : _get(ownerId)['replies'] ?? true;

  static final Set<String> _loading = {};
  static Future<void> _fetch(String ownerId) async {
    if (_loading.contains(ownerId)) return;
    _loading.add(ownerId);
    try {
      final r = await SupaFlow.client
          .from('story_settings')
          .select('allow_download, allow_replies')
          .eq('user_id', ownerId)
          .maybeSingle();
      _cache[ownerId] = {
        'download': r == null ? true : r['allow_download'] != false,
        'replies': r == null ? true : r['allow_replies'] != false,
      };
      _at[ownerId] = DateTime.now();
      tick.value++;
    } catch (_) {
    } finally {
      _loading.remove(ownerId);
    }
  }
}

/// My default story duration from Story Settings (hours).
Future<int> defaultStoryHours() async {
  final uid = SupaFlow.client.auth.currentUser?.id;
  if (uid == null) return 24;
  try {
    final r = await SupaFlow.client
        .from('story_settings')
        .select('duration_hours')
        .eq('user_id', uid)
        .maybeSingle();
    final h = (r?['duration_hours'] as num?)?.toInt() ?? 24;
    return h > 0 ? h : 24;
  } catch (_) {
    return 24;
  }
}

/// New story: start from the default in Story Settings. Changing the
/// duration while posting only affects that one story.
Future<void> resetStoryDraftDuration() async {
  final h = await defaultStoryHours();
  FFAppState().update(() => FFAppState().storyDraftDurationHours = h);
}

/// "Show Location" in Story Settings: adds the town/country to a new
/// story. Runs in the background; nothing happens if it is off, if the
/// person says no to location, or if the place can't be found.
Future<void> tagStoryLocation(List<String> statusIds) async {
  if (statusIds.isEmpty) return;
  final uid = SupaFlow.client.auth.currentUser?.id;
  if (uid == null) return;
  try {
    final r = await SupaFlow.client
        .from('story_settings')
        .select('show_location')
        .eq('user_id', uid)
        .maybeSingle();
    if (r == null || r['show_location'] != true) return;
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      return;
    }
    final pos = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
          timeLimit: Duration(seconds: 12)),
    );
    final res = await http.get(
      Uri.parse('https://nominatim.openstreetmap.org/reverse'
          '?format=json&zoom=10&lat=${pos.latitude}&lon=${pos.longitude}'),
      headers: {'Accept-Language': 'en'},
    );
    if (res.statusCode != 200) return;
    final a = (jsonDecode(res.body)['address'] as Map?) ?? {};
    final town = a['city'] ?? a['town'] ?? a['village'] ?? a['state'];
    final country = a['country'];
    final name = [town, country]
        .where((x) => x != null && '$x'.trim().isNotEmpty)
        .join(', ');
    if (name.isEmpty) return;
    await SupaFlow.client
        .from('statuses')
        .update({'location_name': name})
        .inFilter('id', statusIds)
        .eq('user_id', uid);
  } catch (_) {}
}

/// The place saved on a story (Show Location), cached.
final Map<String, String> _placeCache = {};
Future<String> storyLocation(String statusId) async {
  if (statusId.isEmpty) return '';
  final hit = _placeCache[statusId];
  if (hit != null) return hit;
  try {
    final r = await SupaFlow.client
        .from('statuses')
        .select('location_name')
        .eq('id', statusId)
        .maybeSingle();
    final v = (r?['location_name'] ?? '').toString();
    _placeCache[statusId] = v;
    return v;
  } catch (_) {
    return '';
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
