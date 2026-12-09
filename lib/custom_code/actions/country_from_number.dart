import '/backend/schema/structs/index.dart';
import 'get_countries_list.dart';

/// If a typed number carries an international code (+233..., 00233...,
/// or 233... with enough digits) that belongs to a different country than
/// the one selected, returns that country. Local numbers (starting with 0)
/// and numbers already in the selected country return null.
/// National number shapes (without the leading 0) for the countries most
/// used in SchatzApp. Used to find the country of a local number.
const Map<String, String> _localShapes = {
  'NG': r'^[789][01]\d{8}$',
  'GH': r'^[235]\d{8}$',
  'KE': r'^[17]\d{8}$',
  'UG': r'^7\d{8}$',
  'TZ': r'^[67]\d{8}$',
  'ZA': r'^[6-8]\d{8}$',
  'CM': r'^6\d{8}$',
  'GB': r'^7\d{9}$',
};

/// A local number (0903..., 903..., 0244...) that can only belong to one
/// known country, and not to the selected one, returns that country.
CountryStruct? _countryFromLocal(String digits, String currentIso) {
  final n = digits.startsWith('0') ? digits.substring(1) : digits;
  final cur = _localShapes[currentIso.toUpperCase()];
  if (cur != null && RegExp(cur).hasMatch(n)) return null;
  final hits = [
    for (final e in _localShapes.entries)
      if (RegExp(e.value).hasMatch(n)) e.key
  ];
  if (hits.length != 1) return null;
  for (final c in getCountriesList()) {
    if (c.isoCode.toUpperCase() == hits.first) {
      return c.isoCode == currentIso ? null : c;
    }
  }
  return null;
}

CountryStruct? countryFromNumber(String raw, String currentIso) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  var digits = t.replaceAll(RegExp(r'[^0-9]'), '');
  final explicit = t.startsWith('+') || digits.startsWith('00');
  if (digits.startsWith('00')) digits = digits.substring(2);
  if (digits.isEmpty) return null;
  if (!explicit) {
    final local = _countryFromLocal(digits, currentIso);
    if (local != null) return local;
  }
  if (!explicit && digits.startsWith('0')) return null;
  // Without + or 00, only treat it as international when it is long enough
  // to hold a country code and a full number.
  if (!explicit && digits.length < 11) return null;

  final all = getCountriesList();
  final current = all.where((c) => c.isoCode == currentIso).toList();
  if (current.isNotEmpty &&
      current.first.dialCode.isNotEmpty &&
      digits.startsWith(current.first.dialCode)) {
    return null;
  }
  CountryStruct? best;
  for (final c in all) {
    final code = c.dialCode.replaceAll(RegExp(r'[^0-9]'), '');
    if (code.isEmpty || !digits.startsWith(code)) continue;
    if (digits.length - code.length < 6) continue;
    if (best == null || code.length > best.dialCode.length) best = c;
  }
  if (best == null || best.isoCode == currentIso) return null;
  return best;
}
