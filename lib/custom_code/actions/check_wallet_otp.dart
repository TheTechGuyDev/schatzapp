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

Future<bool> checkWalletOtp(
  String channel,
  String destination,
  String code,
) async {
  try {
    // Email codes are sent by SchatzApp's own email service; SMS codes
    // still use wallet-otp.
    final response = await SupaFlow.client.functions.invoke(
      channel == 'email' ? 'wallet-email-otp' : 'wallet-otp',
      method: HttpMethod.post,
      body: {
        'action': 'check',
        'channel': channel,
        'destination': destination,
        'code': code,
      },
    );

    final data = response.data;
    return data is Map && data['success'] == true;
  } catch (e) {
    return false;
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
