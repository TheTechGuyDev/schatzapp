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

Future<String> callReloadly(
  String service,
  String path,
  String method,
  String bodyJson,
) async {
  try {
    final response = await SupaFlow.client.functions.invoke(
      'reloadly-proxy',
      body: {
        'service': service,
        'path': path,
        'method': method,
        'body': bodyJson.isNotEmpty ? jsonDecode(bodyJson) : null,
      },
    );

    return jsonEncode(response.data);
  } catch (e) {
    return jsonEncode({'error': 'CALL_FAILED', 'message': serverErrorText(e)});
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
