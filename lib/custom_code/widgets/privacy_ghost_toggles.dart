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
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

/// The signed-in user's own bio, also while it is hidden from others.
class MyBio {
  static final ValueNotifier<String> value = ValueNotifier<String>('');

  static Future<void> load() async {
    try {
      final r = await SupaFlow.client.rpc('get_my_bio');
      value.value = (r ?? '').toString();
    } catch (_) {}
  }

  /// Bio text to show on my own screens.
  static String? pick(String? fromProfile) =>
      (fromProfile != null && fromProfile.trim().isNotEmpty)
          ? fromProfile
          : (value.value.isNotEmpty ? value.value : fromProfile);
}

/// Privacy page: Bio, Ghost Mode and Full Ghost Mode switches.
/// All rules run on the server (set_bio_visible, set_ghost_mode,
/// set_full_ghost_mode), so they hold for every account and device.
class PrivacyGhostToggles extends StatefulWidget {
  const PrivacyGhostToggles({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<PrivacyGhostToggles> createState() => _PrivacyGhostTogglesState();
}

class _PrivacyGhostTogglesState extends State<PrivacyGhostToggles> {
  static const _purple = Color(0xFF935CCC);
  static Color get _ink => AppPalette.c(0xFF111B21);
  static Color get _soft => AppPalette.c(0xFF667781);

  bool _bio = true; // default ON
  bool _ghost = false; // default OFF
  bool _full = false; // default OFF
  bool _loading = true;
  String? _busy;
  bool _appLock = false; // default OFF

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _apply(dynamic r) {
    if (r is! Map) return;
    _bio = r['bio_visible'] != false;
    _ghost = r['ghost_mode'] == true;
    _full = r['full_ghost_mode'] == true;
  }

  Future<void> _load() async {
    try {
      final r = await SupaFlow.client.rpc('get_privacy_state');
      _apply(r);
    } catch (_) {}
    try {
      final a = await SupaFlow.client.rpc('app_lock_state');
      if (a is Map) _appLock = a['enabled'] == true;
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _toast(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t)));
  }

  /// App Lock: SchatzApp asks for the App Password when it opens and after
  /// 1 minute away. Needs an App Password; turning it off needs it too.
  Future<void> _setAppLock(bool on) async {
    setState(() => _busy = 'applock');
    try {
      final st = await SupaFlow.client.rpc('app_lock_state');
      final has = st is Map && st['has_password'] == true;
      if (on && !has) {
        if (mounted) setState(() => _busy = null);
        _toast(tr('Set an App Password first, then turn on App Lock.'));
        if (mounted) context.pushNamed('SetAppPassword');
        return;
      }
      if (!on) {
        if (mounted) setState(() => _busy = null);
        final ok = await _askPassword();
        if (ok != true) return;
        if (mounted) setState(() => _busy = 'applock');
      }
      final r =
          await SupaFlow.client.rpc('set_app_lock', params: {'p_on': on});
      if (r is Map) _appLock = r['enabled'] == true;
      await AppLock.refresh();
      _toast(_appLock
          ? tr('App Lock is on. SchatzApp will ask for your App Password.')
          : tr('App Lock is off.'));
    } catch (e) {
      _toast(serverErrorText(e));
    }
    if (mounted) setState(() => _busy = null);
  }

  Future<bool?> _askPassword() {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const KeyboardLift(child: _ConfirmPasswordSheet()),
    );
  }

  Future<void> _set(String key, String rpc, bool v) async {
    setState(() => _busy = key);
    try {
      final r = await SupaFlow.client
          .rpc(rpc, params: {key == 'bio' ? 'p_visible' : 'p_on': v});
      _apply(r);
      if (key == 'bio' || key == 'full') unawaited(MyBio.load());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(serverErrorText(e))));
      }
    }
    if (mounted) setState(() => _busy = null);
  }

  Widget _row({
    required Widget icon,
    required Widget title,
    required String text,
    required bool value,
    required bool enabled,
    required ValueChanged<bool> onChanged,
    required String key,
  }) {
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 0, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(width: 30, child: Center(child: icon)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  const SizedBox(height: 2),
                  Text(text,
                      style: TextStyle(
                          color: _soft, fontSize: 14, height: 1.3)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            _busy == key
                ? const SizedBox(
                    width: 48,
                    height: 24,
                    child: Center(
                        child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: _purple))))
                : Switch.adaptive(
                    value: value,
                    activeColor: _purple,
                    onChanged: (!enabled || _loading || _busy != null)
                        ? null
                        : onChanged,
                  ),
          ],
        ),
      ),
    );
  }

  Widget _title(String t) => Text(t,
      style: TextStyle(
          color: _ink, fontSize: 17, fontWeight: FontWeight.w600));

  Widget _divider() => Padding(
        padding: EdgeInsets.only(left: 60),
        child: Divider(height: 1, color: AppPalette.c(0xFFE6E6E6)),
      );

  @override
  Widget build(BuildContext context) {
    final ghostInfo = Tooltip(
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 5),
      preferBelow: true,
      margin: const EdgeInsets.symmetric(horizontal: 32),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppPalette.c(0xF2333333),
        borderRadius: BorderRadius.circular(14),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4),
      message: 'Turn on Ghost Mode to enjoy complete privacy on SchatzApp.\n\n'
          'When Ghost Mode is enabled:\n'
          '• Other users won\'t see your online status.\n'
          '• Your message read receipts won\'t be visible to others.\n'
          '• Others won\'t know when you\'ve viewed their Stories.\n\n'
          'Stay invisible, stay private, and enjoy SchatzApp on your terms.',
      child: Padding(
        padding: EdgeInsets.all(4),
        child: Icon(Icons.info_outline_rounded, size: 18, color: _soft),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _row(
          key: 'bio',
          icon: Icon(Icons.contact_page_outlined, color: _ink, size: 26),
          title: _title('Bio'),
          text: 'When turned off, other users won\'t be able to see your bio.',
          value: _full ? false : _bio,
          enabled: !_full,
          onChanged: (v) => _set('bio', 'set_bio_visible', v),
        ),
        _divider(),
        _row(
          key: 'ghost',
          icon: FaIcon(FontAwesomeIcons.robot, color: _ink, size: 20),
          title: Row(children: [_title('Ghost Mode'), ghostInfo]),
          text:
              'When you turn on Ghost Mode, other users won\'t be able to see your online trace.',
          value: _full ? true : _ghost,
          enabled: !_full,
          onChanged: (v) => _set('ghost', 'set_ghost_mode', v),
        ),
        _divider(),
        _row(
          key: 'full',
          icon: FaIcon(FontAwesomeIcons.ghost, color: _ink, size: 22),
          title: _title('Full Ghost Mode'),
          text:
              'When Full Ghost Mode is turned on, all your SchatzApp privacy settings will automatically switch to private.',
          value: _full,
          enabled: true,
          onChanged: (v) => _set('full', 'set_full_ghost_mode', v),
        ),
        _divider(),
        _row(
          key: 'applock',
          icon: Icon(Icons.lock_outline_rounded, color: _ink, size: 26),
          title: _title('App Lock'),
          text:
              'Ask for your App Password every time SchatzApp opens and after 1 minute away.',
          value: _appLock,
          enabled: true,
          onChanged: _setAppLock,
        ),
        _divider(),
      ],
    );
  }
}
class _ConfirmPasswordSheet extends StatefulWidget {
  const _ConfirmPasswordSheet();

  @override
  State<_ConfirmPasswordSheet> createState() => _ConfirmPasswordSheetState();
}

class _ConfirmPasswordSheetState extends State<_ConfirmPasswordSheet> {
  static const _purple = Color(0xFF935CCC);
  final _ctrl = TextEditingController();
  bool _busy = false;
  String _error = '';

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_ctrl.text.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = '';
    });
    final ok = await verifyAppPassword(_ctrl.text);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = tr('Wrong password. Try again.');
      _ctrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Tapping the dimmed area above the sheet closes it.
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).maybePop(),
          child: SizedBox(
              width: double.infinity,
              height: MediaQuery.sizeOf(context).height * 0.16),
        ),
        Expanded(
          child: Container(
      width: double.infinity,
      height: double.infinity,
      
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 22),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: AppPalette.c(0xFFD9D9D9),
                  borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 16),
            Text(tr('Turn off App Lock'),
                style:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(tr('Enter your App Password to continue.'),
                style: TextStyle(color: AppPalette.c(0xFF667781))),
            const SizedBox(height: 16),
            TextField(
              controller: _ctrl,
              obscureText: true,
              autofocus: true,
              onSubmitted: (_) => _go(),
              decoration: InputDecoration(
                hintText: tr('App Password'),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30)),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: const BorderSide(color: _purple, width: 1.5),
                ),
              ),
            ),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_error, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _busy ? null : _go,
                style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    elevation: 0),
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white))
                    : Text(tr('Confirm'),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
        ),
      ),
    ),
        ),
      ],
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
