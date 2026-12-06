// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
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
import 'package:shared_preferences/shared_preferences.dart';

/// App lock: when the user has an App Password, SchatzApp asks for it
/// before showing anything, every time the app opens and after 1 minute
/// outside the app.
class AppLock with WidgetsBindingObserver {
  AppLock._();
  static final AppLock _i = AppLock._();

  static const Duration timeout = Duration(minutes: 1);

  /// True while the lock screen covers the app.
  static final ValueNotifier<bool> locked = ValueNotifier<bool>(false);

  static bool _started = false;
  static bool _hasPassword = false;
  static DateTime? _leftAt;
  static StreamSubscription? _auth;

  static String _key(String uid) => 'app_lock_on_$uid';

  /// Before the first frame: lock right away from the saved setting.
  static Future<void> preload() async {
    try {
      final uid = SupaFlow.client.auth.currentUser?.id;
      if (uid == null) return;
      final p = await SharedPreferences.getInstance();
      if (p.getBool(_key(uid)) == true) {
        _hasPassword = true;
        locked.value = true;
      }
    } catch (_) {}
  }

  /// Called once the user is signed in (home page).
  static Future<void> start() async {
    final uid = SupaFlow.client.auth.currentUser?.id;
    if (uid == null) return;
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(_i);
    _auth ??= SupaFlow.client.auth.onAuthStateChange.listen((e) {
      if (e.event == AuthChangeEvent.signedOut) {
        locked.value = false;
        _started = false;
        _hasPassword = false;
        WidgetsBinding.instance.removeObserver(_i);
      }
    });

    final p = await SharedPreferences.getInstance();
    // Lock at once from the saved setting, so nothing shows before the check.
    final saved = p.getBool(_key(uid)) ?? false;
    // preload() already locked at launch; only lock here when it didn't run.
    if (saved && !_hasPassword) locked.value = true;
    _hasPassword = saved;

    try {
      final r = await _isOn();
      if (r != null) {
        await p.setBool(_key(uid), r);
        if (r && !saved) locked.value = true;
        if (!r) locked.value = false;
        _hasPassword = r;
      }
    } catch (_) {
      // Offline: keep the saved setting.
    }
  }

  /// True when the user turned App Lock on in Privacy (and has an App
  /// Password). Null when the server can't be reached.
  static Future<bool?> _isOn() async {
    final r = await SupaFlow.client.rpc('app_lock_state');
    if (r is Map) {
      return r['enabled'] == true && r['has_password'] == true;
    }
    return null;
  }

  /// After App Lock or the App Password is changed.
  static Future<void> refresh() async {
    final uid = SupaFlow.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final r = await _isOn();
      if (r != null) {
        _hasPassword = r;
        final p = await SharedPreferences.getInstance();
        await p.setBool(_key(uid), r);
        if (!r) locked.value = false;
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _leftAt ??= DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final left = _leftAt;
      _leftAt = null;
      if (_hasPassword &&
          left != null &&
          DateTime.now().difference(left) >= timeout) {
        locked.value = true;
      }
    }
  }
}

/// Covers the whole app while [AppLock.locked] is true.
class AppLockOverlay extends StatelessWidget {
  const AppLockOverlay({super.key, this.width, this.height, required this.child});

  final double? width;
  final double? height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: AppLock.locked,
      builder: (context, isLocked, _) => Stack(
        children: [
          child,
          if (isLocked)
            Positioned.fill(
              child: Overlay(
                initialEntries: [
                  OverlayEntry(builder: (_) => const _AppLockScreen()),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _AppLockScreen extends StatefulWidget {
  const _AppLockScreen();

  @override
  State<_AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends State<_AppLockScreen> {
  static const _purple = Color(0xFF935CCC);
  final _ctrl = TextEditingController();
  bool _busy = false;
  bool _hide = true;
  String _error = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final pw = _ctrl.text;
    if (pw.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    final ok = await verifyAppPassword(pw);
    if (!mounted) return;
    if (ok) {
      FocusManager.instance.primaryFocus?.unfocus();
      AppLock.locked.value = false;
      return;
    }
    setState(() {
      _busy = false;
      _error = tr('Wrong password. Try again.');
      _ctrl.clear();
    });
  }

  Future<void> _logOut() async {
    AppLock.locked.value = false;
    try {
      final ctx = appNavigatorKey.currentContext;
      if (ctx != null) GoRouter.of(ctx).prepareAuthEvent();
      await SupaFlow.client.auth.signOut(scope: SignOutScope.local);
      final ctx2 = appNavigatorKey.currentContext;
      if (ctx2 != null && ctx2.mounted) {
        GoRouter.of(ctx2).clearRedirectLocation();
        GoRouter.of(ctx2).goNamed('PhoneLogin');
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Material(
      color: AppPalette.surface,
      child: SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(28, 60, 28, 24 + bottom),
          child: Column(
            children: [
              Container(
                width: 92,
                height: 92,
                decoration: BoxDecoration(
                    color: AppPalette.c(0xFFEFEBF2), shape: BoxShape.circle),
                child: const Icon(Icons.lock_outline_rounded,
                    color: _purple, size: 44),
              ),
              const SizedBox(height: 22),
              Text(tr('SchatzApp is locked'),
                  style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: AppPalette.c(0xFF111B21))),
              const SizedBox(height: 8),
              Text(tr('Enter your App Password to continue.'),
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(fontSize: 14, color: AppPalette.c(0xFF667781))),
              const SizedBox(height: 28),
              TextField(
                controller: _ctrl,
                obscureText: _hide,
                autofocus: true,
                onSubmitted: (_) => _unlock(),
                decoration: InputDecoration(
                  hintText: tr('App Password'),
                  filled: true,
                  fillColor: AppPalette.surface,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  suffixIcon: IconButton(
                    icon: Icon(
                        _hide
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        color: AppPalette.c(0xFF667781)),
                    onPressed: () => setState(() => _hide = !_hide),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                    borderSide: BorderSide(color: AppPalette.c(0xFFE0E3E7)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                    borderSide: const BorderSide(color: _purple, width: 1.5),
                  ),
                ),
              ),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(_error,
                    style: const TextStyle(color: Colors.red, fontSize: 13)),
              ],
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 52,
                child: ElevatedButton(
                  onPressed: _busy ? null : _unlock,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    disabledBackgroundColor: _purple.withOpacity(0.5),
                    foregroundColor: Colors.white,
                    elevation: 0,
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                              strokeWidth: 2.5, color: Colors.white))
                      : Text(tr('Unlock'),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(height: 14),
              TextButton(
                onPressed: _logOut,
                child: Text(tr('Forgot password? Log out'),
                    style: const TextStyle(color: _purple)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
