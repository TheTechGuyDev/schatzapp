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

/// Why the last createWallet failed (shown to the user).
String createWalletError = '';

Future<bool> createWallet(
  String userId,
  String fullName,
  String email,
  String dialCode,
  String isoCode,
  String localPhone,
) async {
  createWalletError = '';
  try {
    final dialDigits = dialCode.replaceAll(RegExp(r'[^0-9]'), '');
    var digitsOnly = localPhone.replaceAll(RegExp(r'[^0-9]'), '');
    if (dialDigits.isNotEmpty && digitsOnly.startsWith(dialDigits)) {
      digitsOnly = digitsOnly.substring(dialDigits.length);
    }
    // "name+tag@x.com" is the same inbox as "name@x.com": save the plain one.
    final e = email.trim().toLowerCase();
    final at = e.lastIndexOf('@');
    if (at > 0) {
      email = '${e.substring(0, at).split('+').first}@${e.substring(at + 1)}';
    }
    // wallets.wallet_country_code must be a SchatzWallet country
    // (supported_countries). +1 numbers can match several countries
    // (US, Canada, islands...): use the supported one with the same code.
    final dialPlus = '+$dialDigits';
    var supported = <Map<String, dynamic>>[];
    try {
      supported = List<Map<String, dynamic>>.from(await SupaFlow.client
          .from('supported_countries')
          .select('iso_code, dial_code, is_active, currency_code')
          .or('iso_code.eq.${isoCode.toUpperCase()},dial_code.eq.$dialPlus,dial_code.eq.$dialDigits'));
    } catch (_) {/* not readable: keep the number's own country */}
    final active = supported.where((r) => r['is_active'] != false).toList();
    String? iso;
    for (final r in active) {
      if ('${r['iso_code']}'.toUpperCase() == isoCode.toUpperCase()) iso = '${r['iso_code']}';
    }
    if (iso == null && active.isNotEmpty) {
      const prefer = ['US', 'CA', 'GB'];
      active.sort((a, b) {
        int rank(Map r) {
          final i = prefer.indexOf('${r['iso_code']}'.toUpperCase());
          return i < 0 ? 99 : i;
        }
        return rank(a).compareTo(rank(b));
      });
      iso = '${active.first['iso_code']}';
    }
    if (iso != null) {
      isoCode = iso;
    } else if (dialDigits == '1') {
      // List not readable here: +1 wallets are United States wallets.
      isoCode = 'US';
    }
    // The country's own currency from the list (SQL 074), else the app's map.
    String? listCurrency;
    for (final r in active) {
      if ('${r['iso_code']}'.toUpperCase() == isoCode.toUpperCase() &&
          '${r['currency_code'] ?? ''}'.isNotEmpty) {
        listCurrency = '${r['currency_code']}';
      }
    }
    final currency = listCurrency ?? currencyForCountryCode(isoCode);
    await SupaFlow.client.from('profiles').update({
      'full_name': fullName,
    }).eq('id', userId);
    // A wallet from an earlier try (e.g. PIN step not finished): update it
    // instead of failing on a second insert.
    final existing = await SupaFlow.client
        .from('wallets')
        .select('user_id')
        .eq('user_id', userId)
        .maybeSingle();
    if (existing != null) {
      await SupaFlow.client.from('wallets').update({
        'wallet_phone_number': digitsOnly,
        'wallet_country_code': isoCode,
        'email': email,
      }).eq('user_id', userId);
      return true;
    }
    await SupaFlow.client.from('wallets').insert({
      'user_id': userId,
      'wallet_phone_number': digitsOnly,
      'wallet_country_code': isoCode,
      'email': email,
      'currency': currency,
      'balance': 0,
      'schatz_balance': 0,
      'kyc_status': 'not_started',
      'wallet_status': 'active',
    });
    return true;
  } on PostgrestException catch (e) {
    print('createWallet failed: ${e.message}');
    createWalletError = e.message.contains('already used')
        ? 'This email is already used by another wallet. Go back and use a different email.'
        : e.message.contains('wallet_country_code')
            ? 'SchatzWallet is not available for this phone number\'s country yet. Please contact support.'
            : e.message;
    return false;
  } catch (e) {
    print('createWallet failed: $e');
    createWalletError = 'Wallet could not be created. Check your connection and try again.';
    return false;
  }
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
