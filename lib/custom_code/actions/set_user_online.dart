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

import 'dart:async';

class _PresenceObserver with WidgetsBindingObserver {
  _PresenceObserver._();
  static final _PresenceObserver instance = _PresenceObserver._();

  String? _userId;
  bool _attached = false;
  Timer? _beat;

  void attach(String userId) {
    _userId = userId;
    if (!_attached) {
      WidgetsBinding.instance.addObserver(this);
      _attached = true;
    }
    _startBeat();
  }

  // While the app is open, "I'm here" is refreshed every 25 seconds.
  // Others only show Online when it is recent, so a phone that was closed
  // without saying goodbye (killed app, closed browser tab) drops to
  // Offline within about a minute.
  void _startBeat() {
    _beat?.cancel();
    _beat = Timer.periodic(const Duration(seconds: 25), (_) {
      final id = _userId;
      if (id == null || SupaFlow.client.auth.currentUser == null) {
        _beat?.cancel();
        return;
      }
      _push(id);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final id = _userId;
    if (id == null) return;
    if (state == AppLifecycleState.resumed) {
      _push(id);
      _startBeat();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _beat?.cancel();
      _pushOffline(id);
    }
  }

  // App closed or in the background: show "Offline" to others.
  Future<void> _pushOffline(String userId) async {
    try {
      await SupaFlow.client
          .rpc('touch_presence', params: {'p_online': false});
      return;
    } catch (_) {}
    try {
      await SupaFlow.client.from('profiles').update({
        'is_online': false,
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', userId);
    } catch (_) {}
  }

  Future<void> _push(String userId) async {
    try {
      final privacyRows = await SupaFlow.client
          .from('privacy_settings')
          .select('last_seen_visibility')
          .eq('user_id', userId)
          .limit(1);

      final hidden = privacyRows.isNotEmpty &&
          privacyRows.first['last_seen_visibility'] == 'nobody';
      if (hidden) return;

      try {
        await SupaFlow.client
            .rpc('touch_presence', params: {'p_online': true});
        return;
      } catch (_) {}
      await SupaFlow.client.from('profiles').update({
        'is_online': true,
        'last_seen_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', userId);
    } catch (_) {}
  }
}

Future<void> setUserOnline(String userId) async {
  _PresenceObserver.instance.attach(userId);
  await _PresenceObserver.instance._push(userId);
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
