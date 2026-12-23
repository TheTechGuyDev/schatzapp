// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import 'package:flutter/services.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports custom actions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import '/auth/supabase_auth/auth_util.dart';

// ===================================================================
// SchatzPay merchant customer support (customer side)
//   MerchantSupportSearchPage  find a business by username or name
//   MerchantSupportPage        the business's support chat
// Links: /support/<username> opens MerchantSupportPage directly.
// ===================================================================

const _brand = Color(0xFF7B3FE4);
const _deep = Color(0xFF4B22B5);
Color get _ink => AppPalette.c(0xFF1B1230);
Color get _soft => AppPalette.c(0xFF6B6480);
Color get _page => AppPalette.c(0xFFFBF3EC);
Color get _card => AppPalette.c(0xFFFFFFFF);
Color get _tint => AppPalette.c(0xFFF2EAFD);
Color get _line => AppPalette.c(0xFFE4DAEF);

/// Purple text becomes white in dark mode.
Color get _accentText => AppPalette.dark ? Colors.white : _brand;
Color get _deepText => AppPalette.dark ? Colors.white : _deep;

const _wallpaper =
    'https://storage.googleapis.com/flutterflow-io-6f20.appspot.com/projects/nexu-xidy5i/assets/f62pmt3pghhs/schatzapp_wallpaper.png';

void _say(BuildContext context, String t) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(t)));

String _err(Object e) {
  final m = '$e';
  for (final k in [
    'This business is not taking support chats right now',
    'You cannot contact this business',
    'Message is too long',
    'Type a message',
    'Files can be sent once an agent has joined',
    'File is too large (max 10 MB)',
    'Upload failed. Please try again.',
  ]) {
    if (m.contains(k)) return k;
  }
  return serverErrorText(e);
}

/// Business support chats as chat-list rows (newest message first).
Future<List<Map<String, dynamic>>> supportListRows() async {
  try {
    final r = await SupaFlow.client.rpc('sp_support_my_threads');
    return [
      for (final e in r as List)
        {
          'conversation_id': 'support:${e['merchant_id']}',
          'type': 'support',
          'merchant': {
            'id': e['merchant_id'],
            'name': e['name'],
            'username': e['username'],
            'logo_url': e['logo_url'],
            'verified': e['verified'],
          },
          'display_name': '${e['name']}',
          'last_message_content': '${e['last_sender'] == 'customer' ? 'You: ' : ''}${e['last_body'] ?? ''}',
          'last_message_at': e['last_at'],
          'open_status': e['open_status'],
          // Replies from the business or its AI not seen yet (SQL 069).
          'unread_count': (e['unread'] as num?)?.toInt() ?? 0,
        }
    ];
  } catch (_) {
    return [];
  }
}

/// The customer has seen this business's support chat up to now.
Future<void> markSupportRead(dynamic merchantId) async {
  final id = '${merchantId ?? ''}';
  if (id.isEmpty) return;
  try {
    await SupaFlow.client.rpc('sp_support_mark_read', params: {'p_merchant': id});
  } catch (_) {}
}

/// Business logo for the chat list.
class SupportMerchantLogo extends StatelessWidget {
  const SupportMerchantLogo({super.key, required this.merchant, this.size = 52});
  final Map<String, dynamic> merchant;
  final double size;

  @override
  Widget build(BuildContext context) => _MerchantLogo(m: merchant, size: size);
}

/// Opens the support chat of the business with this username.
String _mimeOf(String? ext) => switch ((ext ?? '').toLowerCase()) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'pdf' => 'application/pdf',
      'doc' => 'application/msword',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      'xls' => 'application/vnd.ms-excel',
      'xlsx' => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'txt' => 'text/plain',
      'zip' => 'application/zip',
      _ => 'application/octet-stream',
    };

/// Customer deletes a business support chat from their chat list.
Future<bool> deleteSupportThread(BuildContext context, Map<String, dynamic> merchant) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Delete chat with ${merchant['name']}?'),
      content: const Text(
          'The chat is removed from your list. If you message this business again, a new chat starts.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red))),
      ],
    ),
  );
  if (ok != true) return false;
  try {
    await SupaFlow.client.rpc('sp_support_hide_thread', params: {'p_merchant': merchant['id']});
    return true;
  } catch (e) {
    if (context.mounted) _say(context, serverErrorText(e));
    return false;
  }
}

/// Loads a business support chat ahead of time so it opens instantly.
Future<void> prefetchMerchantSupport(String username) =>
    _MerchantSupportPageState.prefetch(username);

Future<void> openMerchantSupport(BuildContext context, String username) =>
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MerchantSupportPage(username: username)));

/// Business logo or first letter, with the verified tick.
class _MerchantLogo extends StatelessWidget {
  const _MerchantLogo({required this.m, this.size = 48});
  final Map<String, dynamic> m;
  final double size;

  @override
  Widget build(BuildContext context) {
    final name = '${m['name'] ?? '?'}';
    final logo = '${m['logo_url'] ?? ''}';
    final letter = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: const LinearGradient(colors: [_brand, _deep]),
      ),
      alignment: Alignment.center,
      child: Text(name.isEmpty ? '?' : name.characters.first.toUpperCase(),
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.45)),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.28),
      child: logo.isEmpty
          ? letter
          : Image.network(logo, width: size, height: size, fit: BoxFit.cover, webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
              errorBuilder: (c, e, s) => letter),
    );
  }
}

Widget _nameWithTick(Map<String, dynamic> m, TextStyle style) =>
    Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text('${m['name']}', overflow: TextOverflow.ellipsis, style: style)),
      if (m['verified'] == true)
        const Padding(
          padding: EdgeInsets.only(left: 4),
          child: Icon(Icons.verified_rounded, color: _brand, size: 18),
        ),
    ]);

// ===================================================================
// SEARCH
// ===================================================================
class MerchantSupportSearchPage extends StatefulWidget {
  const MerchantSupportSearchPage({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<MerchantSupportSearchPage> createState() => _MerchantSupportSearchPageState();
}

class _MerchantSupportSearchPageState extends State<MerchantSupportSearchPage> {
  final _q = TextEditingController();
  Timer? _deb;
  List<Map<String, dynamic>>? _results;
  List<Map<String, dynamic>> _recent = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  @override
  void dispose() {
    _deb?.cancel();
    _q.dispose();
    super.dispose();
  }

  /// Businesses I have chatted with before.
  Future<void> _loadRecent() async {
    try {
      final rows = await SupaFlow.client.rpc('sp_support_my_merchants');
      final list = [for (final r in rows as List) Map<String, dynamic>.from(r)];
      if (mounted) setState(() => _recent = list);
    } catch (_) {}
  }

  void _search(String v) {
    _deb?.cancel();
    final q = v.trim();
    if (q.length < 2) {
      setState(() => _results = null);
      return;
    }
    _deb = Timer(const Duration(milliseconds: 350), () async {
      setState(() => _loading = true);
      try {
        final r = await SupaFlow.client.rpc('sp_support_search', params: {'p_q': q});
        if (mounted) {
          setState(() => _results = [for (final e in r as List) Map<String, dynamic>.from(e)]);
        }
      } catch (e) {
        if (mounted) _say(context, serverErrorText(e));
      }
      if (mounted) setState(() => _loading = false);
    });
  }

  Widget _tile(Map<String, dynamic> m) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: _MerchantLogo(m: m, size: 46),
        title: _nameWithTick(m, TextStyle(color: _ink, fontWeight: FontWeight.w700, fontSize: 15.5)),
        subtitle: Text('@${m['username'] ?? ''}${m['category'] != null ? ' · ${m['category']}' : ''}',
            style: TextStyle(color: _soft)),
        trailing: TextButton(
          onPressed: () => openMerchantSupport(context, '${m['username']}'),
          child: Text('Contact Support', style: TextStyle(color: _accentText, fontWeight: FontWeight.w700)),
        ),
        onTap: () => openMerchantSupport(context, '${m['username']}'),
      );

  @override
  Widget build(BuildContext context) {
    final res = _results;
    return Scaffold(
      backgroundColor: _card,
      appBar: AppBar(
        backgroundColor: _card,
        elevation: 0,
        iconTheme: IconThemeData(color: _ink),
        title: Text('Business support', style: TextStyle(color: _ink, fontWeight: FontWeight.w700)),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
  inputFormatters: [LengthLimitingTextInputFormatter(13)],
            controller: _q,
            autofocus: true,
            onChanged: _search,
            style: TextStyle(color: _ink),
            decoration: InputDecoration(
              hintText: 'Search a business username or name',
              hintStyle: TextStyle(color: _soft),
              prefixIcon: Icon(Icons.search_rounded, color: _soft),
              filled: true,
              fillColor: _tint,
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: BorderSide.none),
            ),
          ),
        ),
        if (_loading) const LinearProgressIndicator(color: _brand, minHeight: 2),
        Expanded(
          child: res != null
              ? (res.isEmpty
                  ? Center(child: Text('No business found', style: TextStyle(color: _soft)))
                  : ListView(children: [for (final m in res) _tile(m)]))
              : ListView(children: [
                  if (_recent.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text('Your support chats',
                          style: TextStyle(color: _soft, fontWeight: FontWeight.w700, fontSize: 13)),
                    ),
                  for (final m in _recent) _tile(m),
                  if (_recent.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(30),
                      child: Text(
                        'Search for a SchatzPay business by its username (for example @vastagency) '
                        'to chat with its support team.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _soft, height: 1.4),
                      ),
                    ),
                ]),
        ),
      ]),
    );
  }
}

// ===================================================================
// SUPPORT CHAT
// ===================================================================
class MerchantSupportPage extends StatefulWidget {
  const MerchantSupportPage({super.key, required this.username, this.width, this.height});
  final String username;
  final double? width;
  final double? height;

  @override
  State<MerchantSupportPage> createState() => _MerchantSupportPageState();
}

class _MerchantSupportPageState extends State<MerchantSupportPage> {
  Map<String, dynamic>? _m;
  bool _notFound = false;
  final List<Map<String, dynamic>> _msgs = [];
  final Map<String, Map<String, dynamic>> _cases = {};
  final _text = TextEditingController();
  final _scroll = ScrollController();
  RealtimeChannel? _ch;
  bool _sending = false;
  bool _typing = false;
  bool _uploading = false;
  DateTime? _hiddenAt; // the user deleted this chat at this time

  String get _merchantId => '${_m?['id'] ?? ''}';

  /// The open case (if any): ai / waiting / answering / pending.
  Map<String, dynamic>? get _open {
    for (final c in _cases.values) {
      if (['ai', 'waiting', 'answering', 'pending'].contains(c['status'])) return c;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    _init();
  }

  @override
  void dispose() {
    markSupportRead(_m?['id']);
    _ch?.unsubscribe();
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // Opened before: show the business and its messages at once, then refresh.
  static final Map<String, Map<String, dynamic>> _merchantCache = {};
  static final Map<String, List<Map<String, dynamic>>> _msgCache = {};
  static final Map<String, Map<String, Map<String, dynamic>>> _caseCache = {};

  static Future<void> prefetch(String username) async {
    final key = username.toLowerCase();
    if (key.isEmpty || _merchantCache.containsKey(key)) return;
    try {
      final r = await SupaFlow.client.rpc('sp_support_merchant', params: {'p_username': username});
      if (r is! Map) return;
      final m = Map<String, dynamic>.from(r);
      final results = await Future.wait<dynamic>([
        Future<dynamic>.value(SupaFlow.client
            .from('support_messages')
            .select('id, case_id, sender, agent_name, body, created_at, file_path, file_name, file_mime, file_blocked')
            .eq('merchant_id', '${m['id']}')
            .eq('customer_id', currentUserUid)
            .order('created_at', ascending: true)
            .limit(500)),
        Future<dynamic>.value(SupaFlow.client.rpc('sp_support_hidden_at', params: {'p_merchant': m['id']})),
      ]);
      final h = DateTime.tryParse('${results[1] ?? ''}');
      _msgCache['${m['id']}'] = [
        for (final e in results[0] as List)
          if (h == null || (DateTime.tryParse('${e['created_at']}')?.isAfter(h) ?? true))
            Map<String, dynamic>.from(e)
      ];
      _merchantCache[key] = m;
    } catch (_) {}
  }

  Future<void> _init() async {
    final key = widget.username.toLowerCase();
    final cached = _merchantCache[key];
    if (cached != null) {
      _m = cached;
      _msgs.addAll(_msgCache['${cached['id']}'] ?? const []);
      _cases.addAll(_caseCache['${cached['id']}'] ?? const {});
      _toBottom();
    }
    try {
      final r = await SupaFlow.client.rpc('sp_support_merchant', params: {'p_username': widget.username});
      if (r is! Map) {
        if (mounted) setState(() => _notFound = true);
        return;
      }
      final m = Map<String, dynamic>.from(r);
      _merchantCache[key] = m;
      if (mounted) setState(() => _m = m);
      _listen();
      // Hidden time, cases and messages load together.
      await Future.wait([
        () async {
          try {
            final h = await SupaFlow.client.rpc('sp_support_hidden_at', params: {'p_merchant': m['id']});
            _hiddenAt = DateTime.tryParse('${h ?? ''}');
          } catch (_) {}
        }(),
        _loadCases(),
      ]);
      await _loadMessages();
      markSupportRead(m['id']);
    } catch (e) {
      if (mounted && _m == null) setState(() => _notFound = true);
    }
  }

  void _listen() {
    if (_ch != null) return;
    _ch = SupaFlow.client
        .channel('support-me-$_merchantId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'support_messages',
          filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq, column: 'customer_id', value: currentUserUid),
          callback: (p) {
            final row = Map<String, dynamic>.from(p.newRecord);
            if ('${row['merchant_id']}' != _merchantId) return;
            if (row['sender'] != 'customer' && _typing) return; // shown after the typing pause
            _add(row);
            if (row['sender'] != 'customer') _loadCases();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'support_cases',
          filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq, column: 'customer_id', value: currentUserUid),
          callback: (_) => _loadCases(),
        )
        .subscribe();
  }

  Future<void> _loadCases() async {
    try {
      final rows = await SupaFlow.client
          .from('support_cases')
          .select('id, case_no, status, created_at')
          .eq('merchant_id', _merchantId)
          .eq('customer_id', currentUserUid);
      if (!mounted) return;
      setState(() {
        _cases
          ..clear()
          ..addAll({for (final r in rows as List) '${r['id']}': Map<String, dynamic>.from(r)});
      });
      _caseCache[_merchantId] = Map.of(_cases);
    } catch (_) {}
  }

  Future<void> _load() async {
    await _loadCases();
    await _loadMessages();
  }

  Future<void> _loadMessages() async {
    try {
      final rows = await SupaFlow.client
          .from('support_messages')
          .select('id, case_id, sender, agent_name, body, created_at, file_path, file_name, file_mime, file_blocked')
          .eq('merchant_id', _merchantId)
          .eq('customer_id', currentUserUid)
          .order('created_at', ascending: true)
          .limit(500);
      if (!mounted) return;
      final h = _hiddenAt;
      setState(() {
        _msgs
          ..clear()
          ..addAll((rows as List)
              .map((e) => Map<String, dynamic>.from(e))
              .where((e) => h == null ||
                  (DateTime.tryParse('${e['created_at']}')?.isAfter(h) ?? true)));
      });
      _msgCache[_merchantId] = List.of(_msgs);
      _toBottom();
    } catch (_) {}
  }

  void _add(Map<String, dynamic> m) {
    if (_msgs.any((x) => x['id'] == m['id'])) return;
    setState(() {
      _msgs.add(m);
      _msgs.sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
    });
    _msgCache[_merchantId] = List.of(_msgs);
    _toBottom();
  }

  void _toBottom() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
        }
      });

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _text.text).trim();
    if (text.isEmpty || _sending || _m == null) return;
    setState(() => _sending = true);
    try {
      final r = await SupaFlow.client
          .rpc('sp_support_send', params: {'p_merchant': _merchantId, 'p_body': text});
      if (preset == null) _text.clear();
      setState(() => _sending = false);
      await _load();
      if (r is Map && r['ai_should_reply'] == true) await _aiReply('${r['case_id']}');
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        _say(context, _err(e));
      }
    }
  }

  /// The AI answers after a short, human-like pause with a typing bubble.
  Future<void> _aiReply(String caseId) async {
    final rnd = math.Random();
    await Future.delayed(Duration(milliseconds: 600 + rnd.nextInt(700)));
    if (!mounted) return;
    setState(() => _typing = true);
    _toBottom();
    final started = DateTime.now();
    try {
      await SupaFlow.client.functions
          .invoke('schatzpay/support/ai-reply', body: {'case_id': caseId});
      final rows = await SupaFlow.client
          .from('support_messages')
          .select('body')
          .eq('case_id', caseId)
          .eq('sender', 'ai')
          .order('created_at', ascending: false)
          .limit(1);
      final len = (rows as List).isEmpty ? 60 : '${rows.first['body']}'.length;
      final want = (800 + len * 30 + rnd.nextInt(500)).clamp(1200, 6000);
      final spent = DateTime.now().difference(started).inMilliseconds;
      if (want > spent) await Future.delayed(Duration(milliseconds: want - spent));
    } catch (_) {}
    if (!mounted) return;
    setState(() => _typing = false);
    await _load();
  }

  /// Send a photo or document (only once an agent has joined).
  Future<void> _attach() async {
    final c = _open;
    if (c == null || c['status'] != 'answering' || _uploading) return;
    final res = await FilePicker.platform.pickFiles(withData: true);
    final f = res?.files.firstOrNull;
    if (f == null || f.bytes == null) return;
    if (f.size > 10 * 1024 * 1024) {
      if (mounted) _say(context, 'File is too large (max 10 MB)');
      return;
    }
    setState(() => _uploading = true);
    try {
      final safe = f.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final path = '${c['id']}/${DateTime.now().millisecondsSinceEpoch}_$safe';
      final mime = _mimeOf(f.extension);
      await SupaFlow.client.storage.from('support-files').uploadBinary(path, f.bytes!,
          fileOptions: FileOptions(contentType: mime, upsert: false));
      // Photos are checked for nudity before they are delivered.
      await SupaFlow.client.functions.invoke('schatzpay/support/send-file', body: {
        'case_id': c['id'],
        'path': path,
        'name': f.name,
        'mime': mime,
        'size': f.size,
      });
      await _load();
    } catch (e) {
      if (mounted) _say(context, _err(e));
    }
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _openFile(Map<String, dynamic> m) async {
    try {
      final url = await SupaFlow.client.storage
          .from('support-files')
          .createSignedUrl('${m['file_path']}', 600);
      await launchURL(url);
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  Future<void> _human() async {
    final c = _open;
    if (c == null) return;
    try {
      await SupaFlow.client.rpc('sp_support_request_human', params: {'p_case': c['id']});
      await _load();
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  // ---------------------------------------------------------------- UI
  Widget _welcome() {
    final m = _m!;
    final topics = ['Payment issue', 'Refund', 'My order', 'Something else'];
    return Center(
      child: Container(
        margin: const EdgeInsets.fromLTRB(24, 30, 24, 20),
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        constraints: const BoxConstraints(maxWidth: 460),
        decoration: BoxDecoration(
          color: _card,
          borderRadius: BorderRadius.circular(24),
          boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 16, offset: Offset(0, 4))],
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _MerchantLogo(m: m, size: 64),
          const SizedBox(height: 12),
          Text('Welcome to ${m['name']} Support',
              textAlign: TextAlign.center,
              style: TextStyle(color: _ink, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text(
              '${m['description'] ?? ''}'.trim().isNotEmpty
                  ? '${m['description']}'
                  : 'We\'re here to help. Pick a topic or type your question below.',
              textAlign: TextAlign.center,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: _soft, fontSize: 14.5, height: 1.4)),
          const SizedBox(height: 18),
          for (final t in topics)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: _sending ? null : () => _send(t),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  decoration: BoxDecoration(color: _tint, borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    Expanded(
                        child: Text(t,
                            style: TextStyle(
                                color: _deepText, fontWeight: FontWeight.w700, fontSize: 15.5))),
                    Icon(Icons.chevron_right_rounded, color: _deepText),
                  ]),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _bubble(Map<String, dynamic> msg) {
    final s = '${msg['sender']}';
    final t = DateTime.tryParse('${msg['created_at']}')?.toLocal();
    if (s == 'system') {
      return Center(
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: _card.withOpacity(0.92), borderRadius: BorderRadius.circular(12)),
          child: Text('${msg['body']}',
              textAlign: TextAlign.center, style: TextStyle(color: _soft, fontSize: 12.5)),
        ),
      );
    }
    final mine = s == 'customer';
    final who = s == 'ai' ? '${_m?['name']} Assistant' : (s == 'agent' ? '${msg['agent_name'] ?? 'Support'}' : null);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 7),
        decoration: BoxDecoration(
          color: mine ? const Color(0xFF935CCC) : _card,
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(mine ? 18 : 4),
            bottomRight: Radius.circular(mine ? 4 : 18),
          ),
          boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 4, offset: Offset(0, 1))],
        ),
        child: Column(crossAxisAlignment: mine ? CrossAxisAlignment.end : CrossAxisAlignment.start, children: [
          if (who != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(s == 'ai' ? Icons.smart_toy_outlined : Icons.support_agent_rounded, size: 15, color: _accentText),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(who, style: TextStyle(color: _accentText, fontSize: 12.5, fontWeight: FontWeight.w800)),
                ),
              ]),
            ),
          if ('${msg['file_blocked'] ?? ''}'.isNotEmpty)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.block_rounded, size: 18, color: mine ? Colors.white : const Color(0xFFD32F2F)),
              const SizedBox(width: 8),
              Flexible(
                child: Text('${msg['file_blocked']}',
                    style: TextStyle(
                        color: mine ? Colors.white : _ink, fontSize: 14.5, fontStyle: FontStyle.italic)),
              ),
            ])
          else if ('${msg['file_path'] ?? ''}'.isNotEmpty)
            InkWell(
              onTap: () => _openFile(msg),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                    '${msg['file_mime']}'.startsWith('image/')
                        ? Icons.image_outlined
                        : Icons.insert_drive_file_outlined,
                    color: mine ? Colors.white : _accentText),
                const SizedBox(width: 8),
                Flexible(
                  child: Text('${msg['file_name'] ?? 'File'}',
                      style: TextStyle(
                          color: mine ? Colors.white : _ink,
                          fontSize: 15,
                          decoration: TextDecoration.underline)),
                ),
              ]),
            )
          else
            SelectableText('${msg['body']}',
                style: TextStyle(color: mine ? Colors.white : _ink, fontSize: 15.5, height: 1.35)),
          if (t != null)
            Padding(
              padding: const EdgeInsets.only(top: 3),
              child: Text(DateFormat('h:mm a').format(t),
                  style: TextStyle(color: mine ? Colors.white70 : _soft, fontSize: 11)),
            ),
        ]),
      ),
    );
  }

  /// A small gap and label where a new case starts.
  Widget _newCase(Map<String, dynamic>? c, DateTime? at) => Padding(
        padding: const EdgeInsets.only(top: 26, bottom: 8),
        child: Row(children: [
          Expanded(child: Divider(color: _line)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
                '${at == null ? 'New conversation' : DateFormat('d MMM yyyy').format(at)}'
                '${c?['case_no'] != null ? '  ·  ${c!['case_no']}' : ''}',
                style: TextStyle(color: _soft, fontSize: 11.5)),
          ),
          Expanded(child: Divider(color: _line)),
        ]),
      );

  Widget _typingBubble() => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(18)),
          child: const _Dots(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    if (_notFound) {
      return Scaffold(
        appBar: AppBar(backgroundColor: _card, iconTheme: IconThemeData(color: _ink)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(30),
            child: Text('This business support page was not found or is not available yet.',
                textAlign: TextAlign.center, style: TextStyle(color: _soft, fontSize: 15)),
          ),
        ),
      );
    }
    final m = _m;
    final open = _open;
    final items = <Widget>[];
    String? lastCase;
    for (final msg in _msgs) {
      final cid = '${msg['case_id']}';
      if (cid != lastCase) {
        items.add(_newCase(_cases[cid], DateTime.tryParse('${msg['created_at']}')?.toLocal()));
        lastCase = cid;
      }
      items.add(_bubble(msg));
    }
    final canSend = _text.text.trim().isNotEmpty && !_sending;
    return Scaffold(
      backgroundColor: _page,
      body: Column(children: [
        Container(
          color: _card,
          padding: EdgeInsets.fromLTRB(4, top + 6, 12, 10),
          child: Row(children: [
            IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: _ink, size: 28),
              onPressed: () => Navigator.of(context).canPop()
                  ? Navigator.of(context).pop()
                  : context.go('/'),
            ),
            if (m != null) _MerchantLogo(m: m, size: 46),
            const SizedBox(width: 10),
            Expanded(
              child: m == null
                  ? const SizedBox()
                  : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _nameWithTick(m, TextStyle(color: _ink, fontSize: 17.5, fontWeight: FontWeight.w800)),
                      Text(
                          _typing
                              ? 'typing…'
                              : switch ('${open?['status']}') {
                                  'waiting' => 'Waiting for an agent',
                                  'answering' => 'Agent connected',
                                  'pending' => 'Case open',
                                  _ => 'Customer Support',
                                },
                          style: TextStyle(color: _typing ? _accentText : _soft, fontSize: 13)),
                    ]),
            ),
          ]),
        ),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              image: DecorationImage(
                image: const NetworkImage(_wallpaper),
                fit: BoxFit.cover,
                opacity: Theme.of(context).brightness == Brightness.dark ? 0.2 : 0.55,
              ),
            ),
            child: m == null
                ? const Center(child: CircularProgressIndicator(color: _brand))
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    children: [
                      _welcome(),
                      ...items,
                      if (_typing) _typingBubble(),
                    ],
                  ),
          ),
        ),
        if (open != null && open['status'] == 'ai' && !_typing)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextButton.icon(
              onPressed: _human,
              icon: const Icon(Icons.support_agent_rounded, color: _brand),
              label: Text('Talk to a person',
                  style: TextStyle(color: _accentText, fontWeight: FontWeight.w700)),
            ),
          ),
        Container(
          padding: EdgeInsets.fromLTRB(12, 6, 12, MediaQuery.paddingOf(context).bottom + 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Container(
                padding: EdgeInsets.only(left: open?['status'] == 'answering' ? 2 : 18, right: 18),
                decoration: BoxDecoration(
                  color: _card,
                  borderRadius: BorderRadius.circular(30),
                  boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 2))],
                ),
                child: Row(children: [
                  // Attach: only once an agent has joined the chat.
                  if (open?['status'] == 'answering')
                    IconButton(
                      onPressed: _uploading ? null : _attach,
                      icon: _uploading
                          ? const SizedBox(
                              width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _brand))
                          : Icon(Icons.attach_file_rounded, color: _ink),
                    ),
                  Expanded(child: TextField(
                  controller: _text,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: 4000,
                  enabled: m != null,
                  textCapitalization: TextCapitalization.sentences,
                  style: TextStyle(color: _ink, fontSize: 15.5),
                  decoration: InputDecoration(
                    hintText: 'Ask me anything…',
                    hintStyle: TextStyle(color: _soft),
                    counterText: '',
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    disabledBorder: InputBorder.none,
                  ),
                )),
                ]),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              customBorder: const CircleBorder(),
              onTap: canSend ? () => _send() : null,
              child: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(shape: BoxShape.circle, color: canSend ? _brand : _line),
                child: _sending
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : const Icon(Icons.send_rounded, color: Colors.white, size: 22),
              ),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _Dots extends StatefulWidget {
  const _Dots();

  @override
  State<_Dots> createState() => _DotsState();
}

class _DotsState extends State<_Dots> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
          for (var i = 0; i < 3; i++)
            Builder(builder: (_) {
              final t = (_c.value - i * 0.18) % 1.0;
              final up = t < 0.35 ? math.sin(t / 0.35 * math.pi) : 0.0;
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2.5),
                child: Transform.translate(
                  offset: Offset(0, -4 * up),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: Color.lerp(const Color(0xFFB9A6E6), _brand, up),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              );
            }),
        ]),
      );
}
