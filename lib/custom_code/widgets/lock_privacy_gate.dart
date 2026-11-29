// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// Shows [child] (a "Lock chat" option) only when the user has turned on
/// Settings > Lock Chat Privacy. Off by default. [alwaysShow] keeps it
/// visible anyway (e.g. a chat that is already locked, so it can be
/// unlocked).
class LockPrivacyGate extends StatefulWidget {
  const LockPrivacyGate({
    super.key,
    this.width,
    this.height,
    required this.child,
    this.alwaysShow = false,
  });

  final double? width;
  final double? height;
  final Widget child;
  final bool alwaysShow;

  /// Current value of profiles.lock_chat_privacy_enabled for this user.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(false);
  static String? _loadedFor;

  /// Reads the setting (cached offline). Safe to call often.
  static Future<void> refresh() async {
    final uid = SupaFlow.client.auth.currentUser?.id;
    if (uid == null) return;
    try {
      final row = await SupaFlow.client
          .from('profiles')
          .select('lock_chat_privacy_enabled')
          .eq('id', uid)
          .maybeSingle();
      enabled.value = row?['lock_chat_privacy_enabled'] == true;
      _loadedFor = uid;
    } catch (_) {}
  }

  @override
  State<LockPrivacyGate> createState() => _LockPrivacyGateState();
}

class _LockPrivacyGateState extends State<LockPrivacyGate> {
  @override
  void initState() {
    super.initState();
    final uid = SupaFlow.client.auth.currentUser?.id;
    if (LockPrivacyGate._loadedFor != uid) LockPrivacyGate.refresh();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: LockPrivacyGate.enabled,
      builder: (context, on, _) =>
          (on || widget.alwaysShow) ? widget.child : const SizedBox.shrink(),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
