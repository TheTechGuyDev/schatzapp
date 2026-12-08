// Automatic FlutterFlow imports
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'package:google_fonts/google_fonts.dart';
import 'app_palette.dart';

/// Wallet notifications: messages from SchatzApp admins to everyone
/// (general news, new wallet features) or to one person (a personal admin
/// message, a reminder that Support has replied).
class WalletNotifications {
  WalletNotifications._();
  static final ValueNotifier<int> unread = ValueNotifier<int>(0);

  static Future<List<Map<String, dynamic>>> load() async {
    final rows = await SupaFlow.client
        .from('wallet_notifications')
        .select('id, kind, title, body, created_at, user_id')
        .order('created_at', ascending: false)
        .limit(100);
    return List<Map<String, dynamic>>.from(rows);
  }

  static Future<Set<String>> readIds() async {
    final me = SupaFlow.client.auth.currentUser?.id;
    if (me == null) return {};
    final rows = await SupaFlow.client
        .from('wallet_notification_reads')
        .select('notification_id')
        .eq('user_id', me);
    return {for (final r in rows) '${r['notification_id']}'};
  }

  static Future<void> refreshUnread() async {
    try {
      final n = await SupaFlow.client.rpc('wallet_notifications_unread');
      unread.value = (n as num?)?.toInt() ?? 0;
    } catch (_) {}
  }

  static Future<void> markAllRead() async {
    try {
      await SupaFlow.client.rpc('wallet_notifications_mark_read');
      unread.value = 0;
    } catch (_) {}
  }
}

/// Bell with an unread badge. Opens the wallet notifications page.
class WalletNotificationBell extends StatefulWidget {
  const WalletNotificationBell({super.key, this.color, this.size = 24});
  final Color? color;
  final double size;
  @override
  State<WalletNotificationBell> createState() => _WalletNotificationBellState();
}

class _WalletNotificationBellState extends State<WalletNotificationBell> {
  Timer? _t;
  @override
  void initState() {
    super.initState();
    WalletNotifications.refreshUnread();
    _t = Timer.periodic(const Duration(seconds: 30),
        (_) => WalletNotifications.refreshUnread());
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      customBorder: const CircleBorder(),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => const WalletNotificationsPage())),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: ValueListenableBuilder<int>(
          valueListenable: WalletNotifications.unread,
          builder: (_, n, __) => Stack(
            clipBehavior: Clip.none,
            children: [
              Icon(Icons.notifications_none_rounded,
                  size: widget.size,
                  color: widget.color ?? FlutterFlowTheme.of(context).primaryText),
              if (n > 0)
                Positioned(
                  top: -4,
                  right: -6,
                  child: Container(
                    constraints:
                        const BoxConstraints(minWidth: 18, minHeight: 18),
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF935CCC),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: AppPalette.surface, width: 2),
                    ),
                    alignment: Alignment.center,
                    child: Text(n > 99 ? '99+' : '$n',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class WalletNotificationsPage extends StatefulWidget {
  const WalletNotificationsPage({super.key});
  @override
  State<WalletNotificationsPage> createState() =>
      _WalletNotificationsPageState();
}

class _WalletNotificationsPageState extends State<WalletNotificationsPage> {
  static const _purple = Color(0xFF935CCC);
  List<Map<String, dynamic>> _items = [];
  Set<String> _read = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final items = await WalletNotifications.load();
      final read = await WalletNotifications.readIds();
      if (!mounted) return;
      setState(() {
        _items = items;
        _read = read;
        _loading = false;
      });
      // Opening the page marks everything as read (dots stay this visit).
      WalletNotifications.markAllRead();
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  (IconData, String) _kind(String k) {
    switch (k) {
      case 'feature':
        return (Icons.auto_awesome_rounded, 'New feature');
      case 'personal':
        return (Icons.mark_email_unread_outlined, 'Message from SchatzApp');
      case 'support':
        return (Icons.support_agent_rounded, 'Support');
      default:
        return (Icons.campaign_outlined, 'SchatzApp');
    }
  }

  String _when(String raw) {
    final d = DateTime.tryParse(raw)?.toLocal();
    if (d == null) return '';
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return DateFormat('d MMM yyyy').format(d);
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Scaffold(
      backgroundColor: theme.secondaryBackground,
      appBar: AppBar(
        backgroundColor: theme.secondaryBackground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: theme.primaryText),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text('Wallet notifications',
            style: GoogleFonts.plusJakartaSans(
                color: theme.primaryText,
                fontSize: 20,
                fontWeight: FontWeight.w700)),
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: _purple))
          : _items.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.notifications_none_rounded,
                          size: 56, color: theme.secondaryText),
                      const SizedBox(height: 12),
                      Text('No notifications yet',
                          style: GoogleFonts.plusJakartaSans(
                              color: theme.primaryText,
                              fontSize: 16,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Text(
                          'News, new wallet features and messages from SchatzApp will show here.',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.plusJakartaSans(
                              color: theme.secondaryText, fontSize: 13)),
                    ]),
                  ),
                )
              : RefreshIndicator(
                  color: _purple,
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    itemCount: _items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) {
                      final n = _items[i];
                      final (icon, label) = _kind('${n['kind'] ?? ''}');
                      final unread = !_read.contains('${n['id']}');
                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: unread
                              ? _purple.withOpacity(0.08)
                              : AppPalette.surface,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: theme.alternate),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            CircleAvatar(
                              radius: 20,
                              backgroundColor: _purple.withOpacity(0.15),
                              child: Icon(icon, color: _purple, size: 20),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Expanded(
                                      child: Text(label,
                                          style: GoogleFonts.plusJakartaSans(
                                              color: _purple,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600)),
                                    ),
                                    Text(_when('${n['created_at'] ?? ''}'),
                                        style: GoogleFonts.plusJakartaSans(
                                            color: theme.secondaryText,
                                            fontSize: 11.5)),
                                    if (unread) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                          width: 8,
                                          height: 8,
                                          decoration: const BoxDecoration(
                                              color: _purple,
                                              shape: BoxShape.circle)),
                                    ],
                                  ]),
                                  const SizedBox(height: 4),
                                  Text('${n['title'] ?? ''}',
                                      style: GoogleFonts.plusJakartaSans(
                                          color: theme.primaryText,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700)),
                                  if ('${n['body'] ?? ''}'.trim().isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text('${n['body']}',
                                        style: GoogleFonts.plusJakartaSans(
                                            color: theme.secondaryText,
                                            fontSize: 13.5,
                                            height: 1.4)),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
    );
  }
}
