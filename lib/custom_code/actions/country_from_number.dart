import '/backend/schema/structs/index.dart';
import 'get_countries_list.dart';

/// If a typed number carries an international code (+233..., 00233...,
/// or 233... with enough digits) that belongs to a different country than
/// the one selected, returns that country. Local numbers (starting with 0)
/// and numbers already in the selected country return null.
CountryStruct? countryFromNumber(String raw, String currentIso) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  var digits = t.replaceAll(RegExp(r'[^0-9]'), '');
  final explicit = t.startsWith('+') || digits.startsWith('00');
  if (digits.startsWith('00')) digits = digits.substring(2);
  if (digits.isEmpty || (!explicit && digits.startsWith('0'))) return null;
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
