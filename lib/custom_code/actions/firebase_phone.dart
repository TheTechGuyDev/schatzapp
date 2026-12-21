// SMS codes through Firebase (cheaper than Twilio). Firebase only checks
// the code; the account, wallet and chats stay on Supabase. After Firebase
// confirms the number, our `firebase-auth` edge function signs the user
// into their Supabase account (or creates it for a new number).
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart' as fb;
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:supabase_flutter/supabase_flutter.dart';

import '/backend/supabase/supabase.dart';
import '/firebase_options.dart';
import '/custom_code/actions/resend_cooldown.dart';

class FirebasePhone {
  static bool _ready = false;
  static String? _verificationId; // Android / iOS
  static fb.ConfirmationResult? _webResult; // web and iPhone PWA
  static int? _resendToken;
  static String _phone = '';

  /// Start Firebase once (safe to call many times).
  static Future<void> init() async {
    if (_ready) return;
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
      }
      _ready = true;
    } catch (_) {
      _ready = Firebase.apps.isNotEmpty;
    }
  }

  /// "+234 0701-180 3036" -> "+2347011803036"
  static String e164(String phone) {
    final t = phone.trim();
    final digits = t.replaceAll(RegExp(r'[^0-9]'), '');
    return '+${digits.replaceFirst(RegExp(r'^0+'), '')}';
  }

  /// Sends the SMS code. Throws with a readable message on failure.
  static Future<void> send(String phone) async {
    await init();
    final phoneNow = e164(phone);
    // Wait between code requests: 45 s, then 2 min, then 25 min.
    await ResendCooldown.init();
    final cdKey = ResendCooldown.keyFor('sms', phoneNow);
    final left = ResendCooldown.secondsLeft(cdKey);
    if (left > 0) throw Exception(ResendCooldown.waitMessage(left));
    _phone = phoneNow;
    _verificationId = null;
    _webResult = null;

    // Suspended accounts are stopped before any SMS is paid for.
    Map? c;
    try {
      final check = await SupaFlow.client.functions
          .invoke('firebase-auth/check', body: {'phone': _phone});
      if (check.data is Map) c = check.data as Map;
    } catch (_) {
      // The check is a saving, not a gate: sign-in still refuses suspended accounts.
    }
    if (c != null && c['banned'] == true) {
      throw AuthException('${c['message'] ?? 'User is banned'}', code: 'user_banned');
    }

    final auth = fb.FirebaseAuth.instance;
    if (kIsWeb) {
      // Invisible "not a robot" check, then the SMS.
      _webResult = await auth.signInWithPhoneNumber(_phone);
      ResendCooldown.markSent(cdKey);
      return;
    }
    final done = Completer<void>();
    await auth.verifyPhoneNumber(
      phoneNumber: _phone,
      forceResendingToken: _resendToken,
      timeout: const Duration(seconds: 60),
      verificationCompleted: (_) {
        // Android may read the SMS itself; the user still types the code.
      },
      verificationFailed: (e) {
        if (!done.isCompleted) done.completeError(Exception(_reason(e)));
      },
      codeSent: (id, token) {
        _verificationId = id;
        _resendToken = token;
        ResendCooldown.markSent(cdKey);
        if (!done.isCompleted) done.complete();
      },
      codeAutoRetrievalTimeout: (id) => _verificationId ??= id,
    );
    return done.future;
  }

  /// Checks the code with Firebase and returns the Firebase ID token.
  static Future<String> _confirm(String code) async {
    await init();
    fb.UserCredential cred;
    if (kIsWeb) {
      final r = _webResult;
      if (r == null) throw Exception('Request a new code first');
      cred = await r.confirm(code.trim());
    } else {
      final id = _verificationId;
      if (id == null) throw Exception('Request a new code first');
      cred = await fb.FirebaseAuth.instance.signInWithCredential(
          fb.PhoneAuthProvider.credential(verificationId: id, smsCode: code.trim()));
    }
    final token = await cred.user?.getIdToken(true);
    if (token == null || token.isEmpty) throw Exception('Could not confirm the code');
    return token;
  }

  /// Sign in (or sign up) to SchatzApp with the code.
  static Future<Session> signIn(String code) async {
    final idToken = await _confirm(code);
    final res = await SupaFlow.client.functions
        .invoke('firebase-auth/login', body: {'id_token': idToken});
    final d = res.data;
    if (d is! Map || d['refresh_token'] == null) {
      throw Exception('${(d is Map ? d['message'] : null) ?? 'Could not sign in'}');
    }
    // Firebase was only needed for the code.
    unawaited(fb.FirebaseAuth.instance.signOut().catchError((_) {}));
    final s = await SupaFlow.client.auth.setSession('${d['refresh_token']}');
    if (s.session == null) throw Exception('Could not sign in');
    return s.session!;
  }

  /// Confirm a new number for the signed-in user (Security > Change number).
  static Future<void> changeNumber(String code) async {
    final idToken = await _confirm(code);
    await SupaFlow.client.functions
        .invoke('firebase-auth/change-phone', body: {'id_token': idToken});
    unawaited(fb.FirebaseAuth.instance.signOut().catchError((_) {}));
    // Pick up the new number in the session.
    try {
      await SupaFlow.client.auth.refreshSession();
    } catch (_) {}
  }

  static String _reason(fb.FirebaseAuthException e) {
    switch (e.code) {
      case 'invalid-phone-number':
        return 'That phone number is not valid. Check the country and number.';
      case 'too-many-requests':
      case 'quota-exceeded':
        return 'Too many codes requested. Please wait a few minutes and try again.';
      case 'network-request-failed':
        return 'Could not reach SchatzApp. Check your connection and try again.';
      case 'operation-not-allowed':
        return 'SMS codes are not available for this country yet.';
      default:
        return e.message ?? 'Could not send the code. Please try again.';
    }
  }

  /// Readable text for a wrong or expired code.
  static String codeError(Object e) {
    if (e is FunctionException) {
      final d = e.details;
      if (d is Map && d['message'] != null) return '${d['message']}';
      return 'Something went wrong. Please try again.';
    }
    if (e is AuthException) return e.message;
    if (e is fb.FirebaseAuthException) {
      switch (e.code) {
        case 'invalid-verification-code':
          return 'Wrong code. Check the SMS and try again.';
        case 'session-expired':
        case 'code-expired':
          return 'This code has expired. Tap Resend.';
        default:
          return _reason(e);
      }
    }
    return '$e'.replaceFirst('Exception: ', '');
  }
}
