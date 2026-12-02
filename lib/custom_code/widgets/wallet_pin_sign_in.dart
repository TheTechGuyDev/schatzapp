// Automatic FlutterFlow imports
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

import '/auth/supabase_auth/auth_util.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Wallet tab → Sign In: opens the wallet of this SchatzApp account with the
/// wallet PIN. The email/phone, if typed, must match the wallet's.
Future<bool> walletPinSignIn(
  BuildContext context, {
  required String identifier,
  required String pin,
}) async {
  void say(String t) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  final p = pin.trim();
  if (p.length < 4) {
    say('Enter your wallet PIN');
    return false;
  }
  try {
    final w = await SupaFlow.client
        .from('wallets')
        .select('id, email, wallet_phone_number')
        .eq('user_id', currentUserUid)
        .maybeSingle();
    if (w == null) {
      say('No wallet on this account yet. Tap Sign Up to create one.');
      return false;
    }
    final id = identifier.trim().toLowerCase();
    if (id.isNotEmpty) {
      final email = '${w['email'] ?? ''}'.trim().toLowerCase();
      final digits = id.replaceAll(RegExp(r'\D'), '');
      final phone =
          '${w['wallet_phone_number'] ?? ''}'.replaceAll(RegExp(r'\D'), '');
      final local = digits.startsWith('0') ? digits.substring(1) : digits;
      final matches = (email.isNotEmpty && id == email) ||
          (digits.length >= 7 &&
              phone.isNotEmpty &&
              (phone.endsWith(local) || phone == digits));
      if (!matches) {
        say('That email or phone number does not match this wallet.');
        return false;
      }
    }
    final ok = await verifyWalletPin(p);
    if (!ok) {
      say('Wrong PIN. Try again or tap Forget PIN?');
      return false;
    }
    say('Wallet unlocked');
    await WalletSession.setSignedOut(false);
    return true;
  } catch (e) {
    say(serverErrorText(e));
    return false;
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!


/// Wallet-only sign out: the chat account stays signed in, but the Wallets
/// tab shows the wallet Log In screen until the PIN is entered again.
class WalletSession {
  static String get _key => 'wallet_signed_out_$currentUserUid';
  static String _loadedFor = '';
  static final ValueNotifier<bool> signedOut = ValueNotifier<bool>(false);
  static bool _loaded = false;

  static Future<bool> load() async {
    if (!_loaded || _loadedFor != currentUserUid) {
      try {
        final p = await SharedPreferences.getInstance();
        signedOut.value = p.getBool(_key) ?? false;
      } catch (_) {}
      _loaded = true;
      _loadedFor = currentUserUid;
    }
    return signedOut.value;
  }

  static Future<void> setSignedOut(bool value) async {
    signedOut.value = value;
    _loaded = true;
    _loadedFor = currentUserUid;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_key, value);
    } catch (_) {}
  }
}
