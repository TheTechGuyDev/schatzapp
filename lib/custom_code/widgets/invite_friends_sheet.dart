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
import 'package:share_plus/share_plus.dart';
import '/auth/supabase_auth/auth_util.dart';

/// Profile → Invite Friends: the user's invite link with Copy and Share.
class InviteFriendsSheet extends StatefulWidget {
  const InviteFriendsSheet({super.key, this.width, this.height});
  final double? width;
  final double? height;

  static const String baseLink = 'https://schatzapp.com/';

  static Future<void> show(BuildContext context) => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => const InviteFriendsSheet(),
      );

  @override
  State<InviteFriendsSheet> createState() => _InviteFriendsSheetState();
}

class _InviteFriendsSheetState extends State<InviteFriendsSheet> {
  static const _purple = Color(0xFF935CCC);
  static Color get _ink => AppPalette.c(0xFF111B21);
  String _link = InviteFriendsSheet.baseLink;
  String _name = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final row = await SupaFlow.client
          .from('profiles')
          .select('username, full_name')
          .eq('id', currentUserUid)
          .maybeSingle();
      final u = '${row?['username'] ?? ''}'.trim();
      if (!mounted) return;
      setState(() {
        _name = '${row?['full_name'] ?? ''}'.trim();
        if (u.isNotEmpty) {
          _link = '${InviteFriendsSheet.baseLink}?ref=${Uri.encodeComponent(u)}';
        }
      });
    } catch (_) {}
  }

  String get _message =>
      '${_name.isNotEmpty ? "$_name invites you" : "Join me"} on SchatzApp: '
      'chat, call and send money in one app. Download it here: $_link';

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _link));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(tr('Invite link copied'))));
  }

  Future<void> _share() async {
    try {
      await Share.share(_message, subject: 'Join me on SchatzApp');
    } catch (_) {
      await _copy();
    }
  }

  Widget _btn(String label, IconData icon, VoidCallback onTap,
          {bool filled = true}) =>
      Expanded(
        child: SizedBox(
          height: 52,
          child: filled
              ? ElevatedButton.icon(
                  onPressed: onTap,
                  icon: Icon(icon, size: 20),
                  label: Text(label,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26)),
                  ),
                )
              : OutlinedButton.icon(
                  onPressed: onTap,
                  icon: Icon(icon, size: 20, color: _purple),
                  label: Text(label,
                      style: const TextStyle(
                          color: _purple, fontWeight: FontWeight.w700)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: AppPalette.c(0xFFD9CCEB)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(26)),
                  ),
                ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(
          20, 12, 20, 20 + MediaQuery.of(context).padding.bottom),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
                color: AppPalette.c(0xFFDADADA),
                borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 18),
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
                color: AppPalette.c(0xFFEFEBF2), shape: BoxShape.circle),
            child: const Icon(Icons.group_add_rounded,
                color: _purple, size: 32),
          ),
          const SizedBox(height: 12),
          Text(tr('Invite friends'),
              style: TextStyle(
                  color: _ink, fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Text(
            tr('Share your link so friends can download SchatzApp and chat with you.'),
            textAlign: TextAlign.center,
            style: TextStyle(color: AppPalette.c(0xFF667781), fontSize: 14),
          ),
          const SizedBox(height: 18),
          InkWell(
            onTap: _copy,
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: AppPalette.c(0xFFF6F3F9),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  const Icon(Icons.link_rounded, color: _purple),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(_link,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: _ink,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500)),
                  ),
                  const Icon(Icons.copy_rounded, color: _purple, size: 20),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              _btn('Copy link', Icons.copy_rounded, _copy, filled: false),
              const SizedBox(width: 12),
              _btn('Share', Icons.ios_share_rounded, _share),
            ],
          ),
        ],
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
