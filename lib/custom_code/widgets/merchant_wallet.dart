// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/custom_code/actions/index.dart'; // Imports custom actions
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '/auth/supabase_auth/auth_util.dart';
import '/wallet/wallet_p_i_n/wallet_p_i_n_widget.dart';
import 'ai_companion.dart' show AiCompanion;

// ===================================================================
// Subscription Plans, Switch account and the Merchant Wallet
// ===================================================================

const _deep = Color(0xFF4B22B5);
const _brand = Color(0xFF7B3FE4);
const dashboardUrl = 'https://merchant.schatzpay.com/';

Color get _ink => AppPalette.c(0xFF1B1230);
Color get _soft => AppPalette.c(0xFF6B6480);
Color get _cardBg => AppPalette.c(0xFFFFFFFF);
Color get _tint => AppPalette.c(0xFFF2EEF8);
Color get _line => AppPalette.c(0xFFE4DAEF);

String _naira(num v) => '₦${NumberFormat('#,##0').format(v)}';
String _sfz(num v) => '${NumberFormat('#,##0.##').format(v)} SFZ';

void _say(BuildContext c, String t) => ScaffoldMessenger.of(c)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(t)));

String _err(Object e) {
  if (e is FunctionException && e.details is Map) {
    return '${(e.details as Map)['message'] ?? 'Something went wrong'}';
  }
  return serverErrorText(e);
}

/// Businesses whose Merchant Wallet this user can open: the owner and
/// Directors (owner's own business first).
Future<List<Map<String, dynamic>>> myWalletMerchants() async {
  try {
    final r = await SupaFlow.client.rpc('sp_my_wallet_merchants');
    return [for (final e in r as List) Map<String, dynamic>.from(e as Map)];
  } catch (_) {
    return [];
  }
}

/// Verified (approved) businesses only: the ones you can switch to.
Future<List<Map<String, dynamic>>> switchableMerchants() async =>
    [for (final m in await myWalletMerchants()) if ('${m['status']}' == 'approved') m];

/// The merchant this user owns (null if none).
Future<Map<String, dynamic>?> myOwnedMerchant() async {
  final all = await myWalletMerchants();
  for (final m in all) {
    if (m['is_owner'] == true) return m;
  }
  return null;
}

Future<DateTime?> planUntil(String plan) async {
  try {
    final r = await SupaFlow.client
        .from('user_subscriptions')
        .select('expires_at')
        .eq('user_id', currentUserUid)
        .eq('plan_id', plan)
        .maybeSingle();
    final t = DateTime.tryParse('${r?['expires_at'] ?? ''}')?.toLocal();
    return t != null && t.isAfter(DateTime.now()) ? t : null;
  } catch (_) {
    return null;
  }
}

/// Wallet PIN sheet. True when the PIN was right.
Future<bool> _askPin(BuildContext context) async {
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

/// Pays for a plan from SchatzWallet (any plan / term). True when paid.
Future<bool> subscribeToPlan(BuildContext context, String plan, int months, String title,
    {String? priceLabel}) async {
  num price = 0;
  if (priceLabel == null) {
    try {
      final r = await SupaFlow.client
          .from('subscription_plans')
          .select('price_ngn')
          .eq('id', plan)
          .eq('months', months)
          .maybeSingle();
      price = (r?['price_ngn'] as num?) ?? 0;
    } catch (_) {}
  }
  if (!context.mounted) return false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: _cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      icon: const Text('👑', style: TextStyle(fontSize: 36)),
      title: Text(title, style: TextStyle(color: _ink, fontWeight: FontWeight.w800)),
      content: Text(
        'Pay ${priceLabel ?? _naira(price)} from your SchatzWallet for $months month${months == 1 ? '' : 's'}?',
        textAlign: TextAlign.center,
        style: TextStyle(color: _soft, fontSize: 15),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel', style: TextStyle(color: _soft))),
        TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Pay now', style: TextStyle(color: _brand, fontWeight: FontWeight.w700))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  if (!await _askPin(context) || !context.mounted) return false;
  try {
    final res = await SupaFlow.client.functions.invoke('ai-companion', body: {
      'action': 'subscribe',
      'plan': plan,
      'months': months,
      'idempotency_key': 'sub-$plan-$months-$currentUserUid-${DateTime.now().millisecondsSinceEpoch}',
    });
    final d = res.data is Map ? res.data as Map : {};
    if (d['success'] != true) {
      if (context.mounted) _say(context, '${d['message'] ?? 'Payment did not go through'}');
      return false;
    }
    if (context.mounted) _say(context, '$title is active. Reference: ${d['reference']}');
    return true;
  } catch (e) {
    if (context.mounted) _say(context, _err(e));
    return false;
  }
}

// ===================================================================
// Rows on the SchatzWallet profile page
// ===================================================================
class WalletProfileExtras extends StatefulWidget {
  const WalletProfileExtras({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<WalletProfileExtras> createState() => _WalletProfileExtrasState();
}

class _WalletProfileExtrasState extends State<WalletProfileExtras> {
  // Merchant accounts (MP numbers) a business has linked this user to.
  List<Map<String, dynamic>> _linked = [];

  @override
  void initState() {
    super.initState();
    SupaFlow.client.rpc('sp_my_linked_accounts').then((r) {
      if (!mounted) return;
      setState(() => _linked =
          (r as List).map((e) => Map<String, dynamic>.from(e)).toList());
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    if (_linked.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
          child: Text('Merchant accounts linked to you',
              style: TextStyle(color: _soft, fontWeight: FontWeight.w700)),
        ),
        for (final a in _linked)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 6),
            leading: CircleAvatar(
              backgroundColor: _tint,
              child: const Icon(Icons.storefront_rounded, color: _brand),
            ),
            title: Text(
                '${a['merchant_name']}${'${a['alias'] ?? ''}'.trim().isEmpty ? '' : ' ${a['alias']}'}',
                style: TextStyle(color: _ink, fontWeight: FontWeight.w700)),
            subtitle: Text(
                '${a['account_number']}${a['status'] == 'suspended' ? '  ·  Suspended' : ''}',
                style: TextStyle(color: _soft)),
            trailing: Icon(Icons.chevron_right_rounded, color: _soft),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => LinkedAccountPaymentsPage(account: a))),
          ),
      ]),
    );
  }
}

/// Payments into one linked account, last 2 months only.
class LinkedAccountPaymentsPage extends StatefulWidget {
  const LinkedAccountPaymentsPage({super.key, required this.account});
  final Map<String, dynamic> account;
  @override
  State<LinkedAccountPaymentsPage> createState() => _LinkedAccountPaymentsPageState();
}

class _LinkedAccountPaymentsPageState extends State<LinkedAccountPaymentsPage> {
  List<Map<String, dynamic>>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await SupaFlow.client.rpc('sp_linked_account_payments',
          params: {'p_account': widget.account['account_id']});
      if (mounted) {
        setState(() => _rows =
            (r as List).map((e) => Map<String, dynamic>.from(e)).toList());
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load payments.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.account;
    final title =
        '${a['merchant_name']}${'${a['alias'] ?? ''}'.trim().isEmpty ? '' : ' ${a['alias']}'}';
    return Scaffold(
      backgroundColor: AppPalette.surface,
      appBar: AppBar(
        backgroundColor: AppPalette.surface,
        foregroundColor: _ink,
        elevation: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          Text('${a['account_number']}', style: TextStyle(color: _soft, fontSize: 12)),
        ]),
      ),
      body: _error != null
          ? Center(child: Text(_error!))
          : _rows == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.all(12), children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                      child: Text('Payments from the last 2 months',
                          style: TextStyle(color: _soft, fontSize: 12)),
                    ),
                    if (_rows!.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 60),
                        child: Center(
                            child: Text('No payments yet', style: TextStyle(color: _soft))),
                      ),
                    for (final p in _rows!)
                      ListTile(
                        title: Text(SchatzPayRequestsPrice.of(p),
                            style: TextStyle(color: _ink, fontWeight: FontWeight.w800)),
                        subtitle: Text(
                            '${p['payer_name'] ?? 'Customer'} · ${p['sp_reference'] ?? ''}\n'
                            '${DateFormat('d MMM y, HH:mm').format(DateTime.parse('${p['paid_at'] ?? p['created_at']}').toLocal())}',
                            style: TextStyle(color: _soft)),
                        isThreeLine: true,
                        trailing: Text('${p['status']}' == 'success' ? 'Paid' : '${p['status']}'.replaceAll('_', ' '),
                            style: TextStyle(
                                color: '${p['status']}' == 'success' ? Colors.green : _soft,
                                fontWeight: FontWeight.w700)),
                      ),
                  ]),
                ),
    );
  }
}

/// Same price text as the pay sheet (€10.00, ₦5,000.00 ...).
class SchatzPayRequestsPrice {
  static String of(Map r) {
    final cur = '${r['currency'] ?? 'NGN'}'.toUpperCase();
    final v = (r['amount'] as num?) ?? 0;
    const sym = {'NGN': '₦', 'EUR': '€', 'USD': '\$', 'GBP': '£', 'SFZ': 'SFZ '};
    final f = NumberFormat('#,##0.00', 'en_US').format(v);
    return sym[cur] != null ? '${sym[cur]}$f' : '$cur $f';
  }
}

/// "Plans" row for Profile settings (right after Security).
/// Shows only for verified accounts (verified means 18+).
class ProfilePlansRow extends StatefulWidget {
  const ProfilePlansRow({super.key, this.width, this.height});

  /// Warm the Plans check so Settings shows everything at once.
  static Future<void> prefetch() => _ProfilePlansRowState.prefetch();
  final double? width;
  final double? height;

  @override
  State<ProfilePlansRow> createState() => _ProfilePlansRowState();
}

class _ProfilePlansRowState extends State<ProfilePlansRow> {
  // Remembered per user so the row shows at once, with the rest of Settings.
  static final Map<String, bool> _cache = {};
  static String get _key => 'plans_visible_$currentUserUid';

  /// Called early (Home start) so Settings already knows.
  static Future<void> prefetch() async {
    try {
      final r = await SupaFlow.client.rpc('my_plan_eligibility');
      final v = r is Map && r['can_subscribe'] == true;
      _cache[currentUserUid] = v;
      final p = await SharedPreferences.getInstance();
      await p.setBool(_key, v);
    } catch (_) {}
  }

  bool _show = _cache[currentUserUid] ?? false;

  @override
  void initState() {
    super.initState();
    if (!_cache.containsKey(currentUserUid)) {
      SharedPreferences.getInstance().then((p) {
        final v = p.getBool(_key);
        if (v != null && mounted && !_cache.containsKey(currentUserUid)) setState(() => _show = v);
      }).catchError((_) {});
    }
    prefetch().then((_) {
      final v = _cache[currentUserUid] ?? false;
      if (mounted && v != _show) setState(() => _show = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    // Same look as the other Settings rows (Security, Privacy...).
    final theme = FlutterFlowTheme.of(context);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(10, 0, 0, 10),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        InkWell(
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          focusColor: Colors.transparent,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const PlansPage())),
          child: Row(children: [
            Icon(Icons.workspace_premium_outlined,
                color: theme.primaryText, size: 24),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Plans',
                        style: GoogleFonts.plusJakartaSans(
                            color: theme.primaryText,
                            fontSize: 14,
                            fontWeight: FontWeight.bold)),
                    Text('AI Companion, Business, Merchant',
                        maxLines: 3,
                        style: GoogleFonts.plusJakartaSans(
                            color: theme.secondaryText,
                            fontSize: 13,
                            fontWeight: FontWeight.normal)),
                  ]),
            ),
            Icon(Icons.keyboard_arrow_right,
                color: theme.secondaryText, size: 24),
          ]),
        ),
        Divider(thickness: 1, indent: 60, color: theme.alternate),
      ]),
    );
  }
}

/// Small "switch account" icon for the top-right of the wallet profile.
/// Only shows for users who own a merchant or have the Merchant plan.
class WalletSwitchAccountButton extends StatefulWidget {
  const WalletSwitchAccountButton({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<WalletSwitchAccountButton> createState() => _WalletSwitchAccountButtonState();
}

class _WalletSwitchAccountButtonState extends State<WalletSwitchAccountButton> {
  List<Map<String, dynamic>> _list = [];
  bool get _merchant => _list.isNotEmpty;

  @override
  void initState() {
    super.initState();
    // Only the owner and Directors, and only verified businesses.
    switchableMerchants().then((r) {
      if (mounted) setState(() => _list = r);
    }).catchError((_) {});
  }

  /// One business: open it. Several: choose which one first.
  Future<void> _open() async {
    String? id = _list.length == 1 ? '${_list.first['id']}' : null;
    if (id == null) {
      id = await showModalBottomSheet<String>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (c) => Container(
          padding: EdgeInsets.fromLTRB(16, 18, 16, 16 + MediaQuery.paddingOf(c).bottom),
          decoration: BoxDecoration(
            color: AppPalette.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Switch to a business',
                textAlign: TextAlign.center,
                style: TextStyle(color: _ink, fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            for (final m in _list)
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                leading: CircleAvatar(
                  backgroundColor: _tint,
                  backgroundImage: '${m['logo_url'] ?? ''}'.startsWith('http')
                      ? NetworkImage('${m['logo_url']}')
                      : null,
                  child: '${m['logo_url'] ?? ''}'.startsWith('http')
                      ? null
                      : Text('${m['business_name'] ?? '?'}'.characters.first.toUpperCase(),
                          style: const TextStyle(color: _brand, fontWeight: FontWeight.w800)),
                ),
                title: Text('${m['business_name']}', style: TextStyle(color: _ink, fontWeight: FontWeight.w700)),
                subtitle: Text(m['is_owner'] == true ? 'Owner' : 'Director', style: TextStyle(color: _soft)),
                trailing: Icon(Icons.chevron_right_rounded, color: _soft),
                onTap: () => Navigator.pop(c, '${m['id']}'),
              ),
          ]),
        ),
      );
    }
    if (id == null || !mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MerchantWalletPage(initialId: id)));
  }

  @override
  Widget build(BuildContext context) {
    if (!_merchant) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 12),
      child: Tooltip(
        message: 'Switch to Merchant Wallet',
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: _open,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: AppPalette.c(0xFFEFEBF2), shape: BoxShape.circle),
            child: const Icon(Icons.swap_horiz_rounded, color: Color(0xFF935CCC), size: 22),
          ),
        ),
      ),
    );
  }
}

// ===================================================================
// SUBSCRIPTION PLANS (design: 3 plan cards)
// ===================================================================
/// Whole-number price with the currency sign: ₦2,500, €4, $5, C$6, £4.
String planPrice(String currency, num amount) {
  const signs = {'NGN': '₦', 'EUR': '€', 'USD': '\$', 'CAD': 'C\$', 'GBP': '£'};
  final n = NumberFormat('#,##0').format(amount.round());
  final sign = signs[currency.toUpperCase()];
  return sign != null ? '$sign$n' : '${currency.toUpperCase()} $n';
}

/// Business and Merchant prices for this user's region (SQL 090).
Future<Map<String, List<(int, String)>>> myPlanPrices() async {
  final out = <String, List<(int, String)>>{};
  try {
    final r = await SupaFlow.client.rpc('my_plan_prices');
    for (final e in (r as List)) {
      final m = Map<String, dynamic>.from(e as Map);
      out.putIfAbsent('${m['plan']}', () => []).add((
        (m['months'] as num).toInt(),
        planPrice('${m['currency']}', m['amount'] as num),
      ));
    }
  } catch (_) {}
  return out;
}

class PlansPage extends StatefulWidget {
  const PlansPage({super.key, this.width, this.height, this.initialPlan = 0});
  final double? width;
  final double? height;
  final int initialPlan; // 0 AI Companion, 1 Business, 2 Merchant

  @override
  State<PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends State<PlansPage> {
  late int _plan = widget.initialPlan;
  // Chosen term per plan.
  final Map<String, int> _sel = {'business': 1, 'merchant': 12};
  int get _months => _sel[_plans[_plan].$1] ?? 1;
  Map<String, DateTime?> _active = {};
  Map<String, bool> _renew = {};
  // Regional prices from the server; fallback until they load.
  Map<String, List<(int, String)>> _prices = {
    'business': [(1, '₦2,500'), (6, '₦14,000'), (12, '₦28,000')],
    'merchant': [(12, '₦15,000'), (24, '₦30,000'), (48, '₦40,000')],
  };
  late final PageController _pc = PageController(viewportFraction: 0.86, initialPage: widget.initialPlan);

  void _goTo(int i) => _pc.animateToPage(i,
      duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  bool _busy = false;

  static const _plans = [
    (
      'ai_companion', 'AI Companion', 'Your personal AI companion anytime, anywhere.',
      Icons.psychology_alt_rounded, '₦4,000', '/month',
      ['AI Boyfriend', 'AI Girlfriend', 'AI Male Best Friend', 'AI Female Best Friend',
       'Natural, human-like conversations', 'Private and always available', 'No images or videos from AI'],
    ),
    (
      'business', 'Business Plan', 'Grow your small business and get a verified store badge.',
      Icons.work_outline_rounded, '₦2,000', '/month',
      ['Verified store badge (in your name)', 'AI Salesman', 'AI Auto Reply (24/7)',
       'Upload custom background on profile', 'Business profile with store details',
       'Enhanced business tools and customer management'],
    ),
    (
      'merchant', 'Merchant Plan', 'A complete solution for merchants and payments.',
      Icons.storefront_rounded, '', '',
      ['Merchant AI Relay', 'Link multiple devices (up to 12)', 'Merchant chat page linked to SchatzPay Admin',
       'Accept and manage payments', 'Order and customer management', 'Priority support'],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _loadActive();
    myPlanPrices().then((p) {
      if (mounted && p.isNotEmpty) setState(() => _prices = {..._prices, ...p});
    });
  }

  Future<void> _loadActive() async {
    final r = await Future.wait([planUntil('ai_companion'), planUntil('business'), planUntil('merchant')]);
    final renew = <String, bool>{};
    try {
      final rows = await SupaFlow.client
          .from('user_subscriptions')
          .select('plan_id, auto_renew')
          .eq('user_id', currentUserUid);
      for (final x in rows as List) {
        renew['${x['plan_id']}'] = x['auto_renew'] == true;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _active = {'ai_companion': r[0], 'business': r[1], 'merchant': r[2]};
        _renew = renew;
      });
    }
  }

  Future<void> _setRenew(String plan, bool on) async {
    final before = _renew[plan] ?? false;
    setState(() => _renew[plan] = on);
    try {
      await SupaFlow.client.rpc('set_plan_auto_renew', params: {
        'p_plan': plan,
        'p_on': on,
        'p_months': plan == 'ai_companion' ? 1 : (_sel[plan] ?? 1),
      });
      if (mounted) _say(context, on ? 'Auto-renew is on' : 'Auto-renew is off');
    } catch (e) {
      if (mounted) {
        setState(() => _renew[plan] = before);
        _say(context, _err(e));
      }
    }
  }

  String _priceFor(String plan, int months) {
    for (final t in _prices[plan] ?? const <(int, String)>[]) {
      if (t.$1 == months) return t.$2;
    }
    return '';
  }

  Future<void> _get() async {
    final id = _plans[_plan].$1;
    if (id == 'ai_companion') {
      await AiCompanion.open(context);
      _loadActive();
      return;
    }
    setState(() => _busy = true);
    final paid = await subscribeToPlan(
        context, id, _months, id == 'business' ? 'Business Plan' : 'Merchant Plan',
        priceLabel: _priceFor(id, _months).isEmpty ? null : _priceFor(id, _months));
    if (mounted) setState(() => _busy = false);
    await _loadActive();
    if (id == 'business') return;
    if (paid && mounted) {
      await showDialog(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: _cardBg,
          title: Text('Set up SchatzPay', style: TextStyle(color: _ink)),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              'On a computer, open the SchatzPay dashboard and sign in by scanning the QR code with '
              'Settings > Link Device. Then register your business.',
              style: TextStyle(color: _soft, height: 1.4),
            ),
            const SizedBox(height: 12),
            InkWell(
              onTap: () {
                Clipboard.setData(const ClipboardData(text: dashboardUrl));
                _say(context, 'Link copied');
              },
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: _tint, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  const Expanded(child: Text(dashboardUrl, style: TextStyle(color: _deep, fontSize: 13))),
                  Icon(Icons.copy_rounded, size: 18, color: _soft),
                ]),
              ),
            ),
          ]),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('OK'))],
        ),
      );
    }
  }

  Widget _card(int i) {
    final p = _plans[i];
    final on = i == _plan;
    final until = _active[p.$1];
    return GestureDetector(
      onTap: () {
        setState(() => _plan = i);
        _pc.animateToPage(i, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: on ? _brand : _line, width: on ? 2 : 1),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 12, offset: Offset(0, 4))],
        ),
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(color: _tint, borderRadius: BorderRadius.circular(14)),
                child: Icon(p.$4, color: _brand),
              ),
              const Spacer(),
              Icon(on ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  color: on ? _brand : _soft),
            ]),
            const SizedBox(height: 12),
            Text(p.$2, style: TextStyle(color: _ink, fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(p.$3, style: TextStyle(color: _soft, fontSize: 13.5)),
            const SizedBox(height: 12),
            if (p.$1 == 'merchant' || p.$1 == 'business')
              Column(children: [
                for (final t in _prices[p.$1] ?? const <(int, String)>[])
                  InkWell(
                    onTap: () => setState(() {
                      _plan = i;
                      _sel[p.$1] = t.$1;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(children: [
                        Icon(
                            _sel[p.$1] == t.$1 && on
                                ? Icons.radio_button_checked_rounded
                                : Icons.radio_button_off_rounded,
                            size: 20,
                            color: _brand),
                        const SizedBox(width: 8),
                        Text('${t.$1} ${t.$1 == 1 ? 'Month' : 'Months'}',
                            style: TextStyle(color: _ink, fontSize: 14)),
                        const Spacer(),
                        Text(t.$2, style: TextStyle(color: _ink, fontWeight: FontWeight.w800)),
                      ]),
                    ),
                  ),
              ])
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(color: _tint, borderRadius: BorderRadius.circular(12)),
                child: Text.rich(TextSpan(children: [
                  TextSpan(text: p.$5, style: const TextStyle(color: _deep, fontSize: 20, fontWeight: FontWeight.w900)),
                  TextSpan(text: p.$6, style: TextStyle(color: _soft, fontSize: 14)),
                ])),
              ),
            if (until != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text('Active until ${DateFormat('d MMM yyyy').format(until)}',
                    style: const TextStyle(color: Color(0xFF16A34A), fontWeight: FontWeight.w700)),
              ),
            // Auto-renew: only once the plan is paid for.
            if (until != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  Icon(Icons.autorenew_rounded, color: _brand, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Auto-renew',
                        style: TextStyle(color: _ink, fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                  Switch.adaptive(
                    value: _renew[p.$1] ?? false,
                    activeColor: _brand,
                    activeTrackColor: _brand,
                    onChanged: (v) => _setRenew(p.$1, v),
                  ),
                ]),
              ),
            const SizedBox(height: 12),
            for (final f in p.$7)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Icon(Icons.check_rounded, color: Color(0xFF16A34A), size: 18),
                  const SizedBox(width: 8),
                  Expanded(child: Text(f, style: TextStyle(color: _ink, fontSize: 13.5))),
                ]),
              ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = _plans[_plan];
    return Scaffold(
      backgroundColor: AppPalette.c(0xFFF7F4FD),
      appBar: AppBar(
        backgroundColor: AppPalette.c(0xFFF7F4FD),
        elevation: 0,
        leading: IconButton(icon: Icon(Icons.arrow_back_rounded, color: _ink), onPressed: () => Navigator.pop(context)),
        centerTitle: true,
        title: const Text('SchatzApp',
            style: TextStyle(color: Color(0xFF935CCC), fontWeight: FontWeight.w800, fontSize: 24)),
      ),
      body: SafeArea(
        child: Column(children: [
          const SizedBox(height: 4),
          Text('Choose a Subscription Plan',
              style: TextStyle(color: _ink, fontSize: 22, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Unlock more features for personal, business and merchant use.',
              textAlign: TextAlign.center, style: TextStyle(color: _soft, fontSize: 13.5)),
          const SizedBox(height: 12),
          Expanded(
            // Swipe works with a finger, mouse or trackpad (also in the
            // installed web app).
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(dragDevices: {
                PointerDeviceKind.touch,
                PointerDeviceKind.mouse,
                PointerDeviceKind.trackpad,
                PointerDeviceKind.stylus,
              }),
              child: PageView.builder(
                controller: _pc,
                physics: const PageScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                itemCount: _plans.length,
                onPageChanged: (i) => setState(() => _plan = i),
                itemBuilder: (_, i) => _card(i),
              ),
            ),
          ),
          // Arrows and dots also change the plan.
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _plan > 0 ? () => _goTo(_plan - 1) : null,
              icon: Icon(Icons.chevron_left_rounded,
                  color: _plan > 0 ? _brand : _line, size: 28),
            ),
            for (var i = 0; i < _plans.length; i++)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _goTo(i),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.all(4),
                    width: i == _plan ? 18 : 7,
                    height: 7,
                    decoration: BoxDecoration(
                        color: i == _plan ? _brand : _line,
                        borderRadius: BorderRadius.circular(4)),
                  ),
                ),
              ),
            IconButton(
              visualDensity: VisualDensity.compact,
              onPressed: _plan < _plans.length - 1 ? () => _goTo(_plan + 1) : null,
              icon: Icon(Icons.chevron_right_rounded,
                  color: _plan < _plans.length - 1 ? _brand : _line, size: 28),
            ),
          ]),
          Container(
            margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _line),
            ),
            child: Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 4, children: [
              const Text('All Plans Include',
                  style: TextStyle(color: _brand, fontWeight: FontWeight.w700, fontSize: 12.5)),
              for (final t in ['Higher Security', 'Regular Updates', 'Dedicated Support'])
                Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.check_rounded, size: 14, color: Color(0xFF16A34A)),
                  Text(' $t', style: TextStyle(color: _soft, fontSize: 12)),
                ]),
            ]),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + MediaQuery.paddingOf(context).bottom),
            child: Builder(builder: (_) {
              // An active plan cannot be bought again until it ends.
              final until = _active[p.$1];
              final off = _busy || until != null;
              return InkWell(
              onTap: off ? null : _get,
              borderRadius: BorderRadius.circular(28),
              child: Opacity(
                opacity: off && !_busy ? 0.5 : 1,
                child: Container(
                  height: 54,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [_deep, _brand]),
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                      : Text(
                          until != null
                                  ? 'Active until ${DateFormat('d MMM yyyy').format(until)}'
                                  : 'Get ${p.$2}${p.$1 == 'ai_companion' ? ' Plan' : ''}',
                          style: const TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700)),
                ),
              ),
            );
            }),
          ),
        ]),
      ),
    );
  }
}

// ===================================================================
// MERCHANT WALLET (Switch account)
// ===================================================================
class MerchantWalletPage extends StatefulWidget {
  const MerchantWalletPage({super.key, this.width, this.height, this.initialId});
  final double? width;
  final double? height;

  /// The business to open first (from the switch list).
  final String? initialId;

  @override
  State<MerchantWalletPage> createState() => _MerchantWalletPageState();
}

class _MerchantWalletPageState extends State<MerchantWalletPage> {
  Map<String, dynamic>? _m;
  List<Map<String, dynamic>> _all = [];
  List<Map<String, dynamic>> _requests = [];
  bool _loading = true;
  List<Map<String, dynamic>> _ledger = [];
  double _ngnPerSfz = 0;
  bool _hide = false;

  @override
  void initState() {
    super.initState();
    _load();
    callFxRate('EUR', 'NGN').then((r) {
      if (mounted) setState(() => _ngnPerSfz = r / 100);
    });
  }

  bool get _isOwner => _m?['is_owner'] == true;

  Future<void> _load() async {
    // Verified businesses only (pending ones are not in the switch list).
    final all = await switchableMerchants();
    final keep = _m?['id'] ?? widget.initialId;
    final m = all.where((x) => x['id'] == keep).firstOrNull ?? all.firstOrNull;
    List<Map<String, dynamic>> l = [];
    List<Map<String, dynamic>> req = [];
    if (m != null) {
      try {
        final r = await SupaFlow.client
            .from('merchant_ledger')
            .select()
            .eq('merchant_id', m['id'])
            .order('created_at', ascending: false)
            .limit(30);
        l = [for (final e in r as List) Map<String, dynamic>.from(e)];
      } catch (_) {}
      try {
        final r = await SupaFlow.client.rpc('sp_withdraw_list', params: {'p_merchant': m['id']});
        req = [for (final e in r as List) Map<String, dynamic>.from(e)];
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _all = all;
      _m = m;
      _ledger = l;
      _requests = req;
      _loading = false;
    });
  }

  /// Approve (with PIN) or decline a Director's withdrawal request.
  Future<void> _decide(Map<String, dynamic> r, bool approve) async {
    if (approve && (!await _askPin(context) || !mounted)) return;
    try {
      await SupaFlow.client.rpc('sp_withdraw_decide', params: {'p_id': r['id'], 'p_approve': approve});
      if (mounted) _say(context, approve ? 'Withdrawal approved' : 'Withdrawal declined');
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    _load();
  }

  Widget _requestTile(Map<String, dynamic> r) {
    final pending = r['status'] == 'pending';
    final mine = r['mine'] == true;
    final t = DateTime.tryParse('${r['created_at']}')?.toLocal();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: AppPalette.surface, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text('${r['requested_name'] ?? 'Director'} · ${_sfz((r['amount_sfz'] as num?) ?? 0)}',
                style: TextStyle(color: _ink, fontWeight: FontWeight.w800)),
          ),
          Text(
              switch ('${r['status']}') {
                'pending' => 'Pending',
                'approved' => 'Approved',
                'declined' => 'Declined',
                _ => '${r['status']}',
              },
              style: TextStyle(
                  color: r['status'] == 'approved'
                      ? const Color(0xFF16A34A)
                      : r['status'] == 'declined'
                          ? Colors.red
                          : const Color(0xFF9A6700),
                  fontWeight: FontWeight.w700)),
        ]),
        if (t != null)
          Text(
              '${DateFormat('d MMM yyyy, h:mm a').format(t)}'
              '${r['decided_name'] != null ? ' · by ${r['decided_name']}' : ''}',
              style: TextStyle(color: _soft, fontSize: 12)),
        if (pending && !mine) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(
              child: OutlinedButton(
                  onPressed: () => _decide(r, false),
                  child: const Text('Decline', style: TextStyle(color: Colors.red))),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _brand),
                  onPressed: () => _decide(r, true),
                  child: const Text('Approve')),
            ),
          ]),
        ],
        if (pending && mine)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Waiting for the owner or another Director to approve.',
                style: TextStyle(color: _soft, fontSize: 12.5)),
          ),
      ]),
    );
  }

  num get _balance => (_m?['balance_sfz'] as num?) ?? 0;

  Future<void> _move() async {
    final ctl = TextEditingController();
    final amount = await showModalBottomSheet<num>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => Padding(
        padding: MediaQuery.viewInsetsOf(c),
        child: Container(
          padding: EdgeInsets.fromLTRB(22, 22, 22, 22 + MediaQuery.paddingOf(c).bottom),
          decoration: BoxDecoration(
            color: AppPalette.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(_isOwner ? 'Move money to personal account' : 'Request a withdrawal',
                style: TextStyle(color: _ink, fontSize: 19, fontWeight: FontWeight.w800)),
            if (!_isOwner)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('The owner or another Director must approve it. The money then goes to your SchatzWallet.',
                    style: TextStyle(color: _soft, fontSize: 13)),
              ),
            const SizedBox(height: 6),
            Text('Available: ${_sfz(_balance)}', style: TextStyle(color: _soft)),
            const SizedBox(height: 16),
            TextField(
              controller: ctl,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              // 1,500 / 15,000.00 / 15,000,000: at most 10 characters with commas.
              inputFormatters: [MoneyInputFormatter(maxChars: 10)],
              style: TextStyle(color: _ink, fontSize: 22, fontWeight: FontWeight.w700),
              decoration: InputDecoration(
                suffixText: 'SFZ',
                hintText: '0',
                filled: true,
                fillColor: _tint,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => ctl.text = MoneyInputFormatter.format(
                    _balance.toStringAsFixed(2),
                    maxChars: 10),
                child: const Text('Move all', style: TextStyle(color: _brand)),
              ),
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: () {
                final v = num.tryParse(ctl.text.replaceAll(',', '').trim());
                if (v == null || v <= 0 || v > _balance) {
                  _say(c, 'Enter an amount up to ${_sfz(_balance)}');
                  return;
                }
                Navigator.pop(c, v);
              },
              borderRadius: BorderRadius.circular(28),
              child: Container(
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(colors: [_deep, _brand]),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: const Text('Continue',
                    style: TextStyle(color: Colors.white, fontSize: 16.5, fontWeight: FontWeight.w700)),
              ),
            ),
          ]),
        ),
      ),
    );
    if (amount == null || !mounted) return;
    if (!await _askPin(context) || !mounted) return;
    try {
      if (_isOwner) {
        final r = await SupaFlow.client.rpc('sp_move_to_personal', params: {
          'p_merchant': _m!['id'],
          'p_amount_sfz': amount,
        });
        if (mounted) _say(context, 'Moved ${_sfz(amount)} to your SchatzWallet. Ref: ${(r as Map)['reference']}');
      } else {
        await SupaFlow.client.rpc('sp_withdraw_request', params: {
          'p_merchant': _m!['id'],
          'p_amount_sfz': amount,
        });
        if (mounted) _say(context, 'Request sent. It needs approval from the owner or another Director.');
      }
      _load();
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  Widget _deck() => SizedBox(
        height: 220,
        child: Stack(clipBehavior: Clip.none, children: [
          for (var i = 2; i >= 1; i--)
            Positioned(
              left: 18.0 * i,
              right: 18.0 * i,
              top: -10.0 * i,
              child: Container(
                height: 200,
                decoration: BoxDecoration(
                  color: Color.lerp(_brand, Colors.white, 0.35 + i * 0.15),
                  borderRadius: BorderRadius.circular(26),
                ),
              ),
            ),
          Positioned.fill(
            top: 10,
            child: Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                    colors: [_deep, _brand], begin: Alignment.topLeft, end: Alignment.bottomRight),
                borderRadius: BorderRadius.circular(26),
                boxShadow: const [BoxShadow(color: Color(0x404B22B5), blurRadius: 18, offset: Offset(0, 8))],
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Text('Merchant Wallet', style: TextStyle(color: Colors.white70, fontSize: 14)),
                  const SizedBox(width: 6),
                  InkWell(
                    onTap: () => setState(() => _hide = !_hide),
                    child: Icon(_hide ? Icons.visibility_off_rounded : Icons.visibility_rounded,
                        color: Colors.white70, size: 18),
                  ),
                  const Spacer(),
                  const Icon(Icons.storefront_rounded, color: Colors.white),
                ]),
                const SizedBox(height: 10),
                Text(_hide ? 'SFZ ••••••' : 'SFZ ${NumberFormat('#,##0.##').format(_balance)}',
                    style: const TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w900)),
                if (_ngnPerSfz > 0 && !_hide)
                  Text('≈ NGN ${NumberFormat('#,##0').format(_balance * _ngnPerSfz)}',
                      style: const TextStyle(color: Colors.white70, fontSize: 14)),
                const Spacer(),
                Row(children: [
                  Flexible(
                    child: Text('${_m?['business_name'] ?? ''}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                  ),
                  if (_m?['verified'] == true)
                    const Padding(
                        padding: EdgeInsets.only(left: 4),
                        child: Icon(Icons.verified_rounded, color: Colors.white, size: 18)),
                ]),
              ]),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppPalette.c(0xFFF7F4FD),
        appBar: AppBar(
          backgroundColor: AppPalette.c(0xFFF7F4FD),
          elevation: 0,
          leading: IconButton(icon: Icon(Icons.arrow_back_rounded, color: _ink), onPressed: () => Navigator.pop(context)),
          title: Text('Merchant Wallet', style: TextStyle(color: _ink, fontWeight: FontWeight.w800)),
          actions: [
            TextButton.icon(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.swap_horiz_rounded, color: _brand),
              label: const Text('Personal', style: TextStyle(color: _brand)),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator(color: _brand))
            : _m == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(30),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.storefront_rounded, color: _brand, size: 54),
                        const SizedBox(height: 12),
                        Text('No business yet', style: TextStyle(color: _ink, fontSize: 19, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 6),
                        Text(
                          'Register your business on the SchatzPay dashboard from a computer:\n$dashboardUrl',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _soft, height: 1.4),
                        ),
                      ]),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(padding: const EdgeInsets.fromLTRB(18, 28, 18, 30), children: [
                      if (_all.length > 1)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 22),
                          child: SizedBox(
                            height: 40,
                            child: ListView(scrollDirection: Axis.horizontal, children: [
                              for (final x in _all)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    label: Text('${x['business_name']}'),
                                    selected: x['id'] == _m?['id'],
                                    selectedColor: _tint,
                                    onSelected: (_) {
                                      setState(() {
                                        _m = x;
                                        _loading = true;
                                      });
                                      _load();
                                    },
                                  ),
                                ),
                            ]),
                          ),
                        ),
                      _deck(),
                      const SizedBox(height: 22),
                      InkWell(
                        onTap: _balance > 0 ? _move : null,
                        borderRadius: BorderRadius.circular(28),
                        child: Opacity(
                          opacity: _balance > 0 ? 1 : 0.5,
                          child: Container(
                            height: 54,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(colors: [_deep, _brand]),
                              borderRadius: BorderRadius.circular(28),
                            ),
                            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                              const Icon(Icons.south_west_rounded, color: Colors.white),
                              const SizedBox(width: 8),
                              Text(_isOwner ? 'Move money to personal account' : 'Request a withdrawal',
                                  style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                            ]),
                          ),
                        ),
                      ),
                      if ('${_m!['status']}' != 'approved')
                        Container(
                          margin: const EdgeInsets.only(top: 14),
                          padding: const EdgeInsets.all(12),
                          decoration:
                              BoxDecoration(color: const Color(0xFFFFF4DB), borderRadius: BorderRadius.circular(12)),
                          child: Text(
                            '${_m!['status']}' == 'pending'
                                ? 'Your business is under review. Payments start once it is approved.'
                                : 'Your merchant account is ${_m!['status']}. Payments are paused.',
                            style: const TextStyle(color: Color(0xFF7A5200)),
                          ),
                        ),
                      if (_requests.isNotEmpty) ...[
                        const SizedBox(height: 22),
                        Text('Withdrawal requests',
                            style: TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        for (final r in _requests.take(10)) _requestTile(r),
                      ],
                      const SizedBox(height: 22),
                      Text('Recent activity', style: TextStyle(color: _ink, fontSize: 16, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 8),
                      if (_ledger.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Text('No activity yet', textAlign: TextAlign.center, style: TextStyle(color: _soft)),
                        )
                      else
                        for (final l in _ledger)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              backgroundColor: _tint,
                              child: Icon(
                                l['kind'] == 'payment'
                                    ? Icons.south_west_rounded
                                    : l['kind'] == 'refund'
                                        ? Icons.undo_rounded
                                        : Icons.north_east_rounded,
                                color: _brand,
                              ),
                            ),
                            title: Text(
                              l['kind'] == 'payment'
                                  ? 'Payment received'
                                  : l['kind'] == 'refund'
                                      ? 'Refund sent'
                                      : 'Moved to personal account',
                              style: TextStyle(color: _ink, fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                                DateFormat('d MMM yyyy, h:mm a')
                                    .format(DateTime.tryParse('${l['created_at']}')?.toLocal() ?? DateTime.now()),
                                style: TextStyle(color: _soft, fontSize: 12)),
                            trailing: Text(
                              '${((l['amount_sfz'] as num?) ?? 0) >= 0 ? '+' : ''}${_sfz((l['amount_sfz'] as num?) ?? 0)}',
                              style: TextStyle(
                                  color: ((l['amount_sfz'] as num?) ?? 0) >= 0 ? const Color(0xFF16A34A) : _ink,
                                  fontWeight: FontWeight.w700),
                            ),
                          ),
                    ]),
                  ),
      );
}


/// Amount field: adds thousands commas as the user types (1,500 /
/// 15,000.00 / 15,000,000), up to 2 decimals and at most [maxChars]
/// characters including the commas and the dot.
class MoneyInputFormatter extends TextInputFormatter {
  MoneyInputFormatter({this.maxChars = 10});
  final int maxChars;

  static String format(String raw, {int maxChars = 10}) {
    var t = raw.replaceAll(RegExp(r'[^0-9.]'), '');
    final dot = t.indexOf('.');
    String whole = dot >= 0 ? t.substring(0, dot) : t;
    String? frac = dot >= 0
        ? t.substring(dot + 1).replaceAll('.', '')
        : null;
    if (frac != null && frac.length > 2) frac = frac.substring(0, 2);
    whole = whole.replaceFirst(RegExp(r'^0+(?=\d)'), '');
    if (whole.isEmpty && frac != null) whole = '0';
    String withCommas(String w) {
      final b = StringBuffer();
      for (var i = 0; i < w.length; i++) {
        if (i > 0 && (w.length - i) % 3 == 0) b.write(',');
        b.write(w[i]);
      }
      return b.toString();
    }
    var out = withCommas(whole) + (frac != null ? '.$frac' : '');
    // Too long: drop digits from the end until it fits.
    while (out.length > maxChars && (whole.isNotEmpty || (frac ?? '').isNotEmpty)) {
      if (frac != null && frac.isNotEmpty) {
        frac = frac.substring(0, frac.length - 1);
      } else if (frac != null) {
        frac = null;
      } else {
        whole = whole.substring(0, whole.length - 1);
      }
      out = withCommas(whole) + (frac != null ? '.$frac' : '');
    }
    return out;
  }

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final next = format(newValue.text, maxChars: 1000);
    // Typing past the limit keeps the old text.
    if (next.length > maxChars) return oldValue;
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: next.length),
    );
  }
}
