// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import '/app_state.dart';
import '/auth/supabase_auth/auth_util.dart';
import '/settings_profile/app_password_gate/app_password_gate_widget.dart';

/// My Space: a private chat with yourself for notes, photos, voice notes
/// and things you want to keep. It has no calls and is never a favourite.
class MySpace {
  static const String name = 'My Space';
  static const String asset = 'assets/images/my_space.png';

  static bool isMe(String? userId) =>
      userId != null && userId.isNotEmpty && userId == currentUserUid;

  static Widget avatar(double radius) => CircleAvatar(
        radius: radius,
        backgroundColor: const Color(0xFFEEE3FA),
        backgroundImage: const AssetImage(asset),
      );

  static bool? _hasPassword;

  static Future<bool> _passwordSet() async {
    if (_hasPassword != null) return _hasPassword!;
    try {
      final row = await SupaFlow.client
          .from('profiles')
          .select('app_password_hash')
          .eq('id', currentUserUid)
          .maybeSingle();
      _hasPassword = ((row?['app_password_hash'] as String?) ?? '').isNotEmpty;
    } catch (_) {
      _hasPassword = false;
    }
    return _hasPassword!;
  }

  /// Asks for the App Password when one is set. True means go ahead.
  static Future<bool> unlock(BuildContext context) async {
    _hasPassword = null; // Always re-check: it may have been set or removed.
    if (!await _passwordSet()) return true;
    if (!context.mounted) return false;
    var ok = false;
    await showModalBottomSheet(
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      enableDrag: false,
      context: context,
      builder: (sheetContext) => KeyboardLift(
        child: AppPasswordGateWidget(
          onVerified: (success) async {
            ok = success == true;
          },
        ),
      ),
    );
    return ok;
  }

  static String? _cachedId;

  /// Ids of my chat(s) with myself, so the chat list can show them as
  /// My Space (the list has no "other person" for them).
  static final Set<String> conversationIds = <String>{};

  static Future<void> loadIds() async {
    try {
      final rows = await SupaFlow.client
          .from('conversations')
          .select('id')
          .eq('user_a_id', currentUserUid)
          .eq('user_b_id', currentUserUid);
      for (final r in rows as List) {
        final id = r['id']?.toString();
        if (id != null && id.isNotEmpty) conversationIds.add(id);
      }
    } catch (_) {}
  }

  /// A chat-list row that is My Space.
  static bool isRow(Map<String, dynamic> row) {
    if (row['type'] == 'group') return false;
    final other = (row['other_user_id'] ?? '').toString();
    if (other.isNotEmpty && other == currentUserUid) return true;
    return conversationIds.contains(row['conversation_id']?.toString());
  }

  /// The chat with yourself: the existing one, or a new one.
  static Future<String?> _conversationId() async {
    if (_cachedId != null) return _cachedId;
    final me = currentUserUid;
    // 1. An existing chat with yourself.
    try {
      final row = await SupaFlow.client
          .from('conversations')
          .select('id')
          .eq('user_a_id', me)
          .eq('user_b_id', me)
          .limit(1)
          .maybeSingle();
      final id = row?['id']?.toString();
      if (id != null && id.isNotEmpty) {
        conversationIds.add(id);
        return _cachedId = id;
      }
    } catch (_) {}
    // 2. Find or create it on the server (SQL 031).
    try {
      final id = await SupaFlow.client.rpc('my_space_conversation');
      if (id != null && '$id'.isNotEmpty) {
        conversationIds.add('$id');
        return _cachedId = '$id';
      }
    } catch (e) {
      debugPrint('my_space_conversation failed: $e');
    }
    // 3. The usual chat opener.
    try {
      final id = await findOrCreateConversation(me, me);
      if (id.isNotEmpty) {
        conversationIds.add(id);
        return _cachedId = id;
      }
    } catch (e) {
      debugPrint('My Space open failed: $e');
    }
    return null;
  }

  /// Opens My Space (asks for the App Password first when set).
  static Future<void> open(BuildContext context,
      {bool askPassword = true}) async {
    if (askPassword && !await unlock(context)) return;
    final conversationId = await _conversationId();
    if (!context.mounted) return;
    if (conversationId == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(tr('Could not open My Space. Try again.'))));
      return;
    }
    context.pushNamed(
      'chatpage',
      queryParameters: {
        'conversationId': serializeParam(conversationId, ParamType.String),
        'otherUserId': serializeParam(currentUserUid, ParamType.String),
        'displayName': serializeParam(name, ParamType.String),
        'displayAvatar': serializeParam('', ParamType.String),
      }.withoutNulls,
    );
  }
}

/// The My Space row shown at the top of the Friends list.
class MySpaceTile extends StatelessWidget {
  const MySpaceTile({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return InkWell(
      onTap: () => MySpace.open(context, askPassword: false),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        child: Row(
          children: [
            MySpace.avatar(24),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(MySpace.name,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          color: theme.primaryText)),
                  const SizedBox(height: 3),
                  Text(tr('Notes, photos and voice notes for yourself'),
                      style:
                          TextStyle(fontSize: 12, color: theme.secondaryText)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "..." menu on the My Space profile: Lock, Clear and Export.
Future<void> showMySpaceMenu(BuildContext context, String? conversationId) async {
  final host = context;
  final id = (conversationId ?? '').isNotEmpty
      ? conversationId!
      : await MySpace._conversationId();
  if (id == null || !host.mounted) return;
  final theme = FlutterFlowTheme.of(host);

  Widget row(IconData icon, String title, String sub, VoidCallback onTap,
          {Color color = const Color(0xFF935CCC)}) =>
      InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          child: Row(children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: AppPalette.c(0xFFEFEBF2), shape: BoxShape.circle),
              child: Icon(icon, color: color, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          color: color == const Color(0xFF935CCC)
                              ? theme.primaryText
                              : color)),
                  const SizedBox(height: 2),
                  Text(sub,
                      style:
                          TextStyle(fontSize: 12, color: theme.secondaryText)),
                ],
              ),
            ),
          ]),
        ),
      );

  await showModalBottomSheet(
    context: host,
    backgroundColor: Colors.transparent,
    builder: (sheet) => Container(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
      decoration: BoxDecoration(
        color: theme.secondaryBackground,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                  color: theme.alternate,
                  borderRadius: BorderRadius.circular(2)),
            ),
            row(Icons.lock_outline, tr('Lock chat'),
                tr('Lock and hide My Space with your App Password'), () async {
              Navigator.pop(sheet);
              MySpace._hasPassword = null;
              if (!await MySpace._passwordSet()) {
                if (host.mounted) {
                  ScaffoldMessenger.of(host).showSnackBar(SnackBar(
                      content: Text(tr(
                          'Set an App Password in Settings to lock chats'))));
                }
                return;
              }
              if (!await MySpace.unlock(host)) return;
              final ok = await setPrivateLock(id, true);
              if (ok) {
                FFAppState().privateUnlockedAt = getCurrentTimestamp;
                await goToPrivateChat();
              } else if (host.mounted) {
                ScaffoldMessenger.of(host).showSnackBar(
                    SnackBar(content: Text(tr('Could not lock this chat'))));
              }
            }),
            row(Icons.cleaning_services_outlined, tr('Clear chat'),
                tr('Delete all messages in My Space'), () async {
              Navigator.pop(sheet);
              await ChatExtras.clearChat(host, id);
            }, color: const Color(0xFFE05C6E)),
            row(Icons.ios_share, tr('Export chat'),
                tr('Save My Space as a text file'), () async {
              Navigator.pop(sheet);
              await ChatExtras.exportChat(host, id, MySpace.name);
            }),
          ],
        ),
      ),
    ),
  );
}
