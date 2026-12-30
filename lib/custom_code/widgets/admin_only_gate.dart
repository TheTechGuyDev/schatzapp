import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '/backend/supabase/supabase.dart';
import '/custom_code/actions/go_to_connected_call_screen.dart';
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
    this.fadeMessage = 'Only admins can add members to this group',
  });

  final String conversationId;
  final Widget child;

  /// Which setting to watch: only_admins_send or only_admins_add.
  final String column;

  /// true: fade the child and block taps (Add Members, Invite, QR)
  /// instead of showing the "Only admins can send" notice.
  final bool fade;

  /// What a tap on the faded child says.
  final String fadeMessage;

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
        onTap: () => ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(widget.fadeMessage))),
        child: AbsorbPointer(
          child: Opacity(opacity: 0.4, child: widget.child),
        ),
      );
    }
    final theme = FlutterFlowTheme.of(context);
    final notice = Padding(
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
    // A call is going on in this locked group: members can still join it.
    return Column(mainAxisSize: MainAxisSize.min, children: [
      GroupCallJoinBubble(conversationId: widget.conversationId),
      notice,
    ]);
  }
}

/// "Join Call" bubble shown while this group has a call going on.
class GroupCallJoinBubble extends StatefulWidget {
  const GroupCallJoinBubble({super.key, required this.conversationId});
  final String conversationId;

  @override
  State<GroupCallJoinBubble> createState() => _GroupCallJoinBubbleState();
}

class _GroupCallJoinBubbleState extends State<GroupCallJoinBubble> {
  Map<String, dynamic>? _call;
  Timer? _timer;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 10), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await SupaFlow.client.rpc('group_ongoing_call',
          params: {'p_conversation_id': widget.conversationId});
      final m = r is Map ? Map<String, dynamic>.from(r) : null;
      if (mounted) setState(() => _call = m);
    } catch (_) {}
  }

  Future<void> _join() async {
    final c = _call;
    if (c == null || _busy) return;
    setState(() => _busy = true);
    try {
      final r = Map<String, dynamic>.from(await SupaFlow.client.rpc(
          'rejoin_group_call',
          params: {'p_call_id': '${c['call_id']}'}) as Map);
      await goToConnectedCallScreen(
        '${c['call_id']}',
        widget.conversationId,
        '${c['group_name'] ?? 'Group call'}',
        '${c['group_avatar'] ?? ''}',
        '${r['call_type'] ?? 'voice'}',
        '${r['agora_channel_name'] ?? ''}',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('$e'.contains('ended')
                ? 'This call has ended'
                : 'Could not join the call')));
      }
      _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = _call;
    if (c == null) return const SizedBox.shrink();
    final video = '${c['call_type']}' == 'video';
    final n = (c['in_call'] as num?)?.toInt() ?? 1;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: GestureDetector(
        onTap: _join,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF935CCC),
            borderRadius: BorderRadius.circular(30),
            boxShadow: [
              BoxShadow(
                  color: const Color(0xFF935CCC).withOpacity(0.35),
                  blurRadius: 14,
                  offset: const Offset(0, 4)),
            ],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))
                : Icon(video ? Icons.videocam_rounded : Icons.call_rounded,
                    color: Colors.white, size: 18),
            const SizedBox(width: 8),
            Text('Join Call',
                style: GoogleFonts.plusJakartaSans(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800)),
            const SizedBox(width: 8),
            Text('· $n in call',
                style: GoogleFonts.plusJakartaSans(
                    color: Colors.white70,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}
