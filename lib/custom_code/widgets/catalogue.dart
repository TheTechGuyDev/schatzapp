import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '/app_state.dart';
import '/auth/supabase_auth/auth_util.dart';
import '/backend/supabase/supabase.dart';
import '/custom_code/actions/find_or_create_conversation.dart';
import '/custom_code/actions/server_error_text.dart';
import '/custom_code/actions/show_call_link_sheet.dart';
import '/flutter_flow/cached_image.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import 'app_palette.dart';
import '/wallet/wallet_p_i_n/wallet_p_i_n_widget.dart';

const _purple = Color(0xFF6D28D9);
const _brand = Color(0xFF935CCC);

String catalogueMoney(String currency, num amount) {
  const signs = {'NGN': '₦', 'EUR': '€', 'USD': '\$', 'CAD': 'C\$', 'GBP': '£'};
  final n = NumberFormat('#,##0.00').format(amount);
  final sign = signs[currency.toUpperCase()];
  return sign != null ? '$sign$n' : '${currency.toUpperCase()} $n';
}

void _say(BuildContext context, String t) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

/// The small wallet PIN sheet. True when the PIN was right.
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

class _Product {
  _Product(this.m);
  final Map<String, dynamic> m;
  String get id => '${m['id']}';
  String get name => '${m['name'] ?? ''}';
  num get price => (m['price'] as num?) ?? 0;
  String get currency => '${m['currency'] ?? 'NGN'}';
  String get category => '${m['category'] ?? ''}'.trim();
  String get description => '${m['description'] ?? ''}';
  String get photo => photos.isNotEmpty ? photos.first : '';
  List<String> get photos {
    final l = [
      for (final x in (m['photos'] as List?) ?? const []) '$x'
    ].where((u) => u.startsWith('http')).toList();
    final one = '${m['photo_url'] ?? ''}';
    if (l.isEmpty && one.startsWith('http')) l.add(one);
    return l.take(4).toList();
  }
  bool get active => m['active'] != false;
}

Widget _photo(String url, {double radius = 0}) {
  final ok = url.startsWith('http');
  return ClipRRect(
    borderRadius: BorderRadius.circular(radius),
    child: ok
        ? cachedNetworkImage(url,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => _noPhoto())
        : _noPhoto(),
  );
}

Widget _noPhoto() => Container(
      color: const Color(0xFFEFEBF2),
      alignment: Alignment.center,
      child: const Icon(Icons.shopping_bag_outlined, color: _brand, size: 34),
    );

// ===================================================================
// Customer entry on a business owner's profile
// ===================================================================
class BusinessCatalogueEntry extends StatefulWidget {
  const BusinessCatalogueEntry({super.key, required this.ownerId});
  final String ownerId;

  @override
  State<BusinessCatalogueEntry> createState() => _BusinessCatalogueEntryState();
}

class _BusinessCatalogueEntryState extends State<BusinessCatalogueEntry> {
  Map<String, dynamic>? _b;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.ownerId.isEmpty || widget.ownerId == currentUserUid) return;
    try {
      final r = await SupaFlow.client
          .rpc('business_public', params: {'p_owner': widget.ownerId});
      if (r is Map && mounted) setState(() => _b = Map<String, dynamic>.from(r));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    if (b == null) return const SizedBox.shrink();
    final theme = FlutterFlowTheme.of(context);
    final name = '${b['business_name'] ?? ''}'.trim();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.alternate),
      ),
      child: Row(children: [
        const Icon(Icons.storefront_rounded, color: _brand, size: 30),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name.isEmpty ? 'Business' : name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                    color: theme.primaryText)),
            Text('${b['category'] ?? ''}',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5, color: theme.secondaryText)),
          ]),
        ),
        if (b['catalogue_enabled'] == true)
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => CataloguePage(ownerId: widget.ownerId))),
            style: TextButton.styleFrom(
              backgroundColor: _brand,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
            ),
            child: const Text('Catalog'),
          ),
      ]),
    );
  }
}

// ===================================================================
// CATALOGUE (customer view)
// ===================================================================
class CataloguePage extends StatefulWidget {
  const CataloguePage({super.key, required this.ownerId, this.initialCart});
  final String ownerId;

  /// Cart from a shared store link (product id -> quantity).
  final Map<String, int>? initialCart;

  @override
  State<CataloguePage> createState() => _CataloguePageState();
}

class _CataloguePageState extends State<CataloguePage> {
  Map<String, dynamic> _biz = {};
  String _avatar = '';
  bool _verified = false;
  List<_Product> _items = [];
  double _rating = 0;
  int _reviews = 0;
  String _cat = 'All';
  final Map<String, int> _cart = {};
  static final Set<String> _liked = {};
  bool _loading = true;
  bool _paying = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final b = await SupaFlow.client
          .rpc('business_public', params: {'p_owner': widget.ownerId});
      final start = widget.initialCart;
      if (b is Map) _biz = Map<String, dynamic>.from(b);
      final p = await SupaFlow.client
          .from('profiles')
          .select('avatar_url')
          .eq('id', widget.ownerId)
          .maybeSingle();
      _avatar = '${p?['avatar_url'] ?? ''}';
      _verified = b is Map;
      final rows = await SupaFlow.client
          .from('catalogue_products')
          .select()
          .eq('owner_id', widget.ownerId)
          .eq('active', true)
          .order('created_at', ascending: false);
      _items = [for (final r in rows as List) _Product(Map<String, dynamic>.from(r))];
      if (start != null) {
        for (final e in start.entries) {
          if (_items.any((p) => p.id == e.key) && e.value > 0) {
            _cart[e.key] = e.value.clamp(1, 99);
          }
        }
      }
      await _loadRating();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadRating() async {
    try {
      final r = await SupaFlow.client
          .rpc('catalogue_rating', params: {'p_owner': widget.ownerId});
      if (r is Map) {
        _rating = ((r['average'] as num?) ?? 0).toDouble();
        _reviews = ((r['count'] as num?) ?? 0).toInt();
      }
    } catch (_) {}
  }

  List<String> get _cats {
    final s = <String>{};
    for (final p in _items) {
      if (p.category.isNotEmpty) s.add(p.category);
    }
    return ['All', ...s];
  }

  List<_Product> get _shown =>
      _cat == 'All' ? _items : _items.where((p) => p.category == _cat).toList();

  int get _count => _cart.values.fold(0, (a, b) => a + b);
  num get _total {
    num t = 0;
    for (final p in _items) {
      t += p.price * (_cart[p.id] ?? 0);
    }
    return t;
  }

  String get _currency => _items.isNotEmpty ? _items.first.currency : 'NGN';

  void _add(_Product p) {
    setState(() => _cart[p.id] = min(99, (_cart[p.id] ?? 0) + 1));
  }

  Future<void> _pay() async {
    if (_count == 0) {
      _say(context, 'Add something to your cart first');
      return;
    }
    if (_paying) return;
    if (!await _askPin(context) || !mounted) return;
    setState(() => _paying = true);
    try {
      final conv = await findOrCreateConversation(currentUserUid, widget.ownerId);
      final key = _uuid();
      final r = await SupaFlow.client.rpc('catalogue_checkout', params: {
        'p_owner': widget.ownerId,
        'p_items': [
          for (final e in _cart.entries)
            if (e.value > 0) {'product_id': e.key, 'qty': e.value}
        ],
        'p_conversation_id': conv,
        'p_key': key,
      });
      if (r is Map && r['success'] == true) {
        setState(() => _cart.clear());
        await _loadRating();
        if (mounted) {
          _say(context, 'Payment successful. Your order and receipt are in the chat.');
        }
      } else {
        if (mounted) _say(context, 'Payment did not go through');
      }
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) setState(() => _paying = false);
  }

  String _uuid() {
    final r = Random.secure();
    final b = List<int>.generate(16, (_) => r.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  // ---------------------------- sheets ----------------------------
  Future<void> _openCart() async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final theme = FlutterFlowTheme.of(c);
        final lines = _items.where((p) => (_cart[p.id] ?? 0) > 0).toList();
        return Container(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.75),
          decoration: BoxDecoration(
            color: theme.secondaryBackground,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
          child: SafeArea(
            top: false,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: theme.alternate,
                      borderRadius: BorderRadius.circular(2))),
              const SizedBox(height: 12),
              Row(children: [
                const SizedBox(width: 40),
                Expanded(
                  child: Text('Your cart',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: theme.primaryText)),
                ),
                // Purchase history: receipts of past orders.
                IconButton(
                  tooltip: 'Purchase history',
                  icon: Icon(Icons.history_rounded, color: theme.primaryText),
                  onPressed: () => Navigator.of(c).push(MaterialPageRoute(
                      builder: (_) => const PurchaseHistoryPage())),
                ),
              ]),
              const SizedBox(height: 8),
              if (lines.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('Your cart is empty',
                      style: TextStyle(color: theme.secondaryText)),
                )
              else
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final p in lines)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          SizedBox(width: 52, height: 52, child: _photo(p.photo, radius: 12)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          color: theme.primaryText,
                                          fontWeight: FontWeight.w600)),
                                  Text(catalogueMoney(p.currency, p.price),
                                      style: const TextStyle(
                                          color: _purple, fontWeight: FontWeight.w700)),
                                ]),
                          ),
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline),
                            onPressed: () {
                              setState(() {
                                final q = (_cart[p.id] ?? 0) - 1;
                                if (q <= 0) {
                                  _cart.remove(p.id);
                                } else {
                                  _cart[p.id] = q;
                                }
                              });
                              set(() {});
                            },
                          ),
                          Text('${_cart[p.id] ?? 0}',
                              style: TextStyle(color: theme.primaryText, fontSize: 15)),
                          IconButton(
                            icon: const Icon(Icons.add_circle_outline),
                            onPressed: () {
                              setState(() => _add(p));
                              set(() {});
                            },
                          ),
                        ]),
                      ),
                  ]),
                ),
              const SizedBox(height: 8),
              Row(children: [
                Text('Total',
                    style: TextStyle(color: theme.secondaryText, fontSize: 15)),
                const Spacer(),
                Text(catalogueMoney(_currency, _total),
                    style: TextStyle(
                        color: theme.primaryText,
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
              ]),
            ]),
          ),
        );
      }),
    );
  }

  Future<void> _openMore() async {
    bool canReview = false;
    try {
      canReview = await SupaFlow.client.rpc('catalogue_can_review',
              params: {'p_owner': widget.ownerId}) ==
          true;
    } catch (_) {}
    if (!mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => _CatalogueMoreSheet(
        biz: _biz,
        ownerId: widget.ownerId,
        canReview: canReview,
        onReviewed: () async {
          await _loadRating();
          if (mounted) setState(() {});
        },
      ),
    );
  }

  // ---------------------------- ui ----------------------------
  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final name = '${_biz['business_name'] ?? ''}'.trim();
    final tagline = '${_biz['about'] ?? ''}'.trim().split('\n').first;
    final cats = _cats;
    final visibleCats = cats.take(4).toList();
    final moreCats = cats.skip(4).toList();
    return Scaffold(
      backgroundColor: theme.primaryBackground,
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _brand))
          : Column(children: [
              // Header + business banner
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF2A0B5E), Color(0xFF5B1FC1)]),
                ),
                child: SafeArea(
                  bottom: false,
                  child: Column(children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      child: Row(children: [
                        _roundBtn(Icons.arrow_back_ios_new_rounded,
                            () => Navigator.pop(context)),
                        const Spacer(),
                        Text('Catalog',
                            style: GoogleFonts.plusJakartaSans(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800)),
                        const Spacer(),
                        Stack(clipBehavior: Clip.none, children: [
                          _roundBtn(Icons.shopping_cart_outlined, _openCart),
                          if (_count > 0)
                            Positioned(
                              right: -2,
                              top: -4,
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: const BoxDecoration(
                                    color: Color(0xFFE11D48),
                                    shape: BoxShape.circle),
                                child: Text('$_count',
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700)),
                              ),
                            ),
                        ]),
                        const SizedBox(width: 10),
                        _roundBtn(Icons.more_horiz_rounded, _openMore),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      child: Row(children: [
                        Container(
                          width: 64,
                          height: 64,
                          clipBehavior: Clip.antiAlias,
                          decoration: const BoxDecoration(
                              color: Colors.white, shape: BoxShape.circle),
                          child: _avatar.startsWith('http')
                              ? cachedNetworkImage(_avatar, fit: BoxFit.cover)
                              : const Icon(Icons.storefront_rounded,
                                  color: _purple, size: 32),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(children: [
                                  Flexible(
                                    child: Text(name.isEmpty ? 'Business' : name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.plusJakartaSans(
                                            color: Colors.white,
                                            fontSize: 18,
                                            fontWeight: FontWeight.w800)),
                                  ),
                                  if (_verified) ...[
                                    const SizedBox(width: 6),
                                    const Icon(Icons.verified_rounded,
                                        color: Color(0xFFA78BFA), size: 18),
                                  ],
                                ]),
                                if (tagline.isNotEmpty)
                                  Text(tagline,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.plusJakartaSans(
                                          color: Colors.white70, fontSize: 13.5)),
                                const SizedBox(height: 4),
                                Row(children: [
                                  for (var i = 1; i <= 5; i++)
                                    Icon(
                                        _rating >= i
                                            ? Icons.star_rounded
                                            : (_rating >= i - 0.5
                                                ? Icons.star_half_rounded
                                                : Icons.star_outline_rounded),
                                        color: const Color(0xFFFBBF24),
                                        size: 18),
                                  const SizedBox(width: 6),
                                  Text(
                                      _reviews == 0
                                          ? 'No reviews yet'
                                          : '${_rating.toStringAsFixed(1)} (${_compact(_reviews)} reviews)',
                                      style: GoogleFonts.plusJakartaSans(
                                          color: Colors.white, fontSize: 12.5)),
                                ]),
                              ]),
                        ),
                      ]),
                    ),
                  ]),
                ),
              ),
              // Category chips
              SizedBox(
                height: 62,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  children: [
                    for (final c in visibleCats) _catChip(c),
                    if (moreCats.isNotEmpty)
                      PopupMenuButton<String>(
                        onSelected: (v) => setState(() => _cat = v),
                        itemBuilder: (_) => [
                          for (final c in moreCats)
                            PopupMenuItem(value: c, child: Text(c)),
                        ],
                        child: _chipBox('More', moreCats.contains(_cat),
                            trailing: Icons.keyboard_arrow_down_rounded),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: _shown.isEmpty
                    ? Center(
                        child: Text('No products yet',
                            style: TextStyle(color: theme.secondaryText)))
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 150),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          childAspectRatio: 0.52,
                        ),
                        itemCount: _shown.length,
                        itemBuilder: (_, i) => _productCard(_shown[i]),
                      ),
              ),
            ]),
      bottomSheet: _loading
          ? null
          : Container(
              color: theme.primaryBackground,
              padding: EdgeInsets.fromLTRB(
                  14, 8, 14, 10 + MediaQuery.paddingOf(context).bottom),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (_count > 0)
                  InkWell(
                    onTap: _openCart,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: theme.secondaryBackground,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: const [
                          BoxShadow(color: Color(0x14000000), blurRadius: 10)
                        ],
                      ),
                      child: Row(children: [
                        Stack(clipBehavior: Clip.none, children: [
                          const Icon(Icons.shopping_cart_outlined,
                              color: _purple, size: 30),
                          Positioned(
                            right: -6,
                            top: -6,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(
                                  color: Color(0xFFE11D48),
                                  shape: BoxShape.circle),
                              child: Text('$_count',
                                  style: const TextStyle(
                                      color: Colors.white, fontSize: 10)),
                            ),
                          ),
                        ]),
                        const SizedBox(width: 16),
                        Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('$_count item${_count == 1 ? '' : 's'}',
                                  style: TextStyle(
                                      color: theme.primaryText,
                                      fontWeight: FontWeight.w600)),
                              Text(catalogueMoney(_currency, _total),
                                  style: TextStyle(
                                      color: theme.primaryText,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 16)),
                            ]),
                        const Spacer(),
                        const Text('View Cart',
                            style: TextStyle(
                                color: _purple, fontWeight: FontWeight.w700)),
                        const Icon(Icons.chevron_right_rounded, color: _purple),
                      ]),
                    ),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 54,
                  child: ElevatedButton.icon(
                    onPressed: _paying ? null : _pay,
                    icon: _paying
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.credit_card_rounded),
                    label: Text('Pay with Schatz',
                        style: GoogleFonts.plusJakartaSans(
                            fontWeight: FontWeight.w800, fontSize: 17)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _purple,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: _purple.withOpacity(0.6),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30)),
                    ),
                  ),
                ),
              ]),
            ),
    );
  }

  String _compact(int n) =>
      n >= 1000 ? '${(n / 1000).toStringAsFixed(1)}k' : '$n';

  Widget _roundBtn(IconData icon, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(30),
        child: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      );

  Widget _chipBox(String label, bool on, {IconData? trailing}) {
    final theme = FlutterFlowTheme.of(context);
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: on ? _purple : theme.secondaryBackground,
        borderRadius: BorderRadius.circular(22),
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 6)],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label,
            style: GoogleFonts.plusJakartaSans(
                color: on ? Colors.white : theme.primaryText,
                fontWeight: FontWeight.w600)),
        if (trailing != null)
          Icon(trailing, size: 18, color: on ? Colors.white : theme.primaryText),
      ]),
    );
  }

  Widget _catChip(String c) => GestureDetector(
        onTap: () => setState(() => _cat = c),
        child: _chipBox(c, _cat == c),
      );

  Widget _productCard(_Product p) {
    final theme = FlutterFlowTheme.of(context);
    final liked = _liked.contains(p.id);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 8)],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: Stack(fit: StackFit.expand, children: [
            GestureDetector(
              onTap: () => openPhotoViewer(context, p.photos, title: p.name),
              child: _photo(p.photo),
            ),
            if (p.photos.length > 1)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('1/${p.photos.length}',
                      style: const TextStyle(color: Colors.white, fontSize: 11)),
                ),
              ),
            Positioned(
              right: 6,
              top: 6,
              child: GestureDetector(
                onTap: () => setState(
                    () => liked ? _liked.remove(p.id) : _liked.add(p.id)),
                child: Icon(
                    liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                    color: liked ? const Color(0xFFE11D48) : Colors.white,
                    size: 24),
              ),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.primaryText)),
            const SizedBox(height: 2),
            Text(catalogueMoney(p.currency, p.price),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _purple)),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              height: 32,
              child: ElevatedButton(
                onPressed: () => _add(p),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF3B0F8C),
                  foregroundColor: Colors.white,
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                child: FittedBox(
                  child: Row(mainAxisSize: MainAxisSize.min, children: const [
                    Icon(Icons.shopping_cart_outlined, size: 15),
                    SizedBox(width: 4),
                    Text('Add to Cart', style: TextStyle(fontSize: 12)),
                  ]),
                ),
              ),
            ),
            if (p.description.trim().isNotEmpty)
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => showProductDetails(context, p.m),
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Center(
                    child: Text('View description',
                        style: GoogleFonts.plusJakartaSans(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _purple,
                            decoration: TextDecoration.underline)),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}

// ⋯ sheet: business details, reviews, write a review (recent buyers).
class _CatalogueMoreSheet extends StatefulWidget {
  const _CatalogueMoreSheet({
    required this.biz,
    required this.ownerId,
    required this.canReview,
    required this.onReviewed,
  });
  final Map<String, dynamic> biz;
  final String ownerId;
  final bool canReview;
  final Future<void> Function() onReviewed;

  @override
  State<_CatalogueMoreSheet> createState() => _CatalogueMoreSheetState();
}

class _CatalogueMoreSheetState extends State<_CatalogueMoreSheet> {
  int _stars = 0;
  final _body = TextEditingController();
  bool _writing = false;
  bool _sending = false;
  List<Map<String, dynamic>> _reviews = [];

  @override
  void initState() {
    super.initState();
    SupaFlow.client
        .from('catalogue_reviews')
        .select('stars, body, updated_at')
        .eq('owner_id', widget.ownerId)
        .order('updated_at', ascending: false)
        .limit(20)
        .then((r) {
      if (mounted) {
        setState(() => _reviews = [
              for (final x in r as List) Map<String, dynamic>.from(x)
            ]);
      }
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_stars == 0) {
      _say(context, 'Choose a star rating');
      return;
    }
    setState(() => _sending = true);
    try {
      await SupaFlow.client.rpc('catalogue_review', params: {
        'p_owner': widget.ownerId,
        'p_stars': _stars,
        'p_body': _body.text.trim(),
      });
      await widget.onReviewed();
      if (mounted) {
        Navigator.pop(context);
        _say(context, 'Thanks for your review');
      }
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) setState(() => _sending = false);
  }

  Widget _line(IconData i, String t) {
    final theme = FlutterFlowTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(i, size: 20, color: _brand),
        const SizedBox(width: 10),
        Expanded(
            child: Text(t,
                style: TextStyle(color: theme.primaryText, fontSize: 14))),
      ]),
    );
  }

  String _hoursText() {
    final h = widget.biz['hours'];
    if (h is! Map) return '';
    const names = {
      'mon': 'Mon', 'tue': 'Tue', 'wed': 'Wed', 'thu': 'Thu',
      'fri': 'Fri', 'sat': 'Sat', 'sun': 'Sun'
    };
    final parts = <String>[];
    for (final e in names.entries) {
      final d = h[e.key];
      if (d is Map && d['open'] == true) {
        parts.add('${e.value} ${d['from']}-${d['to']}');
      }
    }
    return parts.isEmpty ? '' : parts.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final b = widget.biz;
    final address = '${b['address'] ?? ''}'.trim();
    final link = '${b['map_link'] ?? ''}'.trim();
    final email = '${b['email'] ?? ''}'.trim();
    final phone = '${b['phone'] ?? ''}'.trim();
    final hours = _hoursText();
    final acct = '${b['account_number'] ?? ''}'.trim();
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
          18, 12, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(
              child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: theme.alternate,
                      borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 14),
            if (!_writing) ...[
              if ('${widget.biz['store_slug'] ?? ''}'.isNotEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.ios_share_rounded, color: _brand),
                  title: Text('Share catalogue',
                      style: TextStyle(
                          color: theme.primaryText, fontWeight: FontWeight.w600)),
                  subtitle: Text('$kStoreBase/${widget.biz['store_slug']}',
                      style: TextStyle(color: theme.secondaryText, fontSize: 12.5)),
                  onTap: () {
                    final box = context.findRenderObject() as RenderBox?;
                    Share.share(
                        '${widget.biz['business_name'] ?? 'Catalogue'}: $kStoreBase/${widget.biz['store_slug']}',
                        sharePositionOrigin: box == null
                            ? null
                            : box.localToGlobal(Offset.zero) & box.size);
                  },
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.rate_review_outlined,
                    color: widget.canReview ? _brand : theme.secondaryText),
                title: Text('Write a review',
                    style: TextStyle(
                        color: widget.canReview
                            ? theme.primaryText
                            : theme.secondaryText,
                        fontWeight: FontWeight.w600)),
                subtitle: Text(
                    widget.canReview
                        ? 'Rate this business with stars'
                        : 'Only customers who bought from this catalogue in the last month can review',
                    style: TextStyle(color: theme.secondaryText, fontSize: 12.5)),
                trailing: widget.canReview
                    ? const Icon(Icons.chevron_right_rounded)
                    : Icon(Icons.lock_outline_rounded, color: theme.secondaryText),
                onTap: widget.canReview ? () => setState(() => _writing = true) : null,
              ),
              Divider(color: theme.alternate),
              BusinessDetailsList(biz: b),
              if (_reviews.isNotEmpty) ...[
                Divider(color: theme.alternate),
                Text('Reviews',
                    style: TextStyle(
                        color: theme.primaryText,
                        fontWeight: FontWeight.w700,
                        fontSize: 16)),
                for (final r in _reviews)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            for (var i = 1; i <= 5; i++)
                              Icon(
                                  (r['stars'] as int? ?? 0) >= i
                                      ? Icons.star_rounded
                                      : Icons.star_outline_rounded,
                                  color: const Color(0xFFFBBF24),
                                  size: 16),
                          ]),
                          if ('${r['body'] ?? ''}'.isNotEmpty)
                            Text('${r['body']}',
                                style: TextStyle(
                                    color: theme.primaryText, fontSize: 13.5)),
                        ]),
                  ),
              ],
            ] else ...[
              Text('Write a review',
                  style: TextStyle(
                      color: theme.primaryText,
                      fontWeight: FontWeight.w800,
                      fontSize: 18)),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var i = 1; i <= 5; i++)
                  IconButton(
                    iconSize: 36,
                    onPressed: () => setState(() => _stars = i),
                    icon: Icon(
                        _stars >= i ? Icons.star_rounded : Icons.star_outline_rounded,
                        color: const Color(0xFFFBBF24)),
                  ),
              ]),
              TextField(
                controller: _body,
                minLines: 3,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                inputFormatters: [LengthLimitingTextInputFormatter(500)],
                decoration: InputDecoration(
                  hintText: 'Tell others about your purchase (optional)',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  onPressed: _sending ? null : _send,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26)),
                  ),
                  child: const Text('Submit review'),
                ),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

// ===================================================================
// Owner: manage catalogue products
// ===================================================================
class CatalogueManagePage extends StatefulWidget {
  const CatalogueManagePage({super.key});

  @override
  State<CatalogueManagePage> createState() => _CatalogueManagePageState();
}

class _CatalogueManagePageState extends State<CatalogueManagePage> {
  List<_Product> _items = [];
  String _currency = 'NGN';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final w = await SupaFlow.client
          .from('wallets')
          .select('currency')
          .eq('user_id', currentUserUid)
          .maybeSingle();
      final c = '${w?['currency'] ?? ''}'.toUpperCase();
      if (c.length == 3) _currency = c;
      final rows = await SupaFlow.client
          .from('catalogue_products')
          .select()
          .eq('owner_id', currentUserUid)
          .order('created_at', ascending: false);
      _items = [for (final r in rows as List) _Product(Map<String, dynamic>.from(r))];
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _edit([_Product? p]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ProductEditor(
        product: p,
        currency: _currency,
        // Categories already used (for the dropdown and the limit of 10).
        categories: {
          for (final i in _items)
            if (i.category.trim().isNotEmpty) i.category.trim()
        }.toList()
          ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())),
        // Categories used by the other products (the limit counts these).
        otherCategories: {
          for (final i in _items)
            if (i.id != p?.id && i.category.trim().isNotEmpty)
              i.category.trim().toLowerCase()
        },
      ),
    );
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Scaffold(
      backgroundColor: theme.primaryBackground,
      appBar: AppBar(
        backgroundColor: theme.primaryBackground,
        elevation: 0,
        leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: theme.primaryText),
            onPressed: () => Navigator.pop(context)),
        centerTitle: true,
        title: Text('Manage catalogue',
            style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 18,
                color: theme.primaryText)),
        actions: [
          IconButton(
            tooltip: 'Share catalogue',
            icon: Icon(Icons.ios_share_rounded, color: theme.primaryText),
            onPressed: () => shareMyStore(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: _purple,
        foregroundColor: Colors.white,
        onPressed: () {
          if (_items.length >= 100) {
            _say(context, "You've reached 100 products. Delete one to add another.");
            return;
          }
          _edit();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add product'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _brand))
          : _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(30),
                    child: Text(
                        'No products yet. Tap "Add product" to start your catalogue.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.secondaryText)),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                  itemCount: _items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final p = _items[i];
                    return InkWell(
                      onTap: () => _edit(p),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: theme.secondaryBackground,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: theme.alternate),
                        ),
                        child: Row(children: [
                          SizedBox(width: 64, height: 64, child: _photo(p.photo, radius: 12)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(p.name,
                                      style: TextStyle(
                                          color: theme.primaryText,
                                          fontWeight: FontWeight.w700)),
                                  Text(catalogueMoney(p.currency, p.price),
                                      style: const TextStyle(
                                          color: _purple, fontWeight: FontWeight.w700)),
                                  if (p.category.isNotEmpty)
                                    Text(p.category,
                                        style: TextStyle(
                                            color: theme.secondaryText,
                                            fontSize: 12)),
                                ]),
                          ),
                          if (!p.active)
                            Text('Hidden',
                                style: TextStyle(color: theme.secondaryText)),
                          const Icon(Icons.chevron_right_rounded),
                        ]),
                      ),
                    );
                  },
                ),
    );
  }
}

class _ProductEditor extends StatefulWidget {
  const _ProductEditor({
    this.product,
    required this.currency,
    this.categories = const [],
    this.otherCategories = const {},
  });
  final _Product? product;
  final String currency;
  final List<String> categories;
  final Set<String> otherCategories;

  @override
  State<_ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<_ProductEditor> {
  late final _name = TextEditingController(text: widget.product?.name ?? '');
  late final _price = TextEditingController(
      text: widget.product == null
          ? ''
          : widget.product!.price.toString().replaceAll(RegExp(r'\.0$'), ''));
  late final _category =
      TextEditingController(text: widget.product?.category ?? '');
  late final _desc =
      TextEditingController(text: widget.product?.description ?? '');
  late final List<String> _photos = [...?widget.product?.photos];
  late bool _active = widget.product?.active ?? true;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _price, _category, _desc]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick() async {
    final room = 4 - _photos.length;
    if (room <= 0) {
      _say(context, 'You can add up to 4 photos');
      return;
    }
    // Pick several at once (up to the photos still free).
    List<XFile> files;
    try {
      files = await ImagePicker().pickMultiImage(
          maxWidth: 1200, imageQuality: 85, limit: room > 1 ? room : null);
    } catch (_) {
      final f = await ImagePicker()
          .pickImage(source: ImageSource.gallery, maxWidth: 1200, imageQuality: 85);
      files = [if (f != null) f];
    }
    if (files.isEmpty) return;
    if (files.length > room) {
      _say(context, 'Only $room more photo${room == 1 ? '' : 's'} can be added');
      files = files.take(room).toList();
    }
    setState(() => _busy = true);
    var failed = 0;
    for (var i = 0; i < files.length; i++) {
      try {
        final bytes = await files[i].readAsBytes();
        final path =
            '$currentUserUid/products/${DateTime.now().millisecondsSinceEpoch}_$i.jpg';
        await SupaFlow.client.storage.from('business-media').uploadBinary(
            path, bytes,
            fileOptions: const FileOptions(upsert: false, contentType: 'image/jpeg'));
        if (mounted) {
          setState(() => _photos
              .add(SupaFlow.client.storage.from('business-media').getPublicUrl(path)));
        }
      } catch (_) {
        failed++;
      }
    }
    if (failed > 0 && mounted) {
      _say(context, failed == 1 ? 'One photo could not be uploaded' : '$failed photos could not be uploaded');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save() async {
    final price = double.tryParse(_price.text.replaceAll(',', '').trim());
    if (_name.text.trim().isEmpty) {
      _say(context, 'Enter the product name');
      return;
    }
    if (price == null || price <= 0) {
      _say(context, 'Enter a valid price');
      return;
    }
    if (price > 900000000) {
      _say(context, 'The highest price is 900,000,000');
      return;
    }
    // Up to 10 categories per business.
    final cat = _category.text.trim();
    final known = widget.otherCategories;
    if (cat.isNotEmpty && !known.contains(cat.toLowerCase()) && known.length >= 10) {
      _say(context, 'You can have up to 10 categories. Pick one from the list.');
      return;
    }
    setState(() => _busy = true);
    final row = {
      'owner_id': currentUserUid,
      'name': _name.text.trim(),
      'price': price,
      'currency': widget.product?.currency ?? widget.currency,
      'category': _category.text.trim(),
      'description': _desc.text.trim(),
      'photo_url': _photos.isNotEmpty ? _photos.first : '',
      'photos': _photos,
      'active': _active,
    };
    try {
      if (widget.product == null) {
        await SupaFlow.client.from('catalogue_products').insert(row);
      } else {
        await SupaFlow.client
            .from('catalogue_products')
            .update(row)
            .eq('id', widget.product!.id);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _delete() async {
    setState(() => _busy = true);
    try {
      await SupaFlow.client
          .from('catalogue_products')
          .delete()
          .eq('id', widget.product!.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  InputDecoration _dec(String hint) => InputDecoration(
        hintText: hint,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      );

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
          18, 12, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.product == null ? 'Add product' : 'Edit product',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: theme.primaryText,
                    fontWeight: FontWeight.w800,
                    fontSize: 18)),
            const SizedBox(height: 12),
            // Up to 4 photos; the first one is the cover.
            Row(children: [
              for (var i = 0; i < 4; i++) ...[
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: i < _photos.length
                        ? Stack(fit: StackFit.expand, children: [
                            _photo_(_photos[i]),
                            Positioned(
                              right: 2,
                              top: 2,
                              child: GestureDetector(
                                onTap: () => setState(() => _photos.removeAt(i)),
                                child: const CircleAvatar(
                                  radius: 11,
                                  backgroundColor: Colors.black54,
                                  child: Icon(Icons.close, size: 14, color: Colors.white),
                                ),
                              ),
                            ),
                          ])
                        : InkWell(
                            onTap: _busy || i != _photos.length ? null : _pick,
                            child: Container(
                              decoration: BoxDecoration(
                                color: theme.primaryBackground,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Icon(Icons.add_a_photo_outlined,
                                  color: i == _photos.length
                                      ? _brand
                                      : theme.alternate,
                                  size: 26),
                            ),
                          ),
                  ),
                ),
                if (i < 3) const SizedBox(width: 8),
              ],
            ]),
            const SizedBox(height: 6),
            Text('Up to 4 photos. The first one is shown in the catalogue.',
                style: TextStyle(color: theme.secondaryText, fontSize: 12)),
            const SizedBox(height: 12),
            TextField(
                controller: _name,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 13,
                inputFormatters: [LengthLimitingTextInputFormatter(13)],
                decoration: _dec('Product name')),
            const SizedBox(height: 10),
            TextField(
                controller: _price,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  LengthLimitingTextInputFormatter(14),
                  // Price up to 900,000,000.
                  TextInputFormatter.withFunction((oldV, newV) {
                    final v = double.tryParse(newV.text.replaceAll(',', ''));
                    return (v != null && v > 900000000) ? oldV : newV;
                  }),
                ],
                decoration: _dec(
                    'Price (${widget.product?.currency ?? widget.currency})')),
            const SizedBox(height: 10),
            TextField(
                controller: _category,
                textCapitalization: TextCapitalization.words,
                maxLength: 23,
                inputFormatters: [LengthLimitingTextInputFormatter(23)],
                decoration: _dec('Category (e.g. Dresses)').copyWith(
                  // Pick a category used before instead of typing it again.
                  suffixIcon: widget.categories.isEmpty
                      ? null
                      : PopupMenuButton<String>(
                          tooltip: 'Choose a category',
                          icon: const Icon(Icons.keyboard_arrow_down_rounded),
                          onSelected: (c) => setState(() {
                            _category.text = c;
                            _category.selection =
                                TextSelection.collapsed(offset: c.length);
                          }),
                          itemBuilder: (_) => [
                            for (final c in widget.categories)
                              PopupMenuItem(value: c, child: Text(c)),
                          ],
                        ),
                )),
            const SizedBox(height: 10),
            TextField(
                controller: _desc,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                maxLength: 250,
                inputFormatters: [LengthLimitingTextInputFormatter(250)],
                decoration: _dec('Description (optional)')),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: _active,
              activeColor: _brand,
              title: const Text('Show in catalogue'),
              onChanged: (v) => setState(() => _active = v),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 50,
              child: ElevatedButton(
                onPressed: _busy ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _purple,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26)),
                ),
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save'),
              ),
            ),
            if (widget.product != null)
              TextButton(
                onPressed: _busy ? null : _delete,
                child: const Text('Delete product',
                    style: TextStyle(color: Color(0xFFD90B0B))),
              ),
          ]),
        ),
      ),
    );
  }
}

Widget _photo_(String url) => _photo(url, radius: 16);

// ===================================================================
// Chat cards: order and purchase receipt
// ===================================================================
Map<String, dynamic> _decode(String s) {
  try {
    final v = jsonDecode(s);
    if (v is Map) return Map<String, dynamic>.from(v);
  } catch (_) {}
  return {};
}

class CatalogueOrderBubble extends StatelessWidget {
  const CatalogueOrderBubble({super.key, required this.content, required this.isOwn});
  final String content;
  final bool isOwn;

  @override
  Widget build(BuildContext context) {
    final d = _decode(content);
    final items = (d['items'] as List?) ?? const [];
    final cur = '${d['currency'] ?? 'NGN'}';
    final fg = isOwn ? Colors.white : FlutterFlowTheme.of(context).primaryText;
    final soft = isOwn ? Colors.white70 : FlutterFlowTheme.of(context).secondaryText;
    return SizedBox(
      width: 250,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.shopping_bag_rounded, color: fg, size: 20),
          const SizedBox(width: 6),
          Expanded(
            child: Text('New order · ${d['business'] ?? ''}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: fg, fontWeight: FontWeight.w800)),
          ),
        ]),
        const SizedBox(height: 8),
        for (final it in items.take(4))
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              SizedBox(
                  width: 38,
                  height: 38,
                  child: _photo('${(it as Map)['photo_url'] ?? ''}', radius: 8)),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${it['qty']} × ${it['name']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: fg, fontSize: 13)),
              ),
              Text(catalogueMoney(cur, ((it['price'] as num?) ?? 0) * ((it['qty'] as num?) ?? 1)),
                  style: TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ]),
          ),
        if (items.length > 4)
          Text('+${items.length - 4} more', style: TextStyle(color: soft, fontSize: 12)),
        Divider(color: soft.withOpacity(0.4)),
        Row(children: [
          Text('${d['count'] ?? items.length} item(s)', style: TextStyle(color: soft, fontSize: 12.5)),
          const Spacer(),
          Text(catalogueMoney(cur, (d['total'] as num?) ?? 0),
              style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 15)),
        ]),
      ]),
    );
  }
}

/// Purchase receipt card in the chat: same compact style as the web receipt.
class CatalogueReceiptBubble extends StatefulWidget {
  const CatalogueReceiptBubble({super.key, required this.content, required this.isOwn});
  final String content;
  final bool isOwn;

  @override
  State<CatalogueReceiptBubble> createState() => _CatalogueReceiptBubbleState();
}

/// Long references (like a UUID) as 5025FD0E…180572.
String _shortRef(String r) {
  final t = r.trim();
  if (t.length <= 18) return t.toUpperCase();
  final plain = t.replaceAll('-', '').toUpperCase();
  return '${plain.substring(0, 8)}…${plain.substring(plain.length - 6)}';
}

class _CatalogueReceiptBubbleState extends State<CatalogueReceiptBubble> {
  static final Map<String, List<Map<String, dynamic>>> _itemsCache = {};
  late final Map<String, dynamic> d = _decode(widget.content);
  List<Map<String, dynamic>> _items = const [];

  @override
  void initState() {
    super.initState();
    _loadItems();
  }

  // The order's items (the buyer and the business can read their orders).
  Future<void> _loadItems() async {
    final id = '${d['order_id'] ?? ''}';
    if (id.isEmpty) return;
    if (_itemsCache[id] != null) {
      setState(() => _items = _itemsCache[id]!);
      return;
    }
    try {
      final r = await SupaFlow.client
          .from('catalogue_orders')
          .select('items')
          .eq('id', id)
          .maybeSingle();
      final list = [
        for (final x in (r?['items'] as List? ?? const []))
          if (x is Map) Map<String, dynamic>.from(x)
      ];
      _itemsCache[id] = list;
      if (mounted) setState(() => _items = list);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final cur = '${d['currency'] ?? 'NGN'}';
    final ink = AppPalette.ink;
    final soft = AppPalette.soft;
    final line = AppPalette.black12;
    final paid = DateTime.tryParse('${d['paid_at'] ?? ''}')?.toLocal();

    Widget label(String t) => Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 4),
          child: Text(t.toUpperCase(),
              style: TextStyle(
                  color: soft,
                  fontSize: 10,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700)),
        );
    Widget row(String a, String b, {bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Text(a,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: bold ? ink : soft, fontSize: 12.5)),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(b,
                  textAlign: TextAlign.right,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: ink,
                      fontSize: 12.5,
                      fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
            ),
          ]),
        );

    return Container(
      width: 260,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: line),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
                color: _brand.withOpacity(0.14),
                borderRadius: BorderRadius.circular(9)),
            child: const Icon(Icons.receipt_long_rounded, color: _brand, size: 18),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Purchase receipt',
                  style: TextStyle(
                      color: ink, fontWeight: FontWeight.w800, fontSize: 14)),
              if (paid != null)
                Text(DateFormat('d MMM yyyy, h:mm a').format(paid),
                    style: TextStyle(color: soft, fontSize: 11)),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: const Color(0xFF2FBF71).withOpacity(0.15),
                borderRadius: BorderRadius.circular(20)),
            child: const Text('PAID',
                style: TextStyle(
                    color: Color(0xFF2FBF71),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800)),
          ),
          // Share this receipt as a picture.
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => shareReceiptPicture(context, {
              ...d,
              'business_name': d['business'],
              'items': _items,
            }),
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Icon(Icons.ios_share_rounded, size: 18, color: soft),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Center(
          child: Text(catalogueMoney(cur, (d['total'] as num?) ?? 0),
              style: TextStyle(
                  color: ink, fontWeight: FontWeight.w900, fontSize: 24)),
        ),
        Center(
          child: Text('Paid with Schatz',
              style: TextStyle(color: soft, fontSize: 11.5)),
        ),
        const SizedBox(height: 4),
        Divider(color: line, height: 16),
        label('Business'),
        Text('${d['business'] ?? ''}',
            style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700)),
        label('Items (${d['count'] ?? _items.length})'),
        if (_items.isEmpty)
          row('${d['count'] ?? ''} item(s)', '')
        else
          for (final it in _items)
            row('${it['name'] ?? ''} × ${it['qty'] ?? 1}',
                catalogueMoney(cur, ((it['price'] as num?) ?? 0) * ((it['qty'] as num?) ?? 1))),
        Divider(color: line, height: 14),
        row('Total', catalogueMoney(cur, (d['total'] as num?) ?? 0), bold: true),
        label('Payment'),
        row('Order ref', '${d['reference'] ?? ''}'),
        if ('${d['payment_ref'] ?? ''}'.isNotEmpty && d['payment_ref'] != null)
          row('Payment ref', _shortRef('${d['payment_ref']}')),
      ]),
    );
  }
}


// ===================================================================
// Business details: hours, location, link, contact, payment.
// Copy icons show "Copied" right next to the item; links open the browser.
// ===================================================================
class BusinessDetailsList extends StatefulWidget {
  const BusinessDetailsList({super.key, required this.biz});
  final Map<String, dynamic> biz;

  @override
  State<BusinessDetailsList> createState() => _BusinessDetailsListState();
}

class _BusinessDetailsListState extends State<BusinessDetailsList> {
  String? _copied;

  Future<void> _copy(String key, String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copied = key);
    Future.delayed(const Duration(milliseconds: 1600), () {
      if (mounted && _copied == key) setState(() => _copied = null);
    });
  }

  Future<void> _open(String link) async {
    var url = link.trim();
    if (!url.contains('://')) url = 'https://$url';
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  String _hoursText() {
    final h = widget.biz['hours'];
    if (h is! Map) return '';
    const names = {
      'mon': 'Mon', 'tue': 'Tue', 'wed': 'Wed', 'thu': 'Thu',
      'fri': 'Fri', 'sat': 'Sat', 'sun': 'Sun'
    };
    final parts = <String>[];
    for (final e in names.entries) {
      final d = h[e.key];
      if (d is Map && d['open'] == true) {
        parts.add('${e.value} ${d['from']}-${d['to']}');
      }
    }
    return parts.join('\n');
  }

  Widget _row(IconData icon, String text,
      {String? copyKey, String? copyText, VoidCallback? onTap, bool link = false}) {
    final theme = FlutterFlowTheme.of(context);
    final copied = copyKey != null && _copied == copyKey;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: _brand),
        const SizedBox(width: 10),
        Expanded(
          child: GestureDetector(
            onTap: onTap,
            child: Text(text,
                style: TextStyle(
                    color: link ? _brand : theme.primaryText,
                    decoration: link ? TextDecoration.underline : null,
                    decorationColor: _brand,
                    fontSize: 14)),
          ),
        ),
        if (copyKey != null)
          GestureDetector(
            onTap: () => _copy(copyKey, copyText ?? text),
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: copied
                  ? Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF16A34A).withOpacity(0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text('Copied',
                          style: TextStyle(
                              color: Color(0xFF16A34A),
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                    )
                  : Icon(Icons.copy_rounded, size: 18, color: theme.secondaryText),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.biz;
    final address = '${b['address'] ?? ''}'.trim();
    final link = '${b['map_link'] ?? ''}'.trim();
    final email = '${b['email'] ?? ''}'.trim();
    final phone = '${b['phone'] ?? ''}'.trim();
    final hours = _hoursText();
    final acct = '${b['account_number'] ?? ''}'.trim();
    final about = '${b['about'] ?? ''}'.trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (about.isNotEmpty) _row(Icons.info_outline_rounded, about),
      if (hours.isNotEmpty) _row(Icons.schedule_rounded, hours),
      if (address.isNotEmpty)
        _row(Icons.location_on_outlined, address, copyKey: 'address'),
      if (link.isNotEmpty)
        _row(Icons.directions_outlined, link,
            link: true, copyKey: 'link', onTap: () => _open(link)),
      if (email.isNotEmpty)
        _row(Icons.email_outlined, email,
            link: true,
            copyKey: 'email',
            onTap: () => launchUrl(Uri(scheme: 'mailto', path: email))),
      if (phone.isNotEmpty)
        _row(Icons.phone_outlined, phone,
            link: true,
            copyKey: 'phone',
            onTap: () => launchUrl(Uri(scheme: 'tel', path: phone.replaceAll(' ', '')))),
      if (b['payment_enabled'] == true && acct.isNotEmpty)
        _row(Icons.account_balance_wallet_outlined,
            '${b['business_name'] ?? ''}\n$acct',
            copyKey: 'acct', copyText: acct),
    ]);
  }
}

/// Bottom sheet with the business details ("Business info" row).
Future<void> showBusinessInfoSheet(BuildContext context, Map<String, dynamic> biz) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (c) {
      final theme = FlutterFlowTheme.of(c);
      return Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.8),
        decoration: BoxDecoration(
          color: theme.secondaryBackground,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(
                child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                        color: theme.alternate,
                        borderRadius: BorderRadius.circular(2))),
              ),
              const SizedBox(height: 14),
              Row(children: [
                Flexible(
                  child: Text('${biz['business_name'] ?? 'Business'}',
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: theme.primaryText)),
                ),
                const SizedBox(width: 6),
                const Icon(Icons.verified_rounded, color: _brand, size: 20),
              ]),
              if ('${biz['category'] ?? ''}'.isNotEmpty)
                Text('${biz['category']}',
                    style: TextStyle(color: theme.secondaryText, fontSize: 13)),
              Divider(height: 24, color: theme.alternate),
              BusinessDetailsList(biz: biz),
            ]),
          ),
        ),
      );
    },
  );
}

// ===================================================================
// Profile: business card, Business info, and (owner only) AI switch.
// ===================================================================
class ProfileBusinessSection extends StatefulWidget {
  const ProfileBusinessSection({super.key, required this.userId});
  final String userId;

  @override
  State<ProfileBusinessSection> createState() => _ProfileBusinessSectionState();
}

class _ProfileBusinessSectionState extends State<ProfileBusinessSection> {
  Map<String, dynamic>? _b;
  bool _ownerAi = false; // I run a business with the AI on
  bool _aiOn = true; // for this customer

  String get _aiKey => 'bp_aisw_${currentUserUid}_${widget.userId}';

  @override
  void initState() {
    super.initState();
    // Draw straight away from what's saved, then refresh.
    _b = BusinessPublicCache.peek(widget.userId).$2;
    final ai = BizDisk.read(_aiKey);
    if (ai != null && ai.length == 2) {
      _ownerAi = ai[0] == '1';
      _aiOn = ai[1] == '1';
    }
    _load();
  }

  Future<void> _load() async {
    final uid = widget.userId;
    if (uid.isEmpty) return;
    _b = await BusinessPublicCache.get(uid);
    // AI switch: only my own active business with the AI turned on.
    if (uid != currentUserUid) {
      try {
        final mine = await SupaFlow.client
            .from('business_profiles')
            .select('ai_enabled')
            .eq('user_id', currentUserUid)
            .maybeSingle();
        if (mine != null && mine['ai_enabled'] == true && await BusinessPlanCheck.active()) {
          final off = await SupaFlow.client
              .from('business_ai_off')
              .select('customer_id')
              .eq('owner_id', currentUserUid)
              .eq('customer_id', uid)
              .maybeSingle();
          _ownerAi = true;
          _aiOn = off == null;
        } else {
          _ownerAi = false;
        }
        BizDisk.write(_aiKey, '${_ownerAi ? 1 : 0}${_aiOn ? 1 : 0}');
      } catch (_) {}
    }
    if (mounted) setState(() {});
  }

  Future<void> _setAi(bool v) async {
    setState(() => _aiOn = v);
    BizDisk.write(_aiKey, '${_ownerAi ? 1 : 0}${v ? 1 : 0}');
    try {
      if (v) {
        await SupaFlow.client
            .from('business_ai_off')
            .delete()
            .eq('owner_id', currentUserUid)
            .eq('customer_id', widget.userId);
      } else {
        await SupaFlow.client
            .from('business_ai_off')
            .upsert({'owner_id': currentUserUid, 'customer_id': widget.userId});
      }
    } catch (_) {
      if (mounted) setState(() => _aiOn = !v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _b;
    if (b == null && !_ownerAi) return const SizedBox.shrink();
    final theme = FlutterFlowTheme.of(context);
    final name = '${b?['business_name'] ?? ''}'.trim();
    return Padding(
      padding: const EdgeInsets.only(top: 15),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        decoration: BoxDecoration(
          color: theme.secondaryBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: theme.alternate),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (b != null) ...[
            Row(children: [
              const Icon(Icons.storefront_rounded, color: _brand, size: 30),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(
                      child: Text(name.isEmpty ? 'Business' : name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              color: theme.primaryText)),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.verified_rounded, color: _brand, size: 17),
                  ]),
                  Text('${b['category'] ?? ''}',
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5, color: theme.secondaryText)),
                ]),
              ),
              if (b['catalogue_enabled'] == true)
                TextButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CataloguePage(ownerId: widget.userId))),
                  style: TextButton.styleFrom(
                    backgroundColor: _brand,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  ),
                  child: const Text('Catalog'),
                ),
            ]),
            Divider(height: 22, color: theme.alternate),
            InkWell(
              onTap: () => showBusinessInfoSheet(context, b),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  const Icon(Icons.info_outline_rounded, color: _brand, size: 24),
                  const SizedBox(width: 18),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Business info',
                          style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                              color: theme.primaryText)),
                      const SizedBox(height: 3),
                      Text('View business details and contact information',
                          style: GoogleFonts.plusJakartaSans(
                              fontSize: 12, color: theme.secondaryText)),
                    ]),
                  ),
                  Icon(Icons.keyboard_arrow_right, color: theme.secondaryText),
                ]),
              ),
            ),
          ],
          if (_ownerAi) ...[
            if (b != null) Divider(height: 18, color: theme.alternate),
            Row(children: [
              const Icon(Icons.smart_toy_outlined, color: _brand, size: 24),
              const SizedBox(width: 18),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('AI Salesman',
                      style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: theme.primaryText)),
                  const SizedBox(height: 3),
                  Text('Let your AI reply to this customer',
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 12, color: theme.secondaryText)),
                ]),
              ),
              Switch.adaptive(
                value: _aiOn,
                onChanged: _setAi,
                activeColor: _brand,
                activeTrackColor: _brand,
                inactiveTrackColor: theme.alternate,
                inactiveThumbColor: theme.secondaryBackground,
              ),
            ]),
          ],
        ]),
      ),
    );
  }
}

/// Active Business plan check for the signed-in user.
class BusinessPlanCheck {
  static Future<bool> active() async {
    try {
      final r = await SupaFlow.client
          .from('user_subscriptions')
          .select('expires_at')
          .eq('user_id', currentUserUid)
          .eq('plan_id', 'business')
          .maybeSingle();
      final t = DateTime.tryParse('${r?['expires_at'] ?? ''}');
      return t != null && t.isAfter(DateTime.now());
    } catch (_) {
      return false;
    }
  }
}

/// Small saved copy on the phone so business sections draw instantly
/// (loaded once at app start, see main.dart).
class BizDisk {
  static SharedPreferences? _p;
  static Future<void> init() async {
    try {
      _p = await SharedPreferences.getInstance();
    } catch (_) {}
  }

  static String? read(String k) => _p?.getString(k);
  static void write(String k, String v) {
    try {
      _p?.setString(k, v);
    } catch (_) {}
  }
}

/// business_public, kept for a few minutes per user (and saved on the
/// phone, so it shows straight away next time).
class BusinessPublicCache {
  static final Map<String, (DateTime, Map<String, dynamic>?)> _c = {};
  static final Map<String, Future<Map<String, dynamic>?>> _inflight = {};

  /// What we already know about this user's business, without waiting.
  /// Null when nothing is saved yet.
  static (bool, Map<String, dynamic>?) peek(String uid) {
    final hit = _c[uid];
    if (hit != null) return (true, hit.$2);
    final raw = BizDisk.read('bp_pub_$uid');
    if (raw == null) return (false, null);
    if (raw == 'none') return (true, null);
    try {
      final m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      return (true, m);
    } catch (_) {
      return (false, null);
    }
  }

  static Future<Map<String, dynamic>?> get(String uid) {
    final hit = _c[uid];
    if (hit != null && DateTime.now().difference(hit.$1).inMinutes < 3) {
      return Future.value(hit.$2);
    }
    return _inflight[uid] ??= () async {
      Map<String, dynamic>? out;
      var ok = false;
      try {
        final r = await SupaFlow.client.rpc('business_public', params: {'p_owner': uid});
        if (r is Map) out = Map<String, dynamic>.from(r);
        ok = true;
      } catch (e) {
        debugPrint('business_public failed: $e');
        out = peek(uid).$2;
      }
      _c[uid] = (DateTime.now(), out);
      if (ok) BizDisk.write('bp_pub_$uid', out == null ? 'none' : jsonEncode(out));
      _inflight.remove(uid);
      return out;
    }();
  }
}

/// The business cover photo, shown behind a profile picture.
class BusinessCoverBanner extends StatefulWidget {
  const BusinessCoverBanner({super.key, required this.userId});
  final String userId;

  @override
  State<BusinessCoverBanner> createState() => _BusinessCoverBannerState();
}

class _BusinessCoverBannerState extends State<BusinessCoverBanner> {
  String _url = '';

  @override
  void initState() {
    super.initState();
    if (widget.userId.isEmpty) return;
    final known = '${BusinessPublicCache.peek(widget.userId).$2?['cover_url'] ?? ''}';
    if (known.startsWith('http')) _url = known;
    BusinessPublicCache.get(widget.userId).then((b) {
      final u = '${b?['cover_url'] ?? ''}';
      if (mounted && u.startsWith('http')) setState(() => _url = u);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_url.isEmpty) return const SizedBox.shrink();
    return Stack(fit: StackFit.expand, children: [
      cachedNetworkImage(_url, fit: BoxFit.cover),
      // Keeps the back and menu buttons readable.
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x66000000), Color(0x00000000)],
          ),
        ),
      ),
    ]);
  }
}

/// A call invite in chat: one tap joins the call.
class CallInviteBubble extends StatelessWidget {
  const CallInviteBubble({super.key, required this.text, required this.code, required this.isOwn});
  final String text;
  final String code;
  final bool isOwn;

  @override
  Widget build(BuildContext context) {
    final video = text.toLowerCase().contains('video call');
    final fg = isOwn ? Colors.white : FlutterFlowTheme.of(context).primaryText;
    final soft = isOwn ? Colors.white70 : FlutterFlowTheme.of(context).secondaryText;
    return SizedBox(
      width: 240,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: (isOwn ? Colors.white : _brand).withOpacity(0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(video ? Icons.videocam_rounded : Icons.call_rounded,
                color: isOwn ? Colors.white : _brand, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(video ? 'Video call link' : 'Voice call link',
                  style: TextStyle(color: fg, fontWeight: FontWeight.w700)),
              Text('SchatzApp call', style: TextStyle(color: soft, fontSize: 12)),
            ]),
          ),
        ]),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          height: 38,
          child: ElevatedButton(
            onPressed: () => showCallLinkSheet(joinCode: code),
            style: ElevatedButton.styleFrom(
              backgroundColor: isOwn ? Colors.white : _brand,
              foregroundColor: isOwn ? _brand : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            ),
            child: const Text('Join call', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
      ]),
    );
  }
}


// ===================================================================
// Full-screen photos: swipe between a product's photos.
// ===================================================================
void openPhotoViewer(BuildContext context, List<String> photos,
    {int initial = 0, String title = ''}) {
  if (photos.isEmpty) return;
  Navigator.of(context).push(MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => _PhotoViewer(photos: photos, initial: initial, title: title),
  ));
}

class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({required this.photos, required this.initial, required this.title});
  final List<String> photos;
  final int initial;
  final String title;
  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  late final _pc = PageController(initialPage: widget.initial);
  late int _i = widget.initial;

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.title, style: const TextStyle(fontSize: 16)),
      ),
      body: Stack(children: [
        PageView.builder(
          controller: _pc,
          itemCount: widget.photos.length,
          onPageChanged: (i) => setState(() => _i = i),
          itemBuilder: (_, i) => InteractiveViewer(
            maxScale: 4,
            child: Center(
              child: cachedNetworkImage(widget.photos[i], fit: BoxFit.contain),
            ),
          ),
        ),
        if (widget.photos.length > 1)
          Positioned(
            left: 0,
            right: 0,
            bottom: 24 + MediaQuery.paddingOf(context).bottom,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < widget.photos.length; i++)
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: i == _i ? 18 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: i == _i ? Colors.white : Colors.white38,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
              ],
            ),
          ),
      ]),
    );
  }
}

// ===================================================================
// Share my store link (checkout.schatzpay.com/store/<slug>)
// ===================================================================
const kStoreBase = 'https://checkout.schatzpay.com/store';

Future<void> shareMyStore(BuildContext context) async {
  String slug = '';
  String name = '';
  try {
    final r = await SupaFlow.client
        .from('business_profiles')
        .select('store_slug, business_name')
        .eq('user_id', currentUserUid)
        .maybeSingle();
    slug = '${r?['store_slug'] ?? ''}';
    name = '${r?['business_name'] ?? ''}';
  } catch (_) {}
  if (!context.mounted) return;
  if (slug.isEmpty) {
    _say(context, 'Save your Business Centre first to get your store link');
    return;
  }
  final link = '$kStoreBase/$slug';
  final box = context.findRenderObject() as RenderBox?;
  try {
    await Share.share(
      '${name.isEmpty ? 'My' : name} catalogue on SchatzApp: $link',
      subject: name.isEmpty ? 'My catalogue' : name,
      sharePositionOrigin:
          box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    );
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: link));
    if (context.mounted) _say(context, 'Store link copied');
  }
}

// ===================================================================
// Purchase history (my catalogue receipts)
// ===================================================================
class PurchaseHistoryPage extends StatefulWidget {
  const PurchaseHistoryPage({super.key});
  @override
  State<PurchaseHistoryPage> createState() => _PurchaseHistoryPageState();
}

class _PurchaseHistoryPageState extends State<PurchaseHistoryPage> {
  List<Map<String, dynamic>> _orders = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    SupaFlow.client.rpc('my_catalogue_orders').then((r) {
      if (!mounted) return;
      setState(() {
        _orders = [for (final x in (r as List)) Map<String, dynamic>.from(x)];
        _loading = false;
      });
    }).catchError((_) {
      if (mounted) setState(() => _loading = false);
    });
  }

  String _receiptText(Map<String, dynamic> o) {
    final at = DateTime.tryParse('${o['created_at']}')?.toLocal();
    final items = (o['items'] as List?) ?? const [];
    final b = StringBuffer()
      ..writeln('SchatzApp purchase receipt')
      ..writeln('Business: ${o['business_name']}')
      ..writeln('Order ref: ${o['reference']}');
    if (at != null) {
      b.writeln('Date: ${DateFormat('d MMM yyyy, h:mm a').format(at)}');
    }
    for (final it in items) {
      final m = it as Map;
      b.writeln('${m['qty']} x ${m['name']}  '
          '${catalogueMoney('${o['currency']}', ((m['price'] as num?) ?? 0) * ((m['qty'] as num?) ?? 1))}');
    }
    b.writeln('Total: ${catalogueMoney('${o['currency']}', (o['total'] as num?) ?? 0)}');
    b.write('Paid with Schatz');
    return b.toString();
  }

  Future<void> _open(Map<String, dynamic> o) async {
    final theme = FlutterFlowTheme.of(context);
    final at = DateTime.tryParse('${o['created_at']}')?.toLocal();
    final items = (o['items'] as List?) ?? const [];
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (c) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.85),
        decoration: BoxDecoration(
          color: theme.secondaryBackground,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(
                child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                        color: theme.alternate,
                        borderRadius: BorderRadius.circular(2))),
              ),
              const SizedBox(height: 14),
              Row(children: [
                const Icon(Icons.receipt_long_rounded, color: _brand),
                const SizedBox(width: 8),
                Text('Purchase receipt',
                    style: TextStyle(
                        color: theme.primaryText,
                        fontWeight: FontWeight.w800,
                        fontSize: 18)),
              ]),
              const SizedBox(height: 14),
              Center(
                child: Text(catalogueMoney('${o['currency']}', (o['total'] as num?) ?? 0),
                    style: TextStyle(
                        color: theme.primaryText,
                        fontWeight: FontWeight.w900,
                        fontSize: 26)),
              ),
              Center(
                child: Text('Paid with Schatz',
                    style: TextStyle(color: theme.secondaryText, fontSize: 12.5)),
              ),
              Divider(height: 26, color: theme.alternate),
              _kv('Business', '${o['business_name']}'),
              _kv('Order ref', '${o['reference']}'),
              if (at != null) _kv('Date', DateFormat('d MMM yyyy').format(at)),
              if (at != null) _kv('Time', DateFormat('h:mm a').format(at)),
              Divider(height: 26, color: theme.alternate),
              for (final it in items)
                _kv('${(it as Map)['qty']} × ${it['name']}',
                    catalogueMoney('${o['currency']}',
                        ((it['price'] as num?) ?? 0) * ((it['qty'] as num?) ?? 1))),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final box = c.findRenderObject() as RenderBox?;
                    final origin =
                        box == null ? null : box.localToGlobal(Offset.zero) & box.size;
                    // Share as a picture; text only if the picture can't be made.
                    final ok = await shareReceiptPicture(c, o, origin: origin);
                    if (!ok) {
                      Share.share(_receiptText(o),
                          subject: 'Receipt ${o['reference']}', sharePositionOrigin: origin);
                    }
                  },
                  icon: const Icon(Icons.ios_share_rounded),
                  label: const Text('Share receipt'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _kv(String k, String v) {
    final theme = FlutterFlowTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Text(k, style: TextStyle(color: theme.secondaryText, fontSize: 14))),
        const SizedBox(width: 12),
        Flexible(
          child: Text(v,
              textAlign: TextAlign.right,
              style: TextStyle(
                  color: theme.primaryText, fontSize: 14, fontWeight: FontWeight.w600)),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Scaffold(
      backgroundColor: theme.primaryBackground,
      appBar: AppBar(
        backgroundColor: theme.primaryBackground,
        elevation: 0,
        leading: IconButton(
            icon: Icon(Icons.arrow_back_rounded, color: theme.primaryText),
            onPressed: () => Navigator.pop(context)),
        centerTitle: true,
        title: Text('Purchase history',
            style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700, fontSize: 18, color: theme.primaryText)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _brand))
          : _orders.isEmpty
              ? Center(
                  child: Text('No purchases yet',
                      style: TextStyle(color: theme.secondaryText)))
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: _orders.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, i) {
                    final o = _orders[i];
                    final at = DateTime.tryParse('${o['created_at']}')?.toLocal();
                    return InkWell(
                      onTap: () => _open(o),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: theme.secondaryBackground,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: theme.alternate),
                        ),
                        child: Row(children: [
                          const Icon(Icons.receipt_long_rounded, color: _brand),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${o['business_name']}',
                                      style: TextStyle(
                                          color: theme.primaryText,
                                          fontWeight: FontWeight.w700)),
                                  Text(
                                      '${o['reference']}${at == null ? '' : ' · ${DateFormat('d MMM yyyy, h:mm a').format(at)}'}',
                                      style: TextStyle(
                                          color: theme.secondaryText, fontSize: 12.5)),
                                ]),
                          ),
                          Text(catalogueMoney('${o['currency']}', (o['total'] as num?) ?? 0),
                              style: TextStyle(
                                  color: theme.primaryText, fontWeight: FontWeight.w800)),
                        ]),
                      ),
                    );
                  },
                ),
    );
  }
}

/// Opens a store from a shared link (?store=<slug>&cart=id:qty,id:qty).
Future<void> openStoreFromLink(BuildContext context, String slug, String cart) async {
  try {
    final r = await SupaFlow.client.rpc('store_public', params: {'p_slug': slug});
    if (r is! Map || !context.mounted) return;
    final owner = '${r['owner_id'] ?? ''}';
    if (owner.isEmpty) return;
    final start = <String, int>{};
    for (final part in cart.split(',')) {
      final kv = part.split(':');
      if (kv.length == 2) start[kv[0]] = int.tryParse(kv[1]) ?? 0;
    }
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CataloguePage(ownerId: owner, initialCart: start)));
  } catch (_) {}
}

/// schatzapp.com/call/<code> opened on the phone: go home and join.
class CallLinkLanding extends StatefulWidget {
  const CallLinkLanding({super.key, required this.code});
  final String code;

  @override
  State<CallLinkLanding> createState() => _CallLinkLandingState();
}

class _CallLinkLandingState extends State<CallLinkLanding> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final code = widget.code.toUpperCase();
      if (!mounted) return;
      Navigator.of(context).popUntil((r) => r.isFirst);
      GoRouter.of(context).go('/homePage');
      if (RegExp(r'^[A-Z0-9]{12}$').hasMatch(code)) {
        await Future.delayed(const Duration(milliseconds: 400));
        showCallLinkSheet(joinCode: code);
      }
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(
        body: Center(child: CircularProgressIndicator(color: _brand)),
      );
}


// ===================================================================
// Product details: full description, ratings and reviews of that item.
// Buyers of the item (last 2 months) can rate and review it here.
// ===================================================================
Future<void> showProductDetails(BuildContext context, Map<String, dynamic> product) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ProductDetailsSheet(product: product),
  );
}

class _ProductDetailsSheet extends StatefulWidget {
  const _ProductDetailsSheet({required this.product});
  final Map<String, dynamic> product;

  @override
  State<_ProductDetailsSheet> createState() => _ProductDetailsSheetState();
}

class _ProductDetailsSheetState extends State<_ProductDetailsSheet> {
  Map<String, dynamic>? _info;
  bool _loading = true;
  int _stars = 0;
  final _body = TextEditingController();
  bool _busy = false;
  bool _writing = false; // review box open (pencil tapped)

  _Product get p => _Product(widget.product);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await SupaFlow.client
          .rpc('catalogue_product_info', params: {'p_product': p.id});
      if (r is Map) {
        _info = Map<String, dynamic>.from(r);
        final mine = _info!['my_review'];
        if (mine is Map && _stars == 0) {
          _stars = (mine['stars'] as num?)?.toInt() ?? 0;
          _body.text = '${mine['body'] ?? ''}';
        }
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _send() async {
    if (_stars == 0) {
      _say(context, 'Choose 1 to 5 stars');
      return;
    }
    setState(() => _busy = true);
    try {
      await SupaFlow.client.rpc('catalogue_product_review', params: {
        'p_product': p.id,
        'p_stars': _stars,
        'p_body': _body.text.trim(),
      });
      if (mounted) _say(context, 'Thanks for your review');
      _writing = false;
      await _load();
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _reply(String customer, String current) async {
    final c = TextEditingController(text: current);
    final out = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Reply to review'),
        // A reply can't be changed after it's sent.
        content: TextField(
          controller: c,
          autofocus: true,
          maxLines: 4,
          maxLength: 500,
          inputFormatters: [LengthLimitingTextInputFormatter(500)],
          decoration: const InputDecoration(hintText: 'Write your reply'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(d, c.text.trim()),
            child: const Text('Send', style: TextStyle(color: _purple, fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (out == null || out.isEmpty) return;
    try {
      await SupaFlow.client.rpc('catalogue_product_reply', params: {
        'p_product': p.id,
        'p_customer': customer,
        'p_reply': out,
      });
      if (mounted) _say(context, 'Reply sent');
      await _load();
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  Widget _starsRow(num v, {double size = 16}) => Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 1; i <= 5; i++)
          Icon(v >= i - 0.25 ? Icons.star_rounded : Icons.star_outline_rounded,
              color: const Color(0xFFF5B301), size: size),
      ]);


  Widget _reviewBox(FlutterFlowTheme theme, Map<String, dynamic>? info) => Container(
        margin: const EdgeInsets.only(top: 4, bottom: 6),
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        decoration: BoxDecoration(
          color: theme.primaryBackground,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 14),
            Text('Rate this item (you can only post once)',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 15, fontWeight: FontWeight.w800, color: theme.primaryText)),
            const SizedBox(height: 6),
            Row(children: [
              for (var i = 1; i <= 5; i++)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => setState(() => _stars = i),
                  icon: Icon(_stars >= i ? Icons.star_rounded : Icons.star_outline_rounded,
                      color: const Color(0xFFF5B301), size: 30),
                ),
            ]),
            TextField(
              controller: _body,
              maxLines: 3,
              maxLength: 500,
              inputFormatters: [LengthLimitingTextInputFormatter(500)],
              decoration: InputDecoration(
                hintText: 'Tell others about this item (optional)',
                filled: true,
                fillColor: theme.primaryBackground,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: _busy ? null : _send,
                style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24))),
                child: _busy
                    ? const SizedBox(
                        width: 20, height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Submit review', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final info = _info;
    final rating = (info?['rating'] as Map?) ?? const {};
    final avg = (rating['average'] as num?) ?? 0;
    final count = (rating['count'] as num?)?.toInt() ?? 0;
    final reviews = [for (final r in (info?['reviews'] as List?) ?? const []) Map<String, dynamic>.from(r as Map)];
    final canReview = info?['can_review'] == true;
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, sc) => Container(
        decoration: BoxDecoration(
          color: theme.secondaryBackground,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: ListView(controller: sc, padding: const EdgeInsets.fromLTRB(20, 10, 20, 28), children: [
          Center(
            child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: theme.alternate, borderRadius: BorderRadius.circular(2))),
          ),
          const SizedBox(height: 14),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            GestureDetector(
              onTap: () => openPhotoViewer(context, p.photos, title: p.name),
              child: SizedBox(width: 72, height: 72, child: _photo(p.photo, radius: 12)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name,
                    style: GoogleFonts.plusJakartaSans(
                        fontSize: 17, fontWeight: FontWeight.w800, color: theme.primaryText)),
                const SizedBox(height: 2),
                Text(catalogueMoney(p.currency, p.price),
                    style: GoogleFonts.plusJakartaSans(
                        fontSize: 15, fontWeight: FontWeight.w800, color: _purple)),
                const SizedBox(height: 4),
                Row(children: [
                  _starsRow(avg),
                  const SizedBox(width: 6),
                  Text(count == 0 ? 'No reviews yet' : '$avg ($count)',
                      style: TextStyle(color: theme.secondaryText, fontSize: 12.5)),
                ]),
              ]),
            ),
          ]),
          const SizedBox(height: 18),
          Text('DESCRIPTION',
              style: TextStyle(
                  color: theme.secondaryText, fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(p.description.trim().isEmpty ? 'No description' : p.description.trim(),
              style: TextStyle(color: theme.primaryText, fontSize: 14.5, height: 1.45)),
          const SizedBox(height: 22),
          Row(children: [
            Expanded(
              child: Text('REVIEWS',
                  style: TextStyle(
                      color: theme.secondaryText,
                      fontSize: 11,
                      letterSpacing: 0.8,
                      fontWeight: FontWeight.w700)),
            ),
            // Pencil: write (or edit) a review, for buyers of this item.
            IconButton(
              tooltip: 'Write a review',
              visualDensity: VisualDensity.compact,
              onPressed: _loading
                  ? null
                  : () {
                      if (info?['my_review'] != null) {
                        _say(context, "You've already reviewed this item");
                        return;
                      }
                      if (!canReview) {
                        _say(context,
                            'Only customers who bought this item in the last 2 months can review it');
                        return;
                      }
                      setState(() => _writing = !_writing);
                    },
              icon: Icon(Icons.edit_outlined,
                  size: 20, color: canReview ? _purple : theme.secondaryText),
            ),
          ]),
          if (canReview && _writing && info?['my_review'] == null) _reviewBox(theme, info),
          const SizedBox(height: 8),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator(color: _brand)),
            )
          else if (reviews.isEmpty)
            Text('No reviews for this item yet.',
                style: TextStyle(color: theme.secondaryText, fontSize: 13.5))
          else
            for (final r in reviews)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.primaryBackground,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(
                      child: Text('${r['name'] ?? 'Customer'}',
                          style: TextStyle(
                              color: theme.primaryText, fontWeight: FontWeight.w700, fontSize: 13.5)),
                    ),
                    _starsRow((r['stars'] as num?) ?? 0, size: 14),
                  ]),
                  if ('${r['body'] ?? ''}'.trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text('${r['body']}',
                        style: TextStyle(color: theme.primaryText, fontSize: 13.5, height: 1.35)),
                  ],
                  // Seller's reply.
                  if ('${r['reply'] ?? ''}'.trim().isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                      decoration: BoxDecoration(
                        color: _purple.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border(left: BorderSide(color: _purple, width: 3)),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text('Reply from ${info?['business'] ?? 'the seller'}',
                            style: const TextStyle(
                                color: _purple, fontSize: 12, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text('${r['reply']}',
                            style: TextStyle(color: theme.primaryText, fontSize: 13, height: 1.35)),
                      ]),
                    ),
                  // The seller can reply to (or edit the reply on) each review.
                  // One reply per review (it can't be changed later).
                  if (info?['is_owner'] == true &&
                      '${r['key'] ?? ''}'.isNotEmpty &&
                      '${r['reply'] ?? ''}'.trim().isEmpty)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                            foregroundColor: _purple, visualDensity: VisualDensity.compact),
                        onPressed: () => _reply('${r['key']}', '${r['reply'] ?? ''}'),
                        icon: const Icon(Icons.reply_rounded, size: 16),
                        label: const Text('Reply',
                            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                    ),
                ]),
              ),
        ]),
      ),
    );
  }
}


// ===================================================================
// Receipt as a picture (same design as the web receipt), for sharing to
// WhatsApp, Telegram and other apps.
// ===================================================================
Future<bool> shareReceiptPicture(BuildContext context, Map<String, dynamic> o,
    {Rect? origin}) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return false;
  final key = GlobalKey();
  final entry = OverlayEntry(
    builder: (_) => Positioned(
      left: -4000,
      top: 0,
      child: Material(
        color: Colors.transparent,
        child: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.noScaling),
          child: RepaintBoundary(key: key, child: _ReceiptPicture(o: o)),
        ),
      ),
    ),
  );
  overlay.insert(entry);
  try {
    await WidgetsBinding.instance.endOfFrame;
    await Future.delayed(const Duration(milliseconds: 80));
    final boundary = key.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return false;
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) return false;
    final Uint8List bytes = data.buffer.asUint8List();
    final ref = '${o['reference'] ?? 'SchatzPay'}'.replaceAll(RegExp(r'[^A-Za-z0-9-]'), '');
    final file = XFile.fromData(bytes, mimeType: 'image/png', name: 'Receipt-$ref.png');
    await Share.shareXFiles([file],
        subject: 'Receipt ${o['reference'] ?? ''}', sharePositionOrigin: origin);
    return true;
  } catch (_) {
    return false;
  } finally {
    entry.remove();
  }
}

class _ReceiptPicture extends StatelessWidget {
  const _ReceiptPicture({required this.o});
  final Map<String, dynamic> o;

  static const _ink = Color(0xFF16112B);
  static const _soft = Color(0xFF6B6680);
  static const _sec = Color(0xFFF1ECFC);
  static const _brandC = Color(0xFF5B21D6);

  String _m(num v) => catalogueMoney('${o['currency'] ?? 'NGN'}', v);

  Widget _row(String k, String v, {bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(k,
              style: TextStyle(
                  color: bold ? _ink : _soft,
                  fontSize: 13,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w400)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(v,
                textAlign: TextAlign.right,
                style: TextStyle(
                    color: _ink, fontSize: 13, fontWeight: bold ? FontWeight.w800 : FontWeight.w500)),
          ),
        ]),
      );

  Widget _section(String title, List<Widget> rows) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: _sec, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title,
              style: const TextStyle(
                  color: _soft, fontSize: 10, letterSpacing: 0.9, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          ...rows,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final at = DateTime.tryParse('${o['created_at'] ?? o['paid_at'] ?? ''}')?.toLocal();
    final total = (o['total'] as num?) ?? 0;
    final buyer = currentUserDisplayName.trim();
    return Container(
      width: 360,
      color: Colors.white,
      padding: const EdgeInsets.all(10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFE3DEF0)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const Expanded(
              child: Text('SchatzPay receipt',
                  style: TextStyle(color: _brandC, fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                  color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(20)),
              child: const Text('PAID',
                  style: TextStyle(
                      color: Color(0xFF16A34A), fontSize: 11, fontWeight: FontWeight.w800)),
            ),
          ]),
          const SizedBox(height: 14),
          Text(_m(total),
              style: const TextStyle(color: _ink, fontSize: 30, fontWeight: FontWeight.w900)),
          const SizedBox(height: 2),
          const Text('Paid with SchatzWallet', style: TextStyle(color: _soft, fontSize: 13)),
          const SizedBox(height: 4),
          _section('BUSINESS', [_row('Name', '${o['business_name'] ?? o['business'] ?? ''}')]),
          if (buyer.isNotEmpty) _section('CUSTOMER', [_row('Name', buyer)]),
          _section('ITEMS', [
            for (final it in (o['items'] as List?) ?? const [])
              _row('${(it as Map)['qty']} × ${it['name']}',
                  _m(((it['price'] as num?) ?? 0) * ((it['qty'] as num?) ?? 1))),
            _row('Total paid', _m(total), bold: true),
          ]),
          _section('PAYMENT', [
            _row('Order ref', '${o['reference'] ?? ''}'),
            if (at != null) _row('Date', DateFormat('d MMM yyyy, h:mm a').format(at)),
            _row('Method', 'SchatzWallet'),
            _row('Status', 'Paid'),
          ]),
          const SizedBox(height: 14),
          const Text('Thank you for your purchase · Powered by SchatzPay',
              style: TextStyle(color: _soft, fontSize: 12)),
        ]),
      ),
    );
  }
}
