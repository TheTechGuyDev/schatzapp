// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import '/custom_code/widgets/active_device_guard.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import '/custom_code/actions/firebase_phone.dart';
import '/flutter_flow/nav/nav.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '/auth/supabase_auth/auth_util.dart';

Future<bool> verifyPhoneOtp(String phone, String token) async {
  try {
    // We go to Home ourselves right after, so the sign-in must not make the
    // router rebuild this page first (it showed Verify Mobile twice).
    AppStateNotifier.instance.updateNotifyOnAuthChange(false);
    // Firebase checks the code; our server then signs in to Supabase.
    final session = await FirebasePhone.signIn(token);

    // This phone becomes the active one; any other phone is signed out.
    await ActiveDeviceGuard.claim();

    // New sign-in on this phone: ask the two-step PIN again on Home.
    try {
      final uid = session.user.id;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('two_step_ok_$uid');
    } catch (_) {}

    // Wait for FlutterFlow's own auth state to catch up with the new
    // session before returning, avoids navigating to a gated route
    // (Home) before currentUserUid is actually populated.
    for (var i = 0; i < 80; i++) {
      if (currentUserUid.isNotEmpty) {
        return true;
      }
      await Future.delayed(const Duration(milliseconds: 100));
    }

    // Fallback: session exists but our local auth state never caught
    // up within 2s, still treat it as success since the real session
    // is valid.
    return true;
  } catch (e) {
    AppStateNotifier.instance.updateNotifyOnAuthChange(true);
    // Banned/suspended: replace the page's generic error with the reason.
    if (isBannedAuthError(e)) {
      showServerError(e, delayMs: 300);
    } else {
      Future.delayed(const Duration(milliseconds: 300), () {
        final ctx = appNavigatorKey.currentContext;
        if (ctx == null) return;
        ScaffoldMessenger.maybeOf(ctx)
          ?..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(FirebasePhone.codeError(e)), duration: const Duration(seconds: 5)));
      });
    }
    return false;
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
