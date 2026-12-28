import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '/auth/supabase_auth/auth_util.dart';
import '/backend/supabase/supabase.dart';
import '/chat/exit_group/exit_group_widget.dart';
import '/flutter_flow/flutter_flow_theme.dart';

/// Bottom card of the group profile: Delete group (admins, above Exit)
/// and Exit group.
class GroupLeaveCard extends StatefulWidget {
  const GroupLeaveCard({
    super.key,
    required this.conversationId,
    required this.groupName,
  });

  final String conversationId;
  final String groupName;

  @override
  State<GroupLeaveCard> createState() => _GroupLeaveCardState();
}

class _GroupLeaveCardState extends State<GroupLeaveCard> {
  static const _red = Color(0xFFD90B0B);
  bool _isAdmin = false;

  @override
  void initState() {
    super.initState();
    _loadRole();
  }

  Future<void> _loadRole() async {
    try {
      final r = await SupaFlow.client
          .from('conversation_participants')
          .select('role')
          .eq('conversation_id', widget.conversationId)
          .eq('user_id', currentUserUid)
          .maybeSingle();
      if (mounted) setState(() => _isAdmin = r?['role'] == 'admin');
    } catch (_) {}
  }

  Widget _row(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Icon(icon, color: _red, size: 24),
          const SizedBox(width: 15),
          Text(label,
              style: GoogleFonts.plusJakartaSans(
                  color: _red, fontWeight: FontWeight.w600, fontSize: 14)),
        ]),
      ),
    );
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Delete Group'),
            content: const Text(
                'This will permanently delete this group and all its messages for everyone. This cannot be undone.'),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(d, false),
                  child: const Text('Cancel')),
              TextButton(
                  onPressed: () => Navigator.pop(d, true),
                  child: const Text('Delete')),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    try {
      await ConversationsTable().delete(
        matchingRows: (rows) => rows.eqOrNull('id', widget.conversationId),
      );
      if (mounted) context.goNamed('HomePage');
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Could not delete the group. Please try again.')));
      }
    }
  }

  Future<void> _exit() async {
    await showModalBottomSheet(
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      enableDrag: false,
      context: context,
      builder: (c) => Padding(
        padding: MediaQuery.viewInsetsOf(c),
        child: ExitGroupWidget(
          groupConversationId: widget.conversationId,
          groupNameParam: widget.groupName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (_isAdmin) ...[
        _row(Icons.delete_outline_sharp, 'Delete Group', _delete),
        Divider(height: 32, thickness: 1, color: theme.alternate),
      ],
      _row(Icons.logout, 'Exit Group', _exit),
    ]);
  }
}
