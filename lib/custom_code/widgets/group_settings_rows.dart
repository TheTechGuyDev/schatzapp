import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import 'app_palette.dart';
import 'disappearing_messages_sheet.dart';

/// One row in the group profile settings card, styled like the rows built
/// in the page (purple icon, bold title, small subtitle, divider below).
class GroupSettingRow extends StatelessWidget {
  const GroupSettingRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
    this.divider = true,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool divider;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return InkWell(
      splashColor: Colors.transparent,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 2),
          child: Row(children: [
            Icon(icon, color: const Color(0xFF935CCC), size: 24),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: theme.primaryText)),
                  const SizedBox(height: 5),
                  Text(subtitle,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 12, color: theme.primaryText)),
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ]),
        ),
        if (divider)
          Divider(
              thickness: 1, indent: 20, endIndent: 20, color: theme.alternate),
      ]),
    );
  }
}

/// Disappearing messages row for private groups (they have no ... menu).
class GroupDisappearingRow extends StatelessWidget {
  const GroupDisappearingRow({super.key, required this.conversationId});
  final String conversationId;

  @override
  Widget build(BuildContext context) {
    return GroupSettingRow(
      icon: Icons.timer_outlined,
      title: 'Disappearing messages',
      subtitle: 'Set a timer for new messages',
      trailing: DisappearingLabel(conversationId: conversationId),
      onTap: () => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => DisappearingMessagesSheet(conversationId: conversationId),
      ),
    );
  }
}

/// Admins: "Permissions" row that opens the group permissions sheet.
class GroupPermissionsRow extends StatelessWidget {
  const GroupPermissionsRow({super.key, required this.conversationId});
  final String conversationId;

  @override
  Widget build(BuildContext context) {
    return GroupSettingRow(
      icon: Icons.admin_panel_settings_outlined,
      title: 'Permissions',
      subtitle: 'Manage group permissions',
      trailing: Icon(Icons.chevron_right_rounded,
          color: FlutterFlowTheme.of(context).secondaryText),
      onTap: () => showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _GroupPermissionsSheet(conversationId: conversationId),
      ),
    );
  }
}

class _GroupPermissionsSheet extends StatefulWidget {
  const _GroupPermissionsSheet({required this.conversationId});
  final String conversationId;
  @override
  State<_GroupPermissionsSheet> createState() => _GroupPermissionsSheetState();
}

class _GroupPermissionsSheetState extends State<_GroupPermissionsSheet> {
  static const _purple = Color(0xFF935CCC);
  bool _send = false; // only admins can send
  bool _add = false; // only admins can add members
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await SupaFlow.client
          .from('conversations')
          .select('only_admins_send, only_admins_add')
          .eq('id', widget.conversationId)
          .maybeSingle();
      _send = c?['only_admins_send'] == true;
      _add = c?['only_admins_add'] == true;
    } catch (_) {}
    if (mounted) setState(() => _loaded = true);
  }

  Future<void> _set(bool send, bool v) async {
    final before = send ? _send : _add;
    setState(() => send ? _send = v : _add = v);
    try {
      if (send) {
        await SupaFlow.client.rpc('set_group_only_admins',
            params: {'p_conversation_id': widget.conversationId, 'p_on': v});
      } else {
        await SupaFlow.client.rpc('set_group_only_admins_add',
            params: {'p_conversation_id': widget.conversationId, 'p_on': v});
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => send ? _send = before : _add = before);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Could not change this. Please try again.')));
    }
  }

  Widget _toggle(IconData icon, String title, String subtitle, bool value,
      ValueChanged<bool> onChanged) {
    final theme = FlutterFlowTheme.of(context);
    return GroupSettingRow(
      icon: icon,
      title: title,
      subtitle: subtitle,
      divider: false,
      trailing: Switch.adaptive(
        value: value,
        onChanged: _loaded ? onChanged : null,
        activeColor: _purple,
        activeTrackColor: _purple,
        inactiveTrackColor: theme.alternate,
        inactiveThumbColor: theme.secondaryBackground,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 22),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
                color: AppPalette.handle,
                borderRadius: BorderRadius.circular(2)),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('Group permissions',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: theme.primaryText)),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('When on, only admins can do these.',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 12.5, color: theme.secondaryText)),
          ),
          const SizedBox(height: 14),
          _toggle(Icons.chat_bubble_outline_rounded, 'Send messages',
              'Only admins can send messages', _send, (v) => _set(true, v)),
          const SizedBox(height: 12),
          _toggle(Icons.person_add_alt_outlined, 'Add a member',
              'Only admins can add members', _add, (v) => _set(false, v)),
        ]),
      ),
    );
  }
}
