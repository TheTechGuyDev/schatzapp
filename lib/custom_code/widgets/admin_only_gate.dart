import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';

/// Group input bar: when "Only admins can send messages" is on and I'm not
/// an admin, the bar shows a notice instead of the text field.
class AdminOnlyGate extends StatefulWidget {
  const AdminOnlyGate({
    super.key,
    required this.conversationId,
    required this.child,
    this.column = 'only_admins_send',
    this.fade = false,
  });

  final String conversationId;
  final Widget child;

  /// Which setting to watch: only_admins_send or only_admins_add.
  final String column;

  /// true: fade the child and block taps (Add Members, Invite, QR)
  /// instead of showing the "Only admins can send" notice.
  final bool fade;

  @override
  State<AdminOnlyGate> createState() => _AdminOnlyGateState();
}

class _AdminOnlyGateState extends State<AdminOnlyGate> {
  bool _adminsOnly = false;
  bool _iAmAdmin = true;
  StreamSubscription? _convSub;
  StreamSubscription? _roleSub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  void _listen() {
    final id = widget.conversationId;
    final me = SupaFlow.client.auth.currentUser?.id ?? '';
    if (id.isEmpty || me.isEmpty) return;
    try {
      _convSub = SupaFlow.client
          .from('conversations')
          .stream(primaryKey: ['id'])
          .eq('id', id)
          .listen((rows) {
        final on = rows.isNotEmpty && rows.first[widget.column] == true;
        if (mounted && on != _adminsOnly) setState(() => _adminsOnly = on);
      }, onError: (_) {});
      _roleSub = SupaFlow.client
          .from('conversation_participants')
          .stream(primaryKey: ['conversation_id', 'user_id'])
          .eq('conversation_id', id)
          .listen((rows) {
        final mine = rows.where((r) => '${r['user_id']}' == me);
        final admin = mine.isNotEmpty && mine.first['role'] == 'admin';
        if (mounted && admin != _iAmAdmin) setState(() => _iAmAdmin = admin);
      }, onError: (_) {});
    } catch (_) {}
  }

  @override
  void dispose() {
    _convSub?.cancel();
    _roleSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_adminsOnly || _iAmAdmin) return widget.child;
    if (widget.fade) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Only admins can add members to this group'))),
        child: AbsorbPointer(
          child: Opacity(opacity: 0.4, child: widget.child),
        ),
      );
    }
    final theme = FlutterFlowTheme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.lock_outline_rounded,
              size: 18, color: theme.secondaryText),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Only admins can send messages',
              textAlign: TextAlign.center,
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: theme.secondaryText),
            ),
          ),
        ],
      ),
    );
  }
}
