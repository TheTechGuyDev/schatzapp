import 'package:flutter/services.dart';

/// Formats an amount while typing: 1000000.5 shows as 1,000,000.5.
/// Up to 2 decimal places. A comma typed by the user (decimal-comma
/// keyboards) counts as the decimal point.
class AmountCommaFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    var raw = newValue.text;
    // A single comma just typed is a decimal point.
    final caret = newValue.selection.end;
    if (raw.length == oldValue.text.length + 1 &&
        caret > 0 &&
        caret <= raw.length &&
        raw[caret - 1] == ',' &&
        !raw.contains('.')) {
      raw = '${raw.substring(0, caret - 1)}.${raw.substring(caret)}';
    }
    // Digits after the caret, so the caret can be put back in place.
    final safeCaret = caret.clamp(0, raw.length);
    final digitsAfter =
        raw.substring(safeCaret).replaceAll(RegExp(r'[^0-9.]'), '').length;

    final plain = raw.replaceAll(',', '');
    if (plain.isEmpty) return const TextEditingValue();
    if (!RegExp(r'^\d*\.?\d{0,2}$').hasMatch(plain)) return oldValue;

    final dot = plain.indexOf('.');
    var whole = dot < 0 ? plain : plain.substring(0, dot);
    final frac = dot < 0 ? '' : plain.substring(dot);
    whole = whole.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    final buf = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) buf.write(',');
      buf.write(whole[i]);
    }
    final text = '$buf$frac';

    // Put the caret back before the same number of digits.
    var pos = text.length;
    var seen = 0;
    while (pos > 0 && seen < digitsAfter) {
      pos--;
      if (text[pos] != ',') seen++;
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: pos),
    );
  }
}
