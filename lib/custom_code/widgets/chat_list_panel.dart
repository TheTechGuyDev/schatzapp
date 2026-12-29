// Automatic FlutterFlow imports
import '/custom_code/phone_format.dart';
import '/custom_code/widgets/app_palette.dart';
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
import 'dart:convert';
import 'package:intl/intl.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '/custom_code/actions/index.dart';
import '/custom_code/actions/init_offline_store.dart';

// Signals sent from the Home page 3-dots menu (via custom actions).
final ValueNotifier<int> chatListSelectModeRequest = ValueNotifier<int>(0);
final ValueNotifier<int> chatListReadAllRequest = ValueNotifier<int>(0);

class ChatListPanel extends StatefulWidget {
  const ChatListPanel({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
    required this.filter,
    required this.onOpenChat,
    required this.onAddFriend,
  });

  final double? width;
  final double? height;
  final String currentUserId;
  final String filter; // 'all' | 'unread' | 'groups' | 'archived'
  final Future Function(String conversationId, String otherUserId,
      String displayName, String displayAvatar) onOpenChat;
  final Future Function() onAddFriend;

  @override
  State<ChatListPanel> createState() => _ChatListPanelState();
}

class _ChatListPanelState extends State<ChatListPanel> {
  List<Map<String, dynamic>> _rows = [];
  Map<String, String> _savedNameByUser = {};
  Map<String, String> _usernameByUser = {};
  // people with a block between us and them (either direction)
  Set<String> _blockedPeers = {};
  // strangers whose message request is still waiting for accept or decline
  Set<String> _requestPeers = {};
  bool _loading = true;
  bool _selectionMode = false;
  final Set<String> _selectedIds = {};
  StreamSubscription? _sub;
  StreamSubscription? _partSub;
  StreamSubscription? _aiSub;
  StreamSubscription? _supSub;
  List<Map<String, dynamic>> _supportRows = [];
  // Schatz AI Companion row (null when the user has no companion).
  Map<String, dynamic>? _aiRow;
  Timer? _debounce;
  // conversation_id -> when the other person last read the chat
  Map<String, DateTime> _otherReadAt = {};
  // people who switched read receipts off
  Set<String> _noReceiptUsers = {};
  static const int _maxPinnedChats = 4;
  int _lastSelectRequest = chatListSelectModeRequest.value;
  int _lastReadAllRequest = chatListReadAllRequest.value;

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
        if (mounted) _refresh();
      } else if (tries > 50) {
        t.cancel();
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _loadWhenSignedIn();
    chatListSelectModeRequest.addListener(_onSelectModeRequest);
    chatListReadAllRequest.addListener(_onReadAllRequest);
    _restoreFromCache();
    _refresh();
    _sub = SupaFlow.client
        .from('messages')
        .stream(primaryKey: ['id']).listen((_) => _refresh(), onError: (_) {});
    // The other person opening the chat updates last_read_at: refresh then.
    _partSub = SupaFlow.client.from('conversation_participants').stream(
        primaryKey: ['id']).listen((_) => _scheduleRefresh(), onError: (_) {});
    // AI Companion and business support rows: last known rows show at once
    // (memory, then this device's cache), then refresh from the server.
    _restoreExtraRows();
    // AI Companion: its row moves with its newest message.
    _loadAiRow(now: true);
    try {
      _aiSub = SupaFlow.client
          .from('ai_companion_messages')
          .stream(primaryKey: ['id'])
          .eq('user_id', _me)
          .listen((_) => _loadAiRow(), onError: (_) {});
    } catch (_) {}
    // Business support chats sit in the list like normal chats.
    _loadSupport(now: true);
    try {
      _supSub = SupaFlow.client
          .from('support_messages')
          .stream(primaryKey: ['id'])
          .eq('customer_id', _me)
          .listen((_) => _loadSupport(), onError: (_) {});
    } catch (_) {}
    // Reactions to my messages: chip + badge on the chat row, live.
    ReactionAlerts.byChat.addListener(_onReactionAlerts);
    ReactionAlerts.refresh();
    try {
      _raSub = SupaFlow.client
          .from('reaction_alerts')
          .stream(primaryKey: ['id']).listen((_) => ReactionAlerts.refresh(),
              onError: (_) {});
    } catch (_) {}
  }

  StreamSubscription? _raSub;
  void _onReactionAlerts() {
    if (mounted) setState(() {});
  }

  bool _gotRemote = false;
  String get _cacheKey => 'chatlist:${_me}';

  // Opens instantly from the saved copy, like WhatsApp does offline.
  Future<void> _restoreFromCache() async {
    await OfflineStore.init();
    final cached = OfflineStore.getMap(_cacheKey);
    if (cached == null || _gotRemote || !mounted) return;
    Map<String, String> strMap(dynamic v) => v is Map
        ? v.map((k, val) => MapEntry(k.toString(), val.toString()))
        : <String, String>{};
    final read = <String, DateTime>{};
    final rawRead = cached['other_read_at'];
    if (rawRead is Map) {
      rawRead.forEach((k, v) {
        final d = DateTime.tryParse('$v');
        if (d != null) read[k.toString()] = d;
      });
    }
    setState(() {
      _rows = (cached['rows'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      _savedNameByUser = strMap(cached['saved_names']);
      _usernameByUser = strMap(cached['usernames']);
      _otherReadAt = read;
      _noReceiptUsers =
          (cached['no_receipt'] as List? ?? []).map((e) => '$e').toSet();
      _blockedPeers =
          (cached['blocked_peers'] as List? ?? []).map((e) => '$e').toSet();
      _loading = false;
    });
  }

  Future<void> _saveToCache() async {
    await OfflineStore.putJson(_cacheKey, {
      'rows': _rows,
      'saved_names': _savedNameByUser,
      'usernames': _usernameByUser,
      'other_read_at':
          _otherReadAt.map((k, v) => MapEntry(k, v.toUtc().toIso8601String())),
      'no_receipt': _noReceiptUsers.toList(),
      'blocked_peers': _blockedPeers.toList(),
    });
  }

  void _scheduleRefresh() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (mounted) _refresh();
    });
  }

  @override
  void dispose() {
    ReactionAlerts.byChat.removeListener(_onReactionAlerts);
    _raSub?.cancel();
    _waitSignIn?.cancel();
    chatListSelectModeRequest.removeListener(_onSelectModeRequest);
    chatListReadAllRequest.removeListener(_onReadAllRequest);
    _sub?.cancel();
    _aiSub?.cancel();
    _supSub?.cancel();
    _aiDebounce?.cancel();
    _partSub?.cancel();
    _debounce?.cancel();
    super.dispose();
  }

  void _onSelectModeRequest() {
    if (chatListSelectModeRequest.value == _lastSelectRequest) return;
    _lastSelectRequest = chatListSelectModeRequest.value;
    if (!mounted) return;
    setState(() {
      _selectionMode = true;
      _selectedIds.clear();
    });
  }

  void _onReadAllRequest() {
    if (chatListReadAllRequest.value == _lastReadAllRequest) return;
    _lastReadAllRequest = chatListReadAllRequest.value;
    _readAll();
  }

  Future<void> _readAll() async {
    final unreadIds = _rows
        .where((r) => ((r['unread_count'] as int?) ?? 0) > 0)
        .map((r) => r['conversation_id'] as String)
        .toList();
    if (unreadIds.isEmpty) return;
    for (final id in unreadIds.where((x) => x.startsWith('ai-companion:'))) {
      await markAiCompanionRead(id.substring('ai-companion:'.length));
    }
    await SupaFlow.client
        .from('conversation_participants')
        .update({'last_read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('user_id', _me)
        .inFilter('conversation_id', unreadIds);
    await _refresh();
  }

  Future<void> _refresh() async {
    try {
      await _fetchAndApply();
    } catch (e) {
      debugPrint('chat list refresh failed: $e');
      ConnectivityMonitor.reportFailure();
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _fetchAndApply() async {
    await MySpace.loadIds();
    final data = await SupaFlow.client
        .from('chat_list_view')
        .select()
        .order('last_message_at', ascending: false);

    // Pinned first by pin time (newest pin on top), then by last message.
    // A one-to-one chat with no messages yet (someone only opened it) is
    // not listed, for either person, until a message is sent.
    final rows = (await sortChatRowsWhatsApp(
            List<Map<String, dynamic>>.from(data)))
        .where((r) =>
            r['type'] == 'group' ||
            MySpace.isRow(r) ||
            (r['last_message_at'] != null &&
                ('${r['last_message_content'] ?? ''}'.trim().isNotEmpty ||
                    '${r['last_message_type'] ?? ''}'.trim().isNotEmpty)))
        .toList();

    final otherUserIds = rows
        .where((r) => r['type'] != 'group')
        .map((r) => r['other_user_id'] as String?)
        .whereType<String>()
        .toSet()
        .toList();

    final savedNameByUser = <String, String>{};
    final usernameByUser = <String, String>{};

    if (otherUserIds.isNotEmpty) {
      final contactRows = await SupaFlow.client
          .from('contacts')
          .select('contact_user_id, saved_name')
          .eq('owner_id', _me)
          .inFilter('contact_user_id', otherUserIds);
      for (final row in contactRows) {
        final id = row['contact_user_id'] as String?;
        final name = row['saved_name'] as String?;
        if (id != null && name != null && name.trim().isNotEmpty) {
          savedNameByUser[id] = name;
        }
      }

      final profileRows = await SupaFlow.client
          .from('profiles')
          .select('id, username, full_name')
          .inFilter('id', otherUserIds);
      for (final row in profileRows) {
        final id = row['id'] as String?;
        // Not saved: their profile name, else their username.
        final full = '${row['full_name'] ?? ''}'.trim();
        final uname = (full.isNotEmpty && full.toLowerCase() != 'null')
            ? full
            : (row['username'] as String?);
        if (id != null && uname != null && uname.trim().isNotEmpty) {
          usernameByUser[id] = uname;
        }
      }
    }

    // Seen / online info for chats where I sent the last message.
    final sentRows = rows.where((r) =>
        r['type'] != 'group' &&
        r['last_message_sender_id'] == _me &&
        ((r['last_message_type'] as String?) ?? '').isNotEmpty);
    final sentConvIds =
        sentRows.map((r) => r['conversation_id'] as String).toList();
    final sentOtherIds = sentRows
        .map((r) => r['other_user_id'] as String?)
        .whereType<String>()
        .toSet()
        .toList();
    final otherReadAt = <String, DateTime>{};
    final noReceipt = <String>{};
    if (sentConvIds.isNotEmpty) {
      try {
        final partRows = await SupaFlow.client
            .from('conversation_participants')
            .select('conversation_id, user_id, last_read_at')
            .inFilter('conversation_id', sentConvIds)
            .neq('user_id', _me);
        for (final row in partRows) {
          final convId = row['conversation_id'] as String?;
          final readAt = DateTime.tryParse('${row['last_read_at'] ?? ''}');
          if (convId != null && readAt != null) otherReadAt[convId] = readAt;
        }
      } catch (e) {
        debugPrint('chat list read state failed: $e');
      }
      try {
        final privacyRows = await SupaFlow.client
            .from('privacy_settings')
            .select('user_id, read_receipts_enabled')
            .inFilter('user_id', sentOtherIds);
        for (final row in privacyRows) {
          final id = row['user_id'] as String?;
          if (id != null && row['read_receipts_enabled'] == false) {
            noReceipt.add(id);
          }
        }
      } catch (e) {
        debugPrint('chat list receipts setting failed: $e');
      }
    }

    var blockedPeers = <String>{};
    try {
      final b = await SupaFlow.client.rpc('blocked_peers');
      blockedPeers = {for (final x in (b as List)) x.toString()};
    } catch (_) {}

    var requestPeers = <String>{};
    try {
      final q = await SupaFlow.client.rpc('pending_request_peers');
      requestPeers = {for (final x in (q as List)) x.toString()};
    } catch (_) {}

    // Exact unread number per chat (SQL 073); the view only said 0 or 1.
    try {
      final u = await SupaFlow.client.rpc('my_unread_counts');
      final byId = <String, int>{
        for (final x in (u as List))
          '${x['conversation_id']}': (x['unread'] as num?)?.toInt() ?? 0,
      };
      for (final r in rows) {
        final id = '${r['conversation_id']}';
        if (!id.startsWith('ai-companion:')) r['unread_count'] = byId[id] ?? 0;
      }
    } catch (_) {/* keep the view's numbers */}

    if (!mounted) return;
    _gotRemote = true;
    setState(() {
      _requestPeers = requestPeers;
      _blockedPeers = blockedPeers;
      _rows = rows;
      _savedNameByUser = savedNameByUser;
      BusinessBadges.load([
        for (final r in rows)
          if (r['type'] != 'group') '${r['other_user_id'] ?? ''}'
      ]).then((_) {
        if (mounted) setState(() {});
      });
      _usernameByUser = usernameByUser;
      _otherReadAt = otherReadAt;
      _noReceiptUsers = noReceipt;
      _loading = false;
    });
    _saveToCache();
  }

  // Last AI / support rows per user, kept while the app runs.
  static final Map<String, Map<String, dynamic>?> _aiMem = {};
  static final Map<String, List<Map<String, dynamic>>> _supportMem = {};
  String get _extraKey => 'chatlist_extra:${_me}';

  Future<void> _restoreExtraRows() async {
    if (_aiMem.containsKey(_me) || _supportMem.containsKey(_me)) {
      setState(() {
        _aiRow ??= _aiMem[_me];
        if (_supportRows.isEmpty) _supportRows = _supportMem[_me] ?? [];
      });
      return;
    }
    await OfflineStore.init();
    final c = OfflineStore.getMap(_extraKey);
    if (c == null || !mounted) return;
    setState(() {
      final ai = c['ai'];
      if (_aiRow == null && ai is Map) _aiRow = Map<String, dynamic>.from(ai);
      if (_supportRows.isEmpty) {
        _supportRows = (c['support'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    });
  }

  void _saveExtraRows() {
    _aiMem[_me] = _aiRow;
    _supportMem[_me] = _supportRows;
    try {
      // Round-trip through JSON so only plain values are stored.
      final data = jsonDecode(jsonEncode({'ai': _aiRow, 'support': _supportRows},
          toEncodable: (o) => o.toString()));
      unawaited(OfflineStore.putJson(_extraKey, data));
    } catch (_) {}
  }

  Timer? _aiDebounce;
  void _loadAiRow({bool now = false}) {
    _aiDebounce?.cancel();
    _aiDebounce = Timer(Duration(milliseconds: now ? 0 : 300), () async {
      final r = await aiCompanionListRow();
      if (mounted) setState(() => _aiRow = r);
      _saveExtraRows();
      final cid = '${(r?['companion'] as Map?)?['id'] ?? ''}';
      if (cid.isNotEmpty) unawaited(prefetchAiCompanionChat(cid));
    });
  }

  Timer? _supDebounce;
  void _loadSupport({bool now = false}) {
    _supDebounce?.cancel();
    _supDebounce = Timer(Duration(milliseconds: now ? 0 : 400), () async {
      final r = await supportListRows();
      if (mounted) setState(() => _supportRows = r);
      _saveExtraRows();
      for (final row in r) {
        final u = '${(row['merchant'] as Map?)?['username'] ?? ''}';
        if (u.isNotEmpty) unawaited(prefetchMerchantSupport(u));
      }
    });
  }

  /// Puts the AI Companion row (pinned: at the very top) and the business
  /// support chats among the chats, by their last message time.
  List<Map<String, dynamic>> _withAi(List<Map<String, dynamic>> list) {
    final out = [...list];
    void place(Map<String, dynamic> x) {
      final at = DateTime.tryParse('${x['last_message_at'] ?? ''}');
      var i = 0;
      while (i < out.length) {
        final r = out[i];
        if (r['is_pinned'] != true) {
          final t = DateTime.tryParse('${r['last_message_at'] ?? ''}');
          if (at == null || t == null || !t.isAfter(at)) break;
        }
        i++;
      }
      out.insert(i, x);
    }

    for (final x in _supportRows) {
      place(x);
    }
    final ai = _aiRow;
    if (ai != null && ai['is_archived'] != true) {
      if (ai['is_pinned'] == true) {
        out.insert(0, ai);
      } else {
        place(ai);
      }
    }
    return out;
  }

  List<Map<String, dynamic>> get _filteredRows {
    final unlocked = _rows.where((r) =>
        r['is_locked'] != true &&
        !(r['type'] == 'direct' &&
            _requestPeers.contains('${r['other_user_id']}')));
    switch (widget.filter) {
      case 'unread':
        return unlocked
            .where((r) =>
                r['is_archived'] != true &&
                ((r['unread_count'] as int?) ?? 0) > 0)
            .toList();
      case 'groups':
        return unlocked
            .where((r) => r['type'] == 'group' && r['is_archived'] != true)
            .toList();
      case 'archived':
        return [
          if (_aiRow != null && _aiRow!['is_archived'] == true) _aiRow!,
          ...unlocked.where((r) => r['is_archived'] == true),
        ];
      default:
        return _withAi(
            unlocked.where((r) => r['is_archived'] != true).toList());
    }
  }

  // Saved names can contain line breaks; show them as one line.
  String _cleanName(String name) {
    final cleaned = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    return cleaned.isEmpty ? 'Unknown' : cleaned;
  }

  /// One-to-one chat with someone I have not saved by name: the name
  /// shown is theirs, in italics.
  bool _isUnsaved(Map<String, dynamic> row) {
    if (row['type'] == 'group' || MySpace.isRow(row)) return false;
    final id = (row['other_user_id'] as String?) ?? '';
    if (id.isEmpty || id.startsWith('ai-') || row['is_support'] == true) {
      return false;
    }
    return !_savedNameByUser.containsKey(id);
  }

  String _resolveDisplayName(Map<String, dynamic> row) {
    final isGroup = row['type'] == 'group';
    if (isGroup) {
      return _cleanName((row['display_name'] as String?) ?? 'Unknown');
    }
    final otherUserId = (row['other_user_id'] as String?) ?? '';
    if (MySpace.isRow(row)) return MySpace.name;
    // Not saved: an active business shows its business name.
    return _cleanName(_savedNameByUser[otherUserId] ??
        BusinessBadges.name(otherUserId) ??
        _usernameByUser[otherUserId] ??
        prettyPhone(row['display_name'] as String?));
  }

  // Status of a message I sent (1:1 chats only):
  // faint = they are offline, grey = online but have not seen it,
  // purple = they have seen it.
  Widget? _sentStatusIcon(Map<String, dynamic> row) {
    if (row['type'] == 'group') return null;
    if (row['last_message_sender_id'] != _me) return null;
    if (((row['last_message_type'] as String?) ?? '').isEmpty) return null;
    final convId = row['conversation_id'] as String;
    final otherId = (row['other_user_id'] as String?) ?? '';
    final lastAt = DateTime.tryParse('${row['last_message_at'] ?? ''}');
    final readAt = _otherReadAt[convId];
    final seen = lastAt != null &&
        readAt != null &&
        !lastAt.isAfter(readAt) &&
        !_noReceiptUsers.contains(otherId);
    final Color color;
    if (seen) {
      color = const Color(0xFF935CCC);
    } else if (row['is_online'] == true) {
      color = const Color(0xFF9E9E9E);
    } else {
      color = AppPalette.c(0xFFE0E0E0);
    }
    return FaIcon(FontAwesomeIcons.dotCircle, size: 13, color: color);
  }

  void _toggleSelection(String conversationId) {
    setState(() {
      if (_selectedIds.contains(conversationId)) {
        _selectedIds.remove(conversationId);
      } else {
        _selectedIds.add(conversationId);
      }
    });
  }

  void _cancelSelection() {
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  // True when every selected chat is already archived (show Unarchive).
  bool get _allSelectedArchived =>
      _selectedIds.isNotEmpty &&
      _selectedIds.every((id) => _rows
          .any((r) => r['conversation_id'] == id && r['is_archived'] == true));

  Future<void> _archiveSelected() async {
    final archive = !_allSelectedArchived;
    final ids = _selectedIds.toList();
    _archiveLocal(ids, archive);
    _cancelSelection();
    await SupaFlow.client
        .from('conversation_participants')
        .update({'is_archived': archive})
        .eq('user_id', _me)
        .inFilter('conversation_id', ids);
    await _refresh();
  }

  Future<void> _deleteSelected() async {
    await deleteSelectedConversations(
        _selectedIds.toList(), _me);
    _cancelSelection();
    await _refresh();
  }

  Set<String> get _pinnedIds => _rows
      .where((r) => r['is_pinned'] == true)
      .map((r) => r['conversation_id'] as String)
      .toSet();

  // Unpin only when every selected chat is already pinned.
  bool get _canUnpin =>
      _selectedIds.isNotEmpty && _selectedIds.every(_pinnedIds.contains);

  // Pin when the selection has unpinned chats and the total stays within 4.
  bool get _canPin {
    if (_selectedIds.isEmpty) return false;
    final pinned = _pinnedIds;
    final toPin = _selectedIds.where((id) => !pinned.contains(id)).length;
    return toPin > 0 && pinned.length + toPin <= _maxPinnedChats;
  }

  /// Pin/unpin shows at once; the server is updated right after.
  void _archiveLocal(Iterable<String> ids, bool archive) {
    final set = ids.toSet();
    for (final r in _rows) {
      if (set.contains(r['conversation_id'])) r['is_archived'] = archive;
    }
    if (mounted) setState(() {});
  }

  void _pinLocal(Iterable<String> ids, bool pin) {
    final set = ids.toSet();
    var i = 0;
    for (final r in _rows) {
      if (set.contains(r['conversation_id'])) {
        r['is_pinned'] = pin;
        // Newest pin on top (a few microseconds apart keeps their order).
        r['pinned_at'] = pin
            ? DateTime.now().toUtc().add(Duration(microseconds: i++)).toIso8601String()
            : null;
      }
    }
    if (mounted) setState(() => _rows = sortChatRowsLocal(_rows));
  }

  Future<void> _setPinnedSelected(bool pin) async {
    final ids = _selectedIds.toList();
    _pinLocal(ids, pin);
    _cancelSelection();
    try {
      await SupaFlow.client
          .from('conversation_participants')
          .update({'is_pinned': pin})
          .eq('user_id', _me)
          .inFilter('conversation_id', ids);
    } catch (_) {}
    await _refresh();
  }

  Future<void> _openPreview(Map<String, dynamic> row, String displayName,
      String displayAvatar) async {
    final conversationId = row['conversation_id'] as String;
    final otherUserId = (row['other_user_id'] as String?) ?? '';
    await showDialog(
      context: context,
      barrierColor: Colors.black54,
      builder: (dialogContext) => ChatPreviewCard(
        currentUserId: _me,
        conversationId: conversationId,
        otherUserId: otherUserId,
        displayName: displayName,
        displayAvatar: displayAvatar,
        isGroup: row['type'] == 'group',
        isMySpace: MySpace.isRow(row),
        isPinned: row['is_pinned'] == true,
        isArchived: row['is_archived'] == true,
        pinnedCount: _pinnedIds.length,
        onOpenChat: () async {
          await widget.onOpenChat(
              conversationId, otherUserId, displayName, displayAvatar);
        },
        onChanged: () async {
          await _refresh();
        },
        onPinLocal: (pin) => _pinLocal([conversationId], pin),
        onArchiveLocal: (archive) => _archiveLocal([conversationId], archive),
      ),
    );
  }

  String _timeLabel(dynamic raw) {
    if (raw == null) return '';
    final date = DateTime.tryParse(raw.toString());
    if (date == null) return '';
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(date.year, date.month, date.day);
    final diff = today.difference(target).inDays;
    if (diff == 0) return DateFormat('h:mm a').format(date);
    if (diff == 1) return 'Yesterday';
    if (diff < 7) return DateFormat('EEEE').format(date);
    return DateFormat('MM/dd/yy').format(date);
  }

  String _formatLastMessage(String type, String content) {
    switch (type) {
      case 'call':
        // Saved as "video:answered", "voice:missed" ...
        final parts = (content.isEmpty ? 'voice:missed' : content).split(':');
        final video = parts.first == 'video';
        final outcome = parts.length > 1 ? parts[1] : '';
        final kind = video ? '📹 Video call' : '📞 Voice call';
        if (outcome == 'missed') return '$kind · Missed';
        if (outcome == 'declined') return '$kind · Declined';
        return kind;
      case 'image':
      case 'image_group':
        return 'Photo';
      case 'video':
        return 'Video';
      case 'sticker':
        return '🙂 Sticker';
      case 'gift_card':
        try {
          final data = jsonDecode(content) as Map<String, dynamic>;
          final amount = data['amount'];
          return '🎁 ${amount ?? ''} Schatz Gift';
        } catch (_) {
          return '🎁 Schatz Gift';
        }
      case 'catalogue_order':
        return '🛍️ Order';
      case 'catalogue_receipt':
        return '🧾 Purchase receipt';
      default:
        return content;
    }
  }

  Widget? _lastMessageIconWidget(String type) {
    switch (type) {
      case 'image':
      case 'image_group':
        return FaIcon(FontAwesomeIcons.image,
            size: 12, color: AppPalette.black54);
      case 'video':
        return FaIcon(FontAwesomeIcons.video,
            size: 12, color: AppPalette.black54);
      default:
        return null;
    }
  }

  Widget _aiTile(Map<String, dynamic> row) {
    final c = Map<String, dynamic>.from(row['companion'] as Map);
    final timeLabel = _timeLabel(row['last_message_at']);
    final unread = (row['unread_count'] as int?) ?? 0;
    return InkWell(
      onTap: _selectionMode
          ? null
          : () async {
              await markAiCompanionRead('${c['id']}');
              if (mounted) setState(() => row['unread_count'] = 0);
              await openAiCompanionChat(context, c);
              // Replies read while the chat was open are not new.
              await markAiCompanionRead('${c['id']}');
              _loadAiRow();
            },
      onLongPress: _selectionMode
          ? null
          : () => openAiCompanionPreview(context, row, onChanged: () async {
                final r = await aiCompanionListRow();
                if (mounted) setState(() => _aiRow = r);
              }),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          AiCompanionAvatar(companion: c, size: 52),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(
                    child: Text('${row['display_name']}',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 15)),
                  ),
                  aiCompanionTag(),
                ]),
                const SizedBox(height: 2),
                Text('${row['last_message_content'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppPalette.black54, fontSize: 13)),
              ],
            ),
          ),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            if (timeLabel.isNotEmpty)
              Text(timeLabel,
                  style: TextStyle(
                      fontSize: 11.5,
                      color: unread > 0
                          ? const Color(0xFF935CCC)
                          : AppPalette.black45,
                      fontWeight:
                          unread > 0 ? FontWeight.w600 : FontWeight.normal)),
            if (unread > 0 && !_selectionMode)
              Container(
                margin: const EdgeInsets.only(top: 4),
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFF935CCC),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(unread > 99 ? '99+' : '$unread',
                    style: const TextStyle(color: Colors.white, fontSize: 12)),
              ),
            if (row['is_pinned'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Icon(Icons.push_pin, size: 15, color: AppPalette.black45),
              ),
          ]),
        ]),
      ),
    );
  }

  /// A business support chat (opens the business's support page).
  Widget _supportTile(Map<String, dynamic> row) {
    final m = Map<String, dynamic>.from(row['merchant'] as Map);
    final timeLabel = _timeLabel(row['last_message_at']);
    final unread = (row['unread_count'] as int?) ?? 0;
    return InkWell(
      onTap: _selectionMode
          ? null
          : () async {
              await openMerchantSupport(context, '${m['username']}');
              await markSupportRead(m['id']);
              _loadSupport();
            },
      onLongPress: _selectionMode
          ? null
          : () => showModalBottomSheet(
                context: context,
                builder: (sheet) => SafeArea(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    ListTile(
                      leading: const FaIcon(FaIconData(kSchatzChatIcon), size: 20),
                      title: Text('Open chat with ${row['display_name']}'),
                      onTap: () async {
                        Navigator.pop(sheet);
                        await openMerchantSupport(context, '${m['username']}');
                        await markSupportRead(m['id']);
                        _loadSupport();
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.delete_outline_rounded, color: Colors.red),
                      title: const Text('Delete chat', style: TextStyle(color: Colors.red)),
                      onTap: () async {
                        Navigator.pop(sheet);
                        if (await deleteSupportThread(context, m)) _loadSupport();
                      },
                    ),
                  ]),
                ),
              ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(children: [
          SupportMerchantLogo(merchant: m, size: 52),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text('${row['display_name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                ),
                if (m['verified'] == true)
                  const Padding(
                    padding: EdgeInsets.only(left: 4),
                    child: Icon(Icons.verified_rounded, size: 16, color: Color(0xFF9B6CF0)),
                  ),
                Container(
                  margin: const EdgeInsets.only(left: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                      color: AppPalette.c(0xFFF2EAFD), borderRadius: BorderRadius.circular(6)),
                  child: Text('Support',
                      style: TextStyle(
                          color: AppPalette.dark ? Colors.white : const Color(0xFF7B3FE4),
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700)),
                ),
              ]),
              const SizedBox(height: 2),
              Text('${row['last_message_content'] ?? ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: AppPalette.black54, fontSize: 13)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (timeLabel.isNotEmpty)
                Text(timeLabel,
                    style: TextStyle(
                        fontSize: 11.5,
                        color: unread > 0
                            ? const Color(0xFF935CCC)
                            : AppPalette.black45,
                        fontWeight:
                            unread > 0 ? FontWeight.w600 : FontWeight.normal)),
              // New replies from the business or its AI.
              if (unread > 0 && !_selectionMode)
                Container(
                  margin: const EdgeInsets.only(top: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF935CCC),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(unread > 99 ? '99+' : '$unread',
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12)),
                ),
            ],
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return SizedBox(
        width: widget.width,
        height: widget.height,
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    final rows = _filteredRows;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: Column(
        children: [
          Expanded(
            child: rows.isEmpty
                ? _emptyState(context)
                : ListView.separated(
                    // Last row can scroll up past the floating nav bar.
                    // (also the chat drawer's nav, so never under 100).
                    padding: EdgeInsets.only(
                        bottom: navBarClearance(context) > 100
                            ? navBarClearance(context)
                            : 100),
                    itemCount: rows.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 5),
                    itemBuilder: (context, i) {
                      final row = rows[i];
                      if (row['type'] == 'ai') return _aiTile(row);
                      if (row['type'] == 'support') return _supportTile(row);
                      final conversationId = row['conversation_id'] as String;
                      final displayName = _resolveDisplayName(row);
                      final isBlockedPeer = row['type'] != 'group' &&
                          _blockedPeers.contains(
                              (row['other_user_id'] as String?) ?? '');
                      final displayAvatar = isBlockedPeer
                          ? ''
                          : ((row['display_avatar'] as String?) ?? '');
                      final lastMessageType =
                          (row['last_message_type'] as String?) ?? '';
                      final reactionNow = isBlockedPeer
                          ? null
                          : ReactionAlerts.byChat.value[conversationId];
                      final lastMessage = isBlockedPeer
                          ? 'Blocked'
                          : reactionNow != null
                          ? reactionNow.preview
                          : _formatLastMessage(
                              lastMessageType,
                              (row['last_message_content'] as String?) ?? '',
                            );
                      final lastMessageIconWidget = isBlockedPeer
                          ? null
                          : _lastMessageIconWidget(lastMessageType);
                      final reaction = isBlockedPeer
                          ? null
                          : ReactionAlerts.byChat.value[conversationId];
                      final unread = ((row['unread_count'] as int?) ?? 0) +
                          (reaction?.count ?? 0);
                      final isPinned = row['is_pinned'] == true;
                      final sentStatus =
                          isBlockedPeer ? null : _sentStatusIcon(row);
                      final isSelected = _selectedIds.contains(conversationId);
                      final timeLabel = _timeLabel(row['last_message_at']);

                      return InkWell(
                        onTap: () {
                          if (_selectionMode) {
                            _toggleSelection(conversationId);
                          } else {
                            // Opened from a reaction: land on that message
                            // (only when it is recent, see canJump).
                            if (reaction != null && reaction.canJump) {
                              ReactionAlerts.pendingJump[conversationId] =
                                  reaction.messageId;
                            }
                            ReactionAlerts.markSeen(conversationId);
                            final isMySpace = MySpace.isRow(row);
                            if (isMySpace) {
                              // My Space asks for the App Password first.
                              MySpace.unlock(context).then((ok) {
                                if (ok && mounted) {
                                  widget.onOpenChat(conversationId, _me,
                                      MySpace.name, '');
                                }
                              });
                              return;
                            }
                            widget.onOpenChat(
                              conversationId,
                              (row['other_user_id'] as String?) ?? '',
                              displayName,
                              displayAvatar,
                            );
                          }
                        },
                        onLongPress: () {
                          if (!_selectionMode) {
                            _openPreview(row, displayName, displayAvatar);
                          }
                        },
                        child: Container(
                          color: isSelected
                              ? const Color(0xFF935CCC).withOpacity(0.12)
                              : Colors.transparent,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          child: Row(
                            children: [
                              if (_selectionMode)
                                Padding(
                                  padding: const EdgeInsets.only(right: 10),
                                  child: Icon(
                                    isSelected
                                        ? Icons.check_circle
                                        : Icons.radio_button_unchecked,
                                    color: isSelected
                                        ? const Color(0xFF935CCC)
                                        : AppPalette.black26,
                                  ),
                                ),
                              if (MySpace.isRow(row))
                                MySpace.avatar(26)
                              else if (row['type'] == 'group')
                                GroupAvatar(
                                  imageUrl: displayAvatar
                                          .toLowerCase()
                                          .contains('unsplash.com')
                                      ? ''
                                      : displayAvatar,
                                  size: 52,
                                )
                              else
                                CircleAvatar(
                                  radius: 26,
                                  backgroundColor: isBlockedPeer
                                      ? AppPalette.c(0xFFE0E0E0)
                                      : AppPalette.c(0xFFEFEBF2),
                                  backgroundImage: (!isBlockedPeer &&
                                          displayAvatar
                                              .toLowerCase()
                                              .startsWith('http') &&
                                          !displayAvatar
                                              .toLowerCase()
                                              .contains('unsplash.com'))
                                      ? cachedNetworkImageProvider(displayAvatar)
                                      : null,
                                  child: isBlockedPeer
                                      ? const Icon(Icons.person,
                                          color: Color(0xFF9E9E9E), size: 30)
                                      : ((displayAvatar
                                                  .toLowerCase()
                                                  .startsWith('http') &&
                                              !displayAvatar
                                                  .toLowerCase()
                                                  .contains('unsplash.com'))
                                          ? null
                                          : const Icon(Icons.person_outline,
                                              color: Color(0xFF935CCC),
                                              size: 30)),
                                ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(children: [
                                      Flexible(
                                        child: Text(displayName,
                                            maxLines: 1,
                                            softWrap: false,
                                            overflow: TextOverflow.ellipsis,
                                            // Unsaved: lighter and italic;
                                            // saved contacts stay bold.
                                            style: TextStyle(
                                                fontWeight: _isUnsaved(row)
                                                    ? FontWeight.w400
                                                    : FontWeight.bold,
                                                fontStyle: _isUnsaved(row)
                                                    ? FontStyle.italic
                                                    : FontStyle.normal,
                                                fontSize: 15)),
                                      ),
                                      if (row['type'] != 'group')
                                        VerifiedBadge(
                                            userId: '${row['other_user_id'] ?? ''}',
                                            size: 15),
                                    ]),
                                    const SizedBox(height: 2),
                                    Row(
                                      children: [
                                        if (lastMessageIconWidget != null) ...[
                                          lastMessageIconWidget,
                                          const SizedBox(width: 5),
                                        ],
                                        Expanded(
                                          child: Text(
                                            lastMessage,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                                color: AppPalette.black54,
                                                fontSize: 13),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  if (timeLabel.isNotEmpty)
                                    Text(
                                      timeLabel,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: unread > 0
                                            ? const Color(0xFF935CCC)
                                            : AppPalette.black45,
                                        fontWeight: unread > 0
                                            ? FontWeight.bold
                                            : FontWeight.normal,
                                      ),
                                    ),
                                  if (unread == 0 &&
                                      !_selectionMode &&
                                      (isPinned || sentStatus != null))
                                    Padding(
                                      padding: const EdgeInsets.only(top: 6),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (sentStatus != null) sentStatus,
                                          if (sentStatus != null && isPinned)
                                            const SizedBox(width: 6),
                                          if (isPinned) const _PinMark(),
                                        ],
                                      ),
                                    ),
                                  if (unread > 0 && !_selectionMode)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 4),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (reaction != null) ...[
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 1),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF935CCC)
                                                    .withOpacity(0.18),
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                border: Border.all(
                                                    color: const Color(
                                                            0xFF935CCC)
                                                        .withOpacity(0.5)),
                                              ),
                                              child: Text(reaction.emoji,
                                                  style: const TextStyle(
                                                      fontSize: 13)),
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 7, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF935CCC),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Text('$unread',
                                                style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 12)),
                                          ),
                                          if (isPinned) ...[
                                            const SizedBox(width: 6),
                                            const _PinMark(),
                                          ],
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          if (_selectionMode)
            SafeArea(
              top: false,
              child: Container(
                // Sits above the floating nav bar (it used to hide under it).
                margin: const EdgeInsets.fromLTRB(16, 4, 16, 96),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: AppPalette.surface,
                  borderRadius: BorderRadius.circular(26),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.18),
                      blurRadius: 16,
                      spreadRadius: 1,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    if (_selectedIds.isEmpty)
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Text(tr('Select chats'),
                              style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: AppPalette.black54)),
                        ),
                      ),
                    if (_selectedIds.isNotEmpty) ...[
                      _bottomBarButton(
                          _allSelectedArchived
                              ? Icons.unarchive_outlined
                              : Icons.archive_outlined,
                          _allSelectedArchived ? 'Unarchive' : 'Archive',
                          _archiveSelected),
                      if (_canUnpin)
                        _bottomBarButton(Icons.push_pin, 'Unpin',
                            () => _setPinnedSelected(false))
                      else if (_canPin)
                        _bottomBarButton(Icons.push_pin_outlined, 'Pin',
                            () => _setPinnedSelected(true)),
                      _bottomBarButton(
                          Icons.delete_outline, 'Delete', _deleteSelected,
                          color: const Color(0xFFE91414)),
                    ],
                    _bottomBarButton(Icons.close, 'Cancel', _cancelSelection),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _emptyState(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    if (widget.filter != 'all') {
      final message = widget.filter == 'unread'
          ? 'No unread chats'
          : widget.filter == 'groups'
              ? 'No groups yet'
              : 'No archived chats';
      return Center(
        child: Text(
          message,
          style: TextStyle(fontSize: 15, color: theme.secondaryText),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 84,
              height: 84,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: theme.primary.withOpacity(0.12),
                shape: BoxShape.circle,
              ),
              child: FaIcon(
                FaIconData(kSchatzChatIcon),
                color: theme.primary,
                size: 38,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              tr('No chats yet'),
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: theme.primaryText,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tr('Start a conversation by adding a friend on SchatzApp.'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                color: theme.secondaryText,
              ),
            ),
            const SizedBox(height: 24),
            InkWell(
              onTap: () => widget.onAddFriend(),
              borderRadius: BorderRadius.circular(24),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [theme.primary, theme.secondary],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.person_add_alt_1_rounded,
                        color: theme.secondaryBackground, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      tr('Add Friend'),
                      style: TextStyle(
                        color: theme.secondaryBackground,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBarButton(IconData icon, String label, VoidCallback onTap,
      {Color? color}) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color ?? const Color(0xFF935CCC)),
          const SizedBox(height: 3),
          Text(label,
              style: TextStyle(
                  fontSize: 12, color: color ?? const Color(0xFF935CCC))),
        ],
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!


/// Same pin mark on every chat row (always the right-most item).
class _PinMark extends StatelessWidget {
  const _PinMark();
  @override
  Widget build(BuildContext context) => const SizedBox(
        width: 16,
        height: 16,
        child: Icon(Icons.push_pin, size: 15, color: Color(0xFF8696A0)),
      );
}
