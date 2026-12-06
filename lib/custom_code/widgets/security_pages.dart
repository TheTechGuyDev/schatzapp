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

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show UserAttributes, OtpType;
import '/auth/supabase_auth/auth_util.dart';

// ---------------------------------------------------------------- styling

const _kPurple = Color(0xFF935CCC);
Color get _kInk => AppPalette.c(0xFF111B21);
Color get _kSoft => AppPalette.c(0xFF667781);
Color get _kTint => AppPalette.c(0xFFEFEBF2);

/// Plain white page with a back arrow and centered title, like the app's
/// other settings pages.
class SchatzSimplePage extends StatelessWidget {
  const SchatzSimplePage({
    super.key,
    this.width,
    this.height,
    required this.title,
    required this.child,
    this.canGoBack = true,
  });

  final double? width;
  final double? height;
  final String title;
  final Widget child;
  final bool canGoBack;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppPalette.surface,
      appBar: AppBar(
        backgroundColor: AppPalette.surface,
        surfaceTintColor: Colors.white,
        elevation: 0,
        automaticallyImplyLeading: false,
        leading: canGoBack
            ? IconButton(
                icon: Icon(Icons.arrow_back, color: _kInk),
                onPressed: () => Navigator.of(context).maybePop(),
              )
            : null,
        centerTitle: true,
        title: Text(title,
            style: TextStyle(
                color: _kInk, fontSize: 20, fontWeight: FontWeight.w700)),
      ),
      body: SafeArea(child: child),
    );
  }
}

Widget _heroIcon(IconData icon) => Center(
      child: Container(
        width: 96,
        height: 96,
        decoration: BoxDecoration(color: _kTint, shape: BoxShape.circle),
        child: Icon(icon, color: _kPurple, size: 44),
      ),
    );

Widget _primaryButton(String label, VoidCallback? onTap, {bool busy = false}) =>
    SizedBox(
      width: double.infinity,
      height: 54,
      child: ElevatedButton(
        onPressed: busy ? null : onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: _kPurple,
          disabledBackgroundColor: _kPurple.withOpacity(0.5),
          foregroundColor: Colors.white,
          elevation: 0,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(27)),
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

InputDecoration _pillField(String hint, {Widget? prefix}) => InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: _kSoft),
      prefixIcon: prefix,
      filled: true,
      fillColor: AppPalette.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: BorderSide(color: AppPalette.c(0xFFE0E3E7)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(30),
        borderSide: const BorderSide(color: _kPurple, width: 1.5),
      ),
    );

void _say(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

/// 6 boxes for a PIN or code.
class _CodeField extends StatelessWidget {
  const _CodeField({
    super.key,
    required this.controller,
    this.length = 6,
    this.obscure = false,
    this.autofocus = true,
    this.onCompleted,
  });

  final TextEditingController controller;
  final int length;
  final bool obscure;
  final bool autofocus;
  final ValueChanged<String>? onCompleted;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, v, _) => Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < length; i++)
                Container(
                  width: 46,
                  height: 54,
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _kTint,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: i == v.text.length ? _kPurple : Colors.transparent,
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    i < v.text.length ? (obscure ? '●' : v.text[i]) : '',
                    style: TextStyle(
                        color: _kInk,
                        fontSize: 22,
                        fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ),
        // Invisible field that takes the typing.
        Opacity(
          opacity: 0.01,
          child: TextField(
            controller: controller,
            autofocus: autofocus,
            keyboardType: TextInputType.number,
            maxLength: length,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(counterText: ''),
            onChanged: (v) {
              if (v.length == length) onCompleted?.call(v);
            },
          ),
        ),
      ],
    );
  }
}

// ------------------------------------------------- two-step verification

/// Server state of two-step verification for the signed-in user.
class TwoStepStatus {
  const TwoStepStatus(this.enabled, this.email);
  final bool enabled;
  final String email;

  static Future<TwoStepStatus> fetch() async {
    final r = await SupaFlow.client.rpc('two_step_status');
    final m = r is Map ? r : (r is List && r.isNotEmpty ? r.first : {});
    return TwoStepStatus(m['enabled'] == true, '${m['email'] ?? ''}');
  }
}

/// Security > Two-Factor Authentication: a 6-digit PIN asked when the
/// account signs in on a phone (like WhatsApp two-step verification).
class TwoStepVerificationPage extends StatefulWidget {
  const TwoStepVerificationPage({super.key, this.width, this.height});

  final double? width;
  final double? height;

  @override
  State<TwoStepVerificationPage> createState() =>
      _TwoStepVerificationPageState();
}

class _TwoStepVerificationPageState extends State<TwoStepVerificationPage> {
  TwoStepStatus? _status;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final s = await TwoStepStatus.fetch();
      if (mounted) setState(() => _status = s);
    } catch (e) {
      if (mounted) setState(() => _error = serverErrorText(e));
    }
  }

  Future<void> _openSetup({required bool changing}) async {
    final done = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => _TwoStepSetupPage(
          changing: changing, currentEmail: _status?.email ?? ''),
    ));
    if (done == true) _load();
  }

  Future<void> _turnOff() async {
    final pin = await _askPin(context, 'Enter your PIN to turn off');
    if (pin == null) return;
    try {
      await SupaFlow.client.rpc('disable_two_step', params: {'p_pin': pin});
      if (!mounted) return;
      _say(context, 'Two-step verification turned off');
      _load();
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _status;
    return SchatzSimplePage(
      title: 'Two-Factor Authentication',
      child: s == null
          ? Center(
              child: _error != null
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _kSoft)),
                    )
                  : const CircularProgressIndicator(color: _kPurple))
          : ListView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
              children: [
                _heroIcon(Icons.shield_outlined),
                const SizedBox(height: 20),
                Text(
                  s.enabled
                      ? 'Two-step verification is on'
                      : 'Add an extra layer of protection',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: _kInk, fontSize: 20, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Text(
                  s.enabled
                      ? "You'll need your PIN when you sign in to SchatzApp on a phone."
                      : 'Create a 6-digit PIN. SchatzApp will ask for it when your number signs in on a phone, so nobody can take over your account with just an SMS code.',
                  textAlign: TextAlign.center,
                  style:
                      TextStyle(color: _kSoft, fontSize: 14, height: 1.45),
                ),
                if (s.enabled && s.email.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Recovery email: ${s.email}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _kSoft, fontSize: 13)),
                ],
                const SizedBox(height: 32),
                if (!s.enabled)
                  _primaryButton(
                      'Turn on', () => _openSetup(changing: false))
                else ...[
                  _primaryButton(
                      'Change PIN', () => _openSetup(changing: true)),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    height: 54,
                    child: OutlinedButton(
                      onPressed: _turnOff,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFE0245E),
                        side: BorderSide(color: AppPalette.c(0xFFF3C6D3)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(27)),
                      ),
                      child: Text(tr('Turn off'),
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

Future<String?> _askPin(BuildContext context, String title) {
  final c = TextEditingController();
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Padding(
      padding: MediaQuery.viewInsetsOf(ctx),
      child: Container(
        decoration: BoxDecoration(
          color: AppPalette.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title,
                style: TextStyle(
                    color: _kInk, fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 20),
            _CodeField(
              controller: c,
              obscure: true,
              onCompleted: (v) => Navigator.of(ctx).pop(v),
            ),
          ],
        ),
      ),
    ),
  );
}

class _TwoStepSetupPage extends StatefulWidget {
  const _TwoStepSetupPage({required this.changing, required this.currentEmail});
  final bool changing;
  final String currentEmail;

  @override
  State<_TwoStepSetupPage> createState() => _TwoStepSetupPageState();
}

class _TwoStepSetupPageState extends State<_TwoStepSetupPage> {
  // steps: 0 current PIN (when changing), 1 new PIN, 2 confirm, 3 email
  late int _step = widget.changing ? 0 : 1;
  final _code = TextEditingController();
  final _email = TextEditingController();
  String _current = '';
  String _pin = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _email.text = widget.currentEmail;
  }

  void _next(String v) {
    if (_step == 0) {
      _current = v;
    } else if (_step == 1) {
      _pin = v;
    } else if (_step == 2) {
      if (v != _pin) {
        _say(context, "PINs don't match. Try again.");
        setState(() {
          _step = 1;
          _code.clear();
        });
        return;
      }
    }
    setState(() {
      _step++;
      _code.clear();
    });
  }

  Future<void> _save() async {
    final email = _email.text.trim();
    if (email.isNotEmpty &&
        !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      _say(context, 'Enter a valid email or leave it empty');
      return;
    }
    setState(() => _busy = true);
    try {
      await SupaFlow.client.rpc('set_two_step_pin', params: {
        'p_pin': _pin,
        'p_email': email.isEmpty ? null : email,
        'p_current_pin': widget.changing ? _current : null,
      });
      await TwoStepGate.markVerified();
      if (!mounted) return;
      _say(context,
          widget.changing ? 'PIN changed' : 'Two-step verification is on');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _say(context, serverErrorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    const titles = [
      'Enter your current PIN',
      'Create a 6-digit PIN',
      'Confirm your PIN',
      'Add a recovery email',
    ];
    return SchatzSimplePage(
      title: widget.changing ? 'Change PIN' : 'Two-step verification',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
        children: [
          _heroIcon(_step == 3 ? Icons.mail_outline : Icons.pin_outlined),
          const SizedBox(height: 20),
          Text(titles[_step],
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: _kInk, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            _step == 3
                ? 'Optional. Used to help you if you forget your PIN.'
                : "You'll be asked for this PIN when you sign in on a phone.",
            textAlign: TextAlign.center,
            style: TextStyle(color: _kSoft, fontSize: 14),
          ),
          const SizedBox(height: 28),
          if (_step < 3)
            _CodeField(
              key: ValueKey(_step),
              controller: _code,
              obscure: true,
              onCompleted: _next,
            )
          else ...[
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: _pillField('Email address (optional)',
                  prefix: const Icon(Icons.mail_outline, color: _kPurple)),
            ),
            const SizedBox(height: 28),
            _primaryButton('Save', _save, busy: _busy),
          ],
        ],
      ),
    );
  }
}

/// Asks for the two-step PIN after this phone signs in. Call from Home on
/// load; it does nothing if two-step is off or already verified here.
class TwoStepGate {
  static String _key(String uid) => 'two_step_ok_$uid';
  static bool _showing = false;

  static Future<void> markVerified() async {
    final uid = currentUserUid;
    if (uid.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.setBool(_key(uid), true);
  }

  /// Called right after a phone sign-in so the PIN is asked again.
  static Future<void> resetForThisDevice() async {
    final uid = currentUserUid;
    if (uid.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    await p.remove(_key(uid));
  }

  static Future<void> check(BuildContext context) async {
    final uid = currentUserUid;
    if (uid.isEmpty || _showing) return;
    final p = await SharedPreferences.getInstance();
    // The server is the judge: this login must have passed the PIN.
    bool? serverOk;
    try {
      serverOk = await SupaFlow.client.rpc('two_step_session_ok') == true;
    } catch (_) {
      serverOk = null; // offline or not set up yet
    }
    if (serverOk == true) {
      await p.setBool(_key(uid), true);
      return;
    }
    if (serverOk == null && p.getBool(_key(uid)) == true) return;
    TwoStepStatus s;
    try {
      s = await TwoStepStatus.fetch();
    } catch (_) {
      return; // offline: don't lock the user out
    }
    if (!s.enabled) {
      await p.setBool(_key(uid), true);
      return;
    }
    if (!context.mounted) return;
    _showing = true;
    await Navigator.of(context, rootNavigator: true).push(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => const _TwoStepPinPage(),
    ));
    _showing = false;
  }
}

class _TwoStepPinPage extends StatefulWidget {
  const _TwoStepPinPage();

  @override
  State<_TwoStepPinPage> createState() => _TwoStepPinPageState();
}

class _TwoStepPinPageState extends State<_TwoStepPinPage> {
  final _code = TextEditingController();
  bool _busy = false;

  Future<void> _verify(String pin) async {
    setState(() => _busy = true);
    try {
      final ok = await SupaFlow.client
          .rpc('verify_two_step_pin', params: {'p_pin': pin});
      if (ok == true) {
        await TwoStepGate.markVerified();
        if (mounted) Navigator.of(context).pop();
        return;
      }
      if (mounted) _say(context, 'Wrong PIN. Try again.');
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) {
      setState(() => _busy = false);
      _code.clear();
    }
  }

  Future<void> _forgot() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Forgot PIN?')),
        content: Text(
            tr('You can sign out now. Contact SchatzApp support from Help & Support to reset two-step verification.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('Sign out'))),
        ],
      ),
    );
    if (ok != true) return;
    await authManager.signOut();
    if (!mounted) return;
    Navigator.of(context).pop();
    GoRouter.of(appNavigatorKey.currentContext ?? context).goNamed('PhoneLogin');
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: SchatzSimplePage(
        title: 'Two-step verification',
        canGoBack: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          children: [
            _heroIcon(Icons.lock_outline),
            const SizedBox(height: 20),
            Text(tr('Enter your PIN'),
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: _kInk, fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
                tr('This account has two-step verification on. Enter your 6-digit PIN to continue.'),
                textAlign: TextAlign.center,
                style: TextStyle(color: _kSoft, fontSize: 14)),
            const SizedBox(height: 28),
            AbsorbPointer(
              absorbing: _busy,
              child: _CodeField(
                controller: _code,
                obscure: true,
                onCompleted: _verify,
              ),
            ),
            const SizedBox(height: 24),
            if (_busy)
              const Center(child: CircularProgressIndicator(color: _kPurple)),
            TextButton(
              onPressed: _forgot,
              child: Text(tr('Forgot PIN?'),
                  style: TextStyle(
                      color: _kPurple, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------ change phone

/// Security > Change Phone Number: code sent to the NEW number, then the
/// account and profile move to it.
class ChangePhoneNumberPage extends StatefulWidget {
  const ChangePhoneNumberPage({super.key, this.width, this.height});

  final double? width;
  final double? height;

  @override
  State<ChangePhoneNumberPage> createState() => _ChangePhoneNumberPageState();
}

class _ChangePhoneNumberPageState extends State<ChangePhoneNumberPage> {
  final _dial = TextEditingController(text: '234');
  final _number = TextEditingController();
  final _code = TextEditingController();
  bool _codeSent = false;
  bool _busy = false;
  String _e164 = '';

  String get _current {
    final p = SupaFlow.client.auth.currentUser?.phone ?? '';
    return p.isEmpty ? '' : '+$p'.replaceAll('++', '+');
  }

  Future<void> _send() async {
    final dial = _dial.text.replaceAll(RegExp(r'\D'), '');
    var num = _number.text.replaceAll(RegExp(r'\D'), '');
    if (num.startsWith('0')) num = num.substring(1);
    if (dial.isEmpty || num.length < 6) {
      _say(context, 'Enter your new phone number');
      return;
    }
    final e164 = '+$dial$num';
    if (e164 == _current) {
      _say(context, 'That is already your number');
      return;
    }
    setState(() => _busy = true);
    try {
      // Is the number already used by another SchatzApp account?
      final taken = await SupaFlow.client.rpc('phone_number_in_use',
          params: {'p_phone': '$dial$num'});
      if (taken == true) {
        if (mounted) {
          setState(() => _busy = false);
          _say(context, 'This number is already used by another account');
        }
        return;
      }
      await SupaFlow.client.auth.updateUser(UserAttributes(phone: e164));
      if (!mounted) return;
      setState(() {
        _e164 = e164;
        _codeSent = true;
        _busy = false;
      });
      _say(context, 'Code sent to $e164');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _say(context, serverErrorText(e));
    }
  }

  Future<void> _verify(String code) async {
    setState(() => _busy = true);
    try {
      await SupaFlow.client.auth.verifyOTP(
        phone: _e164,
        token: code,
        type: OtpType.phoneChange,
      );
      final digits = _e164.replaceAll(RegExp(r'\D'), '');
      await SupaFlow.client
          .from('profiles')
          .update({'phone_number': digits}).eq('id', currentUserUid);
      if (!mounted) return;
      _say(context, 'Your number is now $_e164');
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _code.clear();
      _say(context, serverErrorText(e, fallback: 'Invalid or expired code'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return SchatzSimplePage(
      title: 'Change Phone Number',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        children: [
          _heroIcon(Icons.phone_iphone_rounded),
          const SizedBox(height: 20),
          Text(_codeSent ? 'Enter the code' : 'Move to a new number',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: _kInk, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            _codeSent
                ? 'We sent a 6-digit code by SMS to $_e164.'
                : 'Your chats, groups, wallet and settings move with you. ${_current.isEmpty ? '' : 'Current number: $_current.'}',
            textAlign: TextAlign.center,
            style: TextStyle(color: _kSoft, fontSize: 14, height: 1.45),
          ),
          const SizedBox(height: 28),
          if (!_codeSent) ...[
            Row(
              children: [
                SizedBox(
                  width: 104,
                  child: TextField(
                    controller: _dial,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: _pillField('Code',
                        prefix: Padding(
                          padding: EdgeInsets.only(left: 18, right: 4),
                          child: Text('+',
                              style: TextStyle(
                                  color: _kInk,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600)),
                        )).copyWith(
                        prefixIconConstraints:
                            const BoxConstraints(minWidth: 0, minHeight: 0)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _number,
                    keyboardType: TextInputType.phone,
                    decoration: _pillField('New phone number',
                        prefix: const Icon(Icons.call_outlined,
                            color: _kPurple)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 28),
            _primaryButton('Send code', _send, busy: _busy),
          ] else ...[
            AbsorbPointer(
              absorbing: _busy,
              child: _CodeField(controller: _code, onCompleted: _verify),
            ),
            const SizedBox(height: 20),
            if (_busy)
              const Center(child: CircularProgressIndicator(color: _kPurple)),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                        _codeSent = false;
                        _code.clear();
                      }),
              child: Text(tr('Change number or resend'),
                  style: TextStyle(
                      color: _kPurple, fontWeight: FontWeight.w600)),
            ),
          ],
        ],
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
