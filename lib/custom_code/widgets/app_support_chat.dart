// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports custom actions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:intl/intl.dart';
import '/auth/supabase_auth/auth_util.dart';

// ===================================================================
// SchatzApp support chat (Help & Support > Contact Support, and Wallet >
// Help & Support > Chat with support). Works like a business support chat:
// the user taps a topic or types, the SchatzApp assistant replies first,
// and a person from the SchatzApp team takes over when needed.
// ===================================================================

const _brand = Color(0xFF7B3FE4);
const _deep = Color(0xFF4B22B5);
Color get _ink => AppPalette.c(0xFF1B1230);
Color get _soft => AppPalette.c(0xFF6B6480);
Color get _page => AppPalette.c(0xFFFBF3EC);
Color get _card => AppPalette.c(0xFFFFFFFF);
Color get _tint => AppPalette.c(0xFFF2EAFD);
Color get _line => AppPalette.c(0xFFE4DAEF);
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
    'Type a message',
    'Files can be sent once an agent has joined',
    'File is too large (max 10 MB)',
    'Chat not found',
  ]) {
    if (m.contains(k)) return k;
  }
  return serverErrorText(e);
}

String _mime(String? ext) => switch ((ext ?? '').toLowerCase()) {
      'jpg' || 'jpeg' => 'image/jpeg',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'heic' => 'image/heic',
      'pdf' => 'application/pdf',
      'txt' => 'text/plain',
      'doc' => 'application/msword',
      'docx' => 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      _ => 'application/octet-stream',
    };

class AppSupportChatPage extends StatefulWidget {
  const AppSupportChatPage({super.key, this.width, this.height, this.wallet = false});
  final double? width;
  final double? height;

  /// Opened from the wallet: wallet topics first.
  final bool wallet;

  @override
  State<AppSupportChatPage> createState() => _AppSupportChatPageState();
}

class _AppSupportChatPageState extends State<AppSupportChatPage> {
  final List<Map<String, dynamic>> _msgs = [];
  final Map<String, Map<String, dynamic>> _cases = {};
  final _text = TextEditingController();
  final _scroll = ScrollController();
  RealtimeChannel? _ch;
  bool _loading = true;
  bool _sending = false;
  bool _typing = false;
  bool _uploading = false;
  String? _topic;

  // Opened before: show the chat at once, then refresh.
  static List<Map<String, dynamic>>? _msgCache;
  static Map<String, Map<String, dynamic>>? _caseCache;

  List<String> get _topics => widget.wallet
      ? const ['Wallet & payments', 'Top up', 'Sending or receiving money', 'Gift cards', 'Account', 'Other']
      : const ['Account', 'Chats & calls', 'Stories', 'Wallet & payments', 'Privacy & security', 'Other'];

  Map<String, dynamic>? get _open {
    for (final c in _cases.values) {
      if (['ai', 'waiting', 'answering'].contains(c['status'])) return c;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    if (_msgCache != null) {
      _msgs.addAll(_msgCache!);
      _cases.addAll(_caseCache ?? const {});
      _loading = false;
      _toBottom();
    }
    _listen();
    _load();
  }

  @override
  void dispose() {
    _ch?.unsubscribe();
    _text.dispose();
    _scroll.dispose();
    SupaFlow.client.rpc('app_support_mark_read').catchError((_) => null);
    super.dispose();
  }

  void _listen() {
    _ch = SupaFlow.client
        .channel('app-support-$currentUserUid')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'app_support_messages',
          filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq, column: 'user_id', value: currentUserUid),
          callback: (p) {
            final row = Map<String, dynamic>.from(p.newRecord);
            if (row['sender'] != 'user' && _typing) return; // shown after the typing pause
            _add(row);
            if (row['sender'] != 'user') _loadCases();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'app_support_cases',
          filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq, column: 'user_id', value: currentUserUid),
          callback: (_) => _loadCases(),
        )
        .subscribe();
  }

  Future<void> _load() async {
    await Future.wait([_loadCases(), _loadMessages()]);
    if (mounted) setState(() => _loading = false);
    SupaFlow.client.rpc('app_support_mark_read').catchError((_) => null);
  }

  Future<void> _loadCases() async {
    try {
      final rows = await SupaFlow.client
          .from('app_support_cases')
          .select('id, case_no, status, topic, assigned_name, created_at')
          .eq('user_id', currentUserUid);
      if (!mounted) return;
      setState(() {
        _cases
          ..clear()
          ..addAll({for (final r in rows as List) '${r['id']}': Map<String, dynamic>.from(r)});
      });
      _caseCache = Map.of(_cases);
    } catch (_) {}
  }

  Future<void> _loadMessages() async {
    try {
      final rows = await SupaFlow.client
          .from('app_support_messages')
          .select('id, case_id, sender, agent_name, body, created_at, file_path, file_name, file_mime')
          .eq('user_id', currentUserUid)
          .order('created_at', ascending: true)
          .limit(500);
      if (!mounted) return;
      setState(() {
        _msgs
          ..clear()
          ..addAll((rows as List).map((e) => Map<String, dynamic>.from(e)));
      });
      _msgCache = List.of(_msgs);
      _toBottom();
    } catch (_) {}
  }

  void _add(Map<String, dynamic> m) {
    if (_msgs.any((x) => x['id'] == m['id'])) return;
    setState(() {
      _msgs.add(m);
      _msgs.sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
    });
    _msgCache = List.of(_msgs);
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
    if (text.isEmpty || _sending) return;
    if (preset != null) _topic = preset;
    setState(() => _sending = true);
    try {
      final r = await SupaFlow.client.rpc('app_support_send', params: {
        'p_body': text,
        'p_topic': _open == null ? (_topic ?? (widget.wallet ? 'Wallet & payments' : null)) : null,
      });
      if (preset == null) _text.clear();
      setState(() => _sending = false);
      await _loadCases();
      await _loadMessages();
      if (r is Map && r['ai_should_reply'] == true) await _aiReply('${r['case_id']}');
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        _say(context, _err(e));
      }
    }
  }

  /// The assistant answers after a short, human-like pause with a typing bubble.
  Future<void> _aiReply(String caseId) async {
    final rnd = math.Random();
    await Future.delayed(Duration(milliseconds: 600 + rnd.nextInt(700)));
    if (!mounted) return;
    setState(() => _typing = true);
    _toBottom();
    final started = DateTime.now();
    try {
      await SupaFlow.client.functions.invoke('schatzpay/app-support/ai-reply', body: {'case_id': caseId});
      final rows = await SupaFlow.client
          .from('app_support_messages')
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
    await _loadCases();
    await _loadMessages();
  }

  Future<void> _human() async {
    final c = _open;
    if (c == null) return;
    try {
      await SupaFlow.client.rpc('app_support_request_human', params: {'p_case': c['id']});
      await _loadCases();
      await _loadMessages();
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  /// Photo or document, once an agent has joined the chat.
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
      final mime = _mime(f.extension);
      await SupaFlow.client.storage.from('app-support-files').uploadBinary(path, f.bytes!,
          fileOptions: FileOptions(contentType: mime, upsert: false));
      await SupaFlow.client.rpc('app_support_send_file', params: {
        'p_case': c['id'],
        'p_path': path,
        'p_name': f.name,
        'p_mime': mime,
        'p_size': f.size,
      });
      await _loadMessages();
    } catch (e) {
      if (mounted) _say(context, _err(e));
    }
    if (mounted) setState(() => _uploading = false);
  }

  Future<void> _openFile(Map<String, dynamic> m) async {
    try {
      final url = await SupaFlow.client.storage
          .from('app-support-files')
          .createSignedUrl('${m['file_path']}', 600);
      await launchURL(url);
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  // ---------------------------------------------------------------- UI
  Widget _logo(double size) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(colors: [Color(0xFF935CCC), Color(0xFF5B2BE0)]),
        ),
        padding: EdgeInsets.all(size * 0.2),
        child: Image.asset('assets/images/White_Interlocking_Hexagonal_S_Logo.png',
            errorBuilder: (_, __, ___) => Icon(Icons.support_agent_rounded, color: Colors.white, size: size * 0.5)),
      );

  Widget _welcome() {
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
          _logo(64),
          const SizedBox(height: 12),
          Text(widget.wallet ? 'SchatzWallet Support' : 'SchatzApp Support',
              textAlign: TextAlign.center,
              style: TextStyle(color: _ink, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          Text('We\'re here to help. Pick a topic or type your question below.',
              textAlign: TextAlign.center, style: TextStyle(color: _soft, fontSize: 14.5, height: 1.4)),
          const SizedBox(height: 18),
          for (final t in _topics)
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
                            style: TextStyle(color: _deepText, fontWeight: FontWeight.w700, fontSize: 15.5))),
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
          child: Text('${msg['body']}', textAlign: TextAlign.center, style: TextStyle(color: _soft, fontSize: 12.5)),
        ),
      );
    }
    final mine = s == 'user';
    final who = s == 'ai' ? 'SchatzApp Assistant' : (s == 'agent' ? '${msg['agent_name'] ?? 'Support'}' : null);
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
          if ('${msg['file_path'] ?? ''}'.isNotEmpty)
            InkWell(
              onTap: () => _openFile(msg),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon('${msg['file_mime']}'.startsWith('image/') ? Icons.image_outlined : Icons.insert_drive_file_outlined,
                    color: mine ? Colors.white : _accentText),
                const SizedBox(width: 8),
                Flexible(
                  child: Text('${msg['file_name'] ?? 'File'}',
                      style: TextStyle(
                          color: mine ? Colors.white : _ink, fontSize: 15, decoration: TextDecoration.underline)),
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

  Widget _newCase(Map<String, dynamic>? c, DateTime? at) => Padding(
        padding: const EdgeInsets.only(top: 26, bottom: 8),
        child: Row(children: [
          Expanded(child: Divider(color: _line)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
                '${at == null ? 'New conversation' : DateFormat('d MMM yyyy').format(at)}'
                '${c?['case_no'] != null ? '  ·  ${c!['case_no']}' : ''}'
                '${'${c?['topic'] ?? ''}'.isNotEmpty ? '  ·  ${c!['topic']}' : ''}',
                style: TextStyle(color: _soft, fontSize: 11.5)),
          ),
          Expanded(child: Divider(color: _line)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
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
    final answering = open?['status'] == 'answering';
    return Scaffold(
      backgroundColor: _page,
      body: Column(children: [
        Container(
          color: _card,
          padding: EdgeInsets.fromLTRB(4, top + 6, 12, 10),
          child: Row(children: [
            IconButton(
              icon: Icon(Icons.arrow_back_rounded, color: _ink, size: 28),
              onPressed: () => Navigator.of(context).canPop() ? Navigator.of(context).pop() : context.go('/'),
            ),
            _logo(44),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(widget.wallet ? 'SchatzWallet Support' : 'SchatzApp Support',
                    style: TextStyle(color: _ink, fontSize: 17.5, fontWeight: FontWeight.w800)),
                Text(
                    _typing
                        ? 'typing…'
                        : switch ('${open?['status']}') {
                            'waiting' => 'Waiting for an agent',
                            'answering' => '${open?['assigned_name'] ?? 'Agent'} is helping you',
                            'ai' => 'Assistant',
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
            child: _loading
                ? const Center(child: CircularProgressIndicator(color: _brand))
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    children: [
                      _welcome(),
                      ...items,
                      if (_typing)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                            decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(18)),
                            child: const _Dots(),
                          ),
                        ),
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
              label: Text('Talk to a person', style: TextStyle(color: _accentText, fontWeight: FontWeight.w700)),
            ),
          ),
        Container(
          padding: EdgeInsets.fromLTRB(12, 6, 12, MediaQuery.paddingOf(context).bottom + 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Container(
                padding: EdgeInsets.only(left: answering ? 2 : 18, right: 18),
                decoration: BoxDecoration(
                  color: _card,
                  borderRadius: BorderRadius.circular(30),
                  boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 2))],
                ),
                child: Row(children: [
                  // Attach: only once an agent has joined the chat.
                  if (answering)
                    IconButton(
                      onPressed: _uploading ? null : _attach,
                      icon: _uploading
                          ? const SizedBox(
                              width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: _brand))
                          : Icon(Icons.attach_file_rounded, color: _ink),
                    ),
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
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
                    ),
                  ),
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
