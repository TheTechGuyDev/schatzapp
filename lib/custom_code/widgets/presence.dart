// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'package:flutter/material.dart';

/// Who is online right now, worked out by the server: a person is Online
/// only while their app is open and has checked in within the last minute,
/// and never when they hide their status (Ghost mode / last seen nobody).
/// Every screen asks this store, so they all agree and update live.
class PresenceStore {
  PresenceStore._();

  /// Changes whenever someone's status changes.
  static final ValueNotifier<int> tick = ValueNotifier<int>(0);

  static final Map<String, bool> _online = {};
  static final Set<String> _watched = {};
  static Timer? _poll;
  static Timer? _soon;
  static bool _busy = false;

  /// True when [userId] is online now. Unknown users count as Offline
  /// until the server answers (so nobody shows Online by mistake).
  static bool isOnline(String? userId) {
    final id = (userId ?? '').trim();
    if (id.isEmpty) return false;
    if (_watched.add(id)) _refreshSoon();
    _ensurePolling();
    return _online[id] ?? false;
  }

  /// Ask the server again now (for example after a live update).
  static void refresh([String? userId]) {
    if (userId != null && userId.isNotEmpty) _watched.add(userId);
    _refreshSoon();
  }

  static void _ensurePolling() {
    _poll ??= Timer.periodic(const Duration(seconds: 15), (_) => _fetch());
  }

  static void _refreshSoon() {
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 300), _fetch);
  }

  static Future<void> _fetch() async {
    if (_busy || _watched.isEmpty) return;
    if (SupaFlow.client.auth.currentUser == null) return;
    _busy = true;
    try {
      final ids = _watched.toList();
      final r = await SupaFlow.client
          .rpc('users_online', params: {'p_users': ids});
      if (r is! List) return;
      final now = {for (final x in r) x.toString()};
      var changed = false;
      for (final id in ids) {
        final v = now.contains(id);
        if (_online[id] != v) {
          _online[id] = v;
          changed = true;
        }
      }
      if (changed) {
        tick.value++;
        // FlutterFlow pages rebuild from the app state.
        FFAppState().update(() {});
      }
    } catch (_) {
      // Keep the last answer.
    } finally {
      _busy = false;
    }
  }
}

/// Watches one person live (chat header): a live update on their profile
/// asks the server again straight away, plus a check every 10 seconds.
class PresenceWatch {
  PresenceWatch(this.userId);

  final String userId;
  RealtimeChannel? _channel;
  Timer? _timer;

  void start() {
    if (userId.isEmpty) return;
    PresenceStore.refresh(userId);
    _timer = Timer.periodic(
        const Duration(seconds: 10), (_) => PresenceStore.refresh(userId));
    try {
      _channel = SupaFlow.client
          .channel('presence-$userId-${DateTime.now().millisecondsSinceEpoch}')
          .onPostgresChanges(
            event: PostgresChangeEvent.update,
            schema: 'public',
            table: 'profiles',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'id',
              value: userId,
            ),
            callback: (_) => PresenceStore.refresh(userId),
          )
          .subscribe();
    } catch (_) {}
  }

  void stop() {
    _timer?.cancel();
    final ch = _channel;
    _channel = null;
    if (ch != null) SupaFlow.client.removeChannel(ch);
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
