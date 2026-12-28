import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '/flutter_flow/flutter_flow_theme.dart';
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
