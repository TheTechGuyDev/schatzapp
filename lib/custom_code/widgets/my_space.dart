// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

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
      if (id != null && id.isNotEmpty) return _cachedId = id;
    } catch (_) {}
    // 2. Find or create it on the server (SQL 031).
    try {
      final id = await SupaFlow.client.rpc('my_space_conversation');
      if (id != null && '$id'.isNotEmpty) return _cachedId = '$id';
    } catch (e) {
      debugPrint('my_space_conversation failed: $e');
    }
    // 3. The usual chat opener.
    try {
      final id = await findOrCreateConversation(me, me);
      if (id.isNotEmpty) return _cachedId = id;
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
