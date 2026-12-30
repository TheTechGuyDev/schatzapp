// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '/custom_code/actions/server_error_text.dart' show serverErrorText;
import '/wallet/wallet_p_i_n/wallet_p_i_n_widget.dart';
import '/chat/home_page/home_page_widget.dart';
import '/flutter_flow/nav/nav.dart' show appNavigatorKey;
import '/custom_code/widgets/glass_nav_bar.dart' show homeTabRequest;

// ===================================================================
// SchatzPay requests in SchatzApp
//  * "Continue on SchatzApp" at checkout -> a payment card appears here.
//    Confirm Payment -> wallet PIN -> paid.
//  * "Continue on web" -> the 6-digit code to type on the checkout page
//    appears here.
// Wraps the whole app (main.dart), works on any screen.
// ===================================================================

const _deep = Color(0xFF4B22B5);
const _brand = Color(0xFF7B3FE4);

class SchatzPayRequests extends StatefulWidget {
  const SchatzPayRequests({super.key, required this.child});
  final Widget child;

  @override
  State<SchatzPayRequests> createState() => _SchatzPayRequestsState();
}

class _SchatzPayRequestsState extends State<SchatzPayRequests> {
  StreamSubscription? _authSub;
  StreamSubscription? _sub;
  StreamSubscription? _sub2;
  String? _uid;
  final Set<String> _shown = {};
  bool _open = false;
  Timer? _debounce;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    // Backup check every 10 seconds, in case a live update is missed
    // (weak network, app just woke up). Any wallet, verified or not.
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_uid != null) _check();
    });
    _bind(SupaFlow.client.auth.currentUser?.id);
    _authSub = SupaFlow.client.auth.onAuthStateChange
        .listen((s) => _bind(s.session?.user.id));
  }

  @override
  void dispose() {
    _authSub?.cancel();
    _sub?.cancel();
    _sub2?.cancel();
    _debounce?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  void _bind(String? uid) {
    if (uid == _uid) return;
    _uid = uid;
    _sub?.cancel();
    _sub = null;
    _sub2?.cancel();
    _sub2 = null;
    _shown.clear();
    if (uid == null) return;
    try {
      _sub = SupaFlow.client
          .from('sp_approvals')
          .stream(primaryKey: ['id'])
          .eq('user_id', uid)
          .listen((_) => _check(), onError: (_) {});
      // Web store payments (SQL 099) use the same code sheet.
      _sub2?.cancel();
      _sub2 = SupaFlow.client
          .from('catalogue_web_approvals')
          .stream(primaryKey: ['id'])
          .eq('user_id', uid)
          .listen((_) => _check(), onError: (_) {});
    } catch (_) {}
    _check();
  }

  void _check() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (_open || _uid == null) return;
      try {
        final rows = await SupaFlow.client.rpc('sp_my_approvals');
        final list = (rows as List).map((e) => Map<String, dynamic>.from(e)).toList();
        try {
          final web = await SupaFlow.client.rpc('catalogue_my_codes');
          list.addAll((web as List).map((e) => Map<String, dynamic>.from(e)));
        } catch (_) {}
        final next = list.where((r) => !_shown.contains('${r['id']}')).toList();
        if (next.isEmpty) return;
        final r = next.first;
        _shown.add('${r['id']}');
        final ctx = appNavigatorKey.currentContext;
        if (ctx == null || !ctx.mounted) return;
        _open = true;
        if (r['kind'] == 'code') {
          await _showCode(ctx, r);
        } else {
          await _showCard(ctx, r);
        }
        _open = false;
        _check(); // another one may be waiting
      } catch (_) {
        _open = false;
      }
    });
  }

  String _naira(dynamic v) =>
      '₦${NumberFormat('#,##0.00').format((v as num?) ?? 0)}';

  /// The price the merchant set (₦, €, \$ ...). Customers pay in Schatz.
  static String priceOf(Map r) {
    final cur = '${r['currency'] ?? 'NGN'}'.toUpperCase();
    final v = (r['amount'] as num?) ?? (r['amount_ngn'] as num?) ?? 0;
    const sym = {'NGN': '₦', 'EUR': '€', 'USD': '\$', 'GBP': '£', 'GHS': 'GH₵', 'KES': 'KSh ', 'ZAR': 'R '};
    final f = NumberFormat('#,##0.00').format(v);
    return sym[cur] != null ? '${sym[cur]}$f' : '$cur $f';
  }

  // ---------- 6-digit code for web checkout ----------
  Future<void> _showCode(BuildContext ctx, Map<String, dynamic> r) {
    final code = '${r['code'] ?? ''}';
    return showModalBottomSheet(
      context: ctx,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => _Sheet(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.shield_rounded, color: _brand, size: 44),
          const SizedBox(height: 10),
          Text('SchatzPay code',
              style: TextStyle(
                  color: AppPalette.c(0xFF1B1230),
                  fontSize: 20,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
            'Type this on the SchatzPay page to pay ${priceOf(r)} '
            'to ${r['merchant_name']}.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppPalette.c(0xFF6B6480), fontSize: 14.5),
          ),
          const SizedBox(height: 18),
          GestureDetector(
            onTap: () {
              Clipboard.setData(ClipboardData(text: code));
              ScaffoldMessenger.of(ctx).showSnackBar(
                  const SnackBar(content: Text('Code copied')));
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              decoration: BoxDecoration(
                color: AppPalette.c(0xFFF1ECFC),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                code.split('').join(' '),
                style: const TextStyle(
                    color: _deep,
                    fontSize: 34,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 2),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text('Tap the code to copy. It expires in 5 minutes.',
              style: TextStyle(color: AppPalette.c(0xFF6B6480), fontSize: 12.5)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF4DB),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(children: [
              Icon(Icons.warning_amber_rounded, color: Color(0xFF9A6700)),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Never share this code with anyone. If you did not start this payment, close this and change your wallet PIN.',
                  style: TextStyle(color: Color(0xFF7A5200), fontSize: 12.5),
                ),
              ),
            ]),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: OutlinedButton(
              onPressed: () => Navigator.pop(c),
              style: OutlinedButton.styleFrom(
                foregroundColor: _brand,
                side: const BorderSide(color: _brand),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(25)),
              ),
              child: const Text('Done'),
            ),
          ),
        ]),
      ),
    );
  }

  // ---------- payment card (approve in app) ----------
  Future<void> _showCard(BuildContext ctx, Map<String, dynamic> r) async {
    final ok = await showDialog<bool>(
      context: ctx,
      barrierColor: Colors.black54,
      builder: (c) => _PaymentCard(data: r, naira: _naira),
    );
    if (ok == null) return;
    // Web store orders paid from SchatzApp use their own approve/decline.
    final store = r['kind'] == 'store_app';
    if (ok == false) {
      try {
        await SupaFlow.client.functions.invoke(
            store ? 'schatzpay/store/app/decline' : 'schatzpay/app/decline',
            body: {'approval_id': r['id']});
      } catch (_) {}
      return;
    }
    // Wallet PIN (verify_wallet_pin marks the wallet verified for a moment).
    FFAppState().walletPinBuffer = '';
    FFAppState().walletPinResult = false;
    if (!ctx.mounted) return;
    await showModalBottomSheet(
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      enableDrag: false,
      context: ctx,
      builder: (c) => Padding(
        padding: MediaQuery.viewInsetsOf(c),
        child: WalletPINWidget(onPinVerified: (_) async {}),
      ),
    );
    if (FFAppState().walletPinResult != true) return;
    final messenger = ScaffoldMessenger.maybeOf(ctx);
    try {
      final res = await SupaFlow.client.functions.invoke(
          store ? 'schatzpay/store/app/approve' : 'schatzpay/app/approve',
          body: {'approval_id': r['id']});
      final d = res.data is Map ? res.data as Map : {};
      messenger?.showSnackBar(SnackBar(
          content: Text(d['success'] == true
              ? 'Paid ${priceOf(r)} to ${r['merchant_name']}'
              : '${d['message'] ?? 'Payment did not go through'}')));
      // Paid a merchant account (MP number) from Send Money: go to Wallet.
      if (d['success'] == true && '${r['account_number'] ?? ''}'.isNotEmpty) {
        homeTabRequest.value = 2;
        final nav = appNavigatorKey.currentContext;
        if (nav != null && nav.mounted) nav.goNamed(HomePageWidget.routeName);
      }
    } catch (e) {
      String msg = serverErrorText(e, fallback: 'Payment did not go through');
      if (e is FunctionException && e.details is Map) {
        msg = '${(e.details as Map)['message'] ?? msg}';
      }
      messenger?.showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(
            22, 22, 22, MediaQuery.paddingOf(context).bottom + 18),
        decoration: BoxDecoration(
          color: AppPalette.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        ),
        child: child,
      );
}

/// The card from the design: merchant, what you pay for, amount,
/// Confirm Payment. Returns true to pay, false to decline.
class _PaymentCard extends StatelessWidget {
  const _PaymentCard({required this.data, required this.naira});
  final Map<String, dynamic> data;
  final String Function(dynamic) naira;

  Widget _tile(BuildContext context, IconData icon, String label, String value,
      {bool verified = false, String? imageUrl}) {
    final img = (imageUrl ?? '').startsWith('http') ? imageUrl! : '';
    return Row(children: [
      Container(
        width: 56,
        height: 56,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: AppPalette.c(0xFFF1ECFC),
          borderRadius: BorderRadius.circular(16),
        ),
        // Merchant logo when there is one, otherwise the icon.
        child: img.isNotEmpty
            ? Image.network(img,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    Icon(icon, color: _deep, size: 30))
            : Icon(icon, color: _deep, size: 30),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label,
              style: TextStyle(color: AppPalette.c(0xFF6B6480), fontSize: 13)),
          const SizedBox(height: 2),
          Row(children: [
            Flexible(
              child: Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: AppPalette.c(0xFF1B1230),
                      fontSize: 17,
                      fontWeight: FontWeight.w800)),
            ),
            if (verified)
              const Padding(
                padding: EdgeInsets.only(left: 4),
                child: Icon(Icons.verified_rounded,
                    color: Color(0xFF1D9BF0), size: 20),
              ),
          ]),
        ]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final desc = '${data['description'] ?? ''}'.trim();
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
        decoration: BoxDecoration(
          color: AppPalette.surface,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: _brand.withValues(alpha: 0.5), width: 1.5),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Align(
            alignment: Alignment.topRight,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => Navigator.pop(context, false),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppPalette.c(0xFFFFFFFF),
                  boxShadow: const [
                    BoxShadow(color: Color(0x22000000), blurRadius: 6)
                  ],
                ),
                child: Icon(Icons.close_rounded,
                    color: AppPalette.c(0xFF1B1230), size: 20),
              ),
            ),
          ),
          _tile(context, Icons.storefront_rounded, 'Merchant Name',
              '${data['merchant_name'] ?? 'Merchant'}',
              verified: data['merchant_verified'] == true,
              imageUrl: '${data['merchant_logo'] ?? data['logo_url'] ?? ''}'),
          // Paying a till / branch account: show which one.
          if ('${data['account_number'] ?? ''}'.isNotEmpty) ...[
            Divider(height: 26, color: AppPalette.c(0xFFEDE7F6)),
            _tile(
                context,
                Icons.badge_outlined,
                '${data['account_alias'] ?? ''}'.trim().isNotEmpty
                    ? '${data['merchant_name'] ?? ''} ${data['account_alias']}'
                    : 'Merchant Account',
                '${data['account_number']}'),
          ],
          Divider(height: 26, color: AppPalette.c(0xFFEDE7F6)),
          _tile(context, Icons.inventory_2_outlined, 'Service Paying For',
              desc.isEmpty ? 'Payment' : desc),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: AppPalette.c(0xFFF1ECFC),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(children: [
              Text('Amount',
                  style: TextStyle(
                      color: AppPalette.c(0xFF1B1230),
                      fontSize: 15,
                      fontWeight: FontWeight.w700)),
              const Spacer(),
              Text(_SchatzPayRequestsState.priceOf(data),
                  style: TextStyle(
                      color: AppPalette.c(0xFF1B1230),
                      fontSize: 20,
                      fontWeight: FontWeight.w900)),
            ]),
          ),
          const SizedBox(height: 16),
          InkWell(
            onTap: () => Navigator.pop(context, true),
            borderRadius: BorderRadius.circular(28),
            child: Container(
              height: 54,
              decoration: BoxDecoration(
                gradient: const LinearGradient(colors: [_deep, _brand]),
                borderRadius: BorderRadius.circular(28),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('Confirm Payment',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700)),
                  SizedBox(width: 10),
                  Icon(Icons.arrow_forward_rounded, color: Colors.white),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.lock_rounded,
                size: 14, color: AppPalette.c(0xFF6B6480)),
            const SizedBox(width: 6),
            Text('Your payment is secured by SchatzPay',
                style: TextStyle(
                    color: AppPalette.c(0xFF6B6480), fontSize: 12.5)),
          ]),
        ]),
      ),
    );
  }
}
