// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import '/auth/supabase_auth/auth_util.dart';
import '/wallet/wallet_p_i_n/wallet_p_i_n_widget.dart';

const _wPurple = Color(0xFF935CCC);
Color get _wInk => AppPalette.c(0xFF111B21);
Color get _wSoft => AppPalette.c(0xFF667781);
Color get _wTint => AppPalette.c(0xFFF3EEF9);
Color get _wLine => AppPalette.c(0xFFECE7F3);

String _sfz(num v) => NumberFormat('#,##0.##').format(v);

void _wSay(BuildContext context, String t) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(t)));

Widget _wButton(String label, VoidCallback? onTap, {bool busy = false}) =>
    SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton(
        onPressed: busy ? null : onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: _wPurple,
          disabledBackgroundColor: _wPurple.withOpacity(0.5),
          foregroundColor: Colors.white,
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        ),
        child: busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2.5, color: Colors.white))
            : Text(label,
                style:
                    const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      ),
    );

/// Asks for the wallet PIN with the app's PIN sheet. True when correct.
Future<bool> _askWalletPin(BuildContext context) async {
  FFAppState().walletPinBuffer = '';
  FFAppState().walletPinResult = false;
  await showModalBottomSheet(
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    enableDrag: false,
    context: context,
    builder: (c) => Padding(
      padding: MediaQuery.viewInsetsOf(c),
      child: WalletPINWidget(onPinVerified: (_) async {}),
    ),
  );
  return FFAppState().walletPinResult == true;
}

// ===================================================================
// DONATION
// ===================================================================

class WalletDonationView extends StatefulWidget {
  const WalletDonationView({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<WalletDonationView> createState() => _WalletDonationViewState();
}

class _WalletDonationViewState extends State<WalletDonationView> {
  static const _causes = [
    (
      'schatzapp',
      'SchatzApp Community Fund',
      'Supports SchatzApp community projects.',
      Icons.volunteer_activism
    ),
    ('unicef', 'UNICEF', 'Help children in need worldwide.', Icons.child_care),
    (
      'red_cross',
      'Red Cross',
      'Disaster relief and emergency care.',
      Icons.local_hospital_rounded
    ),
  ];
  static const _amounts = [100, 500, 1000, 5000];

  String _cause = 'schatzapp';
  int? _amount = 500;
  final _other = TextEditingController();
  bool _busy = false;
  double _balance = 0;
  String _currency = 'NGN';

  @override
  void initState() {
    super.initState();
    _other.addListener(() => setState(() {}));
    _loadWallet();
  }

  @override
  void dispose() {
    _other.dispose();
    super.dispose();
  }

  Future<void> _loadWallet() async {
    try {
      final w = await SupaFlow.client
          .from('wallets')
          .select('schatz_balance, currency')
          .eq('user_id', currentUserUid)
          .maybeSingle();
      if (!mounted || w == null) return;
      setState(() {
        _balance = (w['schatz_balance'] as num?)?.toDouble() ?? 0;
        _currency = '${w['currency'] ?? 'NGN'}';
      });
    } catch (_) {}
  }

  double get _value {
    if (_amount != null) return _amount!.toDouble();
    return double.tryParse(_other.text.replaceAll(',', '').trim()) ?? 0;
  }

  // Check before the PIN: cause and amount.
  Future<bool> _confirmDonation(String cause, double v) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppPalette.surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (c) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: _wLine, borderRadius: BorderRadius.circular(2))),
              const SizedBox(height: 18),
              const Icon(Icons.volunteer_activism_rounded,
                  color: _wPurple, size: 40),
              const SizedBox(height: 10),
              Text(tr('Confirm donation'),
                  style: TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700, color: _wInk)),
              const SizedBox(height: 16),
              _confirmRow(tr('Cause'), cause),
              _confirmRow(tr('Amount'), '${_sfz(v)} SFZ'),
              _confirmRow(tr('About'), '€${(v / 100).toStringAsFixed(2)}'),
              const SizedBox(height: 8),
              Text(tr('Donations cannot be reversed once sent.'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _wSoft, fontSize: 12.5)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(c, false),
                      style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(50),
                          shape: const StadiumBorder(),
                          side: BorderSide(color: _wLine)),
                      child: Text(tr('Recheck'),
                          style: TextStyle(color: _wInk)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(c, true),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: _wPurple,
                          foregroundColor: Colors.white,
                          minimumSize: const Size.fromHeight(50),
                          shape: const StadiumBorder()),
                      child: Text(tr('Continue')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    return ok == true;
  }

  Widget _confirmRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            Text(label, style: TextStyle(color: _wSoft, fontSize: 14)),
            const Spacer(),
            Flexible(
              child: Text(value,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                      color: _wInk, fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );

  Future<void> _donate() async {
    final v = _value;
    if (v <= 0) {
      _wSay(context, 'Choose or enter an amount');
      return;
    }
    if (_amount == null && (v < 100 || v > 9999999)) {
      _wSay(context, 'Enter between 3 and 7 digits (100 to 9,999,999 SFZ)');
      return;
    }
    if (v > _balance) {
      _wSay(context, 'Not enough Schatz in your wallet');
      return;
    }
    final name = _causes.firstWhere((c) => c.$1 == _cause).$2;
    if (!await _confirmDonation(name, v)) return;
    if (!mounted) return;
    if (!await _askWalletPin(context)) return;
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      final rate = await callFxRate('EUR', _currency);
      final local = (v / 100) * rate;
      final key =
          'don-${currentUserUid}-${DateTime.now().millisecondsSinceEpoch}';
      final r = await SupaFlow.client.rpc('donate_schatz', params: {
        'p_cause': _cause,
        'p_sfz_amount': v,
        'p_local_amount': local,
        'p_idempotency_key': key,
      });
      if (!mounted) return;
      final ref = r is Map ? '${r['reference'] ?? ''}' : '';
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          icon: const Icon(Icons.favorite_rounded, color: _wPurple, size: 40),
          title: Text(tr('Thank you!')),
          content: Text(
            'You donated ${_sfz(v)} Schatz to $name.\nReference: $ref',
            textAlign: TextAlign.center,
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c), child: Text(tr('Done'))),
          ],
        ),
      );
      _other.clear();
      await _loadWallet();
    } catch (e) {
      if (mounted) _wSay(context, serverErrorText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient:
                const LinearGradient(colors: [_wPurple, Color(0xFF6E3FA8)]),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Row(
            children: [
              const Icon(Icons.volunteer_activism,
                  color: Colors.white, size: 34),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Give with Schatz'),
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text('Available: ${_sfz(_balance)} SFZ',
                        style: TextStyle(
                            color: Colors.white.withOpacity(0.9),
                            fontSize: 13.5)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(tr('Choose a cause'),
            style: TextStyle(
                color: _wInk, fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        for (final c in _causes)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: InkWell(
              onTap: () => setState(() => _cause = c.$1),
              borderRadius: BorderRadius.circular(18),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: _cause == c.$1 ? _wTint : AppPalette.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                      color: _cause == c.$1 ? _wPurple : _wLine,
                      width: _cause == c.$1 ? 1.6 : 1),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: _wTint,
                      child: Icon(c.$4, color: _wPurple),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c.$2,
                              style: TextStyle(
                                  color: _wInk,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600)),
                          Text(c.$3,
                              style:
                                  TextStyle(color: _wSoft, fontSize: 13)),
                        ],
                      ),
                    ),
                    Icon(
                        _cause == c.$1
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked,
                        color: _cause == c.$1
                            ? _wPurple
                            : const Color(0xFFC9C2D3)),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(height: 10),
        Text(tr('Amount (SFZ)'),
            style: TextStyle(
                color: _wInk, fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final a in _amounts)
              ChoiceChip(
                label: Text(_sfz(a)),
                selected: _amount == a,
                selectedColor: _wPurple,
                labelStyle: TextStyle(
                    color: _amount == a ? Colors.white : _wInk,
                    fontWeight: FontWeight.w600),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)),
                onSelected: (_) => setState(() {
                  _amount = a;
                  _other.clear();
                }),
              ),
            ChoiceChip(
              label: Text(tr('Other')),
              selected: _amount == null,
              selectedColor: _wPurple,
              labelStyle: TextStyle(
                  color: _amount == null ? Colors.white : _wInk,
                  fontWeight: FontWeight.w600),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30)),
              onSelected: (_) => setState(() => _amount = null),
            ),
          ],
        ),
        if (_amount == null) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _other,
            autofocus: true,
            // Whole Schatz, 3 to 7 digits (100 to 9,999,999).
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(7),
            ],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: tr('Enter amount'),
              suffixText: 'SFZ',
              filled: true,
              fillColor: AppPalette.surface,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide(color: _wLine)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide(color: _wLine)),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: const BorderSide(color: _wPurple, width: 1.6)),
            ),
            cursorColor: _wPurple,
          ),
        ],
        const SizedBox(height: 8),
        Text('≈ €${(_value / 100).toStringAsFixed(2)}',
            style: TextStyle(color: _wSoft, fontSize: 13)),
        const SizedBox(height: 22),
        _wButton(_value > 0 ? 'Donate ${_sfz(_value)} SFZ' : 'Donate', _donate,
            busy: _busy),
        const SizedBox(height: 12),
        Text(
          tr('Donations are collected in the SchatzApp donations account and paid out to the chosen cause. You will find this donation in your transaction history.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: _wSoft, fontSize: 12.5, height: 1.4),
        ),
      ],
    );
  }
}

// ===================================================================
// STATEMENT DOWNLOAD
// ===================================================================

class WalletStatementView extends StatefulWidget {
  const WalletStatementView({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<WalletStatementView> createState() => _WalletStatementViewState();
}

class _WalletStatementViewState extends State<WalletStatementView> {
  int _range = 0; // 0 this month, 1 last month, 2 last 3 months, 3 custom
  late DateTimeRange _custom;
  bool _busy = false;
  List<Map<String, dynamic>> _rows = [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    final n = DateTime.now();
    _custom = DateTimeRange(
        start: DateTime(n.year, n.month, 1),
        end: DateTime(n.year, n.month, n.day));
    _load();
  }

  DateTimeRange get _period {
    final n = DateTime.now();
    switch (_range) {
      case 1:
        return DateTimeRange(
            start: DateTime(n.year, n.month - 1, 1),
            end: DateTime(n.year, n.month, 0));
      case 2:
        return DateTimeRange(
            start: DateTime(n.year, n.month - 2, 1),
            end: DateTime(n.year, n.month, n.day));
      case 3:
        return _custom;
      default:
        return DateTimeRange(
            start: DateTime(n.year, n.month, 1),
            end: DateTime(n.year, n.month, n.day));
    }
  }

  bool _isIn(Map r) {
    final t = '${r['type'] ?? ''}';
    return t == 'topup' || t == 'send_money_in' || t == 'giftcard_received';
  }

  Future<void> _load() async {
    setState(() => _loaded = false);
    final p = _period;
    try {
      final rows = await SupaFlow.client
          .from('wallet_transactions')
          .select(
              'type, status, amount, currency, balance_after, reference, created_at, metadata')
          .eq('user_id', currentUserUid)
          .gte('created_at', p.start.toUtc().toIso8601String())
          .lt('created_at',
              p.end.add(const Duration(days: 1)).toUtc().toIso8601String())
          .order('created_at', ascending: true)
          .limit(2000);
      if (!mounted) return;
      setState(() {
        _rows = (rows as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loaded = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loaded = true);
      _wSay(context, serverErrorText(e));
    }
  }

  String _label(String t) {
    switch (t) {
      case 'topup':
        return 'Top up';
      case 'send_money_in':
        return 'Money received';
      case 'send_money_out':
        return 'Money sent';
      case 'giftcard_purchase':
        return 'Gift card';
      case 'giftcard_received':
        return 'Gift card received';
      case 'airtime':
      case 'airtime_purchase':
        return 'Airtime';
      case 'data':
      case 'data_purchase':
        return 'Data';
      case 'donation':
        return 'Donation';
      default:
        return t.replaceAll('_', ' ');
    }
  }

  Future<void> _download() async {
    if (_rows.isEmpty) {
      _wSay(context, 'No transactions in this period');
      return;
    }
    setState(() => _busy = true);
    try {
      String name = '';
      String account = '';
      try {
        final w = await SupaFlow.client
            .from('wallets')
            .select('schatz_account_number')
            .eq('user_id', currentUserUid)
            .maybeSingle();
        account = '${w?['schatz_account_number'] ?? ''}';
        final p = await SupaFlow.client
            .from('profiles')
            .select('full_name')
            .eq('id', currentUserUid)
            .maybeSingle();
        name = '${p?['full_name'] ?? ''}';
      } catch (_) {}

      final period = _period;
      final df = DateFormat('d MMM yyyy');
      final tf = DateFormat('d MMM yyyy, HH:mm');
      double totalIn = 0, totalOut = 0;
      for (final r in _rows) {
        if (!const ['completed', 'success'].contains('${r['status']}')) continue;
        final a = (r['amount'] as num?)?.toDouble() ?? 0;
        _isIn(r) ? totalIn += a : totalOut += a;
      }

      final doc = pw.Document();
      const purple = PdfColor.fromInt(0xFF935CCC);
      doc.addPage(pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        header: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('SchatzApp Wallet Statement',
                style: pw.TextStyle(
                    fontSize: 20,
                    fontWeight: pw.FontWeight.bold,
                    color: purple)),
            pw.SizedBox(height: 6),
            if (name.isNotEmpty) pw.Text(name),
            if (account.isNotEmpty) pw.Text('Account: $account'),
            pw.Text(
                'Period: ${df.format(period.start)} - ${df.format(period.end)}'),
            pw.Text('Generated: ${tf.format(DateTime.now())}'),
            pw.SizedBox(height: 10),
            pw.Text(
                'Money in: ${_sfz(totalIn)} SFZ    Money out: ${_sfz(totalOut)} SFZ'),
            pw.SizedBox(height: 12),
          ],
        ),
        build: (_) => [
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(
                color: PdfColors.white, fontWeight: pw.FontWeight.bold),
            headerDecoration: const pw.BoxDecoration(color: purple),
            cellStyle: const pw.TextStyle(fontSize: 9),
            cellAlignments: {
              3: pw.Alignment.centerRight,
              4: pw.Alignment.centerRight,
            },
            headers: [
              'Date',
              'Description',
              'Reference',
              'Amount (SFZ)',
              'Status'
            ],
            data: [
              for (final r in _rows)
                [
                  tf.format(DateTime.parse('${r['created_at']}').toLocal()),
                  _label('${r['type']}'),
                  '${r['reference'] ?? ''}',
                  '${_isIn(r) ? '+' : '-'}${_sfz((r['amount'] as num?) ?? 0)}',
                  '${r['status'] ?? ''}',
                ],
            ],
          ),
        ],
      ));
      final bytes = await doc.save();
      final file = XFile.fromData(bytes,
          mimeType: 'application/pdf',
          name:
              'SchatzApp-statement-${DateFormat('yyyyMMdd').format(period.start)}-${DateFormat('yyyyMMdd').format(period.end)}.pdf');
      await Share.shareXFiles([file], subject: 'SchatzApp wallet statement');
    } catch (e) {
      if (mounted) _wSay(context, 'Could not create the statement: $e');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('d MMM yyyy');
    final p = _period;
    const ranges = ['This month', 'Last month', 'Last 3 months', 'Custom'];
    double inSum = 0, outSum = 0;
    for (final r in _rows) {
      if (!const ['completed', 'success'].contains('${r['status']}')) continue;
      final a = (r['amount'] as num?)?.toDouble() ?? 0;
      _isIn(r) ? inSum += a : outSum += a;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      children: [
        Text(tr('Statement period'),
            style: TextStyle(
                color: _wInk, fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (var i = 0; i < ranges.length; i++)
              ChoiceChip(
                label: Text(ranges[i]),
                selected: _range == i,
                selectedColor: _wPurple,
                labelStyle: TextStyle(
                    color: _range == i ? Colors.white : _wInk,
                    fontWeight: FontWeight.w600),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)),
                onSelected: (_) async {
                  if (i == 3) {
                    final now = DateTime.now();
                    final r = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime(now.year - 3),
                      lastDate: now,
                      initialDateRange: _custom,
                    );
                    if (r == null) return;
                    _custom = r;
                  }
                  setState(() => _range = i);
                  _load();
                },
              ),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppPalette.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _wLine),
          ),
          child: !_loaded
              ? const Center(
                  child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(color: _wPurple),
                ))
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${df.format(p.start)} - ${df.format(p.end)}',
                        style: TextStyle(
                            color: _wInk,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    _statRow('Transactions', '${_rows.length}'),
                    _statRow('Money in', '+${_sfz(inSum)} SFZ',
                        color: const Color(0xFF1E9E52)),
                    _statRow('Money out', '-${_sfz(outSum)} SFZ',
                        color: const Color(0xFFDF1609)),
                  ],
                ),
        ),
        const SizedBox(height: 22),
        _wButton('Download PDF statement', _download, busy: _busy),
        const SizedBox(height: 10),
        Text(
          tr('The PDF lists every transaction in the period with its date, reference and status. You can save it or send it to any app.'),
          textAlign: TextAlign.center,
          style: TextStyle(color: _wSoft, fontSize: 12.5, height: 1.4),
        ),
      ],
    );
  }

  Widget _statRow(String k, String v, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Expanded(
                child: Text(k,
                    style: TextStyle(color: _wSoft, fontSize: 14))),
            Text(v,
                style: TextStyle(
                    color: color ?? _wInk,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

// ===================================================================
// WALLET HELP & SUPPORT
// ===================================================================

class WalletHelpView extends StatelessWidget {
  const WalletHelpView({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    void open(Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    final rows = <(IconData, String, String, VoidCallback)>[
      (
        Icons.account_balance_wallet_outlined,
        'Deposits and payments',
        'Problems with a top up or payment',
        () => open(const ContactSupportPage())
      ),
      (
        Icons.swap_horiz_rounded,
        'Transfers',
        'Money sent or received',
        () => open(const ContactSupportPage())
      ),
      (
        Icons.support_agent_rounded,
        'Chat with support',
        'Send us a message, we reply in the app',
        () => open(const ContactSupportPage())
      ),
      (
        Icons.bug_report_outlined,
        'Report a problem',
        'Something is not working',
        () => open(const ReportProblemPage())
      ),
      (
        Icons.help_outline_rounded,
        'Frequently asked questions',
        'Quick answers',
        () => open(const FaqsPage())
      ),
      (
        Icons.description_outlined,
        'Terms and conditions',
        'How SchatzApp works',
        () => open(const TermsPage())
      ),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Material(
              color: AppPalette.surface,
              borderRadius: BorderRadius.circular(18),
              child: ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: _wLine)),
                onTap: r.$4,
                leading: CircleAvatar(
                    backgroundColor: _wTint,
                    child: Icon(r.$1, color: _wPurple)),
                title: Text(r.$2,
                    style: TextStyle(
                        color: _wInk, fontWeight: FontWeight.w600)),
                subtitle: Text(r.$3, style: TextStyle(color: _wSoft)),
                trailing: const Icon(Icons.chevron_right_rounded,
                    color: Color(0xFFB0B0B0)),
              ),
            ),
          ),
      ],
    );
  }
}

// ===================================================================
// ACCOUNT LIMITS (from the server)
// ===================================================================

class WalletLimitsView extends StatefulWidget {
  const WalletLimitsView({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<WalletLimitsView> createState() => _WalletLimitsViewState();
}

class _WalletLimitsViewState extends State<WalletLimitsView> {
  Map<String, dynamic>? _l;
  String? _err;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await SupaFlow.client.rpc('get_my_wallet_limits');
      if (mounted) setState(() => _l = Map<String, dynamic>.from(r as Map));
    } catch (e) {
      if (mounted) setState(() => _err = serverErrorText(e));
    }
  }

  num _n(String k) => (_l?[k] as num?) ?? 0;

  Widget _row(String label, num limit, {num? used}) {
    final pct = (used == null || limit <= 0)
        ? null
        : math.min(1.0, used.toDouble() / limit.toDouble());
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(label,
                      style: TextStyle(color: _wInk, fontSize: 14.5))),
              Text('${_sfz(limit)} SFZ',
                  style: TextStyle(
                      color: _wInk,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700)),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                    used == null ? 'Per transaction' : 'Used ${_sfz(used)} SFZ',
                    style: TextStyle(color: _wSoft, fontSize: 12.5)),
              ),
              Text('≈ €${_sfz(limit / 100)}',
                  style: TextStyle(color: _wSoft, fontSize: 12.5)),
            ],
          ),
          if (pct != null) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: pct,
                minHeight: 6,
                backgroundColor: _wTint,
                color: pct > 0.9 ? const Color(0xFFDF1609) : _wPurple,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _card(String title, List<Widget> rows) => Container(
        margin: const EdgeInsets.only(bottom: 14),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        decoration: BoxDecoration(
          color: AppPalette.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: _wLine),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: const TextStyle(
                    color: _wPurple,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700)),
            ...rows,
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_err != null) {
      return Center(
          child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_err!, textAlign: TextAlign.center)));
    }
    if (_l == null) {
      return const Center(child: CircularProgressIndicator(color: _wPurple));
    }
    final verified = _l!['tier'] == 'verified';
    return RefreshIndicator(
      color: _wPurple,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: verified ? AppPalette.c(0xFFE8F8EE) : _wTint,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Row(
              children: [
                Icon(verified ? Icons.verified_rounded : Icons.info_outline,
                    color: verified ? const Color(0xFF1E9E52) : _wPurple),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    verified
                        ? 'Verified account: you have the higher limits.'
                        : 'Your limits increase once your identity is verified.',
                    style: TextStyle(color: _wInk, fontSize: 13.5),
                  ),
                ),
              ],
            ),
          ),
          _card('Top-up limits', [
            _row('Single deposit', _n('single_deposit')),
            _row('Daily deposit', _n('daily_deposit'),
                used: _n('deposited_today')),
            _row('Monthly deposit', _n('monthly_deposit'),
                used: _n('deposited_month')),
          ]),
          _card('Transfer limits', [
            _row('Single transfer', _n('single_transfer')),
            _row('Daily transfer', _n('daily_transfer'),
                used: _n('sent_today')),
            _row('Monthly transfer', _n('monthly_transfer'),
                used: _n('sent_month')),
          ]),
        ],
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!

/// After a successful purchase: closes the review sheet and opens the
/// transaction receipt (uses the id from the result, or the newest one).
/// Shows only the first and last character of a gift card code,
/// e.g. "SCHZ F53K N641" -> "S**********1".
String maskGiftCode(String? code) {
  final c = (code ?? '').replaceAll(RegExp(r'\s+'), '');
  if (c.length <= 2) return c.isEmpty ? '' : '${c[0]}*';
  return '${c[0]}${'*' * (c.length - 2)}${c[c.length - 1]}';
}

/// Data and Airtime: opens the receipt for this purchase. The receipt
/// finds the record by the wallet reference (or the provider id).
Future<void> openPurchaseResultReceipt(
    BuildContext context, String resultJson) async {
  String? id;
  try {
    final r = jsonDecode(resultJson);
    if (r is Map) {
      id = (r['reference'] ?? r['transactionId'])?.toString();
    }
  } catch (_) {}
  if (id == null || id.isEmpty || id == 'null') {
    await openPurchaseReceipt(context, resultJson);
    return;
  }
  if (!context.mounted) return;
  GoRouter.of(context).pushNamed(
    'TransactionDetails',
    queryParameters: {'transactionId': id},
  );
}

Future<void> openPurchaseReceipt(
    BuildContext sheetContext, String resultJson) async {
  final router = GoRouter.of(sheetContext);
  // Close every open sheet (review, recipient) before showing the receipt.
  Navigator.of(sheetContext).popUntil((r) => r is! PopupRoute);
  String? id;
  String? reference;
  try {
    final r = jsonDecode(resultJson);
    if (r is Map) {
      id = (r['transactionId'] ?? r['transaction_id'] ?? r['txId'])
          ?.toString();
      reference = r['reference']?.toString();
    }
  } catch (_) {}
  // This purchase's own record (never an older one).
  if ((id == null || id.isEmpty) && (reference ?? '').isNotEmpty) {
    try {
      final row = await SupaFlow.client
          .from('wallet_transactions')
          .select('id')
          .eq('user_id', currentUserUid)
          .eq('reference', reference!)
          .limit(1)
          .maybeSingle();
      id = row?['id']?.toString();
    } catch (_) {}
  }
  if (id == null || id.isEmpty) {
    try {
      final row = await SupaFlow.client
          .from('wallet_transactions')
          .select('id')
          .eq('user_id', currentUserUid)
          .order('created_at', ascending: false, nullsFirst: false)
          .limit(1)
          .maybeSingle();
      id = row?['id']?.toString();
    } catch (_) {}
  }
  if (id == null || id.isEmpty) return;
  router.pushNamed(
    'TransactionDetails',
    queryParameters: {'transactionId': id},
  );
}
