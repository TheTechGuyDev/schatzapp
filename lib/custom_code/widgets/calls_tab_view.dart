// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import 'package:flutter/services.dart';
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

import '/custom_code/actions/index.dart';
import '/app_state.dart';
import 'package:intl/intl.dart';
import 'package:go_router/go_router.dart';

class CallsTabView extends StatefulWidget {
  const CallsTabView({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
  });

  final double? width;
  final double? height;
  final String currentUserId;

  @override
  State<CallsTabView> createState() => _CallsTabViewState();

  /// Loads the Calls list early so the tab opens without a spinner.
  static Future<void> prefetch() => _CallsTabViewState.prefetch();
}

class _CallsTabViewState extends State<CallsTabView> {
  static const Color _purple = Color(0xFF935CCC);
  static const Color _red = Color(0xFFDF1609);

  bool _loading = true;
  bool _showContacts = true; // shown by default when there is no call history
  List<Map<String, dynamic>> _history = [];
  List<Map<String, dynamic>> _contacts = [];
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  String _query = '';
  bool _starting = false;

  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _ink => _dark ? Colors.white : const Color(0xFF1B1230);
  Color get _soft => _dark ? Colors.white70 : const Color(0xFF6B6480);

  /// Signed-in user (right after a fresh install the page can open a
  /// moment before sign-in has finished; then the live session is used).
  String get _me => widget.currentUserId.isNotEmpty
      ? widget.currentUserId
      : (SupaFlow.client.auth.currentUser?.id ?? '');

  Timer? _waitSignIn;

  /// Fresh install: load as soon as sign-in has finished.
  void _loadWhenSignedIn() {
    if (_me.isNotEmpty) return;
    var tries = 0;
    _waitSignIn?.cancel();
    _waitSignIn = Timer.periodic(const Duration(milliseconds: 400), (t) {
      tries++;
      if (_me.isNotEmpty) {
        t.cancel();
        if (mounted) _load();
      } else if (tries > 50) {
        t.cancel();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _loadWhenSignedIn();
    FFAppState().addListener(_onApp);
    _searchFocus.addListener(_onSearchFocus);
    if (_cacheUser != null && _cacheUser == _me) {
      _history = List.of(_cacheHistory ?? []);
      _contacts = List.of(_cacheContacts ?? []);
      _loading = false;
    }
    _load();
  }

  // Tells the Calls page header to hide while the search field is in use.
  void _onSearchFocus() {
    final active = _searchFocus.hasFocus;
    if (mounted) setState(() {});
    if (FFAppState().callsSearchActive == active) return;
    FFAppState().update(() => FFAppState().callsSearchActive = active);
  }

  @override
  void dispose() {
    _waitSignIn?.cancel();
    FFAppState().removeListener(_onApp);
    _searchFocus.removeListener(_onSearchFocus);
    _searchFocus.dispose();
    Future.microtask(() {
      if (FFAppState().callsSearchActive) {
        FFAppState().update(() => FFAppState().callsSearchActive = false);
      }
    });
    _search.dispose();
    super.dispose();
  }

  void _onApp() {
    if (mounted) setState(() {});
  }

  void _toast(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  // Same order the chat list uses: saved name, then username, then full name.
  static String _nameFor(String id, Map<String, String> saved,
      Map<String, Map<String, dynamic>> profiles) {
    final s = saved[id];
    if (s != null && _clean(s).isNotEmpty) return _clean(s);
    // Not saved: an active business shows its business name.
    final biz = BusinessBadges.name(id);
    if (biz != null) return biz;
    final p = profiles[id];
    final u = (p?['username'] ?? '').toString();
    if (u.isNotEmpty) return u;
    final f = (p?['full_name'] ?? '').toString();
    if (f.isNotEmpty) return _clean(f);
    final ph = (p?['phone_number'] ?? '').toString();
    return ph.isNotEmpty ? ph : 'Unknown';
  }

  // Last loaded list (per user), so the Calls tab shows at once next time
  // and refreshes quietly in the background.
  static String? _cacheUser;
  static List<Map<String, dynamic>>? _cacheHistory;
  static List<Map<String, dynamic>>? _cacheContacts;

  /// Loads the Calls tab early (called when the home page opens).
  static Future<void> prefetch() async {
    final me = SupaFlow.client.auth.currentUser?.id ?? '';
    if (me.isEmpty || _cacheUser == me) return;
    try {
      await _fetch(me);
    } catch (_) {}
  }

  static Future<void> _fetch(String me) async {

      // Calls I joined (this also finds link calls and group calls).
      final joinedIds = <String>{};
      try {
        final partRows = await SupaFlow.client
            .from('call_participants')
            .select('call_id')
            .eq('user_id', me)
            .not('joined_at', 'is', null)
            .order('joined_at', ascending: false)
            .limit(100);
        for (final p in partRows as List) {
          joinedIds.add(p['call_id'].toString());
        }
      } catch (_) {}

      final orParts = <String>[
        'caller_id.eq.$me',
        'callee_id.eq.$me',
        'invited_user_ids.cs.{$me}',
        if (joinedIds.isNotEmpty) 'id.in.(${joinedIds.join(',')})',
      ];
      final callRows = await SupaFlow.client
          .from('calls')
          .select()
          .or(orParts.join(','))
          .order('started_at', ascending: false)
          .limit(80);
      await removeHiddenCalls(callRows as List);

      final contactRows = await SupaFlow.client
          .from('contacts_directory')
          .select('contact_user_id, saved_name')
          .eq('owner_id', me)
          .not('contact_user_id', 'is', null);

      final saved = <String, String>{};
      final contactIds = <String>{};
      for (final r in contactRows as List) {
        final id = r['contact_user_id'] as String?;
        if (id == null || id == me) continue;
        contactIds.add(id);
        final n = (r['saved_name'] ?? '').toString();
        if (n.isNotEmpty) saved[id] = n;
      }

      final otherIds = <String>{...contactIds};
      for (final r in callRows as List) {
        final other = r['caller_id'] == me ? r['callee_id'] : r['caller_id'];
        if (other is String && other.isNotEmpty) otherIds.add(other);
      }

      final profiles = <String, Map<String, dynamic>>{};
      if (otherIds.isNotEmpty) {
        final pr = await SupaFlow.client
            .from('profiles_public')
            .select('id, full_name, username, avatar_url, phone_number')
            .inFilter('id', otherIds.toList());
        for (final p in pr as List) {
          profiles[p['id'] as String] = Map<String, dynamic>.from(p);
        }
        await BusinessBadges.load(otherIds);
      }

      // Group calls: how many joined, and the group chat name when there is one.
      final groupIds = <String>[];
      final convIds = <String>{};
      for (final r in callRows as List) {
        if (r['is_group'] != true) continue;
        groupIds.add(r['id'].toString());
        final cv = r['conversation_id'];
        if (cv is String && cv.isNotEmpty) convIds.add(cv);
      }
      final joinedCount = <String, int>{};
      final joinedPeople = <String, List<String>>{};
      final convInfo = <String, Map<String, dynamic>>{};
      Map<String, String> peopleNames = {};
      try {
        if (groupIds.isNotEmpty) {
          final gp = await SupaFlow.client
              .from('call_participants')
              .select('call_id, user_id')
              .inFilter('call_id', groupIds)
              .not('joined_at', 'is', null);
          final ids = <String>{};
          for (final p in gp as List) {
            final k = p['call_id'].toString();
            joinedCount[k] = (joinedCount[k] ?? 0) + 1;
            final u = '${p['user_id'] ?? ''}';
            if (u.isNotEmpty && u != me) {
              joinedPeople.putIfAbsent(k, () => []).add(u);
              ids.add(u);
            }
          }
          peopleNames = await callKnownNames(ids.toList());
        }
        if (convIds.isNotEmpty) {
          final cr = await SupaFlow.client
              .from('conversations')
              .select('id, name, avatar_url')
              .inFilter('id', convIds.toList());
          for (final c in cr as List) {
            convInfo[c['id'] as String] = Map<String, dynamic>.from(c);
          }
        }
      } catch (_) {}

      final history = <Map<String, dynamic>>[];
      for (final r in callRows as List) {
        final id = r['id'].toString();
        final isGroup = r['is_group'] == true;
        final outgoing = r['caller_id'] == me;
        final otherId = isGroup
            ? ''
            : ((outgoing ? r['callee_id'] : r['caller_id']) ?? '').toString();
        final dur = r['duration_seconds'] as int?;
        final status = (r['status'] ?? '').toString();
        final answered = dur != null && dur > 0;
        final inProgress = status == 'ringing' || status == 'answered';
        String dir;
        if (status == 'declined') {
          dir = 'Declined';
        } else if (answered || inProgress) {
          dir = outgoing ? 'Outgoing' : 'Incoming';
        } else if (isGroup && !outgoing && joinedIds.contains(id)) {
          dir = 'Incoming';
        } else {
          dir = outgoing ? 'Cancelled' : 'Missed';
        }

        String name;
        String avatar;
        if (isGroup) {
          final ci = convInfo[(r['conversation_id'] ?? '').toString()];
          final gn = _clean((ci?['name'] ?? '').toString());
          // No group chat: the people in it ("Kesta, Mr John +2 others").
          final people = [
            for (final u in joinedPeople[id] ?? const <String>[])
              if ((peopleNames[u] ?? '').isNotEmpty) peopleNames[u]!
          ];
          name = gn.isNotEmpty
              ? gn
              : (people.isNotEmpty ? callNamesLine(people) : 'Group call');
          avatar = (ci?['avatar_url'] ?? '').toString();
        } else {
          name = otherId.isEmpty
              ? _clean((r['caller_name'] ?? 'Unknown').toString())
              : _nameFor(otherId, saved, profiles);
          avatar = (profiles[otherId]?['avatar_url'] ??
                  (outgoing ? '' : (r['caller_avatar'] ?? '')))
              .toString();
        }
        history.add({
          'id': id,
          'conversation_id': (r['conversation_id'] ?? '').toString(),
          'other_id': otherId,
          'name': name,
          'avatar': avatar,
          'direction': dir,
          'type': (r['call_type'] ?? 'voice').toString(),
          'started_at': r['started_at'],
          'duration': dur,
          'group': isGroup,
          'count': joinedCount[id] ?? 0,
        });
      }

      final contacts = <Map<String, dynamic>>[];
      for (final id in contactIds) {
        final p = profiles[id];
        // Only contacts saved with a real name (not just their username).
        final sn = (saved[id] ?? '').trim().toLowerCase();
        final un = (p?['username'] ?? '').toString().trim().toLowerCase();
        if (sn.isEmpty || sn.replaceAll('@', '') == un) continue;
        contacts.add({
          'id': id,
          'name': _nameFor(id, saved, profiles),
          'username': (p?['username'] ?? '').toString(),
          'phone': (p?['phone_number'] ?? '').toString(),
          'avatar': (p?['avatar_url'] ?? '').toString(),
        });
      }
      contacts.sort((a, b) => (a['name'] as String)
          .toLowerCase()
          .compareTo((b['name'] as String).toLowerCase()));

      _cacheUser = me;
      _cacheHistory = history;
      _cacheContacts = contacts;
  }

  Future<void> _load() async {
    final me = _me;
    try {
      await _fetch(me);
      if (!mounted) return;
      setState(() {
        _history = _cacheHistory ?? [];
        _contacts = _cacheContacts ?? [];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      final hadList = !_loading;
      setState(() => _loading = false);
      if (!hadList) _toast('Could not load calls');
    }
  }

  // ------------------------------ calling ------------------------------
  Future<void> _call(String otherId, String convoId, String name, String avatar,
      String type) async {
    if (_starting) return;
    _starting = true;
    try {
      var cid = convoId;
      if (cid.isEmpty) {
        cid = await findOrCreateConversation(_me, otherId);
      }
      if (type == 'bimp') {
        final sent = await sendBimp(cid, _me);
        _toast(sent ? 'Bimp sent' : 'Could not send Bimp');
        return;
      }
      if (await isPrivateLocked(cid)) {
        _toast('Calls are disabled in a Private Chat Lock chat');
        return;
      }
      final result = await startCall(cid, _me, type);
      if (result == null) {
        _toast('Could not start the call, please try again');
        return;
      }
      if (!mounted) return;
      context.pushNamed('ActiveCallScreen', queryParameters: {
        'callId': result.callId ?? '',
        'conversationId': cid,
        'calleeName': name,
        'calleeAvatar': avatar,
        'callType': type,
        'agoraChannelName': result.agoraChannelName ?? '',
        'agoraToken': result.agoraToken ?? '',
        'agoraUid': (result.agoraUid ?? 0).toString(),
      });
    } catch (e) {
      _toast('Could not start the call, please try again');
    } finally {
      _starting = false;
    }
  }

  // ------------------------- selection (delete) -------------------------
  void _toggle(String id) {
    final app = FFAppState();
    final list = List<String>.from(app.selectedCallIds);
    if (list.contains(id)) {
      list.remove(id);
    } else {
      list.add(id);
    }
    app.update(() => app.selectedCallIds = list);
  }

  void _cancelSelect() {
    final app = FFAppState();
    app.update(() {
      app.callSelectionMode = false;
      app.selectedCallIds = [];
    });
  }

  void _selectAll() {
    final app = FFAppState();
    app.update(() =>
        app.selectedCallIds = _history.map((e) => e['id'] as String).toList());
  }

  Future<void> _deleteSelected() async {
    final ids = List<String>.from(FFAppState().selectedCallIds);
    if (ids.isEmpty) return;
    // Gone from the list right away; the server keeps it hidden for me only.
    final removed = _history.where((e) => ids.contains(e['id'])).toList();
    setState(() => _history.removeWhere((e) => ids.contains(e['id'])));
    _cancelSelect();
    try {
      await deleteCalls(ids);
    } catch (e) {
      if (mounted) setState(() => _history = [...removed, ..._history]);
      _toast(serverErrorText(e, fallback: 'Could not delete'));
      return;
    }
    await _load();
  }

  // ------------------------------ ui bits ------------------------------
  Widget _avatar(String url, String name, double size, {bool group = false}) {
    final ok = url.toLowerCase().startsWith('http') &&
        !url.toLowerCase().contains('unsplash.com');
    if (group) {
      // Group calls: square group photo.
      return Container(
        width: size,
        height: size,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: const Color(0xFFEFEBF2),
          borderRadius: BorderRadius.circular(size * 0.26),
        ),
        child: ok
            ? cachedNetworkImage(url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Icon(Icons.groups_outlined,
                    color: _purple, size: size * 0.55))
            : Icon(Icons.groups_outlined, color: _purple, size: size * 0.55),
      );
    }
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: const Color(0xFFEFEBF2),
      backgroundImage: ok ? cachedNetworkImageProvider(url) : null,
      child: ok
          ? null
          : Icon(Icons.person_outline, color: _purple, size: size * 0.55),
    );
  }

  String _when(dynamic raw) {
    if (raw == null) return '';
    final d = DateTime.tryParse(raw.toString())?.toLocal();
    if (d == null) return '';
    final now = DateTime.now();
    final sameDay =
        d.year == now.year && d.month == now.month && d.day == now.day;
    return sameDay
        ? DateFormat('h:mm a').format(d)
        : DateFormat('d MMM, h:mm a').format(d);
  }

  String _dur(int? sec) {
    if (sec == null || sec <= 0) return '';
    final h = sec ~/ 3600;
    final m = (sec % 3600) ~/ 60;
    final s = sec % 60;
    if (h > 0) return '${h}h ${m}m';
    if (m > 0) return '${m}m ${s}s';
    return '${s}s';
  }

  Widget _historyRow(Map<String, dynamic> c, bool selecting) {
    final id = c['id'] as String;
    final missed = c['direction'] == 'Missed';
    final name = c['name'] as String;
    final type = c['type'] as String;
    final selected = FFAppState().selectedCallIds.contains(id);
    IconData dirIcon;
    switch (c['direction']) {
      case 'Outgoing':
        dirIcon = Icons.call_made_rounded;
        break;
      case 'Cancelled':
        dirIcon = Icons.call_made_rounded;
        break;
      case 'Incoming':
        dirIcon = Icons.call_received_rounded;
        break;
      default:
        dirIcon = Icons.call_missed_rounded;
    }
    final color = missed ? _red : _soft;
    final durText = _dur(c['duration'] as int?);
    final countText = (c['group'] == true && (c['count'] as int) > 0)
        ? '  ·  ${c['count']} joined'
        : '';
    final subText = '${c['direction']}  ${_when(c['started_at'])}'
        '${durText.isEmpty ? '' : '  ·  $durText'}$countText';
    return InkWell(
      onTap: selecting
          ? () => _toggle(id)
          : () {
              if (c['group'] == true &&
                  (c['conversation_id'] as String).isEmpty) {
                _toast('Start a new group call from New call');
                return;
              }
              _call(c['other_id'] as String, c['conversation_id'] as String,
                  name, c['avatar'] as String, type);
            },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            if (selecting)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(
                    selected ? Icons.check_circle : Icons.circle_outlined,
                    color: selected ? _purple : _soft),
              ),
            if (c['group'] == true && (c['avatar'] as String).isEmpty)
              CircleAvatar(
                radius: 24,
                backgroundColor: _purple.withOpacity(0.18),
                child: const Icon(Icons.groups_rounded, color: _purple),
              )
            else
              _avatar(c['avatar'] as String, name, 48, group: c['group'] == true),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: missed ? _red : _ink,
                              fontWeight: FontWeight.w600,
                              fontSize: 15)),
                    ),
                    if (c['group'] != true)
                      VerifiedBadge(userId: '${c['other_id'] ?? ''}', size: 15),
                  ]),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(dirIcon, size: 15, color: color),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(subText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: color,
                                fontSize: 12.5,
                                fontWeight: missed
                                    ? FontWeight.w600
                                    : FontWeight.w400)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (!selecting)
              Icon(
                  type == 'video'
                      ? Icons.videocam_outlined
                      : (type == 'bimp'
                          ? Icons.notifications_active_outlined
                          : Icons.call_outlined),
                  color: _purple),
          ],
        ),
      ),
    );
  }

  Widget _contactRow(Map<String, dynamic> c) {
    final name = c['name'] as String;
    final sub = (c['username'] as String).isNotEmpty
        ? '@${(c['username'] as String).replaceFirst(RegExp(r'^@+'), '')}'
        : (c['phone'] as String);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          _avatar(c['avatar'] as String, name, 46, group: c['group'] == true),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                nameWithBadge(Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w600,
                        fontSize: 15)), '${c['id'] ?? ''}', size: 15),
                if (sub.isNotEmpty)
                  Text(sub,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: _soft, fontSize: 12.5)),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.call_outlined, color: _purple),
            onPressed: () => _call(
                c['id'] as String, '', name, c['avatar'] as String, 'voice'),
          ),
          IconButton(
            icon: const Icon(Icons.videocam_outlined, color: _purple),
            onPressed: () => _call(
                c['id'] as String, '', name, c['avatar'] as String, 'video'),
          ),
        ],
      ),
    );
  }

  Widget _selectBar() {
    final n = FFAppState().selectedCallIds.length;
    Widget b(IconData i, String l, VoidCallback? t, Color col) => InkWell(
          onTap: t,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(i, color: col, size: 24),
                Text(l,
                    style: TextStyle(
                        color: col, fontSize: 13, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        b(Icons.check_circle_outline_rounded, 'Select all', _selectAll,
            _purple),
        if (n >= 1) b(Icons.delete_outlined, 'Delete', _deleteSelected, _red),
        b(Icons.close, 'Cancel', _cancelSelect, _soft),
      ],
    );
  }

  Widget _searchBar(bool hasHistory) {
    return Container(
      height: 45,
      margin: const EdgeInsets.only(top: 6, bottom: 14),
      decoration: BoxDecoration(
        color: const Color(0x2CE0E3E7),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFFB0C2D0)),
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Icon(Icons.search, color: _soft, size: 24),
          ),
          Expanded(
            child: TextField(
  inputFormatters: [LengthLimitingTextInputFormatter(13)],
  textCapitalization: TextCapitalization.sentences,
              controller: _search,
              focusNode: _searchFocus,
              onChanged: (v) => setState(() => _query = v),
              style: TextStyle(color: _ink, fontSize: 15),
              decoration: InputDecoration(
                hintText: hasHistory
                    ? 'Search recent calls'
                    : 'Search contacts on SchatzApp',
                hintStyle: TextStyle(color: _soft, fontSize: 15),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (_query.isNotEmpty)
            IconButton(
              icon: Icon(Icons.close, color: _soft, size: 20),
              onPressed: () => setState(() {
                _search.clear();
                _query = '';
              }),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: const Center(child: CircularProgressIndicator(color: _purple)),
      );
    }
    final hasHistory = _history.isNotEmpty;
    final selecting = FFAppState().callSelectionMode && hasHistory;
    final q = _query.trim().toLowerCase();
    final searching = q.isNotEmpty;

    // With call history: the search only looks through the history.
    final historyShown = !searching
        ? _history
        : _history.where((c) {
            return (c['name'] as String).toLowerCase().contains(q) ||
                (c['direction'] as String).toLowerCase().contains(q) ||
                (c['type'] as String).toLowerCase().contains(q);
          }).toList();

    // Without call history: the search looks through contacts on SchatzApp.
    final contactsShown = !searching
        ? _contacts
        : _contacts.where((c) {
            return (c['name'] as String).toLowerCase().contains(q) ||
                (c['username'] as String).toLowerCase().contains(q) ||
                (c['phone'] as String).toLowerCase().contains(q);
          }).toList();
    final contactsVisible = _showContacts || searching;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Column(
        children: [
          _searchBar(hasHistory),
          if (selecting) _selectBar(),
          Expanded(
            child: RefreshIndicator(
              color: _purple,
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                // Last call can scroll up past the floating nav bar.
                padding: EdgeInsets.fromLTRB(
                    0, 0, 0, 24 + navBarClearance(context)),
                children: [
                  // Group calls you left that are still going: tap Join.
                  const OngoingCallNotice(),
                  if (hasHistory) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text(tr('Recent'),
                          style: TextStyle(
                              color: _soft,
                              fontSize: 12,
                              fontWeight: FontWeight.w600)),
                    ),
                    if (historyShown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: Center(
                          child: Text(tr('No calls found'),
                              style: TextStyle(color: _soft)),
                        ),
                      )
                    else
                      for (final c in historyShown) _historyRow(c, selecting),
                  ] else ...[
                    if (!_searchFocus.hasFocus && !searching)
                      Row(
                        children: [
                          Text('Contacts on ',
                              style: TextStyle(
                                  color: _ink,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 15)),
                          const Text('SchatzApp',
                              style: TextStyle(
                                  color: _purple,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 15)),
                          const Spacer(),
                          TextButton(
                            onPressed: () => setState(() {
                              _showContacts = !_showContacts;
                              if (!_showContacts) {
                                _search.clear();
                                _query = '';
                              }
                            }),
                            child: Text(_showContacts ? 'Hide' : 'Unhide',
                                style: const TextStyle(
                                    color: _purple,
                                    fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    if (contactsVisible) ...[
                      if (contactsShown.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Center(
                            child: Text(
                                searching
                                    ? 'No contacts found'
                                    : 'No contacts on SchatzApp yet',
                                style: TextStyle(color: _soft)),
                          ),
                        )
                      else
                        for (final c in contactsShown) _contactRow(c),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
