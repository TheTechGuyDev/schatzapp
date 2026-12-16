// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import '/auth/supabase_auth/auth_util.dart';

/// The bell with a red count of unread notifications (messages sent by the
/// SchatzApp team and other alerts). Updates live and every 30 seconds.
class NotificationBell extends StatefulWidget {
  const NotificationBell({super.key, required this.child});
  final Widget child;

  static final _tick = ValueNotifier<int>(0);

  /// Re-reads the count (e.g. after leaving the notifications page).
  static void refreshAll() => _tick.value++;

  @override
  State<NotificationBell> createState() => _NotificationBellState();
}

class _NotificationBellState extends State<NotificationBell> {
  int _unread = 0;
  Timer? _poll;
  RealtimeChannel? _ch;

  @override
  void initState() {
    super.initState();
    _refresh();
    NotificationBell._tick.addListener(_refresh);
    _poll = Timer.periodic(const Duration(seconds: 30), (_) => _refresh());
    if (currentUserUid.isNotEmpty) {
      _ch = SupaFlow.client
          .channel('bell-$currentUserUid-${identityHashCode(this)}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
                type: PostgresChangeFilterType.eq, column: 'user_id', value: currentUserUid),
            callback: (_) => _refresh(),
          )
          .subscribe();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _ch?.unsubscribe();
    NotificationBell._tick.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    if (currentUserUid.isEmpty) return;
    try {
      final rows = await SupaFlow.client
          .from('notifications')
          .select('id')
          .eq('user_id', currentUserUid)
          .eq('is_read', false)
          .limit(100);
      final n = (rows as List).length;
      if (mounted && n != _unread) setState(() => _unread = n);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Stack(clipBehavior: Clip.none, children: [
      widget.child,
      if (_unread > 0)
        Positioned(
          right: -7,
          top: -6,
          child: IgnorePointer(
            child: Container(
              constraints: const BoxConstraints(minWidth: 18),
              height: 18,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: const Color(0xFFE11D48),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              child: Text(_unread > 99 ? '99+' : '$_unread',
                  style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
            ),
          ),
        ),
    ]);
  }
}
