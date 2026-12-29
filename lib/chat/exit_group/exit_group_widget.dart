import '/auth/supabase_auth/auth_util.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart' as actions;
import '/index.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'exit_group_model.dart';
export 'exit_group_model.dart';

/// Exit sheet: the group name, then
///  * Exit this group: leaves; the chat stays in the list, and an admin
///    can add the person again.
///  * Exit and delete for me: leaves and removes the chat; an admin can
///    still add the person again.
class ExitGroupWidget extends StatefulWidget {
  const ExitGroupWidget({
    super.key,
    this.groupConversationId,
    this.groupNameParam,
  });

  final String? groupConversationId;
  final String? groupNameParam;

  @override
  State<ExitGroupWidget> createState() => _ExitGroupWidgetState();
}

class _ExitGroupWidgetState extends State<ExitGroupWidget> {
  late ExitGroupModel _model;
  static const _red = Color(0xFFE91414);
  bool _busy = false;

  @override
  void setState(VoidCallback callback) {
    super.setState(callback);
    _model.onUpdate();
  }

  @override
  void initState() {
    super.initState();
    _model = createModel(context, () => ExitGroupModel());
  }

  @override
  void dispose() {
    _model.maybeDispose();
    super.dispose();
  }

  Future<void> _leave({required bool delete}) async {
    if (_busy) return;
    final id = widget.groupConversationId ?? '';
    if (id.isEmpty) return;
    setState(() => _busy = true);
    try {
      if (delete) {
        await actions.deleteSelectedConversations([id], currentUserUid);
      }
      await actions.leaveGroupServerSide(id, currentUserUid);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(actions.serverErrorText(e))));
      }
      return;
    }
    if (!mounted) return;
    context.goNamed(
      HomePageWidget.routeName,
      extra: <String, dynamic>{
        '__transition_info__': TransitionInfo(
          hasTransition: true,
          transitionType: PageTransitionType.rightToLeft,
        ),
      },
    );
  }

  Widget _option(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      splashColor: Colors.transparent,
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      onTap: _busy ? null : onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Icon(icon, color: _red, size: 24),
          const SizedBox(width: 20),
          Expanded(
            child: Text(label,
                style: GoogleFonts.plusJakartaSans(
                    color: _red, fontWeight: FontWeight.w600, fontSize: 14)),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final name = (widget.groupNameParam ?? '').trim();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(20.0),
          topRight: Radius.circular(20.0),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Expanded(
                  child: Text(name.isEmpty ? 'Group' : name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: theme.primaryText)),
                ),
                const SizedBox(width: 12),
                InkWell(
                  onTap: () => Navigator.of(context).pop(),
                  child: Icon(Icons.close,
                      color: theme.secondaryText, size: 24),
                ),
              ]),
              const SizedBox(height: 8),
              _option(Icons.logout_rounded, 'Exit this group',
                  () => _leave(delete: false)),
              Divider(height: 1, thickness: 1, color: theme.alternate),
              _option(Icons.delete_outline_rounded, 'Exit and delete for me',
                  () => _leave(delete: true)),
            ],
          ),
        ),
      ),
    );
  }
}
