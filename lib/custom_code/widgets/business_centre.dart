import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';

import '/auth/supabase_auth/auth_util.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/cached_image.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import 'catalogue.dart' show CatalogueManagePage, BizDisk;

// ===================================================================
// Business plan check (cached per session)
// ===================================================================
class BusinessPlan {
  static final Map<String, bool> _cache = {};

  /// True while this user's Business plan is active.
  static Future<bool> isActive([String? userId]) async {
    final uid = userId ?? currentUserUid;
    if (uid.isEmpty) return false;
    try {
      final r = await SupaFlow.client
          .from('user_subscriptions')
          .select('expires_at')
          .eq('user_id', uid)
          .eq('plan_id', 'business')
          .maybeSingle();
      final t = DateTime.tryParse('${r?['expires_at'] ?? ''}');
      final on = t != null && t.isAfter(DateTime.now());
      _cache[uid] = on;
      BizDisk.write('bp_plan_$uid', t?.toIso8601String() ?? '');
      return on;
    } catch (_) {
      return _cache[uid] ?? false;
    }
  }

  /// Known without waiting: from this session, or saved on the phone.
  static bool cached([String? userId]) {
    final uid = userId ?? currentUserUid;
    final c = _cache[uid];
    if (c != null) return c;
    final t = DateTime.tryParse(BizDisk.read('bp_plan_$uid') ?? '');
    return t != null && t.isAfter(DateTime.now());
  }
}

const kBusinessCategories = [
  'Fashion & Clothing',
  'Food & Drinks',
  'Beauty & Cosmetics',
  'Electronics & Gadgets',
  'Phones & Accessories',
  'Home & Living',
  'Health & Wellness',
  'Services',
  'Education & Training',
  'Real Estate',
  'Automotive',
  'Art & Crafts',
  'Events & Entertainment',
  'Travel & Tours',
  'Other',
];

const _days = [
  ('mon', 'Monday'),
  ('tue', 'Tuesday'),
  ('wed', 'Wednesday'),
  ('thu', 'Thursday'),
  ('fri', 'Friday'),
  ('sat', 'Saturday'),
  ('sun', 'Sunday'),
];

const _starterAi =
    'You are the official AI Salesman for this business. Welcome customers warmly, explain products, '
    'provide accurate prices, answer questions and help customers place orders. Never invent prices '
    'or promise unavailable products.\n\n'
    'Products / services:\n- \n\n'
    'Prices and sizes:\n- \n\n'
    'Delivery options and charges:\n- \n\n'
    'Payment methods:\n- \n\n'
    'Return and exchange policy:\n- ';

// ===================================================================
// "Business Profile" card on Profile Info (Business plan only)
// ===================================================================
class BusinessProfileCard extends StatefulWidget {
  const BusinessProfileCard({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<BusinessProfileCard> createState() => _BusinessProfileCardState();
}

class _BusinessProfileCardState extends State<BusinessProfileCard> {
  bool _show = BusinessPlan.cached();

  @override
  void initState() {
    super.initState();
    BusinessPlan.isActive().then((v) {
      if (mounted && v != _show) setState(() => _show = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final theme = FlutterFlowTheme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: () => Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const BusinessCentrePage())),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: theme.secondaryBackground,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: theme.alternate),
        ),
        child: Row(children: [
          const Icon(Icons.storefront_rounded, color: Color(0xFF935CCC), size: 30),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('BUSINESS PROFILE',
                  style: GoogleFonts.plusJakartaSans(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: theme.primaryText)),
              const SizedBox(height: 3),
              Text('Your digital business storefront',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 13, color: theme.secondaryText)),
            ]),
          ),
          Icon(Icons.keyboard_arrow_right, color: theme.secondaryText),
        ]),
      ),
    );
  }
}

// ===================================================================
// AI Salesman on/off for one customer (on that customer's profile)
// ===================================================================
class BusinessAiCustomerSwitch extends StatefulWidget {
  const BusinessAiCustomerSwitch({super.key, required this.customerId});
  final String customerId;

  @override
  State<BusinessAiCustomerSwitch> createState() =>
      _BusinessAiCustomerSwitchState();
}

class _BusinessAiCustomerSwitchState extends State<BusinessAiCustomerSwitch> {
  bool _show = false;
  bool _on = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.customerId.isEmpty || widget.customerId == currentUserUid) return;
    if (!await BusinessPlan.isActive()) return;
    try {
      final r = await SupaFlow.client
          .from('business_ai_off')
          .select('customer_id')
          .eq('owner_id', currentUserUid)
          .eq('customer_id', widget.customerId)
          .maybeSingle();
      if (mounted) {
        setState(() {
          _show = true;
          _on = r == null;
        });
      }
    } catch (_) {}
  }

  Future<void> _set(bool v) async {
    setState(() => _on = v);
    try {
      if (v) {
        await SupaFlow.client
            .from('business_ai_off')
            .delete()
            .eq('owner_id', currentUserUid)
            .eq('customer_id', widget.customerId);
      } else {
        await SupaFlow.client.from('business_ai_off').upsert(
            {'owner_id': currentUserUid, 'customer_id': widget.customerId});
      }
    } catch (_) {
      if (mounted) {
        setState(() => _on = !v);
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not change this. Please try again.')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final theme = FlutterFlowTheme.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        const Icon(Icons.smart_toy_outlined, color: Color(0xFF935CCC), size: 24),
        const SizedBox(width: 20),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('AI Salesman',
                style: GoogleFonts.plusJakartaSans(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                    color: theme.primaryText)),
            const SizedBox(height: 5),
            Text('Let your AI reply to this customer',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 12, color: theme.primaryText)),
          ]),
        ),
        Switch.adaptive(
          value: _on,
          onChanged: _set,
          activeColor: const Color(0xFF935CCC),
          activeTrackColor: const Color(0xFF935CCC),
          inactiveTrackColor: theme.alternate,
          inactiveThumbColor: theme.secondaryBackground,
        ),
      ]),
      Divider(thickness: 1, indent: 20, endIndent: 20, color: theme.alternate),
    ]);
  }
}

// ===================================================================
// BUSINESS CENTRE (setup page)
// ===================================================================
class BusinessCentrePage extends StatefulWidget {
  const BusinessCentrePage({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<BusinessCentrePage> createState() => _BusinessCentrePageState();
}

class _BusinessCentrePageState extends State<BusinessCentrePage> {
  static const _purple = Color(0xFF935CCC);
  static const _green = Color(0xFF22C55E);

  final _name = TextEditingController();
  final _about = TextEditingController();
  final _training = TextEditingController();
  final _address = TextEditingController();
  final _link = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  String _category = kBusinessCategories.first;
  String _cover = '';
  bool _aiOn = true;
  bool _catalogue = true;
  bool _payment = false;
  String _account = '';
  String _payName = '';
  final Map<String, Map<String, dynamic>> _hours = {
    for (final d in _days)
      d.$1: {
        'open': d.$1 != 'sun',
        'from': d.$1 == 'sat' ? '10:00' : '09:00',
        'to': d.$1 == 'sat' ? '17:00' : '18:00',
      }
  };

  bool _loading = true;
  bool _saving = false;
  bool _uploading = false;
  bool _hasPlan = false;

  @override
  void initState() {
    super.initState();
    for (final c in [_name, _about, _training, _address]) {
      c.addListener(() => setState(() {}));
    }
    _load();
  }

  @override
  void dispose() {
    for (final c in [_name, _about, _training, _address, _link, _email, _phone]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    _hasPlan = await BusinessPlan.isActive();
    try {
      final r = await SupaFlow.client
          .from('business_profiles')
          .select()
          .eq('user_id', currentUserUid)
          .maybeSingle();
      if (r != null) {
        _name.text = '${r['business_name'] ?? ''}';
        _about.text = '${r['about'] ?? ''}';
        _training.text = '${r['ai_training'] ?? ''}';
        _address.text = '${r['address'] ?? ''}';
        _link.text = '${r['map_link'] ?? ''}';
        _email.text = '${r['email'] ?? ''}';
        _phone.text = '${r['phone'] ?? ''}';
        final cat = '${r['category'] ?? ''}';
        if (kBusinessCategories.contains(cat)) _category = cat;
        _cover = '${r['cover_url'] ?? ''}';
        _aiOn = r['ai_enabled'] != false;
        _catalogue = r['catalogue_enabled'] != false;
        _payment = r['payment_enabled'] == true;
        final h = r['hours'];
        if (h is Map) {
          for (final d in _days) {
            final v = h[d.$1];
            if (v is Map) _hours[d.$1] = Map<String, dynamic>.from(v);
          }
        }
      }
      final w = await SupaFlow.client
          .from('wallets')
          .select('schatz_account_number')
          .eq('user_id', currentUserUid)
          .maybeSingle();
      _account = '${w?['schatz_account_number'] ?? ''}';
      final p = await SupaFlow.client
          .from('profiles')
          .select('full_name')
          .eq('id', currentUserUid)
          .maybeSingle();
      _payName = '${p?['full_name'] ?? ''}'.trim();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _say(String t) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _pickCover() async {
    if (_uploading) return;
    final f = await ImagePicker().pickImage(
        source: ImageSource.gallery, maxWidth: 1800, imageQuality: 85);
    if (f == null) return;
    setState(() => _uploading = true);
    try {
      final bytes = await f.readAsBytes();
      final path =
          '$currentUserUid/cover-${DateTime.now().millisecondsSinceEpoch}.jpg';
      await SupaFlow.client.storage.from('business-media').uploadBinary(
          path, bytes,
          fileOptions:
              const FileOptions(upsert: false, contentType: 'image/jpeg'));
      final url =
          SupaFlow.client.storage.from('business-media').getPublicUrl(path);
      if (mounted) setState(() => _cover = url);
    } catch (e) {
      debugPrint('cover upload failed: $e');
      _say('Could not upload the photo: ${e.toString().replaceAll(RegExp(r'^\w*Exception:?\s*'), '')}');
    }
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _pickTime(String day, String key) async {
    final cur = '${_hours[day]![key]}'.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
          hour: int.tryParse(cur.first) ?? 9,
          minute: int.tryParse(cur.length > 1 ? cur[1] : '0') ?? 0),
    );
    if (t == null) return;
    setState(() => _hours[day]![key] =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}');
  }

  int get _openDays => _hours.values.where((h) => h['open'] == true).length;

  Future<void> _save() async {
    if (!_hasPlan) {
      _say('Buy the Business plan to save your business profile.');
      return;
    }
    if (_name.text.trim().isEmpty) {
      _say('Enter your business name');
      return;
    }
    final email = _email.text.trim();
    if (email.isNotEmpty &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      _say('Enter a valid email address');
      return;
    }
    for (final d in _days) {
      final h = _hours[d.$1]!;
      if (h['open'] == true && '${h['from']}'.compareTo('${h['to']}') >= 0) {
        _say('${d.$2}: closing time must be after opening time');
        return;
      }
    }
    setState(() => _saving = true);
    try {
      await SupaFlow.client.from('business_profiles').upsert({
        'user_id': currentUserUid,
        'business_name': _name.text.trim(),
        'category': _category,
        'about': _about.text.trim(),
        'cover_url': _cover,
        'ai_training': _training.text.trim(),
        'ai_enabled': _aiOn,
        'hours': _hours,
        'address': _address.text.trim(),
        'map_link': _link.text.trim(),
        'email': email,
        'phone': _phone.text.trim(),
        'catalogue_enabled': _catalogue,
        'payment_enabled': _payment,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      _say('Business setup saved');
    } catch (_) {
      _say('Could not save. Please try again.');
    }
    if (mounted) setState(() => _saving = false);
  }

  // ------------------------------ ui bits ------------------------------
  Widget _card({required Widget child, bool highlight = false}) {
    final theme = FlutterFlowTheme.of(context);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
            color: highlight ? _purple : theme.alternate,
            width: highlight ? 1.5 : 1),
      ),
      child: child,
    );
  }

  Widget _title(String t, {String? tag, Color? tagColor}) {
    final theme = FlutterFlowTheme.of(context);
    return Row(children: [
      Expanded(
        child: Text(t,
            style: GoogleFonts.plusJakartaSans(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: theme.primaryText)),
      ),
      if (tag != null)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
          decoration: BoxDecoration(
            color: (tagColor ?? theme.secondaryText).withOpacity(0.15),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(tag,
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: tagColor ?? theme.secondaryText)),
        ),
    ]);
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 8),
        child: Text(t,
            style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: FlutterFlowTheme.of(context).secondaryText)),
      );

  Widget _field(TextEditingController c, String hint,
      {int lines = 1,
      int max = 120,
      TextInputType? type,
      List<TextInputFormatter>? formatters}) {
    final theme = FlutterFlowTheme.of(context);
    return TextField(
      controller: c,
      minLines: lines,
      maxLines: lines == 1 ? 1 : lines + 4,
      keyboardType: type ?? (lines > 1 ? TextInputType.multiline : null),
      textCapitalization:
          lines > 1 ? TextCapitalization.sentences : TextCapitalization.none,
      inputFormatters: [
        LengthLimitingTextInputFormatter(max),
        ...?formatters,
      ],
      style: GoogleFonts.plusJakartaSans(fontSize: 15, color: theme.primaryText),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle:
            GoogleFonts.plusJakartaSans(fontSize: 15, color: theme.secondaryText),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(lines > 1 ? 18 : 30),
          borderSide: BorderSide(color: theme.alternate),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(lines > 1 ? 18 : 30),
          borderSide: const BorderSide(color: _purple),
        ),
      ),
    );
  }

  Widget _switchRow(IconData icon, String title, String subtitle, bool value,
      ValueChanged<bool> onChanged) {
    final theme = FlutterFlowTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Icon(icon, color: _purple, size: 24),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: theme.primaryText)),
            Text(subtitle,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5, color: theme.secondaryText)),
          ]),
        ),
        Switch.adaptive(
          value: value,
          onChanged: onChanged,
          activeColor: _purple,
          activeTrackColor: _purple,
          inactiveTrackColor: theme.alternate,
          inactiveThumbColor: theme.secondaryBackground,
        ),
      ]),
    );
  }

  Widget _chip(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: c.withOpacity(0.15),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(t,
            style: GoogleFonts.plusJakartaSans(
                fontSize: 12.5, fontWeight: FontWeight.w600, color: c)),
      );

  // ------------------------------ sections ------------------------------
  Widget _cover1() {
    final theme = FlutterFlowTheme.of(context);
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('01. Business Cover Photo', tag: 'Branding'),
        const SizedBox(height: 14),
        InkWell(
          onTap: _pickCover,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            width: double.infinity,
            height: 170,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: theme.primaryBackground,
              borderRadius: BorderRadius.circular(20),
            ),
            child: _uploading
                ? const Center(child: CircularProgressIndicator(color: _purple))
                : _cover.startsWith('http')
                    ? Stack(fit: StackFit.expand, children: [
                        cachedNetworkImage(_cover, fit: BoxFit.cover),
                        Positioned(
                          right: 10,
                          bottom: 10,
                          child: CircleAvatar(
                            radius: 18,
                            backgroundColor: Colors.black54,
                            child: const Icon(Icons.edit_rounded,
                                color: Colors.white, size: 18),
                          ),
                        ),
                      ])
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_photo_alternate_outlined,
                              size: 40, color: theme.secondaryText),
                          const SizedBox(height: 10),
                          Text('Add cover photo',
                              style: GoogleFonts.plusJakartaSans(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: theme.primaryText)),
                          const SizedBox(height: 6),
                          Text('Recommended: wide landscape business banner',
                              textAlign: TextAlign.center,
                              style: GoogleFonts.plusJakartaSans(
                                  fontSize: 12.5, color: theme.secondaryText)),
                        ],
                      ),
          ),
        ),
        const SizedBox(height: 10),
        Text('Upload your business logo or banner to make your profile recognizable.',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 13, color: theme.secondaryText)),
      ]),
    );
  }

  Widget _info2() {
    final theme = FlutterFlowTheme.of(context);
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('02. Business Information'),
        _label('Business name'),
        _field(_name, 'Enter your business name', max: 60),
        _label('Business category'),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: theme.alternate),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _category,
              isExpanded: true,
              dropdownColor: theme.secondaryBackground,
              icon: Icon(Icons.keyboard_arrow_down_rounded,
                  color: theme.secondaryText),
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 15, color: theme.primaryText),
              items: [
                for (final c in kBusinessCategories)
                  DropdownMenuItem(value: c, child: Text(c)),
              ],
              onChanged: (v) => setState(() => _category = v ?? _category),
            ),
          ),
        ),
        _label('About your business'),
        _field(_about,
            'Tell customers what your business does, what you sell and what makes you special...',
            lines: 3, max: 600),
      ]),
    );
  }

  Widget _ai3() {
    final theme = FlutterFlowTheme.of(context);
    return _card(
      highlight: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
                color: _purple, borderRadius: BorderRadius.circular(14)),
            child: const Icon(Icons.smart_toy_outlined, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('03. AI Salesman',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: theme.primaryText)),
              Text('Train your own business AI assistant',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 12.5, color: theme.secondaryText)),
            ]),
          ),
          _chip('AI', _purple),
        ]),
        const SizedBox(height: 12),
        Text(
            'Teach your AI Salesman everything about your business. It will use this information to answer customer questions, recommend products and help customers make purchases.',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 14, height: 1.45, color: theme.primaryText)),
        const SizedBox(height: 6),
        _switchRow(Icons.power_settings_new_rounded, 'AI Salesman',
            'Reply to customers automatically', _aiOn,
            (v) => setState(() => _aiOn = v)),
        _label('Train your AI Salesman'),
        _field(
            _training,
            'Tell your AI:\n• What products or services do you offer?\n• Your prices and available sizes\n• Your delivery options and charges\n• Your payment methods\n• Your return and exchange policy',
            lines: 6,
            max: 6000),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: theme.primaryBackground,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.lightbulb_outline_rounded,
                  color: Color(0xFFF5B301), size: 22),
              const SizedBox(width: 8),
              Text('Example AI instruction',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: theme.primaryText)),
            ]),
            const SizedBox(height: 8),
            Text(
                'You are the official AI Salesman for this business. Welcome customers warmly, explain products, provide accurate prices, answer questions and help customers place orders. Never invent prices or promise unavailable products.',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 13, height: 1.45, color: theme.secondaryText)),
          ]),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () {
              if (_training.text.trim().isNotEmpty) {
                _training.text = '${_training.text.trim()}\n\n$_starterAi';
              } else {
                _training.text = _starterAi;
              }
            },
            icon: const Icon(Icons.auto_awesome_rounded, color: _purple),
            label: Text('Add starter AI instructions',
                style: GoogleFonts.plusJakartaSans(
                    color: _purple, fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: _purple),
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
            'No training yet? Your AI waits 1 minute, then greets the customer or says you will get back to them shortly.',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 12, color: theme.secondaryText)),
      ]),
    );
  }

  Widget _timeBox(String day, String key) {
    final theme = FlutterFlowTheme.of(context);
    return InkWell(
      onTap: () => _pickTime(day, key),
      borderRadius: BorderRadius.circular(30),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: theme.alternate),
        ),
        child: Text('${_hours[day]![key]}',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 15, color: theme.primaryText)),
      ),
    );
  }

  Widget _hours4() {
    final theme = FlutterFlowTheme.of(context);
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('04. Business Opening Hours'),
        const SizedBox(height: 8),
        Text(
            'Select the days your business operates. Set a separate opening and closing time for each selected day.',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 13, color: theme.secondaryText)),
        for (final d in _days) ...[
          const SizedBox(height: 12),
          InkWell(
            onTap: () => setState(() =>
                _hours[d.$1]!['open'] = !(_hours[d.$1]!['open'] == true)),
            child: Row(children: [
              Icon(
                  _hours[d.$1]!['open'] == true
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: _hours[d.$1]!['open'] == true
                      ? theme.primaryText
                      : theme.secondaryText,
                  size: 26),
              const SizedBox(width: 12),
              Expanded(
                child: Text(d.$2,
                    style: GoogleFonts.plusJakartaSans(
                        fontSize: 16, color: theme.primaryText)),
              ),
              _hours[d.$1]!['open'] == true
                  ? _chip('Open', _green)
                  : _chip('Closed', theme.secondaryText),
            ]),
          ),
          if (_hours[d.$1]!['open'] == true) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Opening time',
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 13, color: theme.secondaryText)),
                  const SizedBox(height: 6),
                  _timeBox(d.$1, 'from'),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Closing time',
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 13, color: theme.secondaryText)),
                  const SizedBox(height: 6),
                  _timeBox(d.$1, 'to'),
                ]),
              ),
            ]),
          ],
          Divider(height: 24, color: theme.alternate),
        ],
        Text('$_openDays operating day${_openDays == 1 ? '' : 's'} selected',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 13, color: theme.secondaryText)),
      ]),
    );
  }

  Widget _location5() {
    final theme = FlutterFlowTheme.of(context);
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('05. Business Location'),
        _label('Business address'),
        _field(_address, 'Street, area, city, state', max: 200),
        _label('Website / Google Maps link'),
        _field(_link, 'Paste your website or map link',
            max: 400, type: TextInputType.url),
        const SizedBox(height: 10),
        Row(children: [
          Icon(Icons.location_on_outlined, color: theme.secondaryText, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Allow customers to find your physical store or business location.',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5, color: theme.secondaryText)),
          ),
        ]),
      ]),
    );
  }

  Widget _contact6() {
    final theme = FlutterFlowTheme.of(context);
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('06. Email & Contact Information'),
        _label('Business email address'),
        _field(_email, 'business@example.com',
            max: 120, type: TextInputType.emailAddress),
        _label('Business phone / WhatsApp number'),
        _field(_phone, '+234...',
            max: 20,
            type: TextInputType.phone,
            formatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]'))]),
        const SizedBox(height: 10),
        Text('Customers can use these details to contact your business.',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 12.5, color: theme.secondaryText)),
      ]),
    );
  }

  Widget _tools7() {
    final theme = FlutterFlowTheme.of(context);
    final shownName =
        _name.text.trim().isNotEmpty ? _name.text.trim() : _payName;
    return _card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _title('07. Business Tools for Customers'),
        const SizedBox(height: 8),
        Text('Choose the tools customers can access on your business page.',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 13, color: theme.secondaryText)),
        const SizedBox(height: 6),
        _switchRow(Icons.storefront_outlined, 'Catalogue',
            'Products, orders, reviews and directions', _catalogue,
            (v) => setState(() => _catalogue = v)),
        if (_catalogue)
          Padding(
            padding: const EdgeInsets.only(left: 38, bottom: 6),
            child: TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const CatalogueManagePage())),
              icon: const Icon(Icons.inventory_2_outlined, color: _purple),
              label: Text('Manage catalogue',
                  style: GoogleFonts.plusJakartaSans(
                      color: _purple, fontWeight: FontWeight.w600)),
            ),
          ),
        _switchRow(Icons.account_balance_wallet_outlined, 'Payment',
            'Show your Schatz account to customers', _payment,
            (v) => setState(() => _payment = v)),
        if (_payment)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.primaryBackground,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Customers will see',
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 12, color: theme.secondaryText)),
              const SizedBox(height: 6),
              Text(shownName.isEmpty ? 'Your business name' : shownName,
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: theme.primaryText)),
              const SizedBox(height: 2),
              Text(_account.isEmpty ? 'Set up your SchatzWallet first' : _account,
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 15, letterSpacing: 1, color: theme.primaryText)),
            ]),
          ),
      ]),
    );
  }

  Widget _preview() {
    final theme = FlutterFlowTheme.of(context);
    final located = _address.text.trim().isNotEmpty;
    final trained = _training.text.trim().isNotEmpty;
    Widget line(IconData i, String t) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(children: [
            Icon(i, size: 20, color: theme.secondaryText),
            const SizedBox(width: 10),
            Expanded(
              child: Text(t,
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 14.5, color: theme.primaryText)),
            ),
          ]),
        );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: theme.alternate.withOpacity(0.35),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Business profile preview',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: theme.primaryText)),
        const SizedBox(height: 10),
        Text(_name.text.trim().isEmpty ? 'Your Business Name' : _name.text.trim(),
            style: GoogleFonts.plusJakartaSans(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: theme.primaryText)),
        const SizedBox(height: 8),
        _chip(_category, const Color(0xFF3B82F6)),
        const SizedBox(height: 10),
        Text(
            _about.text.trim().isEmpty
                ? 'Your business description will appear here.'
                : _about.text.trim(),
            style: GoogleFonts.plusJakartaSans(
                fontSize: 14, color: theme.secondaryText)),
        Divider(height: 26, color: theme.alternate),
        line(Icons.schedule_rounded,
            '$_openDays operating day${_openDays == 1 ? '' : 's'}'),
        line(Icons.location_on_outlined,
            located ? _address.text.trim() : 'Business location not added'),
        line(Icons.smart_toy_outlined,
            !_aiOn
                ? 'AI Salesman is off'
                : (trained ? 'AI Salesman is trained' : 'AI Salesman needs training')),
        Divider(height: 26, color: theme.alternate),
        Text('Customer features',
            style: GoogleFonts.plusJakartaSans(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: theme.primaryText)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (_catalogue) _chip('Catalogue', _green),
          if (_payment) _chip('Payment', _green),
          if (!_catalogue && !_payment) _chip('None yet', theme.secondaryText),
        ]),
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
        title: Text('Business Centre',
            style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w700,
                fontSize: 18,
                color: theme.primaryText)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _purple))
          : SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E2F55),
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            Expanded(
                              child: Text('Business Centre',
                                  style: GoogleFonts.plusJakartaSans(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white)),
                            ),
                            _chip(_hasPlan ? 'Setup' : 'Business plan', _green),
                          ]),
                          const SizedBox(height: 10),
                          Text(
                              'Build your business profile and create an AI-powered sales experience for your customers.',
                              style: GoogleFonts.plusJakartaSans(
                                  fontSize: 14.5,
                                  height: 1.4,
                                  color: Colors.white70)),
                          const SizedBox(height: 14),
                          Row(children: [
                            const Icon(Icons.storefront_rounded,
                                color: Colors.white, size: 30),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Business profile',
                                        style: GoogleFonts.plusJakartaSans(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white)),
                                    Text('Your digital business storefront',
                                        style: GoogleFonts.plusJakartaSans(
                                            fontSize: 13,
                                            color: Colors.white70)),
                                  ]),
                            ),
                          ]),
                        ]),
                  ),
                  _cover1(),
                  _info2(),
                  _ai3(),
                  _hours4(),
                  _location5(),
                  _contact6(),
                  _tools7(),
                  _preview(),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: ElevatedButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.save_outlined),
                      label: Text('Save Business Setup',
                          style: GoogleFonts.plusJakartaSans(
                              fontWeight: FontWeight.w700, fontSize: 16)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: theme.primaryText,
                        foregroundColor: theme.primaryBackground,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
