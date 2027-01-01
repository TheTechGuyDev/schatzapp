// Phone number spacing used everywhere in the app.
//
//   +2349032877996  ->  +234 903 287 7996
//   09032877996     ->  0903 287 7996      (typing, Nigeria selected)
//   +4930123456789  ->  +49 30 123456789
//
// Typing boxes use PhoneInputFormatter: digits only, spaced as you type,
// and no more digits once the country's longest number is reached.
// Read the typed number with phoneDigits(controller.text).
import 'dart:math' as math;
import '/app_state.dart';

import 'package:flutter/services.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';
// Lengths per country (not exported by the package).
// ignore: implementation_imports
import 'package:phone_numbers_parser/src/metadata/metadata_finder.dart';

/// Only the digits of [s].
String phoneDigits(String? s) => (s ?? '').replaceAll(RegExp(r'[^0-9]'), '');

IsoCode? _iso(String? iso) {
  final v = (iso ?? '').trim().toUpperCase();
  if (v.isEmpty) return null;
  for (final c in IsoCode.values) {
    if (c.name == v) return c;
  }
  return null;
}

/// Longest national number (without 0 or country code) for a country.
int maxNationalDigits(String? iso) {
  final code = _iso(iso);
  if (code == null) return 15;
  try {
    final l = MetadataFinder.findMetadataLengthForIsoCode(code);
    final all = <int>[...l.mobile, ...l.fixedLine];
    if (all.isEmpty) all.addAll(l.general);
    if (all.isEmpty) return 15;
    return all.reduce(math.max);
  } catch (_) {
    return 15;
  }
}

/// Spaces a national number (without 0) the way the country writes it.
String _spaceNsn(String nsn, IsoCode? code) {
  if (nsn.isEmpty) return '';
  if (code != null) {
    try {
      return PhoneNumberFormatter.formatNsn(nsn, code);
    } catch (_) {}
  }
  // Unknown country: groups of 3, last group of up to 4.
  final b = StringBuffer();
  var i = 0;
  while (nsn.length - i > 4) {
    b.write(nsn.substring(i, i + 3));
    b.write(' ');
    i += 3;
  }
  b.write(nsn.substring(i));
  return b.toString();
}

/// Display form of any stored phone number, with + and spaces.
/// Text that is not a phone number is returned unchanged.
String prettyPhone(String? raw, {String? iso}) {
  final s = (raw ?? '').trim();
  final d = phoneDigits(s);
  if (d.length < 6 || d.length > 16) return s;
  // Must look like a number: only digits, spaces, +, -, ( ).
  if (RegExp(r'[^0-9+\-() ]').hasMatch(s)) return s;
  try {
    if (s.startsWith('0') && !s.startsWith('00')) {
      // Local number (0903...): show it with the country code, using the
      // given country or the user's own selected one.
      var code = _iso(iso);
      if (code == null) {
        try {
          code = _iso(FFAppState().selectedCountry.isoCode);
        } catch (_) {}
      }
      if (code == null) return _spaceNsn(d, null);
      final p = PhoneNumber.parse(s, callerCountry: code);
      return '+${p.countryCode} ${p.formatNsn()}';
    }
    final intl = s.startsWith('00') ? d.substring(2) : d;
    final p = PhoneNumber.parse('+$intl');
    return '+${p.countryCode} ${p.formatNsn()}';
  } catch (_) {
    return s.startsWith('+') ? s : '+$d';
  }
}

/// Typing box formatter: digits only, spaced, capped per country.
/// [isoOf] gives the selected country each time (it can change).
class PhoneInputFormatter extends TextInputFormatter {
  PhoneInputFormatter(this.isoOf);
  final String Function() isoOf;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    var d = phoneDigits(newValue.text);
    final iso = isoOf();
    final lead0 = d.startsWith('0');
    final max = maxNationalDigits(iso) + (lead0 ? 1 : 0);
    if (d.length > max) {
      // Over the limit: keep what was there.
      final oldD = phoneDigits(oldValue.text);
      d = oldD.length <= max ? oldD : d.substring(0, max);
    }
    final code = _iso(iso);
    final text = lead0
        ? (d.length <= 1 ? d : '0${_spaceNsn(d.substring(1), code)}')
        : _spaceNsn(d, code);
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }
}
