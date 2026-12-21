// Wait times between code requests, for every OTP / code screen.
//
// The first code is sent at once. After it, the next request waits:
//   2nd request: 45 seconds
//   3rd request: 2 minutes
//   4th request (and later): 25 minutes
// The count starts over 24 hours after the last code.
//
// Saved on the device, so leaving the page or reloading the app does not
// reset the wait.
import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class ResendCooldown {
  ResendCooldown._();

  static const List<int> _waits = [45, 120, 1500];
  static const Duration _resetAfter = Duration(hours: 24);
  static const String _prefsKey = 'resend_cooldowns_v1';

  // key -> {'n': codes sent, 'last': ms of last send}
  static final Map<String, Map<String, int>> _data = {};
  static Future<void>? _loading;

  /// Load saved waits once (safe to call many times).
  static Future<void> init() => _loading ??= _load();

  static Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefsKey);
      if (raw == null) return;
      final m = jsonDecode(raw);
      if (m is! Map) return;
      m.forEach((k, v) {
        if (v is Map && !_data.containsKey(k)) {
          _data['$k'] = {
            'n': (v['n'] as num?)?.toInt() ?? 0,
            'last': (v['last'] as num?)?.toInt() ?? 0,
          };
        }
      });
    } catch (_) {}
  }

  static Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefsKey, jsonEncode(_data));
    } catch (_) {}
  }

  /// Same key for the same phone or email however it was typed.
  static String keyFor(String channel, String destination) {
    final d = destination.trim().toLowerCase();
    final isEmail = d.contains('@');
    final id = isEmail ? d : d.replaceAll(RegExp(r'[^0-9]'), '');
    return '$channel:$id';
  }

  static Map<String, int>? _entry(String key) {
    final e = _data[key];
    if (e == null) return null;
    final last = DateTime.fromMillisecondsSinceEpoch(e['last'] ?? 0);
    if (DateTime.now().difference(last) > _resetAfter) {
      _data.remove(key);
      return null;
    }
    return e;
  }

  /// Seconds before another code may be requested (0 = allowed now).
  static int secondsLeft(String key) {
    final e = _entry(key);
    if (e == null) return 0;
    final n = e['n'] ?? 0;
    if (n <= 0) return 0;
    final wait = _waits[(n - 1).clamp(0, _waits.length - 1)];
    final readyAt = (e['last'] ?? 0) + wait * 1000;
    final left = ((readyAt - DateTime.now().millisecondsSinceEpoch) / 1000).ceil();
    return left > 0 ? left : 0;
  }

  /// Call after a code was sent. Returns the wait before the next one.
  static int markSent(String key) {
    final e = _entry(key) ?? {'n': 0, 'last': 0};
    e['n'] = (e['n'] ?? 0) + 1;
    e['last'] = DateTime.now().millisecondsSinceEpoch;
    _data[key] = e;
    unawaited(_save());
    return secondsLeft(key);
  }

  /// "45 seconds", "1:40", "24:59"
  static String format(int s) {
    if (s < 60) return '$s seconds';
    final m = s ~/ 60;
    final r = (s % 60).toString().padLeft(2, '0');
    return '$m:$r';
  }

  /// Message shown when someone asks too early.
  static String waitMessage(int s) =>
      'Please wait ${format(s)} before requesting a new code.';
}
