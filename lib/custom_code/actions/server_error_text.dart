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

import 'package:supabase_flutter/supabase_flutter.dart';

const String kAccountSuspendedMessage =
    'Your account is suspended. Contact support.';

/// True for a banned/suspended account error from Supabase Auth.
bool isBannedAuthError(Object e) {
  final t = e.toString().toLowerCase();
  if (e is AuthException) {
    final code = (e.code ?? '').toLowerCase();
    if (code == 'user_banned') return true;
  }
  return t.contains('user is banned') ||
      t.contains('user_banned') ||
      t.contains('banned');
}

/// Readable text for a server error (database function, edge function,
/// auth), e.g. "Your account is restricted". Falls back to a short
/// generic line instead of a raw exception dump.
String serverErrorText(Object e, {String fallback = 'Something went wrong. Try again.'}) {
  if (isBannedAuthError(e)) return kAccountSuspendedMessage;
  String msg = '';
  if (e is PostgrestException) {
    msg = e.message;
  } else if (e is AuthException) {
    msg = e.message;
  } else if (e is FunctionException) {
    final d = e.details;
    if (d is Map) {
      msg = (d['message'] ?? d['error'] ?? d['msg'] ?? '').toString();
    } else if (d != null) {
      msg = d.toString();
    }
    if (msg.isEmpty) msg = e.reasonPhrase ?? '';
  } else {
    msg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
  }
  msg = msg.trim();
  // Fraud protection held this payment: record it, maybe ask for a selfie.
  if (FraudGuard.isFraud(msg)) {
    FraudGuard.onError(msg);
    return FraudGuard.clean(msg);
  }
  if (msg.isEmpty || msg.length > 240 || msg.contains('Instance of')) {
    return fallback;
  }
  return msg;
}

/// Shows [serverErrorText] in a SnackBar. [delayMs] lets it replace a
/// generic SnackBar that the calling page shows right after a failure.
void showServerError(Object e, {int delayMs = 0, String? fallback}) {
  void show() {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null) return;
    final messenger = ScaffoldMessenger.maybeOf(ctx);
    if (messenger == null) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(serverErrorText(e,
            fallback: fallback ?? 'Something went wrong. Try again.')),
        duration: const Duration(seconds: 5),
      ));
  }

  if (delayMs <= 0) {
    show();
  } else {
    Future.delayed(Duration(milliseconds: delayMs), show);
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
