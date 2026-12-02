// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart';
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:shared_preferences/shared_preferences.dart';

/// One phone at a time: the phone that logged in last is the active one.
/// Any other phone signed in to the same account signs out, at once when
/// online (live update) or the next time the app is opened.
class ActiveDeviceGuard with WidgetsBindingObserver {
  ActiveDeviceGuard._();
  static final ActiveDeviceGuard instance = ActiveDeviceGuard._();

  static const _idKey = 'schatz_device_id';
  static String? _deviceId;
  bool _started = false;
  bool _signingOut = false;
  RealtimeChannel? _channel;

  static String get _platform => kIsWeb
      ? 'web'
      : (defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android');

  /// A random id kept on this phone (made once per install).
  static Future<String> deviceId() async {
    if (_deviceId != null) return _deviceId!;
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_idKey);
    if (id == null || id.isEmpty) {
      final r = Random.secure();
      id = List.generate(16, (_) => r.nextInt(256))
          .map((b) => b.toRadixString(16).padLeft(2, '0'))
          .join();
      await prefs.setString(_idKey, id);
    }
    _deviceId = id;
    return id;
  }

  /// Call right after a successful login on this phone.
  static Future<void> claim() async {
    try {
      await SupaFlow.client.rpc('claim_active_device', params: {
        'p_device_id': await deviceId(),
        'p_platform': _platform,
      });
    } catch (_) {}
  }

  /// Call once Home is open.
  static void start() => instance._start();

  void _start() {
    if (_started) {
      _check();
      return;
    }
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _check();
    _listen();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    if (SupaFlow.client.auth.currentUser == null) return;
    try {
      final ok = await SupaFlow.client.rpc('check_active_device', params: {
        'p_device_id': await deviceId(),
        'p_platform': _platform,
      });
      if (ok == false) await _signOut();
    } catch (_) {
      // Offline or the server is not updated yet: keep the user signed in.
    }
  }

  Future<void> _listen() async {
    final me = SupaFlow.client.auth.currentUser?.id;
    if (me == null) return;
    final mine = await deviceId();
    try {
      _channel?.unsubscribe();
      _channel = SupaFlow.client
          .channel('active_device_$me')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'active_devices',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: me,
            ),
            callback: (p) {
              final dev = p.newRecord['device_id']?.toString();
              if (dev != null && dev.isNotEmpty && dev != mine) _signOut();
            },
          )
          .subscribe();
    } catch (_) {}
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    _signingOut = true;
    try {
      _channel?.unsubscribe();
      _channel = null;
      final ctx = appNavigatorKey.currentContext;
      if (ctx != null) GoRouter.of(ctx).prepareAuthEvent();
      await SupaFlow.client.auth.signOut(scope: SignOutScope.local);
      final ctx2 = appNavigatorKey.currentContext;
      if (ctx2 != null && ctx2.mounted) {
        GoRouter.of(ctx2).clearRedirectLocation();
        GoRouter.of(ctx2).goNamed('PhoneLogin');
      }
      await Future.delayed(const Duration(milliseconds: 400));
      final ctx3 = appNavigatorKey.currentContext;
      if (ctx3 != null && ctx3.mounted) {
        await showDialog<void>(
          context: ctx3,
          builder: (d) => AlertDialog(
            title: Text(tr('Logged out')),
            content: Text(tr(
                'Your account was logged in on another phone. SchatzApp works on one phone at a time.')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(d),
                child: Text(tr('OK')),
              ),
            ],
          ),
        );
      }
    } catch (_) {
    } finally {
      _signingOut = false;
      _started = false;
      WidgetsBinding.instance.removeObserver(this);
    }
  }
}
