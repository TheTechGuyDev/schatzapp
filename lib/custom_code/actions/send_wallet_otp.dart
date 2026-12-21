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

import 'dart:convert';
import '/custom_code/actions/resend_cooldown.dart';

/// Why the last code could not be sent (shown to the user).
String walletOtpError = '';

Future<bool> sendWalletOtp(String channel, String destination) async {
  walletOtpError = '';
  // Wait between code requests: 45 s, then 2 min, then 25 min.
  await ResendCooldown.init();
  final cdKey = ResendCooldown.keyFor(channel, destination);
  final left = ResendCooldown.secondsLeft(cdKey);
  if (left > 0) {
    walletOtpError = ResendCooldown.waitMessage(left);
    return false;
  }
  try {
    // Email codes are sent by SchatzApp's own email service; SMS codes
    // still use wallet-otp.
    final response = await SupaFlow.client.functions.invoke(
      channel == 'email' ? 'wallet-email-otp' : 'wallet-otp',
      method: HttpMethod.post,
      body: {
        'action': 'start',
        'channel': channel,
        'destination': destination,
      },
    );

    final data = response.data;
    final ok = data is Map && data['success'] == true;
    if (!ok) walletOtpError = data is Map ? '${data['error'] ?? ''}' : '';
    if (ok) ResendCooldown.markSent(cdKey);
    return ok;
  } on FunctionException catch (e) {
    final d = e.details;
    walletOtpError = d is Map ? '${d['error'] ?? ''}' : '';
    if (walletOtpError.isEmpty) walletOtpError = 'Could not send the code (${e.status}).';
    return false;
  } catch (e) {
    walletOtpError = 'Could not send the code. Check your connection.';
    return false;
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
