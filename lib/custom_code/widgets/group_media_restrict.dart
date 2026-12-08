// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:google_fonts/google_fonts.dart';
import 'app_palette.dart';
import 'chat_extras.dart';
import 'disappearing_messages_sheet.dart';
import 'private_screen_guard.dart';

/// "Restrict images" for groups: when on, members cannot save group media
/// and screenshots are blocked while the group is open.
class GroupMediaRestrict {
  GroupMediaRestrict._();
  static final ValueNotifier<Map<String, bool>> values =
      ValueNotifier<Map<String, bool>>({});

  static bool cached(String id) => values.value[id] ?? false;

  static Future<bool> load(String conversationId) async {
    if (conversationId.isEmpty) return false;
    try {
      final r = await SupaFlow.client
          .from('conversations')
          .select('restrict_media')
          .eq('id', conversationId)
          .maybeSingle();
      final on = r?['restrict_media'] == true;
      values.value = {...values.value, conversationId: on};
      return on;
    } catch (_) {
      return cached(conversationId);
    }
  }

  static Future<void> set(String conversationId, bool on) async {
    await SupaFlow.client.rpc('set_group_restrict_media', params: {
      'p_conversation_id': conversationId,
      'p_on': on,
    });
    values.value = {...values.value, conversationId: on};
  }
}

/// Invisible widget: turns screenshot protection on while a restricted
/// group is open.
class GroupRestrictGuard extends StatefulWidget {
  const GroupRestrictGuard({super.key, required this.conversationId});
  final String conversationId;
  @override
  State<GroupRestrictGuard> createState() => _GroupRestrictGuardState();
}

class _GroupRestrictGuardState extends State<GroupRestrictGuard> {
  @override
  void initState() {
    super.initState();
    GroupMediaRestrict.load(widget.conversationId);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, bool>>(
      valueListenable: GroupMediaRestrict.values,
      builder: (_, v, __) =>
          PrivateScreenGuard(enabled: v[widget.conversationId] ?? false),
    );
  }
}

/// The group profile "..." menu.
Future<void> showGroupMoreSheet(BuildContext context,
    {required String conversationId,
    required String groupName,
    required bool isAdmin}) async {
  GroupMediaRestrict.load(conversationId);
  await showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => _GroupMoreSheet(
        conversationId: conversationId,
        groupName: groupName,
        isAdmin: isAdmin,
        host: context),
  );
}

class _GroupMoreSheet extends StatefulWidget {
  const _GroupMoreSheet(
      {required this.conversationId,
      required this.groupName,
      required this.isAdmin,
      required this.host});
  final String conversationId;
  final String groupName;
  final bool isAdmin;
  final BuildContext host;
  @override
  State<_GroupMoreSheet> createState() => _GroupMoreSheetState();
}

class _GroupMoreSheetState extends State<_GroupMoreSheet> {
  static const _purple = Color(0xFF935CCC);
  bool _busy = false;

  Widget _row(
      {required IconData icon,
      required String title,
      required String subtitle,
      Widget? trailing,
      VoidCallback? onTap}) {
    final theme = FlutterFlowTheme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Icon(icon, color: _purple, size: 24),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: theme.primaryText)),
                  const SizedBox(height: 3),
                  Text(subtitle,
                      style: GoogleFonts.plusJakartaSans(
                          fontSize: 12.5, color: theme.secondaryText)),
                ]),
          ),
          if (trailing != null) trailing,
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.conversationId;
    return Container(
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(22, 10, 22, 22),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
                color: AppPalette.black26,
                borderRadius: BorderRadius.circular(2)),
          ),
          _row(
            icon: Icons.timer_outlined,
            title: 'Disappearing messages',
            subtitle: 'Set a timer for new messages',
            trailing: DisappearingLabel(conversationId: id),
            onTap: () async {
              Navigator.of(context).pop();
              await showModalBottomSheet(
                context: widget.host,
                isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => DisappearingMessagesSheet(conversationId: id),
              );
            },
          ),
          _row(
            icon: Icons.ios_share_rounded,
            title: 'Export chat',
            subtitle: 'Save this group chat as a file',
            onTap: () async {
              Navigator.of(context).pop();
              await ChatExtras.exportChat(widget.host, id, widget.groupName);
            },
          ),
          ValueListenableBuilder<Map<String, bool>>(
            valueListenable: GroupMediaRestrict.values,
            builder: (_, v, __) {
              final on = v[id] ?? false;
              return _row(
                icon: Icons.no_photography_outlined,
                title: 'Restrict images',
                subtitle: widget.isAdmin
                    ? 'Members cannot save or screenshot group media'
                    : 'Only group admins can change this',
                trailing: Switch.adaptive(
                  value: on,
                  activeColor: _purple,
                  onChanged: !widget.isAdmin || _busy
                      ? null
                      : (val) async {
                          setState(() => _busy = true);
                          try {
                            await GroupMediaRestrict.set(id, val);
                          } catch (e) {
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                      content: Text(
                                          'Could not change this. Please try again.')));
                            }
                          }
                          if (mounted) setState(() => _busy = false);
                        },
                ),
              );
            },
          ),
        ]),
      ),
    );
  }
}
