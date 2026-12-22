// Add Card page: every field checked as you type.
// Only the last 4 digits, the brand and the billing address are saved.
// The full card number and CVV are never stored or sent anywhere.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '/backend/supabase/supabase.dart';
import '/custom_code/actions/save_card.dart';
import 'app_palette.dart';

const _purple = Color(0xFF935CCC);

class AddCardForm extends StatefulWidget {
  const AddCardForm({super.key});
  @override
  State<AddCardForm> createState() => _AddCardFormState();
}

class _AddCardFormState extends State<AddCardForm> {
  final _number = TextEditingController();
  final _expiry = TextEditingController();
  final _cvv = TextEditingController();
  final _first = TextEditingController();
  final _last = TextEditingController();
  final _street = TextEditingController();
  final _city = TextEditingController();
  final _state = TextEditingController();
  final _post = TextEditingController();
  String? _country; // country name
  List<String> _countries = [];
  bool _busy = false;
  bool _tried = false;

  @override
  void initState() {
    super.initState();
    for (final c in [_number, _expiry, _cvv, _first, _last, _street, _city, _state, _post]) {
      c.addListener(() => setState(() {}));
    }
    _loadCountries();
  }

  Future<void> _loadCountries() async {
    try {
      final rows = await SupaFlow.client.from('supported_countries').select();
      final names = <String>{};
      for (final r in rows as List) {
        final n = '${r['name'] ?? r['country_name'] ?? r['country'] ?? ''}'.trim();
        if (n.isNotEmpty && n != 'null') names.add(n);
      }
      final list = names.toList()..sort();
      if (mounted && list.isNotEmpty) setState(() => _countries = list);
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final c in [_number, _expiry, _cvv, _first, _last, _street, _city, _state, _post]) {
      c.dispose();
    }
    super.dispose();
  }

  // ---------- checks ----------
  String get _digits => _number.text.replaceAll(RegExp(r'\D'), '');

  String get _brand {
    final d = _digits;
    if (RegExp(r'^3[47]').hasMatch(d)) return 'Amex';
    if (RegExp(r'^(5061|5078|5079|6500)').hasMatch(d)) return 'Verve';
    if (d.startsWith('4')) return 'Visa';
    if (RegExp(r'^(5[1-5]|2[2-7])').hasMatch(d)) return 'Mastercard';
    return '';
  }

  bool _luhn(String d) {
    var sum = 0;
    var alt = false;
    for (var i = d.length - 1; i >= 0; i--) {
      var n = int.parse(d[i]);
      if (alt) {
        n *= 2;
        if (n > 9) n -= 9;
      }
      sum += n;
      alt = !alt;
    }
    return sum % 10 == 0;
  }

  String? get _numberErr {
    final d = _digits;
    if (d.isEmpty) return 'Enter your card number';
    final ok = _brand == 'Amex' ? d.length == 15 : (d.length >= 16 && d.length <= 19);
    if (!ok || !_luhn(d)) return 'Card number is not valid';
    return null;
  }

  String? get _expiryErr {
    final m = RegExp(r'^(\d{2})/(\d{2})$').firstMatch(_expiry.text);
    if (m == null) return 'Use MM/YY';
    final mm = int.parse(m.group(1)!);
    final yy = 2000 + int.parse(m.group(2)!);
    if (mm < 1 || mm > 12) return 'Month must be 01 to 12';
    final now = DateTime.now();
    if (yy < now.year || (yy == now.year && mm < now.month)) return 'This card has expired';
    if (yy > now.year + 20) return 'Check the year';
    return null;
  }

  String? get _cvvErr {
    final need = _brand == 'Amex' ? 4 : 3;
    return _cvv.text.length == need ? null : 'CVV is $need digits';
  }

  String? _nameErr(TextEditingController c, String label) {
    final t = c.text.trim();
    if (t.length < 2) return 'Enter your $label';
    return null;
  }

  String? _reqErr(TextEditingController c, String label, {int min = 2}) =>
      c.text.trim().length < min ? 'Enter your $label' : null;

  String? get _postErr {
    final t = _post.text.trim();
    if (t.length < 3) return 'Enter your postcode';
    return null;
  }

  bool get _valid =>
      _numberErr == null &&
      _expiryErr == null &&
      _cvvErr == null &&
      _nameErr(_first, 'first name') == null &&
      _nameErr(_last, 'last name') == null &&
      _reqErr(_street, 'street address', min: 3) == null &&
      _reqErr(_city, 'city') == null &&
      _reqErr(_state, 'state or region') == null &&
      _postErr == null &&
      _country != null;

  Future<void> _save() async {
    setState(() => _tried = true);
    if (!_valid || _busy) return;
    setState(() => _busy = true);
    final res = await saveCard(_digits, _first.text.trim(), _last.text.trim(),
        _street.text.trim(), _city.text.trim(), _state.text.trim(),
        _post.text.trim(), _country!);
    if (!mounted) return;
    setState(() => _busy = false);
    Map d = {};
    try {
      d = jsonDecode(res) as Map;
    } catch (_) {}
    if (d['success'] == true) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Card saved')));
      Navigator.of(context).maybePop();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${d['message'] ?? 'Could not save the card. Please try again.'}')));
    }
  }

  // ---------- UI ----------
  Widget _field(String label, TextEditingController c,
      {String? error,
      String? hint,
      IconData? icon,
      TextInputType? keyboard,
      List<TextInputFormatter>? formatters,
      bool obscure = false,
      TextCapitalization caps = TextCapitalization.words}) {
    final showErr = _tried || c.text.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w600, color: AppPalette.ink)),
        const SizedBox(height: 6),
        TextField(
          controller: c,
          keyboardType: keyboard,
          inputFormatters: formatters,
          obscureText: obscure,
          textCapitalization: caps,
          style: TextStyle(fontSize: 16, color: AppPalette.ink),
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: icon == null ? null : Icon(icon, color: _purple),
            filled: true,
            fillColor: AppPalette.c(0xFFFFFFFF),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            errorText: showErr ? error : null,
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: AppPalette.c(0xFFD9CCF0))),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: _purple, width: 1.5)),
            errorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Colors.red)),
            focusedErrorBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: Colors.red)),
          ),
        ),
      ]),
    );
  }

  Widget _section(String title, List<Widget> children) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
            child: Text(title,
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppPalette.c(0xFF6B6480))),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
            decoration: BoxDecoration(
              color: AppPalette.c(0xFFF4F1F8),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: AppPalette.c(0xFFE4DAEF)),
            ),
            child: Column(children: children),
          ),
        ],
      );

  Future<void> _pickCountry() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppPalette.c(0xFFFFFFFF),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (c) => _CountrySheet(countries: _countries),
    );
    if (picked != null) setState(() => _country = picked);
  }

  @override
  Widget build(BuildContext context) {
    final letters = [
      FilteringTextInputFormatter.allow(RegExp(r"[A-Za-zÀ-ÿ' -]")),
      LengthLimitingTextInputFormatter(30),
    ];
    return Scaffold(
      backgroundColor: AppPalette.c(0xFFFFFFFF),
      appBar: AppBar(
        backgroundColor: AppPalette.c(0xFFFFFFFF),
        foregroundColor: AppPalette.ink,
        elevation: 0,
        title: const Text('Add Card', style: TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            _section('Card details', [
              _field('Card number', _number,
                  hint: '1234 5678 9012 3456',
                  icon: Icons.credit_card_rounded,
                  keyboard: TextInputType.number,
                  caps: TextCapitalization.none,
                  error: _numberErr,
                  formatters: [_CardNumberFormatter()]),
              if (_brand.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(_brand,
                        style: const TextStyle(
                            color: _purple, fontWeight: FontWeight.w700)),
                  ),
                ),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: _field('Expiry date', _expiry,
                      hint: 'MM/YY',
                      icon: Icons.event_rounded,
                      keyboard: TextInputType.number,
                      caps: TextCapitalization.none,
                      error: _expiryErr,
                      formatters: [_ExpiryFormatter()]),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _field('CVV', _cvv,
                      hint: _brand == 'Amex' ? '4 digits' : '3 digits',
                      icon: Icons.lock_rounded,
                      keyboard: TextInputType.number,
                      caps: TextCapitalization.none,
                      obscure: true,
                      error: _cvvErr,
                      formatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(_brand == 'Amex' ? 4 : 3),
                      ]),
                ),
              ]),
            ]),
            _section('Billing name', [
              _field('First name', _first,
                  error: _nameErr(_first, 'first name'), formatters: letters),
              _field('Last name', _last,
                  error: _nameErr(_last, 'last name'), formatters: letters),
            ]),
            _section('Billing address', [
              _field('Street address', _street,
                  icon: Icons.home_rounded,
                  error: _reqErr(_street, 'street address', min: 3),
                  formatters: [LengthLimitingTextInputFormatter(80)]),
              _field('City / Town', _city,
                  icon: Icons.location_city_rounded,
                  error: _reqErr(_city, 'city'),
                  formatters: [LengthLimitingTextInputFormatter(40)]),
              _field('State / Region', _state,
                  icon: Icons.map_rounded,
                  error: _reqErr(_state, 'state or region'),
                  formatters: [LengthLimitingTextInputFormatter(40)]),
              _field('Postcode', _post,
                  icon: Icons.markunread_mailbox_rounded,
                  caps: TextCapitalization.characters,
                  error: _postErr,
                  formatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9 -]')),
                    LengthLimitingTextInputFormatter(10),
                  ]),
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Country',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppPalette.ink)),
                  const SizedBox(height: 6),
                  InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _pickCountry,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      decoration: BoxDecoration(
                        color: AppPalette.c(0xFFFFFFFF),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                            color: _tried && _country == null
                                ? Colors.red
                                : AppPalette.c(0xFFD9CCF0)),
                      ),
                      child: Row(children: [
                        const Icon(Icons.public_rounded, color: _purple),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(_country ?? 'Select country',
                              style: TextStyle(
                                  fontSize: 16,
                                  color: _country == null
                                      ? AppPalette.black45
                                      : AppPalette.ink)),
                        ),
                        Icon(Icons.keyboard_arrow_down_rounded, color: AppPalette.black45),
                      ]),
                    ),
                  ),
                  if (_tried && _country == null)
                    const Padding(
                      padding: EdgeInsets.only(top: 6, left: 12),
                      child: Text('Select your country',
                          style: TextStyle(color: Colors.red, fontSize: 12)),
                    ),
                ]),
              ),
            ]),
            const SizedBox(height: 14),
            Row(children: [
              const Icon(Icons.verified_user_rounded, color: _purple, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    'Only the last 4 digits are saved. Your full card number and CVV are never stored.',
                    style: TextStyle(fontSize: 12, color: AppPalette.c(0xFF6B6480))),
              ),
            ]),
            const SizedBox(height: 18),
            SizedBox(
              height: 54,
              child: ElevatedButton(
                onPressed: _busy ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _valid ? _purple : _purple.withValues(alpha: 0.45),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Save card',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CountrySheet extends StatefulWidget {
  const _CountrySheet({required this.countries});
  final List<String> countries;
  @override
  State<_CountrySheet> createState() => _CountrySheetState();
}

class _CountrySheetState extends State<_CountrySheet> {
  String _q = '';
  @override
  Widget build(BuildContext context) {
    final list = widget.countries
        .where((c) => c.toLowerCase().contains(_q.toLowerCase()))
        .toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            autofocus: false,
            onChanged: (v) => setState(() => _q = v),
            decoration: InputDecoration(
              hintText: 'Search country',
              prefixIcon: const Icon(Icons.search),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? const Center(child: Text('No countries found'))
              : ListView.builder(
                  itemCount: list.length,
                  itemBuilder: (c, i) => ListTile(
                    title: Text(list[i]),
                    onTap: () => Navigator.pop(context, list[i]),
                  ),
                ),
        ),
      ]),
    );
  }
}

/// 1234 5678 9012 3456 (Amex: 3782 822463 10005), digits only.
class _CardNumberFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue o, TextEditingValue n) {
    var d = n.text.replaceAll(RegExp(r'\D'), '');
    final amex = RegExp(r'^3[47]').hasMatch(d);
    final max = amex ? 15 : 19;
    if (d.length > max) d = d.substring(0, max);
    final groups = amex ? [4, 6, 5] : [4, 4, 4, 4, 3];
    final b = StringBuffer();
    var i = 0;
    for (final g in groups) {
      if (i >= d.length) break;
      if (b.isNotEmpty) b.write(' ');
      final end = (i + g).clamp(0, d.length);
      b.write(d.substring(i, end));
      i = end;
    }
    final t = b.toString();
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}

/// MM/YY with the slash added as you type.
class _ExpiryFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue o, TextEditingValue n) {
    var d = n.text.replaceAll(RegExp(r'\D'), '');
    if (d.length > 4) d = d.substring(0, 4);
    // "4" -> "04/" style help for months 2-9.
    if (d.length == 1 && int.parse(d) > 1) d = '0$d';
    final deleting = n.text.length < o.text.length;
    String t;
    if (d.length >= 3) {
      t = '${d.substring(0, 2)}/${d.substring(2)}';
    } else if (d.length == 2 && !deleting) {
      t = '$d/';
    } else {
      t = d;
    }
    return TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }
}
