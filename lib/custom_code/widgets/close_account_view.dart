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

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import '/auth/supabase_auth/auth_util.dart';

const _cPurple = Color(0xFF935CCC);
Color get _cInk => AppPalette.c(0xFF111B21);
Color get _cSoft => AppPalette.c(0xFF667781);
Color get _cTint => AppPalette.c(0xFFEFEBF2);
const _cRed = Color(0xFFE53935);

/// Close Account page:
/// - "Set Up My Help": save 2 trusted contacts.
/// - "Help Close an Account": for someone whose phone is lost/stolen. Enter
///   their number, pick one of their trusted contacts (masked), a code is
///   texted to that contact, enter it here, and the account is locked.
/// Backend: trusted_contacts table + close-account-help Edge Function.
class CloseAccountView extends StatefulWidget {
  const CloseAccountView({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<CloseAccountView> createState() => _CloseAccountViewState();
}

class _PhoneInput {
  final dial = TextEditingController(text: '234');
  final number = TextEditingController();

  String get digits {
    final d = dial.text.replaceAll(RegExp(r'\D'), '');
    var n = number.text.replaceAll(RegExp(r'\D'), '');
    if (n.startsWith('0')) n = n.substring(1);
    if (n.isEmpty) return '';
    return '$d$n';
  }

  void setFromDigits(String all) {
    final d = all.replaceAll(RegExp(r'\D'), '');
    if (d.isEmpty) return;
    final code = dial.text.replaceAll(RegExp(r'\D'), '');
    if (code.isNotEmpty && d.startsWith(code) && d.length > code.length + 5) {
      number.text = d.substring(code.length);
    } else {
      number.text = d;
    }
  }
}

class _CloseAccountViewState extends State<CloseAccountView> {
  int _tab = 0;

  // Set Up My Help
  final _c1 = _PhoneInput();
  final _c2 = _PhoneInput();
  bool _loadingMine = true;
  bool _savingMine = false;

  // Help Close an Account
  final _target = _PhoneInput();
  static const _reasons = [
    'Phone is stolen or lost',
    'Account compromised or hacked',
    'Unable to access account or device',
  ];
  String _reason = _reasons.first;
  List<Map<String, dynamic>> _contacts = [];
  int? _slot;
  bool _lookingUp = false;
  String _lookedUp = '';
  bool _sending = false;
  String? _requestId;
  final _code = TextEditingController();
  bool _verifying = false;
  bool _locked = false;

  @override
  void initState() {
    super.initState();
    _loadMine();
  }

  void _say(String t) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));

  Future<Map<String, dynamic>> _call(Map<String, dynamic> body) async {
    final res = await SupaFlow.client.functions
        .invoke('close-account-help', body: body);
    final data = res.data;
    if (data is Map && data['error'] != null) {
      throw Exception(data['error']);
    }
    return data is Map ? Map<String, dynamic>.from(data) : {};
  }

  // ---------------------------------------------------------- my contacts

  Future<void> _loadMine() async {
    try {
      final row = await SupaFlow.client
          .from('trusted_contacts')
          .select('contact1, contact2')
          .eq('user_id', currentUserUid)
          .maybeSingle();
      if (row != null) {
        _c1.setFromDigits('${row['contact1'] ?? ''}');
        _c2.setFromDigits('${row['contact2'] ?? ''}');
      }
    } catch (_) {}
    if (mounted) setState(() => _loadingMine = false);
  }

  Future<void> _saveMine() async {
    final a = _c1.digits, b = _c2.digits;
    if (a.length < 8 || b.length < 8) {
      _say('Enter both trusted contacts\' phone numbers');
      return;
    }
    if (a == b) {
      _say('Choose two different people');
      return;
    }
    setState(() => _savingMine = true);
    try {
      await SupaFlow.client.rpc('save_trusted_contacts',
          params: {'p_contact1': a, 'p_contact2': b});
      _say('Trusted contacts saved');
    } catch (e) {
      _say(serverErrorText(e));
    }
    if (mounted) setState(() => _savingMine = false);
  }

  Future<void> _pickContact(_PhoneInput into) async {
    if (kIsWeb) {
      _say('Picking contacts works in the mobile app');
      return;
    }
    try {
      final c = await FlutterContacts.native
          .showPicker(properties: {ContactProperty.phone});
      final phones = c?.phones ?? const [];
      if (phones.isEmpty) return;
      var n = phones.first.number.replaceAll(RegExp(r'[^\d+]'), '');
      if (n.startsWith('+')) {
        into.setFromDigits(n.substring(1));
      } else {
        into.number.text = n;
      }
      setState(() {});
    } catch (_) {
      _say('Could not open your contacts');
    }
  }

  // ---------------------------------------------------- help close account

  Future<void> _lookup() async {
    final phone = _target.digits;
    if (phone.length < 8) {
      _say('Enter the account phone number');
      return;
    }
    setState(() {
      _lookingUp = true;
      _contacts = [];
      _slot = null;
      _requestId = null;
    });
    try {
      final r = await _call({'action': 'lookup', 'phone': phone});
      final list = (r['contacts'] as List? ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
      if (list.isEmpty) {
        _say('This account has no trusted contacts set up.');
      }
      setState(() {
        _contacts = list;
        _lookedUp = phone;
      });
    } catch (e) {
      _say(serverErrorText(e));
    }
    if (mounted) setState(() => _lookingUp = false);
  }

  Future<void> _sendCode() async {
    if (_contacts.isEmpty || _target.digits != _lookedUp) {
      await _lookup();
      return;
    }
    if (_slot == null) {
      _say('Choose a trusted contact to send the code to');
      return;
    }
    setState(() => _sending = true);
    try {
      final r = await _call({
        'action': 'send',
        'phone': _lookedUp,
        'slot': _slot,
        'reason': _reason,
      });
      setState(() => _requestId = '${r['request_id'] ?? ''}');
      _say('Code sent to the trusted contact. Ask them for it.');
    } catch (e) {
      _say(serverErrorText(e));
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _verify() async {
    final code = _code.text.trim();
    if (code.length != 6 || _requestId == null) {
      _say('Enter the 6-digit code');
      return;
    }
    setState(() => _verifying = true);
    try {
      await _call({
        'action': 'verify',
        'request_id': _requestId,
        'code': code,
      });
      setState(() => _locked = true);
    } catch (e) {
      _say(serverErrorText(e));
    }
    if (mounted) setState(() => _verifying = false);
  }

  // ------------------------------------------------------------------ UI

  Widget _phoneField(_PhoneInput p) {
    return Container(
      height: 58,
      padding: const EdgeInsets.only(left: 18, right: 8),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: AppPalette.c(0xFFE0E3E7)),
      ),
      child: Row(
        children: [
          const Icon(Icons.phone_outlined, color: _cPurple, size: 22),
          const SizedBox(width: 10),
          Text('+', style: TextStyle(color: _cInk, fontSize: 16)),
          SizedBox(
            width: 48,
            child: TextField(
              controller: p.dial,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              style: TextStyle(color: _cInk, fontSize: 16),
              decoration: const InputDecoration(
                  border: InputBorder.none, isDense: true),
            ),
          ),
          Container(width: 1, height: 26, color: AppPalette.c(0xFFE0E3E7)),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: p.number,
              keyboardType: TextInputType.phone,
              style: TextStyle(color: _cInk, fontSize: 16),
              decoration: InputDecoration(
                hintText: tr('Enter phone number'),
                hintStyle: TextStyle(color: _cSoft),
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Pick from contacts',
            icon: const Icon(Icons.contact_page_outlined, color: _cPurple),
            onPressed: () => _pickContact(p),
          ),
        ],
      ),
    );
  }

  Widget _button(String label, VoidCallback? onTap, bool busy) => SizedBox(
        width: double.infinity,
        height: 56,
        child: ElevatedButton(
          onPressed: busy ? null : onTap,
          style: ElevatedButton.styleFrom(
            backgroundColor: _cPurple,
            disabledBackgroundColor: _cPurple.withOpacity(0.5),
            foregroundColor: Colors.white,
            elevation: 0,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          ),
          child: busy
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5, color: Colors.white))
              : Text(label,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700)),
        ),
      );

  Widget _header(IconData icon, String title, String text) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
                color: _cTint, borderRadius: BorderRadius.circular(20)),
            child: Icon(icon, color: _cPurple, size: 34),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        color: _cInk,
                        fontSize: 22,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(text,
                    style: TextStyle(
                        color: _cInk, fontSize: 14.5, height: 1.35)),
              ],
            ),
          ),
        ],
      );

  Widget _note(IconData icon, String title, String text,
          {bool warning = false}) =>
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: warning ? AppPalette.c(0xFFFDE8E8) : _cTint,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: warning ? _cRed : _cPurple, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: warning ? _cRed : _cInk,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(text,
                      style: TextStyle(
                          color: _cInk, fontSize: 14, height: 1.35)),
                ],
              ),
            ),
          ],
        ),
      );

  Widget _warning() => _note(Icons.warning_amber_rounded, 'Warning',
      'Providing false information or repeatedly attempting to close an account without authorization will affect your SchatzApp account.',
      warning: true);

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 4),
        child: Text(t,
            style: TextStyle(
                color: _cInk, fontSize: 15.5, fontWeight: FontWeight.w500)),
      );

  Widget _setUpTab() => ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
        children: [
          _header(Icons.handshake_outlined, 'Set Your Help',
              'Choose 2 trusted contacts and add their phone number here.'),
          const SizedBox(height: 18),
          _note(Icons.error_outline, 'Purpose',
              'If your phone is stolen, you can use another phone to temporarily lock your account with the help of one of your trusted contacts.'),
          const SizedBox(height: 20),
          if (_loadingMine)
            const Padding(
              padding: EdgeInsets.all(20),
              child: Center(child: CircularProgressIndicator(color: _cPurple)),
            )
          else ...[
            _label('Trusted Contact 1'),
            _phoneField(_c1),
            const SizedBox(height: 14),
            _label('Trusted Contact 2'),
            _phoneField(_c2),
            const SizedBox(height: 24),
            _button('Save Trusted Contacts', _saveMine, _savingMine),
          ],
          const SizedBox(height: 18),
          _warning(),
        ],
      );

  Widget _helpTab() {
    if (_locked) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 40, 24, 28),
        children: [
          Center(
            child: Container(
              width: 96,
              height: 96,
              decoration:
                  BoxDecoration(color: _cTint, shape: BoxShape.circle),
              child: const Icon(Icons.lock_rounded, color: _cPurple, size: 46),
            ),
          ),
          const SizedBox(height: 20),
          Text(tr('Account locked'),
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: _cInk, fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            'The account +$_lookedUp is now temporarily locked. Nobody can sign in to it. The owner can contact SchatzApp support to unlock it once they have their number back.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _cSoft, fontSize: 14.5, height: 1.45),
          ),
          const SizedBox(height: 28),
          _button('Done', () => Navigator.of(context).maybePop(), false),
        ],
      );
    }
    final changed = _target.digits != _lookedUp;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
      children: [
        _header(Icons.phonelink_lock_outlined, 'Set Your Help',
            'Use this option to temporarily lock or close an account for someone whose phone is stolen or lost'),
        const SizedBox(height: 20),
        _label('Account Phone Number'),
        _phoneField(_target),
        const SizedBox(height: 14),
        _label('Reason'),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: AppPalette.surface,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: AppPalette.c(0xFFE0E3E7)),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _reason,
              isExpanded: true,
              borderRadius: BorderRadius.circular(16),
              icon: Icon(Icons.keyboard_arrow_down, color: _cSoft),
              items: [
                for (final r in _reasons)
                  DropdownMenuItem(
                      value: r,
                      child: Text(r,
                          style:
                              TextStyle(color: _cInk, fontSize: 15.5))),
              ],
              onChanged: (v) => setState(() => _reason = v ?? _reason),
            ),
          ),
        ),
        const SizedBox(height: 18),
        Text(tr('Trusted Contact to Send Code'),
            style: TextStyle(
                color: _cInk, fontSize: 17, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(
            "Choose one of the account owner's trusted contacts to send a verification code.",
            style: TextStyle(color: _cInk, fontSize: 13.5)),
        const SizedBox(height: 12),
        if (_lookingUp)
          const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator(color: _cPurple)),
          )
        else if (_contacts.isEmpty || changed)
          OutlinedButton.icon(
            onPressed: _lookup,
            icon: const Icon(Icons.search, color: _cPurple),
            label: Text(tr('Find trusted contacts'),
                style: TextStyle(color: _cPurple, fontWeight: FontWeight.w600)),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              side: BorderSide(color: AppPalette.c(0xFFD9CCEB)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(26)),
            ),
          )
        else
          for (final c in _contacts)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(30),
                onTap: () => setState(() => _slot = c['slot'] as int?),
                child: Container(
                  height: 58,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  decoration: BoxDecoration(
                    color: AppPalette.surface,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                        color: _slot == c['slot']
                            ? _cPurple
                            : AppPalette.c(0xFFE0E3E7)),
                  ),
                  child: Row(
                    children: [
                      Radio<int>(
                        value: c['slot'] as int,
                        groupValue: _slot,
                        activeColor: _cPurple,
                        onChanged: (v) => setState(() => _slot = v),
                      ),
                      Expanded(
                        child: Text('Trusted Contact ${c['slot']}',
                            style: TextStyle(
                                color: _cInk,
                                fontSize: 16,
                                fontWeight: FontWeight.w500)),
                      ),
                      Text('${c['masked']}',
                          style: TextStyle(color: _cInk, fontSize: 14)),
                    ],
                  ),
                ),
              ),
            ),
        const SizedBox(height: 14),
        if (_requestId == null)
          _button('Send Verification Code', _sendCode, _sending)
        else ...[
          _label('Enter the code the trusted contact received'),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            maxLength: 6,
            textAlign: TextAlign.center,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            style: const TextStyle(
                fontSize: 24, letterSpacing: 10, fontWeight: FontWeight.w700),
            decoration: InputDecoration(
              counterText: '',
              hintText: '------',
              filled: true,
              fillColor: _cTint,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 14),
          _button('Verify & Lock Account', _verify, _verifying),
          TextButton(
            onPressed: _sending ? null : _sendCode,
            child: Text(tr('Send the code again'),
                style: TextStyle(color: _cPurple, fontWeight: FontWeight.w600)),
          ),
        ],
        const SizedBox(height: 18),
        _warning(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppPalette.surface,
      appBar: AppBar(
        backgroundColor: AppPalette.surface,
        surfaceTintColor: Colors.white,
        elevation: 0,
        automaticallyImplyLeading: false,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: _cInk, size: 28),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        centerTitle: true,
        title: Text(tr('Close Account'),
            style: TextStyle(
                color: _cInk, fontSize: 22, fontWeight: FontWeight.w600)),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(24, 4, 24, 14),
              child: Text(
                tr('Set trusted contacts to help you close your account if your phone is stolen, or close an account for someone with their permission.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: _cInk, fontSize: 14.5, height: 1.4),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Container(
                height: 52,
                decoration: BoxDecoration(
                  color: AppPalette.c(0xFFE8EAED),
                  borderRadius: BorderRadius.circular(26),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < 2; i++)
                      Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => _tab = i),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _tab == i ? _cPurple : Colors.transparent,
                              borderRadius: BorderRadius.circular(26),
                            ),
                            child: Text(
                              i == 0 ? 'Set Up My Help' : 'Help Close an Account',
                              style: TextStyle(
                                color: _tab == i ? Colors.white : _cSoft,
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(child: _tab == 0 ? _setUpTab() : _helpTab()),
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
