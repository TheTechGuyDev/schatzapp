// Automatic FlutterFlow imports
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
  static const _ink = Color(0xFF111B21);
  static const _soft = Color(0xFF667781);

  bool _bio = true; // default ON
  bool _ghost = false; // default OFF
  bool _full = false; // default OFF
  bool _loading = true;
  String? _busy;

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
    if (mounted) setState(() => _loading = false);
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
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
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
                      style: const TextStyle(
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
      style: const TextStyle(
          color: _ink, fontSize: 17, fontWeight: FontWeight.w600));

  Widget _divider() => const Padding(
        padding: EdgeInsets.only(left: 60),
        child: Divider(height: 1, color: Color(0xFFE6E6E6)),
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
        color: const Color(0xF2333333),
        borderRadius: BorderRadius.circular(14),
      ),
      textStyle: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4),
      message: 'Turn on Ghost Mode to enjoy complete privacy on SchatzApp.\n\n'
          'When Ghost Mode is enabled:\n'
          '• Other users won\'t see your online status.\n'
          '• Your message read receipts won\'t be visible to others.\n'
          '• Others won\'t know when you\'ve viewed their Stories.\n\n'
          'Stay invisible, stay private, and enjoy SchatzApp on your terms.',
      child: const Padding(
        padding: EdgeInsets.all(4),
        child: Icon(Icons.info_outline_rounded, size: 18, color: _soft),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _row(
          key: 'bio',
          icon: const Icon(Icons.contact_page_outlined, color: _ink, size: 26),
          title: _title('Bio'),
          text: 'When turned off, other users won\'t be able to see your bio.',
          value: _full ? false : _bio,
          enabled: !_full,
          onChanged: (v) => _set('bio', 'set_bio_visible', v),
        ),
        _divider(),
        _row(
          key: 'ghost',
          icon: const FaIcon(FontAwesomeIcons.robot, color: _ink, size: 20),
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
          icon: const FaIcon(FontAwesomeIcons.ghost, color: _ink, size: 22),
          title: _title('Full Ghost Mode'),
          text:
              'When Full Ghost Mode is turned on, all your SchatzApp privacy settings will automatically switch to private.',
          value: _full,
          enabled: true,
          onChanged: (v) => _set('full', 'set_full_ghost_mode', v),
        ),
        _divider(),
      ],
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
