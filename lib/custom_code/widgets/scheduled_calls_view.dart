// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import 'package:flutter/services.dart';
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import '/custom_code/actions/init_offline_store.dart';
import 'package:intl/intl.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';
import '/auth/supabase_auth/auth_util.dart';

const _kPurple = Color(0xFF935CCC);
const _kPurpleDark = Color(0xFF6E3FA8);
Color get _kInk => AppPalette.c(0xFF111B21);
Color get _kSoft => AppPalette.c(0xFF667781);
Color get _kTint => AppPalette.c(0xFFF3EEF9);

/// Start a scheduled call from anywhere (list or reminder).
Future<void> _startScheduled(
  BuildContext context, {
  required String scheduleId,
  required String conversationId,
  required String callType,
  required String chatName,
  required String chatAvatar,
}) async {
  final me = currentUserUid;
  final result = await startCall(conversationId, me, callType);
  if (result == null) return;
  unawaited(SupaFlow.client.rpc('start_scheduled_call',
      params: {'p_id': scheduleId}).then((_) {}, onError: (_) {}));
  if (!context.mounted) return;
  context.pushNamed('ActiveCallScreen', queryParameters: {
    'callId': result.callId ?? '',
    'conversationId': conversationId,
    'calleeName': chatName,
    'calleeAvatar': chatAvatar,
    'callType': callType,
    'agoraChannelName': result.agoraChannelName ?? '',
    'agoraToken': result.agoraToken ?? '',
    'agoraUid': (result.agoraUid ?? 0).toString(),
  });
}

/// In-app reminder: while the app is open, pops up when a scheduled call in
/// any of my chats is due (push notifications come later).
class ScheduledCallReminder {
  static Timer? _timer;
  static final Set<String> _shown = {};

  static void start() {
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => _check());
    _check();
  }

  static Future<void> _check() async {
    if (currentUserUid.isEmpty) return;
    // Backup sender for scheduled messages that are due.
    unawaited(ChatExtras.flushDue());
    try {
      final rows = await SupaFlow.client.rpc('list_scheduled_calls');
      final now = DateTime.now();
      for (final r in rows as List) {
        final id = '${r['id']}';
        final at = DateTime.tryParse('${r['scheduled_at']}')?.toLocal();
        if (at == null || _shown.contains(id)) continue;
        final diff = at.difference(now);
        if (diff.inSeconds <= 30 && diff.inMinutes > -10) {
          _shown.add(id);
          _show(Map<String, dynamic>.from(r as Map), at);
        }
      }
    } catch (_) {}
  }

  static void _show(Map<String, dynamic> r, DateTime at) {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null) return;
    final type = '${r['call_type'] ?? 'voice'}';
    final title = '${r['title'] ?? ''}'.trim();
    showDialog(
      context: ctx,
      builder: (dctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(children: [
          Icon(type == 'video' ? Icons.videocam_rounded : Icons.call_rounded,
              color: _kPurple),
          const SizedBox(width: 10),
          Expanded(child: Text(tr('Scheduled call'))),
        ]),
        content: Text(
          '${title.isNotEmpty ? '"$title" ' : 'Your ${type == 'video' ? 'video' : 'voice'} call '}'
          'is due now (${DateFormat('h:mm a').format(at)}).',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx), child: Text(tr('Later'))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: _kPurple, foregroundColor: Colors.white),
            onPressed: () {
              Navigator.pop(dctx);
              _startScheduled(ctx,
                  scheduleId: '${r['id']}',
                  conversationId: '${r['conversation_id']}',
                  callType: type,
                  chatName: title.isNotEmpty ? title : 'Scheduled call',
                  chatAvatar: '');
            },
            child: Text(tr('Start call')),
          ),
        ],
      ),
    );
  }
}

class ScheduledCallsView extends StatefulWidget {
  const ScheduledCallsView({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
  });

  final double? width;
  final double? height;
  final String currentUserId;

  @override
  State<ScheduledCallsView> createState() => _ScheduledCallsViewState();
}

class _ScheduledCallsViewState extends State<ScheduledCallsView> {
  bool _loading = true;
  List<Map<String, dynamic>> _items = [];
  // All chats the user is in: {id, name, avatar, isGroup, otherId}
  List<Map<String, dynamic>> _chats = [];
  Timer? _tick;
  RealtimeChannel? _channel;

  // Last lists seen, so the page opens with them at once and then
  // refreshes quietly in the background.
  static final Map<String, List<Map<String, dynamic>>> _memItems = {};
  static final Map<String, List<Map<String, dynamic>>> _memChats = {};
  String get _itemsKey => 'sched_calls_${widget.currentUserId}';
  String get _chatsKey => 'sched_chats_${widget.currentUserId}';

  void _restoreCache() {
    List<Map<String, dynamic>>? saved(String key) {
      final v = OfflineStore.getJson(key);
      if (v is! List) return null;
      return v
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    final items = _memItems[_itemsKey] ?? saved(_itemsKey);
    final chats = _memChats[_chatsKey] ?? saved(_chatsKey);
    if (chats != null && chats.isNotEmpty) _chats = chats;
    if (items != null) {
      _items = items;
      _loading = false;
    }
  }

  @override
  void initState() {
    super.initState();
    _restoreCache();
    _load();
    // Countdowns ("in 12 min") stay live.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    // Live: new, cancelled or started calls appear at once.
    try {
      _channel = SupaFlow.client
          .channel('scheduled_calls_${widget.currentUserId}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'scheduled_calls',
            callback: (_) => _loadCalls(),
          )
          .subscribe();
    } catch (_) {}
  }

  @override
  void dispose() {
    _tick?.cancel();
    if (_channel != null) SupaFlow.client.removeChannel(_channel!);
    super.dispose();
  }

  void _toast(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _loadChats() async {
    final me = widget.currentUserId;
    final mine = await SupaFlow.client
        .from('conversation_participants')
        .select('conversation_id')
        .eq('user_id', me);
    final ids = (mine as List)
        .map((r) => r['conversation_id'] as String)
        .toSet()
        .toList();
    if (ids.isEmpty) {
      _chats = [];
      return;
    }
    final convos = await SupaFlow.client
        .from('conversations')
        .select('id, type, name, avatar_url')
        .inFilter('id', ids)
        .filter('deleted_at', 'is', null);
    final others = await SupaFlow.client
        .from('conversation_participants')
        .select('conversation_id, user_id')
        .inFilter('conversation_id', ids)
        .neq('user_id', me);
    final otherByConvo = <String, String>{};
    for (final r in others as List) {
      otherByConvo.putIfAbsent(
          r['conversation_id'] as String, () => r['user_id'] as String);
    }
    final otherIds = otherByConvo.values.toSet().toList();
    final profMap = <String, Map<String, dynamic>>{};
    final savedMap = <String, String>{};
    if (otherIds.isNotEmpty) {
      final profs = await SupaFlow.client
          .from('profiles')
          .select('id, full_name, username, avatar_url')
          .inFilter('id', otherIds);
      for (final p in profs as List) {
        profMap[p['id'] as String] = Map<String, dynamic>.from(p);
      }
      final saved = await SupaFlow.client
          .from('contacts')
          .select('contact_user_id, saved_name')
          .eq('owner_id', me)
          .inFilter('contact_user_id', otherIds);
      for (final c in saved as List) {
        final n = (c['saved_name'] ?? '').toString().trim();
        if (n.isNotEmpty) savedMap[c['contact_user_id'] as String] = n;
      }
    }
    await BusinessBadges.load(profMap.keys);
    final out = <Map<String, dynamic>>[];
    for (final c in convos as List) {
      final id = c['id'] as String;
      final isGroup = (c['type'] ?? '') == 'group';
      String name;
      String avatar = (c['avatar_url'] ?? '').toString();
      final otherId = otherByConvo[id];
      if (isGroup) {
        name = (c['name'] ?? 'Group').toString();
      } else {
        final p = otherId == null ? null : profMap[otherId];
        final saved = otherId == null ? null : savedMap[otherId];
        final username = (p?['username'] ?? '').toString();
        final full = (p?['full_name'] ?? '').toString();
        final biz = BusinessBadges.name(otherId);
        name = (saved != null && saved.isNotEmpty)
            ? saved
            : biz ?? (username.isNotEmpty
                ? username
                : (full.isNotEmpty ? full : 'Chat'));
        avatar = (p?['avatar_url'] ?? '').toString();
      }
      out.add({
        'id': id,
        'name': name,
        'avatar': avatar,
        'isGroup': isGroup,
        'otherId': otherId,
      });
    }
    out.sort((a, b) => (a['name'] as String)
        .toLowerCase()
        .compareTo((b['name'] as String).toLowerCase()));
    _chats = out;
    _memChats[_chatsKey] = out;
    if (OfflineStore.ready) unawaited(OfflineStore.putJson(_chatsKey, out));
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    // Calls and chat names load side by side, not one after the other.
    await Future.wait([
      _loadChats()
          .timeout(const Duration(seconds: 15))
          .catchError((_) {}),
      _loadCalls(),
    ]);
  }

  Future<void> _loadCalls() async {
    try {
      final rows = await SupaFlow.client.rpc('list_scheduled_calls');
      if (!mounted) return;
      setState(() {
        _items = (rows as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _loading = false;
      });
      _memItems[_itemsKey] = _items;
      if (OfflineStore.ready) unawaited(OfflineStore.putJson(_itemsKey, _items));
    } catch (e) {
      if (!mounted) return;
      final hadCache = !_loading;
      setState(() => _loading = false);
      if (!hadCache) _toast(serverErrorText(e));
    }
  }

  Map<String, dynamic>? _chat(String id) {
    for (final c in _chats) {
      if (c['id'] == id) return c;
    }
    return null;
  }

  Future<void> _cancel(Map<String, dynamic> item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(tr('Cancel this call?')),
        content: Text(tr('Everyone in the chat will stop seeing it.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Keep'))),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Cancel call'),
                  style: TextStyle(color: Color(0xFFDF1609)))),
        ],
      ),
    );
    if (ok != true) return;
    final before = List<Map<String, dynamic>>.from(_items);
    setState(() => _items.removeWhere((e) => e['id'] == item['id']));
    try {
      await SupaFlow.client
          .rpc('cancel_scheduled_call', params: {'p_id': item['id']});
    } catch (e) {
      if (mounted) setState(() => _items = before);
      _toast(serverErrorText(e));
    }
  }

  Future<void> _start(Map<String, dynamic> item) async {
    final chat = _chat('${item['conversation_id']}');
    await _startScheduled(
      context,
      scheduleId: '${item['id']}',
      conversationId: '${item['conversation_id']}',
      callType: '${item['call_type'] ?? 'voice'}',
      chatName: '${chat?['name'] ?? ''}',
      chatAvatar: '${chat?['avatar'] ?? ''}',
    );
  }

  // ------------------------------------------------------------ helpers

  String _countdown(DateTime at) {
    final d = at.difference(DateTime.now());
    if (d.inMinutes <= 0 && d.inMinutes > -60) return 'Now';
    if (d.isNegative) return 'Missed';
    if (d.inMinutes < 60) return 'in ${d.inMinutes} min';
    if (d.inHours < 24) {
      final m = d.inMinutes % 60;
      return 'in ${d.inHours} h${m > 0 ? ' $m min' : ''}';
    }
    return 'in ${d.inDays} day${d.inDays == 1 ? '' : 's'}';
  }

  String _dayLabel(DateTime at) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(at.year, at.month, at.day);
    final diff = day.difference(today).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Tomorrow';
    if (diff < 7) return DateFormat('EEEE').format(at);
    return DateFormat('EEE d MMM yyyy').format(at);
  }

  Widget _avatar(String url, bool isGroup, {double size = 28}) {
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: AppPalette.c(0xFFEFEBF2),
      backgroundImage: isNoPhotoUrl(url) ? null : cachedNetworkImageProvider(url),
      child: isNoPhotoUrl(url)
          ? Icon(isGroup ? Icons.groups_outlined : Icons.person_outline,
              color: _kPurple, size: size * 0.55)
          : null,
    );
  }

  // --------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Container(
      width: widget.width,
      height: widget.height,
      color: AppPalette.c(0xFFF8F6FB),
      child: Column(
        children: [
          _header(),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: _kPurple))
                : RefreshIndicator(
                    color: _kPurple,
                    onRefresh: _load,
                    child: _items.isEmpty ? _empty() : _list(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _header() {
    // Material (not a coloured Container) so the Ink button paints on top.
    return Material(
      color: AppPalette.surface,
      child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton(
                icon: Icon(Icons.arrow_back_rounded,
                    color: _kInk, size: 28),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              Expanded(
                child: Text(tr('Scheduled calls'),
                    style: GoogleFonts.plusJakartaSans(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: _kInk)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: InkWell(
              onTap: _openSheet,
              borderRadius: BorderRadius.circular(22),
              child: Ink(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [_kPurple, _kPurpleDark],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.18),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Icon(Icons.event_available_rounded,
                          color: Colors.white, size: 26),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr('Schedule a call'),
                              style: GoogleFonts.plusJakartaSans(
                                  color: Colors.white,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(tr('Pick a chat, a day and a time'),
                              style: GoogleFonts.plusJakartaSans(
                                  color: Colors.white.withOpacity(0.85),
                                  fontSize: 13)),
                        ],
                      ),
                    ),
                    const Icon(Icons.add_circle_rounded,
                        color: Colors.white, size: 30),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _empty() {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        const SizedBox(height: 70),
        Center(
          child: Container(
            width: 96,
            height: 96,
            decoration:
                BoxDecoration(color: _kTint, shape: BoxShape.circle),
            child: const Icon(Icons.calendar_month_rounded,
                color: _kPurple, size: 46),
          ),
        ),
        const SizedBox(height: 18),
        Center(
          child: Text(tr('No upcoming calls'),
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 18, fontWeight: FontWeight.w700, color: _kInk)),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 40),
          child: Text(
            'Calls you or your chats schedule show up here, and you get a reminder when it\'s time.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _kSoft, fontSize: 14, height: 1.4),
          ),
        ),
      ],
    );
  }

  Widget _list() {
    final children = <Widget>[];
    String? lastDay;
    for (final item in _items) {
      final at = DateTime.tryParse('${item['scheduled_at']}')?.toLocal();
      if (at == null) continue;
      final day = _dayLabel(at);
      if (day != lastDay) {
        lastDay = day;
        children.add(Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          child: Text(day.toUpperCase(),
              style: TextStyle(
                  color: _kSoft,
                  fontSize: 12.5,
                  letterSpacing: 0.8,
                  fontWeight: FontWeight.w700)),
        ));
      }
      children.add(_card(item, at));
    }
    children.add(const SizedBox(height: 24));
    return ListView(
        physics: const AlwaysScrollableScrollPhysics(), children: children);
  }

  Widget _card(Map<String, dynamic> item, DateTime at) {
    final chat = _chat('${item['conversation_id']}');
    final isGroup = chat?['isGroup'] == true;
    final chatName = '${chat?['name'] ?? 'Chat'}';
    final type = '${item['call_type'] ?? 'voice'}';
    final title = '${item['title'] ?? ''}'.trim();
    final mine = '${item['creator_id']}' == widget.currentUserId;
    final creator = '${item['creator_name'] ?? ''}';
    final mins = at.difference(DateTime.now()).inMinutes;
    final dueSoon = mins <= 10 && mins > -60;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
            color: dueSoon ? _kPurple : AppPalette.c(0xFFECE7F3),
            width: dueSoon ? 1.6 : 1),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 12,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 58,
                padding: const EdgeInsets.symmetric(vertical: 8),
                decoration: BoxDecoration(
                  color: _kTint,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(
                  children: [
                    Text(DateFormat('MMM').format(at).toUpperCase(),
                        style: const TextStyle(
                            color: _kPurple,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700)),
                    Text(DateFormat('d').format(at),
                        style: GoogleFonts.plusJakartaSans(
                            color: _kInk,
                            fontSize: 22,
                            fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title.isNotEmpty
                          ? title
                          : '${type == 'video' ? 'Video' : 'Voice'} call',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                          color: _kInk,
                          fontSize: 16,
                          fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        _avatar('${chat?['avatar'] ?? ''}', isGroup, size: 22),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(chatName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: _kSoft, fontSize: 13.5)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                            type == 'video'
                                ? Icons.videocam_rounded
                                : Icons.call_rounded,
                            size: 16,
                            color: _kPurple),
                        const SizedBox(width: 4),
                        Text(DateFormat('h:mm a').format(at),
                            style: TextStyle(
                                color: _kInk,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600)),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: dueSoon
                                ? AppPalette.c(0xFFE8F8EE)
                                : AppPalette.c(0xFFF2F2F5),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(_countdown(at),
                              style: TextStyle(
                                  color: dueSoon
                                      ? const Color(0xFF1E9E52)
                                      : _kSoft,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                    if (!mine && creator.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('Scheduled by $creator',
                          style:
                              TextStyle(color: _kSoft, fontSize: 12.5)),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              if (mine)
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: OutlinedButton(
                      onPressed: () => _cancel(item),
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(color: AppPalette.c(0xFFE3DCEC)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30)),
                      ),
                      child: Text(tr('Cancel'),
                          style: TextStyle(
                              color: Color(0xFFDF1609),
                              fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              if (mine) const SizedBox(width: 10),
              Expanded(
                flex: mine ? 1 : 2,
                child: SizedBox(
                  height: 44,
                  child: ElevatedButton.icon(
                    onPressed: () => _start(item),
                    icon: Icon(
                        type == 'video'
                            ? Icons.videocam_rounded
                            : Icons.call_rounded,
                        size: 18),
                    label: Text(dueSoon ? 'Start now' : 'Start early',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: dueSoon ? _kPurple : _kTint,
                      foregroundColor: dueSoon ? Colors.white : _kPurple,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------ schedule sheet

  Future<void> _openSheet() async {
    if (_chats.isEmpty) {
      try {
        await _loadChats().timeout(const Duration(seconds: 15));
      } catch (_) {}
    }
    if (!mounted) return;
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ScheduleSheet(chats: _chats, avatar: _avatar),
    );
    if (created == true) {
      _toast('Call scheduled. Everyone in the chat can see it.');
      _loadCalls();
    }
  }
}

class _ScheduleSheet extends StatefulWidget {
  const _ScheduleSheet({required this.chats, required this.avatar});
  final List<Map<String, dynamic>> chats;
  final Widget Function(String url, bool isGroup, {double size}) avatar;

  @override
  State<_ScheduleSheet> createState() => _ScheduleSheetState();
}

class _ScheduleSheetState extends State<_ScheduleSheet> {
  final _title = TextEditingController();
  final _search = TextEditingController();
  String? _chatId;
  String _type = 'voice';
  late DateTime _date;
  late TimeOfDay _time;
  int _dayChoice = 0; // 0 today, 1 tomorrow, 2 picked
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final soon = DateTime.now().add(const Duration(minutes: 30));
    final rounded = DateTime(
        soon.year, soon.month, soon.day, soon.hour, (soon.minute ~/ 15) * 15);
    _date = DateTime(rounded.year, rounded.month, rounded.day);
    _time = TimeOfDay(hour: rounded.hour, minute: rounded.minute);
    _dayChoice = _isToday(_date) ? 0 : 1;
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _title.dispose();
    _search.dispose();
    super.dispose();
  }

  bool _isToday(DateTime d) {
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  DateTime get _when =>
      DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (d != null) {
      setState(() {
        _date = d;
        _dayChoice = _isToday(d)
            ? 0
            : (d.difference(DateTime(now.year, now.month, now.day)).inDays == 1
                ? 1
                : 2);
      });
    }
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t != null) setState(() => _time = t);
  }

  Future<void> _save() async {
    if (_chatId == null) {
      setState(() => _error = 'Choose who to call');
      return;
    }
    if (_when.isBefore(DateTime.now())) {
      setState(() => _error = 'Pick a time in the future');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await SupaFlow.client.rpc('schedule_call', params: {
        'p_conversation_id': _chatId,
        'p_title': _title.text.trim(),
        'p_call_type': _type,
        'p_scheduled_at': _when.toUtc().toIso8601String(),
        'p_label': DateFormat('EEE d MMM, h:mm a').format(_when),
      }).timeout(const Duration(seconds: 15));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = serverErrorText(e);
      });
    }
  }

  Widget _chip(String label, bool on, VoidCallback onTap, {IconData? icon}) =>
      Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(30),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? _kPurple : AppPalette.surface,
              borderRadius: BorderRadius.circular(30),
              border:
                  Border.all(color: on ? _kPurple : AppPalette.c(0xFFE3DCEC)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 18, color: on ? Colors.white : _kPurple),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(label,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: on ? Colors.white : _kInk,
                          fontWeight: FontWeight.w600,
                          fontSize: 14)),
                ),
              ],
            ),
          ),
        ),
      );

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 18, bottom: 8),
        child: Text(t,
            style: TextStyle(
                color: _kInk, fontSize: 15, fontWeight: FontWeight.w700)),
      );

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final chats = widget.chats
        .where((c) => q.isEmpty || '${c['name']}'.toLowerCase().contains(q))
        .toList();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);

    return Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.92),
      padding: EdgeInsets.fromLTRB(
          20, 10, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      decoration: BoxDecoration(
        color: AppPalette.c(0xFFF8F6FB),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: AppPalette.handle,
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 14),
            Text(tr('Schedule a call'),
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 21, fontWeight: FontWeight.w800, color: _kInk)),
            _label('Who to call'),
            TextField(
  inputFormatters: [LengthLimitingTextInputFormatter(13)],
  textCapitalization: TextCapitalization.sentences,
              controller: _search,
              decoration: InputDecoration(
                hintText: tr('Search chats'),
                prefixIcon: Icon(Icons.search, color: _kSoft),
                filled: true,
                fillColor: AppPalette.surface,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                    borderSide: BorderSide(color: AppPalette.c(0xFFE3DCEC))),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                    borderSide: BorderSide(color: AppPalette.c(0xFFE3DCEC))),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              constraints: const BoxConstraints(maxHeight: 210),
              decoration: BoxDecoration(
                color: AppPalette.surface,
                borderRadius: BorderRadius.circular(18),
              ),
              child: chats.isEmpty
                  ? Padding(
                      padding: EdgeInsets.all(18),
                      child: Text(tr('No chats found'),
                          style: TextStyle(color: _kSoft)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: chats.length,
                      itemBuilder: (_, i) {
                        final c = chats[i];
                        final on = c['id'] == _chatId;
                        return ListTile(
                          dense: true,
                          onTap: () => setState(() {
                            _chatId = c['id'] as String;
                            _error = null;
                          }),
                          leading: widget.avatar(
                              '${c['avatar'] ?? ''}', c['isGroup'] == true,
                              size: 36),
                          title: Text('${c['name']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 15,
                                  color: _kInk,
                                  fontWeight:
                                      on ? FontWeight.w700 : FontWeight.w500)),
                          subtitle: c['isGroup'] == true
                              ? Text(tr('Group'),
                                  style: TextStyle(color: _kSoft))
                              : null,
                          trailing: Icon(
                            on
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked,
                            color: on ? _kPurple : const Color(0xFFC9C2D3),
                          ),
                        );
                      },
                    ),
            ),
            _label('Call type'),
            Row(children: [
              _chip('Voice', _type == 'voice',
                  () => setState(() => _type = 'voice'),
                  icon: Icons.call_rounded),
              const SizedBox(width: 10),
              _chip('Video', _type == 'video',
                  () => setState(() => _type = 'video'),
                  icon: Icons.videocam_rounded),
            ]),
            _label('Day'),
            Row(children: [
              _chip('Today', _dayChoice == 0, () {
                setState(() {
                  _dayChoice = 0;
                  _date = DateTime(now.year, now.month, now.day);
                });
              }),
              const SizedBox(width: 8),
              _chip('Tomorrow', _dayChoice == 1, () {
                setState(() {
                  _dayChoice = 1;
                  _date = tomorrow;
                });
              }),
              const SizedBox(width: 8),
              _chip(
                  _dayChoice == 2
                      ? DateFormat('d MMM').format(_date)
                      : 'Pick date',
                  _dayChoice == 2,
                  _pickDate,
                  icon: Icons.calendar_today_rounded),
            ]),
            _label('Time'),
            InkWell(
              onTap: _pickTime,
              borderRadius: BorderRadius.circular(30),
              child: Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: AppPalette.surface,
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: AppPalette.c(0xFFE3DCEC)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.schedule_rounded, color: _kPurple),
                    const SizedBox(width: 10),
                    Text(_time.format(context),
                        style: TextStyle(
                            color: _kInk,
                            fontSize: 16,
                            fontWeight: FontWeight.w600)),
                    const Spacer(),
                    Text(tr('Change'),
                        style: TextStyle(
                            color: _kPurple, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
            _label('Title (optional)'),
            TextField(
  textCapitalization: TextCapitalization.sentences,
              controller: _title,
              maxLength: 20,
              decoration: InputDecoration(
                hintText: tr('e.g. Weekly catch-up'),
                counterText: '',
                filled: true,
                fillColor: AppPalette.surface,
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                    borderSide: BorderSide(color: AppPalette.c(0xFFE3DCEC))),
                enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(30),
                    borderSide: BorderSide(color: AppPalette.c(0xFFE3DCEC))),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!,
                    style: const TextStyle(
                        color: Color(0xFFDF1609), fontSize: 13.5)),
              ),
            const SizedBox(height: 18),
            Text(
              '${DateFormat('EEEE d MMMM').format(_when)} at ${_time.format(context)}',
              style: TextStyle(color: _kSoft, fontSize: 13.5),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 54,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _kPurple,
                  disabledBackgroundColor: _kPurple.withOpacity(0.5),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30)),
                ),
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white))
                    : Text(tr('Schedule call'),
                        style: TextStyle(
                            fontSize: 16.5, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
