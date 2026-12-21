// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;
import '/custom_code/actions/firebase_phone.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

Future<bool> sendPhoneOtp(String phone) async {
  // Clean the number: "+234 0701-180 3036" -> "+2347011803036".
  final clean = phone.trim().startsWith('+')
      ? '+${phone.replaceAll(RegExp(r'[^0-9]'), '')}'
      : phone.replaceAll(RegExp(r'[^0-9+]'), '');
  try {
    // SMS through Firebase (much cheaper than Twilio).
    await FirebasePhone.send(clean);
    return true;
  } catch (e) {
    // Replace the page's generic "Couldn't send OTP" with the real reason.
    if (isBannedAuthError(e)) {
      showServerError(e, delayMs: 300);
    } else {
      Future.delayed(const Duration(milliseconds: 300), () {
        final ctx = appNavigatorKey.currentContext;
        if (ctx == null) return;
        ScaffoldMessenger.maybeOf(ctx)
          ?..clearSnackBars()
          ..showSnackBar(SnackBar(
            content: Text(_otpReason(e)),
            duration: const Duration(seconds: 6),
          ));
      });
    }
    return false;
  }
}

/// A clear reason for a failed OTP request.
String _otpReason(Object e) {
  final plain = '$e'.replaceFirst('Exception: ', '');
  if (plain.startsWith('Please wait') || plain.startsWith('That phone number') || plain.startsWith('Too many codes') ||
      plain.startsWith('Could not reach') || plain.startsWith('SMS codes are not')) {
    return plain;
  }
  final t = '${e is AuthException ? '${e.code} ${e.message}' : e}'.toLowerCase();
  if (t.contains('security purposes') || t.contains('over_sms_send_rate') ||
      t.contains('rate limit') || t.contains('too many') || t.contains('429')) {
    return 'Too many codes requested. Please wait a few minutes and try again.';
  }
  // Firebase error 39: Firebase refused this number for now, usually after
  // many code requests for the same number (a per-number limit).
  if (t.contains('error-code:-39') || t.contains('error code:39') ||
      t.contains('error code: 39')) {
    return 'Too many codes were requested for this number. Please wait a few hours and try again.';
  }
  if (t.contains('invalid') && t.contains('phone')) {
    return 'That phone number is not valid. Check the country and number.';
  }
  if (t.contains('sms') || t.contains('twilio') || t.contains('provider') ||
      t.contains('sending')) {
    return 'Our SMS service could not send the code right now. Please try again shortly.';
  }
  if (t.contains('socket') || t.contains('network') || t.contains('timed out') ||
      t.contains('failed host lookup')) {
    return 'Could not reach SchatzApp. Check your connection and try again.';
  }
  final m = serverErrorText(e, fallback: '');
  return m.isEmpty ? "Couldn't send OTP, please try again." : 'Couldn\'t send OTP: $m';
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
