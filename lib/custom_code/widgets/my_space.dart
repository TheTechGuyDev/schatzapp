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
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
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

  /// True when the user has set an App Password (checked fresh).
  static Future<bool> passwordSet() async {
    _hasPassword = null;
    return _passwordSet();
  }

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

  /// The My Space chat id (the same one the chat list and Friends open),
  /// so the theme, media and Important always point at the same chat.
  static Future<String?> conversationId() => _conversationId();

  /// The chat with yourself: the existing one, or a new one.
  static Future<String?> _conversationId() async {
    if (_cachedId != null) return _cachedId;
    final me = currentUserUid;
    // 1. Find or create it on the server (SQL 031). This also makes sure
    //    I am a member, which the theme and wallpaper are saved on.
    try {
      final id = await SupaFlow.client.rpc('my_space_conversation');
      if (id != null && '$id'.isNotEmpty) {
        conversationIds.add('$id');
        return _cachedId = '$id';
      }
    } catch (e) {
      debugPrint('my_space_conversation failed: $e');
    }
    // 2. An existing chat with yourself.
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
  /// True when My Space holds anything (a note, photo, voice note...).
  static Future<bool> hasContent(String conversationId) async {
    try {
      final rows = await SupaFlow.client
          .from('messages')
          .select('id')
          .eq('conversation_id', conversationId)
          .limit(1);
      return (rows as List).isNotEmpty;
    } catch (_) {
      return true; // Can't tell: stay safe and ask.
    }
  }

  /// Opens My Space. With an App Password set, it asks for it first,
  /// unless My Space is still empty (never used).
  static Future<void> open(BuildContext context,
      {bool askPassword = true}) async {
    final conversationId = await _conversationId();
    if (!context.mounted) return;
    if (conversationId == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(tr('Could not open My Space. Try again.'))));
      return;
    }
    if (askPassword && await hasContent(conversationId)) {
      if (!context.mounted || !await unlock(context)) return;
    }
    if (!context.mounted) return;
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
      onTap: () => MySpace.open(context),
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

/// The "..." dropdown on the My Space profile: Lock, Clear and Export.
Future<void> showMySpaceMenu(
    BuildContext context, String? conversationId) async {
  final host = context;
  final theme = FlutterFlowTheme.of(host);
  final mq = MediaQuery.of(host);
  // Opens just under the "..." button at the top right.
  final top = mq.padding.top + kToolbarHeight - 4;

  // Locked or not decides "Lock chat" or "Unlock chat".
  final id0 = (conversationId ?? '').isNotEmpty
      ? conversationId!
      : await MySpace._conversationId();
  final locked = id0 != null && await isPrivateLocked(id0);
  if (!host.mounted) return;

  PopupMenuItem<String> item(
          String value, Widget icon, String label, Color color) =>
      PopupMenuItem<String>(
        value: value,
        height: 48,
        child: Row(children: [
          SizedBox(width: 24, child: Center(child: icon)),
          const SizedBox(width: 14),
          Text(label,
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: value == 'clear' ? color : theme.primaryText)),
        ]),
      );

  final choice = await showMenu<String>(
    context: host,
    position: RelativeRect.fromLTRB(mq.size.width - 230, top, 16, 0),
    color: theme.secondaryBackground,
    elevation: 6,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    items: [
      locked
          ? item(
              'unlock',
              const Icon(Icons.lock_open_outlined,
                  color: Color(0xFF935CCC), size: 22),
              tr('Unlock chat'),
              const Color(0xFF935CCC))
          : item(
              'lock',
              const Icon(Icons.lock_outline,
                  color: Color(0xFF935CCC), size: 22),
              tr('Lock chat'),
              const Color(0xFF935CCC)),
      item(
          'clear',
          const FaIcon(
              FaIconData(IconData(/* broom */ 0xf51a,
                  fontFamily: 'FontAwesomeSolid',
                  fontPackage: 'font_awesome_flutter')),
              color: Color(0xFFE05C6E),
              size: 20),
          tr('Clear chat'),
          const Color(0xFFE05C6E)),
      item(
          'export',
          const Icon(Icons.ios_share, color: Color(0xFF935CCC), size: 22),
          tr('Export chat'),
          const Color(0xFF935CCC)),
    ],
  );
  if (choice == null || !host.mounted) return;
  final id = id0;
  if (id == null || !host.mounted) return;
  switch (choice) {
    case 'unlock':
      // Asks for the App Password, then My Space goes back to Chats.
      if (!await MySpace.unlock(host)) return;
      final ok = await setPrivateLock(id, false);
      if (host.mounted) {
        ScaffoldMessenger.of(host).showSnackBar(SnackBar(
            content: Text(ok
                ? tr('My Space is unlocked and back in your chats')
                : tr('Could not unlock this chat'))));
      }
      break;
    case 'lock':
      MySpace._hasPassword = null;
      if (!await MySpace._passwordSet()) {
        if (host.mounted) {
          ScaffoldMessenger.of(host).showSnackBar(SnackBar(
              content:
                  Text(tr('Set an App Password in Settings to lock chats'))));
        }
        return;
      }
      if (!host.mounted || !await MySpace.unlock(host)) return;
      final ok = await setPrivateLock(id, true);
      if (ok) {
        FFAppState().privateUnlockedAt = getCurrentTimestamp;
        await goToPrivateChat();
      } else if (host.mounted) {
        ScaffoldMessenger.of(host).showSnackBar(
            SnackBar(content: Text(tr('Could not lock this chat'))));
      }
      break;
    case 'clear':
      await ChatExtras.clearChat(host, id);
      break;
    case 'export':
      await ChatExtras.exportChat(host, id, MySpace.name);
      break;
  }
}
