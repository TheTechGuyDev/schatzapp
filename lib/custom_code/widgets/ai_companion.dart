// Automatic FlutterFlow imports
import '/custom_code/widgets/app_palette.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports custom actions
import 'package:flutter/material.dart' hide RepeatMode;
import 'app_tr.dart';
import 'chat_drawer_list.dart' show ChatDrawerList;
import 'glass_nav_bar.dart' show DrawerNavBar, navBarBottom;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:math' as math;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '/auth/supabase_auth/auth_util.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '/wallet/wallet_p_i_n/wallet_p_i_n_widget.dart';

// ===================================================================
// Schatz AI Companion
//   AiCompanion.open(context)  -> the right screen for this user:
//     not subscribed            -> intro + plan (screen 1)
//     subscribed, no companion  -> customize (screen 2)
//     subscribed + companion    -> companion chat
// ===================================================================

// Design colours (light). AppPalette.c() gives the dark-mode partner.
const _deep = Color(0xFF4B22B5);
const _mid = Color(0xFF6A35D8);
const _brand = Color(0xFF7B3FE4);
const _gold = Color(0xFFF5B83D);
Color get _ink => AppPalette.c(0xFF1B1230);
Color get _soft => AppPalette.c(0xFF6B6480);
Color get _page => AppPalette.c(0xFFF7F4FD);
Color get _card => AppPalette.c(0xFFFFFFFF);
Color get _tint => AppPalette.c(0xFFF2EEF8);
Color get _line => AppPalette.c(0xFFE4DAEF);
Color get _chosen => AppPalette.c(0xFFE9DDF5);

const _planId = 'ai_companion';
const _fn = 'ai-companion';

const _gradient = LinearGradient(
  colors: [_deep, _brand],
  begin: Alignment.centerLeft,
  end: Alignment.centerRight,
);

void _say(BuildContext context, String t) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(t)));

String _naira(num v) => '₦${NumberFormat('#,##0').format(v)}';

/// The 4 companion types, as in the design.
class _Kind {
  final String id, title, sub;
  final IconData icon;
  final Color color;
  const _Kind(this.id, this.title, this.sub, this.icon, this.color);
}

const _kinds = [
  _Kind('boyfriend', 'AI Boyfriend', 'Your loyal partner',
      Icons.favorite_rounded, Color(0xFF1E4FD8)),
  _Kind('girlfriend', 'AI Girlfriend', 'Your caring companion',
      Icons.favorite_rounded, Color(0xFFF0569B)),
  _Kind('male_friend', 'AI Male Best Friend', 'Your always there bro',
      Icons.people_alt_rounded, Color(0xFF2F80ED)),
  _Kind('female_friend', 'AI Female Best Friend', 'Your supportive sis',
      Icons.people_alt_rounded, Color(0xFF7B3FE4)),
];

_Kind _kind(String id) =>
    _kinds.firstWhere((k) => k.id == id, orElse: () => _kinds[1]);


// ------------------------------------------------------------------
// Look: chat themes (same as normal chats) and profile pictures
// ------------------------------------------------------------------
class _AiTheme {
  final Color sender, receiver;
  final String wallpaper;
  const _AiTheme(this.sender, this.receiver, this.wallpaper);
}

const _aiThemes = <String, _AiTheme>{
  'theme1': _AiTheme(Color(0xFFED50E4), Color(0xFFF1F5F9),
      'https://storage.googleapis.com/flutterflow-io-6f20.appspot.com/projects/nexu-xidy5i/assets/hs3ncoawy90q/schatzapp_wallpaper..png'),
  'theme2': _AiTheme(Color(0xFFED50E4), Color(0xFFF1F5F9),
      'https://storage.googleapis.com/flutterflow-io-6f20.appspot.com/projects/nexu-xidy5i/assets/okzb2earxxuk/.4.png'),
  'theme3': _AiTheme(Color(0xFF3B82F6), Color(0xFFFFFFFF),
      'https://storage.googleapis.com/flutterflow-io-6f20.appspot.com/projects/nexu-xidy5i/assets/pt8bmcae9po5/schatzapp_wallpaper.3.png'),
  'theme4': _AiTheme(Color(0xFF0E8BAB), Color(0xFFE2E8F0),
      'https://storage.googleapis.com/flutterflow-io-6f20.appspot.com/projects/nexu-xidy5i/assets/f3oes5poj8fa/schatzapp_wallpaper.2.png'),
  'theme5': _AiTheme(Color(0xFF935CCC), Color(0xFFF0F0F0),
      'https://storage.googleapis.com/flutterflow-io-6f20.appspot.com/projects/nexu-xidy5i/assets/f62pmt3pghhs/schatzapp_wallpaper.png'),
};

_AiTheme _themeOf(Map<String, dynamic> c) =>
    _aiThemes['${c['chat_theme']}'] ?? _aiThemes['theme3']!;

const _avatarBucket = 'ai-companion-avatars';

String _ageKey(String a) => a == '46+' ? '46plus' : a;

bool _isFriend(String kind) => kind == 'male_friend' || kind == 'female_friend';

String _genderOf(String kind) =>
    kind == 'girlfriend' || kind == 'female_friend' ? 'female' : 'male';

/// Default pictures to try, best first: for a best friend the two-person
/// picture (the user's region + the friend's region), then the single one.
List<String> _defaultAvatarUrls(Map<String, dynamic> c, String? userRegion) {
  final kind = '${c['kind']}';
  final g = _genderOf(kind);
  final r = '${c['region'] ?? 'africa'}';
  final a = _ageKey('${c['age_range'] ?? '26-35'}');
  final store = SupaFlow.client.storage.from(_avatarBucket);
  final out = <String>[];
  if (_isFriend(kind) && userRegion != null && userRegion.isNotEmpty) {
    final pair = [userRegion, r]..sort();
    out.add(store.getPublicUrl('pair/${g}_${pair[0]}_${pair[1]}_$a.jpg'));
  }
  out.add(store.getPublicUrl('single/${g}_${r}_$a.jpg'));
  return out;
}

class _AiLook {
  static String? _region;
  static bool _regionAsked = false;
  static final Map<String, String> _own = {}; // avatar path -> signed url

  /// The user's region from their verified wallet (cached).
  static Future<String?> userRegion() async {
    if (_regionAsked) return _region;
    try {
      final r = await SupaFlow.client.rpc('my_plan_eligibility');
      if (r is Map && r['region'] != null) _region = '${r['region']}';
      _regionAsked = true;
    } catch (_) {}
    return _region;
  }

  static Future<String?> ownUrl(String path) async {
    if (_own.containsKey(path)) return _own[path];
    try {
      final u = await SupaFlow.client.storage
          .from('ai-companion')
          .createSignedUrl(path, 60 * 60 * 12);
      _own[path] = u;
      return u;
    } catch (_) {
      return null;
    }
  }
}

const _ages = ['18-25', '26-35', '36-45', '46+'];

const _regions = [
  ('africa', 'Africa', '🌍'),
  ('europe', 'Europe', '🌐'),
  ('asia', 'Asia', '🌏'),
];

const _traits = [
  ('stubborn', 'Stubborn', '👑'),
  ('lovely', 'Lovely', '❤️'),
  ('romantic', 'Romantic', '💞'),
  ('nonchalant', 'Nonchalant', '🔥'),
  ('wise', 'Wise', '💡'),
  ('jealous', 'Jealous', '😡'),
  ('funny', 'Funny', '😂'),
  ('jovial', 'Jovial', '😃'),
  ('calm', 'Calm', '🪷'),
  ('supportive', 'Supportive', '🤝'),
  ('intelligent', 'Intelligent', '🧠'),
  ('confident', 'Confident', '🏆'),
];
const _maxTraits = 3;

/// Purple text becomes white in dark mode.
Color get _accentText => AppPalette.dark ? Colors.white : _brand;
Color get _deepText => AppPalette.dark ? Colors.white : _deep;

/// A default name that fits the type and region. Users can rename later.
String _defaultName(String kind, String region) {
  const names = {
    'boyfriend': {'africa': 'Tobi', 'europe': 'Liam', 'asia': 'Kenji'},
    'girlfriend': {'africa': 'Amara', 'europe': 'Sophia', 'asia': 'Mei'},
    'male_friend': {'africa': 'Chidi', 'europe': 'Jake', 'asia': 'Arjun'},
    'female_friend': {'africa': 'Zainab', 'europe': 'Emma', 'asia': 'Aiko'},
  };
  return names[kind]?[region] ?? 'Schatz AI';
}

/// Reads the edge function reply into a Map, whatever shape it came in.
Map<String, dynamic> _asMap(dynamic d) {
  if (d is String) {
    try {
      d = jsonDecode(d);
    } catch (_) {}
  }
  return d is Map ? Map<String, dynamic>.from(d) : <String, dynamic>{};
}

String _fnError(Object e) {
  if (e is FunctionException) {
    final m = _asMap(e.details);
    final msg = '${m['message'] ?? m['error'] ?? ''}'.trim();
    if (msg.isNotEmpty) return msg;
    if (e.status == 404) {
      return 'AI Companion is not switched on yet. Please try again later.';
    }
  }
  return serverErrorText(e);
}

// ===================================================================
// STATE + ENTRY POINT
// ===================================================================

class AiCompanion {
  /// Subscription end date, or null when not subscribed / expired.
  static Future<DateTime?> activeUntil() async {
    try {
      final r = await SupaFlow.client
          .from('user_subscriptions')
          .select('expires_at')
          .eq('user_id', currentUserUid)
          .eq('plan_id', _planId)
          .maybeSingle();
      final t = DateTime.tryParse('${r?['expires_at'] ?? ''}')?.toLocal();
      if (t == null || t.isBefore(DateTime.now())) return null;
      return t;
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> companion() async {
    try {
      final r = await SupaFlow.client
          .from('ai_companions')
          .select()
          .eq('user_id', currentUserUid)
          .maybeSingle();
      return r == null ? null : Map<String, dynamic>.from(r);
    } catch (_) {
      return null;
    }
  }

  static Future<num> price() async {
    try {
      final r = await SupaFlow.client
          .from('subscription_plans')
          .select('price_ngn')
          .eq('id', _planId)
          .eq('months', 1)
          .maybeSingle();
      return (r?['price_ngn'] as num?) ?? 4000;
    } catch (_) {
      return 4000;
    }
  }

  /// Opens the right AI Companion screen for this user.
  static Future<void> open(BuildContext context) async {
    final results = await Future.wait([activeUntil(), companion()]);
    final until = results[0] as DateTime?;
    final comp = results[1] as Map<String, dynamic>?;
    if (!context.mounted) return;
    final nav = Navigator.of(context);
    if (comp != null) {
      // Chat stays readable after the plan ends; sending asks to renew.
      nav.push(MaterialPageRoute(
          builder: (_) => AiCompanionChatPage(companion: comp)));
    } else if (until != null) {
      nav.push(MaterialPageRoute(
          builder: (_) => const AiCompanionCustomizePage(kind: 'girlfriend')));
    } else {
      nav.push(MaterialPageRoute(builder: (_) => const AiCompanionIntroPage()));
    }
  }

  /// Pays for one month from SchatzWallet (wallet PIN first). True when paid.
  static Future<bool> subscribe(BuildContext context) async {
    final ngn = await price();
    double sfz = 0;
    try {
      final rate = await callFxRate('NGN', 'EUR');
      sfz = ngn * rate * 100;
    } catch (_) {}
    if (!context.mounted) return false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        icon: const Text('👑', style: TextStyle(fontSize: 38)),
        title: Text(tr('Schatz AI Companion'),
            style: TextStyle(color: _ink, fontWeight: FontWeight.w800)),
        content: Text(
          'Pay ${_naira(ngn)}${sfz > 0 ? ' (about ${NumberFormat('#,##0.##').format(sfz)} SFZ)' : ''} '
          'from your SchatzWallet for 1 month of AI Companion?',
          textAlign: TextAlign.center,
          style: TextStyle(color: _soft, fontSize: 15, height: 1.4),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Cancel'), style: TextStyle(color: _soft))),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Pay now'),
                  style: TextStyle(
                      color: _accentText, fontWeight: FontWeight.w700))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;

    // Wallet PIN (marks the wallet as verified for a few minutes).
    FFAppState().walletPinBuffer = '';
    FFAppState().walletPinResult = false;
    await showModalBottomSheet(
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      enableDrag: false,
      context: context,
      builder: (c) => Padding(
        padding: MediaQuery.viewInsetsOf(c),
        child: WalletPINWidget(onPinVerified: (_) async {}),
      ),
    );
    if (FFAppState().walletPinResult != true || !context.mounted) return false;

    try {
      final key =
          'sub-$_planId-$currentUserUid-${DateTime.now().millisecondsSinceEpoch}';
      final res = await SupaFlow.client.functions.invoke(_fn, body: {
        'action': 'subscribe',
        'plan': _planId,
        'months': 1,
        'idempotency_key': key,
      });
      final m = _asMap(res.data);
      if (m['success'] != true) {
        if (context.mounted) {
          _say(context, '${m['message'] ?? 'Payment did not go through'}');
        }
        return false;
      }
      if (context.mounted) {
        _say(context, 'AI Companion is active. Reference: ${m['reference']}');
      }
      return true;
    } catch (e) {
      if (context.mounted) _say(context, _fnError(e));
      return false;
    }
  }
}

/// The companion as a chat-list row (null when the user has none).
/// Keys match chat_list_view so it can be sorted with other chats.
/// When the AI Companion chat was last seen on this device. Replies that
/// arrive after it show as unread in the chat list, like a normal chat.
Future<void> markAiCompanionRead(String companionId) async {
  try {
    final p = await SharedPreferences.getInstance();
    await p.setString('ai_read_$companionId', DateTime.now().toUtc().toIso8601String());
  } catch (_) {}
}

Future<int> _aiUnread(String companionId) async {
  try {
    final p = await SharedPreferences.getInstance();
    final seen = p.getString('ai_read_$companionId');
    if (seen == null) {
      await markAiCompanionRead(companionId);
      return 0;
    }
    final r = await SupaFlow.client
        .from('ai_companion_messages')
        .select('id')
        .eq('companion_id', companionId)
        .neq('role', 'user')
        .gt('created_at', seen)
        .limit(99);
    return (r as List).length;
  } catch (_) {
    return 0;
  }
}

Future<Map<String, dynamic>?> aiCompanionListRow() async {
  final c = await AiCompanion.companion();
  if (c == null) return null;
  final unread = await _aiUnread('${c['id']}');
  Map<String, dynamic>? last;
  try {
    final r = await SupaFlow.client
        .from('ai_companion_messages')
        .select('role, content, image_path, created_at')
        .eq('companion_id', c['id'])
        .order('created_at', ascending: false)
        .limit(1)
        .maybeSingle();
    if (r != null) last = Map<String, dynamic>.from(r);
  } catch (_) {}
  String preview;
  if (last == null) {
    preview = 'Say hi to ${c['name']} 👋';
  } else {
    final text = '${last['content'] ?? ''}'.trim();
    final photo = '${last['image_path'] ?? ''}'.isNotEmpty;
    final body = text.isNotEmpty ? text : (photo ? '📷 Photo' : '');
    preview = last['role'] == 'user' ? 'You: $body' : body;
  }
  return {
    'conversation_id': 'ai-companion:${c['id']}',
    'type': 'ai',
    'companion': c,
    'display_name': '${c['name']}',
    'last_message_content': preview,
    'last_message_at': last?['created_at'] ?? c['created_at'],
    'is_pinned': c['pinned_at'] != null,
    'is_archived': c['archived'] == true,
    'unread_count': unread,
  };
}

/// Long-press preview for the AI Companion row: header, latest messages on
/// the companion's theme, then Archive and Pin.
Future<void> openAiCompanionPreview(BuildContext context, Map<String, dynamic> row,
        {required Future<void> Function() onChanged}) =>
    showDialog(
      context: context,
      barrierColor: Colors.black54,
      builder: (_) => AiCompanionPreviewCard(row: row, onChanged: onChanged),
    );

class AiCompanionPreviewCard extends StatefulWidget {
  const AiCompanionPreviewCard({super.key, required this.row, required this.onChanged});
  final Map<String, dynamic> row;
  final Future<void> Function() onChanged;

  @override
  State<AiCompanionPreviewCard> createState() => _AiCompanionPreviewCardState();
}

class _AiCompanionPreviewCardState extends State<AiCompanionPreviewCard> {
  List<Map<String, dynamic>>? _msgs;
  late final Map<String, dynamic> _c = Map<String, dynamic>.from(widget.row['companion'] as Map);

  @override
  void initState() {
    super.initState();
    SupaFlow.client
        .from('ai_companion_messages')
        .select('id, role, content, image_path, created_at')
        .eq('companion_id', '${_c['id']}')
        .order('created_at', ascending: false)
        .limit(20)
        .then((r) {
      if (mounted) {
        setState(() => _msgs = [for (final e in (r as List).reversed) Map<String, dynamic>.from(e)]);
      }
    }).catchError((_) {
      if (mounted) setState(() => _msgs = []);
    });
  }

  Future<void> _flag({bool? pin, bool? archive}) async {
    Navigator.pop(context);
    try {
      await SupaFlow.client.rpc('ai_companion_set_flags',
          params: {'p_pinned': pin, 'p_archived': archive});
    } catch (_) {}
    await widget.onChanged();
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 16),
          child: Row(children: [
            Icon(icon, color: AppPalette.black87, size: 22),
            const SizedBox(width: 14),
            Text(label, style: TextStyle(color: AppPalette.black87, fontSize: 14.5)),
          ]),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.sizeOf(context).height * 0.78;
    final th = _themeOf(_c);
    final pinned = widget.row['is_pinned'] == true;
    final archived = widget.row['is_archived'] == true;
    final msgs = _msgs;
    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: MediaQuery.sizeOf(context).width * 0.86,
          constraints: BoxConstraints(maxHeight: maxH),
          decoration: BoxDecoration(
            color: AppPalette.surface,
            borderRadius: BorderRadius.circular(22),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 18)],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              InkWell(
                onTap: () async {
                  Navigator.pop(context);
                  await openAiCompanionChat(context, _c);
                  await widget.onChanged();
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(children: [
                    AiCompanionAvatar(companion: _c, size: 36, badge: false),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Row(children: [
                        Flexible(
                          child: Text('${_c['name']}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                        ),
                        aiCompanionTag(),
                      ]),
                    ),
                    Icon(Icons.chevron_right, color: AppPalette.black38),
                  ]),
                ),
              ),
              SizedBox(
                height: maxH * 0.5,
                child: Container(
                  decoration: BoxDecoration(
                    image: DecorationImage(image: NetworkImage(th.wallpaper), fit: BoxFit.cover),
                  ),
                  child: msgs == null
                      ? const Center(child: CircularProgressIndicator(color: _brand))
                      : msgs.isEmpty
                          ? Center(
                              child: Text('Say hi to ${_c['name']} 👋',
                                  style: const TextStyle(color: Colors.black54)))
                          : ListView(
                              reverse: true,
                              padding: const EdgeInsets.all(12),
                              children: [
                                for (final m in msgs.reversed)
                                  Align(
                                    alignment: m['role'] == 'user'
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: Container(
                                      margin: const EdgeInsets.symmetric(vertical: 3),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                      constraints: BoxConstraints(
                                          maxWidth: MediaQuery.sizeOf(context).width * 0.6),
                                      decoration: BoxDecoration(
                                        color: m['role'] == 'user' ? th.sender : th.receiver,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Text(
                                        '${m['content'] ?? ''}'.trim().isNotEmpty
                                            ? '${m['content']}'
                                            : '📷 Photo',
                                        maxLines: 6,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            color: m['role'] == 'user' ? Colors.white : Colors.black87,
                                            fontSize: 14),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                ),
              ),
              _action(archived ? Icons.unarchive_outlined : Icons.archive_outlined,
                  archived ? 'Unarchive' : 'Archive', () => _flag(archive: !archived)),
              Divider(height: 1, thickness: 1, color: AppPalette.c(0xFFEDEDED)),
              _action(pinned ? Icons.push_pin : Icons.push_pin_outlined, pinned ? 'Unpin' : 'Pin',
                  () => _flag(pin: !pinned)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Round companion picture: the user's own picture, else the default
/// picture for the companion's type, region and age, else the first letter.
class AiCompanionAvatar extends StatefulWidget {
  const AiCompanionAvatar(
      {super.key,
      required this.companion,
      this.size = 52,
      this.badge = true,
      this.width,
      this.height});
  final Map<String, dynamic> companion;
  final double size;
  final bool badge;
  final double? width;
  final double? height;

  @override
  State<AiCompanionAvatar> createState() => _AiCompanionAvatarState();
}

class _AiCompanionAvatarState extends State<AiCompanionAvatar> {
  List<String> _urls = [];
  int _try = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(covariant AiCompanionAvatar old) {
    super.didUpdateWidget(old);
    final a = old.companion, b = widget.companion;
    if (a['avatar_path'] != b['avatar_path'] ||
        a['kind'] != b['kind'] ||
        a['region'] != b['region'] ||
        a['age_range'] != b['age_range']) {
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final c = widget.companion;
    final list = <String>[];
    final own = '${c['avatar_path'] ?? ''}';
    if (own.isNotEmpty) {
      final u = await _AiLook.ownUrl(own);
      if (u != null) list.add(u);
    }
    final region =
        _isFriend('${c['kind']}') ? await _AiLook.userRegion() : null;
    list.addAll(_defaultAvatarUrls(c, region));
    if (mounted) {
      setState(() {
        _urls = list;
        _try = 0;
      });
    }
  }

  Widget _letter() {
    final name = '${widget.companion['name'] ?? 'AI'}';
    final size = widget.size;
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
            colors: [Color(0xFFB991F5), _brand],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight),
      ),
      alignment: Alignment.center,
      child: Text(name.isEmpty ? 'AI' : name.characters.first.toUpperCase(),
          style: TextStyle(
              color: Colors.white,
              fontSize: size * 0.42,
              fontWeight: FontWeight.w800)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final k = _kind('${widget.companion['kind']}');
    final url = _try < _urls.length ? _urls[_try] : null;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(children: [
        url == null
            ? _letter()
            : ClipOval(
                child: Image.network(
                  url,
                  key: ValueKey(url),
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  loadingBuilder: (c, child, p) => p == null ? child : _letter(),
                  errorBuilder: (c, e, st) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _try < _urls.length) setState(() => _try++);
                    });
                    return _letter();
                  },
                ),
              ),
        if (widget.badge)
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: const BoxDecoration(
                  color: Colors.white, shape: BoxShape.circle),
              child: Icon(k.icon, color: k.color, size: size * 0.24),
            ),
          ),
      ]),
    );
  }
}

/// Small "AI" tag shown next to the companion's name.
Widget aiCompanionTag() => Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: _brand.withOpacity(0.15),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text('AI',
          style: TextStyle(
              color: _accentText, fontSize: 10.5, fontWeight: FontWeight.w800)),
    );

/// Loads the companion chat ahead of time so it opens instantly.
Future<void> prefetchAiCompanionChat(String id) => _AiCompanionChatPageState.prefetch(id);

/// Opens the chat with this companion.
Future<void> openAiCompanionChat(
    BuildContext context, Map<String, dynamic> companion) {
  return Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => AiCompanionChatPage(companion: companion)));
}

/// Friends list row (top of the list, under My Space), only when the
/// user has a companion.
class AiCompanionTile extends StatefulWidget {
  const AiCompanionTile({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<AiCompanionTile> createState() => _AiCompanionTileState();
}

class _AiCompanionTileState extends State<AiCompanionTile> {
  static Map<String, dynamic>? _cache;
  Map<String, dynamic>? _c = _cache;

  @override
  void initState() {
    super.initState();
    AiCompanion.companion().then((c) {
      _cache = c;
      if (mounted) setState(() => _c = c);
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    if (c == null) return const SizedBox.shrink();
    final k = _kind('${c['kind']}');
    return InkWell(
      onTap: () async {
        await openAiCompanionChat(context, c);
        final fresh = await AiCompanion.companion();
        _cache = fresh;
        if (mounted) setState(() => _c = fresh);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(children: [
          AiCompanionAvatar(companion: c, size: 48),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Flexible(
                    child: Text('${c['name']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: AppPalette.c(0xFF000000),
                            fontWeight: FontWeight.bold,
                            fontSize: 15)),
                  ),
                  aiCompanionTag(),
                ]),
                const SizedBox(height: 2),
                Text(tr(k.title),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppPalette.black54, fontSize: 13)),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

// ===================================================================
// SHARED PIECES
// ===================================================================

Widget _circleBack(BuildContext context, {Color? bg, Color? fg}) => InkWell(
      onTap: () => Navigator.of(context).maybePop(),
      customBorder: const CircleBorder(),
      child: Container(
        width: 46,
        height: 46,
        decoration: BoxDecoration(
          color: bg ?? Colors.white,
          shape: BoxShape.circle,
          boxShadow: const [
            BoxShadow(
                color: Color(0x22000000), blurRadius: 8, offset: Offset(0, 2))
          ],
        ),
        child: Icon(Icons.arrow_back_rounded, color: fg ?? _deep, size: 24),
      ),
    );

Widget _bigButton(String label, VoidCallback? onTap, {bool busy = false}) =>
    Opacity(
      opacity: onTap == null && !busy ? 0.5 : 1,
      child: InkWell(
        onTap: busy ? null : onTap,
        borderRadius: BorderRadius.circular(30),
        child: Container(
          height: 58,
          decoration: BoxDecoration(
            gradient: _gradient,
            borderRadius: BorderRadius.circular(30),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x404B22B5), blurRadius: 14, offset: Offset(0, 6))
            ],
          ),
          child: Center(
            child: busy
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.6, color: Colors.white))
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(label,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(width: 12),
                    const Icon(Icons.arrow_forward_rounded,
                        color: Colors.white, size: 24),
                  ]),
          ),
        ),
      ),
    );

Widget _sectionTitle(Widget icon, String title) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(children: [
        SizedBox(width: 28, child: Center(child: icon)),
        const SizedBox(width: 12),
        Text(title,
            style: TextStyle(
                color: _ink, fontSize: 19, fontWeight: FontWeight.w700)),
      ]),
    );

// ===================================================================
// SCREEN 1: Schatz AI Companion (type + plan)
// ===================================================================

class AiCompanionIntroPage extends StatefulWidget {
  const AiCompanionIntroPage({super.key, this.width, this.height});
  final double? width;
  final double? height;

  @override
  State<AiCompanionIntroPage> createState() => _AiCompanionIntroPageState();
}

class _AiCompanionIntroPageState extends State<AiCompanionIntroPage> {
  String _kindId = 'boyfriend';
  num _price = 4000;
  DateTime? _until;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Future.wait([AiCompanion.price(), AiCompanion.activeUntil()]);
    if (!mounted) return;
    setState(() {
      _price = r[0] as num;
      _until = r[1] as DateTime?;
    });
  }

  Future<void> _continue() async {
    setState(() => _busy = true);
    var active = await AiCompanion.activeUntil() != null;
    if (!active && mounted) active = await AiCompanion.subscribe(context);
    if (!mounted) return;
    setState(() => _busy = false);
    if (!active) return;
    final existing = await AiCompanion.companion();
    if (!mounted) return;
    if (existing != null) {
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => AiCompanionChatPage(companion: existing)));
    } else {
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => AiCompanionCustomizePage(kind: _kindId)));
    }
  }

  Widget _kindCard(_Kind k) {
    final on = k.id == _kindId;
    return GestureDetector(
      onTap: () => setState(() => _kindId = k.id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.fromLTRB(10, 18, 10, 16),
        decoration: BoxDecoration(
          color: on ? _chosen : _card,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: on ? _mid : _line, width: on ? 2 : 1),
          boxShadow: const [
            BoxShadow(
                color: Color(0x0F4B22B5), blurRadius: 10, offset: Offset(0, 3))
          ],
        ),
        child: Stack(clipBehavior: Clip.none, children: [
          Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(k.icon, color: k.color, size: 44),
            const SizedBox(height: 10),
            Text(tr(k.title),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: _ink, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 3),
            Text(tr(k.sub),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _soft, fontSize: 13.5)),
          ]),
          if (on)
            Positioned(
              right: -2,
              top: -8,
              child: Container(
                width: 28,
                height: 28,
                decoration: const BoxDecoration(
                    color: _mid, shape: BoxShape.circle),
                child: const Icon(Icons.check_rounded,
                    color: Colors.white, size: 19),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _check(String t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(children: [
          Container(
            width: 24,
            height: 24,
            decoration:
                const BoxDecoration(color: _mid, shape: BoxShape.circle),
            child:
                const Icon(Icons.check_rounded, color: Colors.white, size: 17),
          ),
          const SizedBox(width: 14),
          Expanded(
              child: Text(tr(t),
                  style: TextStyle(color: _ink, fontSize: 17))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: _page,
      body: SingleChildScrollView(
        child: Column(children: [
          // ---------- Header ----------
          SizedBox(
            height: top + 330,
            child: Stack(children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [_deep, _mid, AppPalette.c(0xFFEDE6FC)],
                      stops: const [0, 0.32, 0.78],
                    ),
                  ),
                ),
              ),
              // Illustration on the right, fading into the header.
              Positioned(
                right: 0,
                top: top + 40,
                bottom: 18,
                child: ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [Colors.transparent, Colors.black],
                    stops: [0, 0.22],
                  ).createShader(r),
                  blendMode: BlendMode.dstIn,
                  child: ShaderMask(
                    shaderCallback: (r) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.black, Colors.transparent],
                      stops: [0.82, 1],
                    ).createShader(r),
                    blendMode: BlendMode.dstIn,
                    child: Image.asset('assets/images/ai_companion_hero.png',
                        fit: BoxFit.cover, width: 220),
                  ),
                ),
              ),
              Positioned(
                left: 20,
                right: 20,
                top: top + 12,
                child: Row(children: [
                  _circleBack(context),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Image.asset(
                            'assets/images/White_Interlocking_Hexagonal_S_Logo.png',
                            width: 30,
                            height: 30),
                        const SizedBox(width: 8),
                        const Text('SchatzApp',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w700)),
                      ],
                    ),
                  ),
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.18),
                        shape: BoxShape.circle),
                    child: const Center(
                        child: Text('👑', style: TextStyle(fontSize: 22))),
                  ),
                ]),
              ),
              Positioned(
                left: 24,
                top: top + 120,
                width: 200,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(tr('Schatz AI Companion'),
                        style: TextStyle(
                            color: _ink,
                            fontSize: 34,
                            height: 1.12,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                    Text(tr('Your personal AI friend, always here for you.'),
                        style: TextStyle(
                            color: _deepText.withOpacity(0.85),
                            fontSize: 16,
                            height: 1.35)),
                  ],
                ),
              ),
            ]),
          ),
          // ---------- Body ----------
          Transform.translate(
            offset: const Offset(0, -20),
            child: Container(
              decoration: BoxDecoration(
                color: _page,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(28)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 14,
                    crossAxisSpacing: 14,
                    childAspectRatio: 1.22,
                    children: _kinds.map(_kindCard).toList(),
                  ),
                  const SizedBox(height: 26),
                  Row(children: [
                    const Text('👑', style: TextStyle(fontSize: 34)),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr('Subscription Plan'),
                              style: TextStyle(
                                  color: _ink,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800)),
                          Text(tr('Unlock premium AI companionship'),
                              style: const TextStyle(
                                  color: _mid, fontSize: 15)),
                        ],
                      ),
                    ),
                  ]),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
                    decoration: BoxDecoration(
                      color: _chosen.withOpacity(AppPalette.dark ? 1 : 0.55),
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: _mid, width: 1.6),
                    ),
                    child: Column(children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(_naira(_price),
                              style: TextStyle(
                                  color: AppPalette.dark
                                      ? Colors.white
                                      : const Color(0xFF2A0E7A),
                                  fontSize: 44,
                                  fontWeight: FontWeight.w900)),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 9, left: 6),
                            child: Text(tr('/ month'),
                                style: const TextStyle(
                                    color: _mid,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w600)),
                          ),
                        ],
                      ),
                      if (_until != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 4, bottom: 4),
                          child: Text(
                              'Active until ${DateFormat('d MMM yyyy').format(_until!)}',
                              style: const TextStyle(
                                  color: Color(0xFF16A34A),
                                  fontWeight: FontWeight.w700)),
                        ),
                      const SizedBox(height: 8),
                      _check('Unlimited chats'),
                      _check('Personalised personality'),
                      _check('No AI images or videos'),
                    ]),
                  ),
                  const SizedBox(height: 26),
                  _bigButton(tr('Continue'), _continue, busy: _busy),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.shield_rounded, color: _deep, size: 22),
                      const SizedBox(width: 8),
                      Text(tr('Your privacy is our priority'),
                          style: TextStyle(color: _ink, fontSize: 15)),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () => showDialog(
                          context: context,
                          builder: (c) => AlertDialog(
                            backgroundColor: _card,
                            title: Text(tr('Your privacy'),
                                style: TextStyle(color: _ink)),
                            content: Text(
                              tr('Your chats with your AI Companion are private to you. '
                                  'Nobody else on SchatzApp can read them, and you can clear them at any time.'),
                              style: TextStyle(color: _soft, height: 1.4),
                            ),
                            actions: [
                              TextButton(
                                  onPressed: () => Navigator.pop(c),
                                  child: Text(tr('OK'))),
                            ],
                          ),
                        ),
                        child: Icon(Icons.info_outline_rounded,
                            color: _soft, size: 20),
                      ),
                    ],
                  ),
                  SizedBox(height: MediaQuery.paddingOf(context).bottom + 8),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

// ===================================================================
// SCREEN 2: Customize Your AI Companion
// ===================================================================

class AiCompanionCustomizePage extends StatefulWidget {
  const AiCompanionCustomizePage({
    super.key,
    this.width,
    this.height,
    this.kind = 'girlfriend',
    this.existing,
  });
  final double? width;
  final double? height;
  final String kind;

  /// When editing an existing companion.
  final Map<String, dynamic>? existing;

  @override
  State<AiCompanionCustomizePage> createState() =>
      _AiCompanionCustomizePageState();
}

class _AiCompanionCustomizePageState extends State<AiCompanionCustomizePage> {
  late String _kindId;
  String _age = '26-35';
  String _region = 'africa';
  final Set<String> _picked = {'lovely'};
  bool _voice = true, _support = true, _daily = true, _remember = true, _checkins = true;
  bool _busy = false;

  bool get _editing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _kindId = '${e?['kind'] ?? widget.kind}';
    if (e != null) {
      _age = '${e['age_range'] ?? _age}';
      _region = '${e['region'] ?? _region}';
      _picked
        ..clear()
        ..addAll(((e['traits'] as List?) ?? const []).map((x) => '$x'));
      if (_picked.isEmpty) _picked.add('lovely');
      _voice = e['voice_tone'] != false;
      _support = e['supportive_tough'] != false;
      _daily = e['daily_motivation'] != false;
      _remember = e['remember_chats'] != false;
      _checkins = e['checkins_enabled'] != false;
    }
    _fixTraits();
  }

  /// Best friends cannot be Lovely or Romantic.
  List<(String, String, String)> get _traitChoices => _isFriend(_kindId)
      ? _traits.where((t) => t.$1 != 'lovely' && t.$1 != 'romantic').toList()
      : _traits;

  void _fixTraits() {
    if (_isFriend(_kindId)) {
      _picked.removeAll(['lovely', 'romantic']);
      if (_picked.isEmpty) _picked.add('supportive');
    }
  }

  void _toggleTrait(String id) {
    setState(() {
      if (_picked.contains(id)) {
        if (_picked.length > 1) _picked.remove(id);
      } else if (_picked.length < _maxTraits) {
        _picked.add(id);
      } else {
        _say(context, 'You can pick up to $_maxTraits traits');
      }
    });
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final row = {
        'kind': _kindId,
        'age_range': _age,
        'region': _region,
        'traits': _picked.toList(),
        'voice_tone': _voice,
        'supportive_tough': _support,
        'daily_motivation': _daily,
        'remember_chats': _remember,
        'checkins_enabled': _checkins,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      };
      Map<String, dynamic> saved;
      if (_editing) {
        // Changing the region gives a fitting name only if the name was ours.
        final old = widget.existing!;
        final oldDefault =
            _defaultName('${old['kind']}', '${old['region']}');
        if ('${old['name']}' == oldDefault) {
          row['name'] = _defaultName(_kindId, _region);
        }
        saved = Map<String, dynamic>.from(await SupaFlow.client
            .from('ai_companions')
            .update(row)
            .eq('id', old['id'])
            .select()
            .single());
      } else {
        row['user_id'] = currentUserUid;
        row['name'] = _defaultName(_kindId, _region);
        saved = Map<String, dynamic>.from(await SupaFlow.client
            .from('ai_companions')
            .upsert(row, onConflict: 'user_id')
            .select()
            .single());
      }
      if (!mounted) return;
      if (_editing) {
        Navigator.of(context).pop(saved);
      } else {
        Navigator.of(context).pushReplacement(MaterialPageRoute(
            builder: (_) => AiCompanionChatPage(companion: saved)));
      }
    } catch (e) {
      if (!mounted) return;
      final m = '$e';
      _say(
          context,
          m.contains('row-level security') || m.contains('42501')
              ? 'Your AI Companion plan is not active. Please subscribe first.'
              : serverErrorText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _chip(String label, bool on, VoidCallback onTap,
      {String? emoji, double height = 50}) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: on ? (emoji == null ? _deep : _chosen) : _card,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(
              color: on ? _mid : _line, width: on && emoji != null ? 2 : 1),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (emoji != null) ...[
              Text(emoji, style: const TextStyle(fontSize: 18)),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(tr(label),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: on && emoji == null
                          ? Colors.white
                          : (on ? (AppPalette.dark ? Colors.white : _deep) : _ink),
                      fontSize: 15.5,
                      fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toggle(String title, String? sub, bool v, ValueChanged<bool> f) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Row(children: [
        Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(
                  text: tr(title),
                  style: TextStyle(
                      color: _ink, fontSize: 14, fontWeight: FontWeight.w600)),
              if (sub != null)
                TextSpan(
                    text: '\n${tr(sub)}',
                    style: TextStyle(color: _soft, fontSize: 12.5)),
            ]),
            maxLines: 3,
          ),
        ),
        Transform.scale(
          scale: 0.85,
          child: Switch(
            value: v,
            onChanged: f,
            activeColor: Colors.white,
            activeTrackColor: _deep,
          ),
        ),
      ]),
    );
  }

  Widget _grid(List<Widget> kids, int cols, {double gap = 10}) {
    return LayoutBuilder(builder: (c, box) {
      final w = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: kids.map((k) => SizedBox(width: w, child: k)).toList(),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return Scaffold(
      backgroundColor: _page,
      body: Column(children: [
        Container(
          padding: EdgeInsets.fromLTRB(20, top + 12, 20, 34),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
                colors: [_deep, _mid],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter),
          ),
          child: Row(children: [
            _circleBack(context),
            Expanded(
              child: Text(
                  tr(_editing ? 'Edit Your AI Companion' : 'Customize Your AI Companion'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 19,
                      fontWeight: FontWeight.w700)),
            ),
            InkWell(
              customBorder: const CircleBorder(),
              onTap: () => showDialog(
                context: context,
                builder: (c) => AlertDialog(
                  backgroundColor: _card,
                  title: Text(tr('How it works'), style: TextStyle(color: _ink)),
                  content: Text(
                    tr('Pick an age, a region and up to 3 character traits. '
                        'Your companion will talk and behave that way. '
                        'You can send it pictures; it replies in text only. '
                        'You can change these settings later from the chat menu.'),
                    style: TextStyle(color: _soft, height: 1.4),
                  ),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(c),
                        child: Text(tr('OK'))),
                  ],
                ),
              ),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2)),
                child: const Icon(Icons.question_mark_rounded,
                    color: Colors.white, size: 22),
              ),
            ),
          ]),
        ),
        Expanded(
          child: Transform.translate(
            offset: const Offset(0, -20),
            child: Container(
              decoration: BoxDecoration(
                color: _page,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(26)),
              ),
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                    20, 22, 20, MediaQuery.paddingOf(context).bottom + 30),
                children: [
                  // Intro card
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: _chosen.withOpacity(AppPalette.dark ? 1 : 0.6),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(children: [
                      const Icon(Icons.auto_awesome_rounded,
                          color: _deep, size: 38),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tr("Let's create your perfect AI companion!"),
                                style: TextStyle(
                                    color: _ink,
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text(
                                tr('Choose the details below to match your ideal ${_kind(_kindId).id.contains('friend') ? 'friend' : 'partner'}.'),
                                style: TextStyle(color: _soft, fontSize: 13.5)),
                          ],
                        ),
                      ),
                    ]),
                  ),
                  const SizedBox(height: 16),
                  // Type (small row, so the user can still switch here)
                  SizedBox(
                    height: 40,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _kinds.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 8),
                      itemBuilder: (c, i) {
                        final k = _kinds[i];
                        final on = k.id == _kindId;
                        return ChoiceChip(
                          selected: on,
                          showCheckmark: false,
                          label: Text(tr(k.title)),
                          avatar: Icon(k.icon,
                              size: 18, color: on ? Colors.white : k.color),
                          labelStyle: TextStyle(
                              color: on ? Colors.white : _ink,
                              fontWeight: FontWeight.w600),
                          selectedColor: _deep,
                          backgroundColor: _card,
                          side: BorderSide(color: on ? _deep : _line),
                          shape: const StadiumBorder(),
                          onSelected: (_) => setState(() {
                            _kindId = k.id;
                            _fixTraits();
                          }),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 24),
                  _sectionTitle(
                      const Icon(Icons.person_rounded, color: _deep, size: 30),
                      tr('Choose Age')),
                  _grid([
                    for (final a in _ages)
                      _chip(a.replaceAll('-', '–'), _age == a,
                          () => setState(() => _age = a)),
                  ], 4),
                  const SizedBox(height: 26),
                  _sectionTitle(
                      const Icon(Icons.language_rounded,
                          color: _deep, size: 28),
                      tr('Choose Region')),
                  _grid([
                    for (final r in _regions)
                      _chip(r.$2, _region == r.$1,
                          () => setState(() => _region = r.$1),
                          emoji: r.$3, height: 54),
                  ], 3),
                  const SizedBox(height: 26),
                  _sectionTitle(
                      const Icon(Icons.star_rounded, color: _deep, size: 30),
                      tr('Character Preference')),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10, top: 0),
                    child: Text(
                        'Pick up to $_maxTraits (${_picked.length}/$_maxTraits)',
                        style: TextStyle(color: _soft, fontSize: 13)),
                  ),
                  _grid([
                    for (final t in _traitChoices)
                      _chip(t.$2, _picked.contains(t.$1),
                          () => _toggleTrait(t.$1),
                          emoji: t.$3, height: 48),
                  ], 3, gap: 8),
                  const SizedBox(height: 26),
                  _sectionTitle(
                      const Icon(Icons.settings_rounded,
                          color: _deep, size: 28),
                      tr('Additional Options')),
                  _grid([
                    _toggle('Use voice tone', '(Text only)', _voice,
                        (v) => setState(() => _voice = v)),
                    _toggle('Be supportive in tough times', null, _support,
                        (v) => setState(() => _support = v)),
                    _toggle('Share daily motivations', null, _daily,
                        (v) => setState(() => _daily = v)),
                    _toggle('Remember our chats', null, _remember,
                        (v) => setState(() => _remember = v)),
                    _toggle('Check in on me',
                        'Up to 2 a day, never at night',
                        _checkins, (v) => setState(() => _checkins = v)),
                  ], 2),
                  const SizedBox(height: 28),
                  _bigButton(
                      tr(_editing ? 'Save Changes' : 'Create My AI Companion'),
                      _save,
                      busy: _busy),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.lock_rounded, color: _ink, size: 18),
                      const SizedBox(width: 8),
                      Text(tr('Secure & Encrypted'),
                          style: TextStyle(color: _ink, fontSize: 15)),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

// ===================================================================
// COMPANION CHAT
// ===================================================================

class AiCompanionChatPage extends StatefulWidget {
  const AiCompanionChatPage(
      {super.key, this.width, this.height, required this.companion});
  final double? width;
  final double? height;
  final Map<String, dynamic> companion;

  @override
  State<AiCompanionChatPage> createState() => _AiCompanionChatPageState();
}

class _AiCompanionChatPageState extends State<AiCompanionChatPage> {
  late Map<String, dynamic> _c = widget.companion;
  final _text = TextEditingController();
  final _scroll = ScrollController();
  final List<Map<String, dynamic>> _msgs = []; // newest first
  final Set<String> _failed = {};
  static final Map<String, String> _urls = {}; // image path -> signed url
  bool _loading = true;
  bool _typing = false;
  bool _sending = false;
  // Height of the input bar (and image preview) floating over the messages.
  final GlobalKey _bottomBarKey = GlobalKey();
  double _bottomBarH = 76;

  void _measureBottomBar() {
    if (!mounted) return;
    final h = _bottomBarKey.currentContext?.size?.height;
    if (h != null && (h - _bottomBarH).abs() > 0.5) {
      setState(() => _bottomBarH = h);
    }
  }
  DateTime? _until;
  bool _checkedPlan = false;
  XFile? _image;
  Uint8List? _imageBytes;

  String get _id => '${_c['id']}';
  String get _name => '${_c['name'] ?? 'Schatz AI'}';

  // Last messages per companion, so the chat opens at once.
  static final Map<String, List<Map<String, dynamic>>> _cache = {};

  /// Load a companion's messages ahead of time (chat list calls this).
  static Future<void> prefetch(String id) async {
    if (id.isEmpty || _cache.containsKey(id)) return;
    try {
      final rows = await SupaFlow.client
          .from('ai_companion_messages')
          .select()
          .eq('companion_id', id)
          .order('created_at', ascending: false)
          .limit(200);
      _cache[id] = [for (final e in rows as List) Map<String, dynamic>.from(e)];
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
    final cached = _cache[_id];
    if (cached != null) {
      _msgs.addAll(cached);
      _loading = false;
    }
    _load();
    markAiCompanionRead(_id);
    AiCompanion.activeUntil().then((t) {
      if (mounted) setState(() {
        _until = t;
        _checkedPlan = true;
      });
    });
  }

  @override
  void dispose() {
    // Replies that come after leaving show as unread in the chat list.
    markAiCompanionRead(_id);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await SupaFlow.client
          .from('ai_companion_messages')
          .select()
          .eq('companion_id', _id)
          .order('created_at', ascending: false)
          .limit(200);
      if (!mounted) return;
      setState(() {
        _msgs
          ..clear()
          ..addAll((rows as List).map((e) => Map<String, dynamic>.from(e)));
        _loading = false;
      });
      _cache[_id] = List.of(_msgs);
    } catch (e) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _add(Map<String, dynamic> m) {
    if (_msgs.any((x) => x['id'] == m['id'])) return;
    _msgs.insert(0, m);
    _msgs.sort((a, b) =>
        '${b['created_at']}'.compareTo('${a['created_at']}'));
  }

  Future<String?> _url(String path) async {
    if (_urls.containsKey(path)) return _urls[path];
    try {
      final u = await SupaFlow.client.storage
          .from('ai-companion')
          .createSignedUrl(path, 60 * 60 * 6);
      _urls[path] = u;
      return u;
    } catch (_) {
      return null;
    }
  }

  Future<void> _pickImage(ImageSource src) async {
    try {
      final x = await ImagePicker().pickImage(
          source: src, imageQuality: 80, maxWidth: 1600, maxHeight: 1600);
      if (x == null) return;
      final b = await x.readAsBytes();
      if (b.length > 10 * 1024 * 1024) {
        if (mounted) _say(context, 'That image is too large (max 10 MB)');
        return;
      }
      if (mounted) setState(() {
        _image = x;
        _imageBytes = b;
      });
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  void _attach() {
    if (kIsWeb) {
      _pickImage(ImageSource.gallery);
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: _card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded, color: _brand),
            title: Text(tr('Photo library'), style: TextStyle(color: _ink)),
            onTap: () {
              Navigator.pop(c);
              _pickImage(ImageSource.gallery);
            },
          ),
          ListTile(
            leading: const Icon(Icons.photo_camera_rounded, color: _brand),
            title: Text(tr('Camera'), style: TextStyle(color: _ink)),
            onTap: () {
              Navigator.pop(c);
              _pickImage(ImageSource.camera);
            },
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Future<bool> _needPlan() async {
    if (_until != null && _until!.isAfter(DateTime.now())) return false;
    _until = await AiCompanion.activeUntil();
    if (_until != null) return false;
    if (!mounted) return true;
    final paid = await AiCompanion.subscribe(context);
    if (paid) _until = await AiCompanion.activeUntil();
    if (mounted) setState(() {});
    return !paid;
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty && _image == null) return;
    if (_sending) return;
    if (await _needPlan()) return;
    setState(() => _sending = true);
    String? path;
    try {
      if (_image != null && _imageBytes != null) {
        final name = _image!.name.toLowerCase();
        final ext = name.endsWith('.png')
            ? 'png'
            : name.endsWith('.webp')
                ? 'webp'
                : name.endsWith('.gif')
                    ? 'gif'
                    : 'jpg';
        final mime = ext == 'jpg' ? 'image/jpeg' : 'image/$ext';
        path =
            '$currentUserUid/${DateTime.now().millisecondsSinceEpoch}.$ext';
        await SupaFlow.client.storage.from('ai-companion').uploadBinary(
            path, _imageBytes!,
            fileOptions: FileOptions(contentType: mime, upsert: false));
      }
      final row = Map<String, dynamic>.from(await SupaFlow.client
          .from('ai_companion_messages')
          .insert({
            'companion_id': _id,
            'user_id': currentUserUid,
            'role': 'user',
            'content': text,
            if (path != null) 'image_path': path,
          })
          .select()
          .single());
      if (!mounted) return;
      setState(() {
        _add(row);
        _text.clear();
        _image = null;
        _imageBytes = null;
        _sending = false;
      });
      await _ask('${row['id']}');
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        _say(context, serverErrorText(e));
      }
    }
  }

  /// Asks the companion to answer message [msgId]. Feels human: a short
  /// "reading" pause, then typing, and the typing lasts longer for longer
  /// replies.
  Future<void> _ask(String msgId) async {
    final rnd = math.Random();
    setState(() => _failed.remove(msgId));
    final call = SupaFlow.client.functions
        .invoke(_fn, body: {'action': 'chat', 'message_id': msgId});
    await Future.delayed(Duration(milliseconds: 700 + rnd.nextInt(900)));
    if (mounted) setState(() => _typing = true);
    final started = DateTime.now();
    try {
      final res = await call;
      final m = _asMap(res.data);
      final reply = m['reply'];
      if (m['success'] == true && reply is Map) {
        final len = '${reply['content'] ?? ''}'.length;
        final want = (900 + len * 38 + rnd.nextInt(600)).clamp(1200, 7000);
        final spent = DateTime.now().difference(started).inMilliseconds;
        if (want > spent) await Future.delayed(Duration(milliseconds: want - spent));
        if (mounted) {
          setState(() {
            _typing = false;
            _add(Map<String, dynamic>.from(reply));
          });
        }
      } else {
        _failed.add(msgId);
        if (mounted) {
          _say(context, '${m['message'] ?? '$_name could not reply. Tap the message to try again.'}');
        }
      }
    } catch (e) {
      _failed.add(msgId);
      if (mounted) _say(context, _fnError(e));
    }
    if (mounted) setState(() => _typing = false);
  }

  /// Opens the companion's profile (theme, picture, edit, delete ...).
  Future<void> _openProfile() async {
    final r = await Navigator.of(context).push<Object?>(MaterialPageRoute(
        builder: (_) => AiCompanionProfilePage(companion: _c, until: _until)));
    if (!mounted) return;
    if (r == 'deleted') {
      Navigator.of(context).maybePop();
      return;
    }
    final fresh = await AiCompanion.companion();
    final t = await AiCompanion.activeUntil();
    if (!mounted) return;
    if (fresh == null) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _c = fresh;
      _until = t;
    });
    _load();
  }

  Future<void> _rename() async {
    final ctl = TextEditingController(text: _name);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _card,
        title: Text(tr('Rename companion'), style: TextStyle(color: _ink)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('You can only change the name once.'),
              style: TextStyle(color: _soft, fontSize: 13)),
          const SizedBox(height: 8),
          TextField(
  textCapitalization: TextCapitalization.sentences,
          controller: ctl,
          autofocus: true,
          maxLength: 30,
          style: TextStyle(color: _ink),
          decoration: InputDecoration(hintText: tr('Name')),
        ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr('Cancel'), style: TextStyle(color: _soft))),
          TextButton(
              onPressed: () => Navigator.pop(c, ctl.text.trim()),
              child: Text(tr('Save'))),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == _name) return;
    try {
      final r = await SupaFlow.client
          .from('ai_companions')
          .update({
            'name': name,
            'updated_at': DateTime.now().toUtc().toIso8601String()
          })
          .eq('id', _id)
          .select()
          .single();
      if (mounted) setState(() => _c = Map<String, dynamic>.from(r));
    } catch (e) {
      if (mounted) {
        _say(
            context,
            '$e'.contains('row-level security') || '$e'.contains('42501')
                ? 'Renew your AI Companion plan to make changes.'
                : serverErrorText(e));
      }
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _card,
        title: Text(tr('Clear chat?'), style: TextStyle(color: _ink)),
        content: Text(
            'All messages with $_name will be deleted. This cannot be undone.',
            style: TextStyle(color: _soft)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Cancel'), style: TextStyle(color: _soft))),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Clear'),
                  style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final paths = _msgs
          .map((m) => m['image_path'])
          .whereType<String>()
          .where((p) => p.isNotEmpty)
          .toList();
      await SupaFlow.client
          .from('ai_companion_messages')
          .delete()
          .eq('companion_id', _id);
      if (paths.isNotEmpty) {
        try {
          await SupaFlow.client.storage.from('ai-companion').remove(paths);
        } catch (_) {}
      }
      if (mounted) setState(() => _msgs.clear());
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
  }

  Widget _avatar(double size) =>
      AiCompanionAvatar(companion: _c, size: size, badge: size > 60);

  Widget _bubble(Map<String, dynamic> m) {
    final mine = m['role'] == 'user';
    final text = '${m['content'] ?? ''}';
    final img = '${m['image_path'] ?? ''}';
    final failed = _failed.contains('${m['id']}');
    final t = DateTime.tryParse('${m['created_at']}')?.toLocal();
    final maxW = MediaQuery.sizeOf(context).width * 0.76;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onTap: failed ? () => _ask('${m['id']}') : null,
        child: Container(
          constraints: BoxConstraints(maxWidth: maxW),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: EdgeInsets.all(img.isNotEmpty ? 5 : 0),
          decoration: BoxDecoration(
            color: mine ? _themeOf(_c).sender : AppPalette.c(_themeOf(_c).receiver.toARGB32()),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mine ? 18 : 4),
              bottomRight: Radius.circular(mine ? 4 : 18),
            ),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x12000000), blurRadius: 4, offset: Offset(0, 1))
            ],
          ),
          child: Column(
            crossAxisAlignment:
                mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (img.isNotEmpty)
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: FutureBuilder<String?>(
                    future: _url(img),
                    builder: (c, s) => s.data == null
                        ? Container(
                            width: 220,
                            height: 220,
                            color: Colors.black12,
                            alignment: Alignment.center,
                            child: s.connectionState == ConnectionState.done
                                ? const Icon(Icons.broken_image_outlined)
                                : const CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                          )
                        : GestureDetector(
                            onTap: () => _viewImage(s.data!),
                            child: Image.network(s.data!,
                                width: 240, fit: BoxFit.cover),
                          ),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                    img.isNotEmpty ? 8 : 14, 8, img.isNotEmpty ? 8 : 14, 8),
                child: Column(
                  crossAxisAlignment:
                      mine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
                  children: [
                    if (text.isNotEmpty)
                      SelectableText(text,
                          style: TextStyle(
                              color: mine ? Colors.white : _ink,
                              fontSize: 15.5,
                              height: 1.35)),
                    const SizedBox(height: 3),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      if (failed) ...[
                        Icon(Icons.refresh_rounded,
                            size: 14,
                            color: mine ? Colors.white : Colors.red),
                        const SizedBox(width: 4),
                        Text(tr('No reply. Tap to retry'),
                            style: TextStyle(
                                fontSize: 11.5,
                                color: mine ? Colors.white : Colors.red)),
                        const SizedBox(width: 8),
                      ],
                      if (t != null)
                        Text(DateFormat('h:mm a').format(t),
                            style: TextStyle(
                                fontSize: 11,
                                color: mine ? Colors.white70 : _soft)),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _viewImage(String url) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
            backgroundColor: Colors.black,
            iconTheme: const IconThemeData(color: Colors.white)),
        body: Center(
            child: InteractiveViewer(child: Image.network(url))),
      ),
    ));
  }

  Widget _dayChip(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final label = day == today
        ? tr('Today')
        : day == today.subtract(const Duration(days: 1))
            ? tr('Yesterday')
            : DateFormat('d MMMM yyyy').format(d);
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 10),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
            color: _tint, borderRadius: BorderRadius.circular(12)),
        child: Text(label, style: TextStyle(color: _soft, fontSize: 12)),
      ),
    );
  }

  Widget _empty() {
    final k = _kind('${_c['kind']}');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _avatar(84),
          const SizedBox(height: 16),
          Text('Say hi to $_name 👋',
              style: TextStyle(
                  color: _ink, fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
              '${tr(k.title)} · ${tr(k.sub)}\nYou can send messages and pictures.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _soft, fontSize: 14, height: 1.4)),
        ]),
      ),
    );
  }

  Widget _typingRow() => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
              color: _card, borderRadius: BorderRadius.circular(18)),
          child: const _TypingDots(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final k = _kind('${_c['kind']}');
    final expired = _checkedPlan && _until == null;
    final canSend =
        (_text.text.trim().isNotEmpty || _image != null) && !_sending;
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureBottomBar());

    // Messages + day chips, newest first (list is reversed).
    final items = <Widget>[];
    for (var i = 0; i < _msgs.length; i++) {
      items.add(_bubble(_msgs[i]));
      final d = DateTime.tryParse('${_msgs[i]['created_at']}')?.toLocal();
      final next = i + 1 < _msgs.length
          ? DateTime.tryParse('${_msgs[i + 1]['created_at']}')?.toLocal()
          : null;
      if (d != null &&
          (next == null ||
              next.day != d.day ||
              next.month != d.month ||
              next.year != d.year)) {
        items.add(_dayChip(d));
      }
    }

    return Scaffold(
      backgroundColor: _page,
      // Same drawer as normal chats: the chat list.
      drawer: Drawer(
        elevation: 16,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 20, 15, 0),
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Row(children: [
                ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                          colors: [Color(0xFFD239EF), Color(0xFF39D2C0)])
                      .createShader(r),
                  child: const Text('SchatzApp',
                      style: TextStyle(color: Colors.white, fontSize: 32, fontWeight: FontWeight.w500)),
                ),
              ]),
            ),
            Expanded(
              // Chat list runs behind the floating nav bar, like Home.
              child: Stack(children: [
                Positioned.fill(
                  child: ChatDrawerList(
                    width: double.infinity,
                    height: double.infinity,
                    currentUserId: currentUserUid,
                  ),
                ),
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: navBarBottom(context),
                  child: DrawerNavBar(currentUserId: currentUserUid),
                ),
              ]),
            ),
          ]),
        ),
      ),
      body: Column(children: [
        // Header, same as a normal chat.
        Container(
          color: _card,
          padding: EdgeInsets.fromLTRB(6, top + 6, 12, 8),
          child: Row(children: [
            Builder(
              builder: (b) => IconButton(
                icon: Icon(Icons.sort, color: _ink, size: 30),
                onPressed: () => Scaffold.of(b).openDrawer(),
              ),
            ),
            InkWell(
              onTap: _openProfile,
              customBorder: const CircleBorder(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: _avatar(50),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                onTap: _openProfile,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(_name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: _ink,
                                fontSize: 18,
                                fontWeight: FontWeight.w700)),
                      ),
                      aiCompanionTag(),
                    ]),
                    const SizedBox(height: 2),
                    Text(_typing ? tr('typing…') : tr(k.title),
                        style: TextStyle(
                            color: _typing ? _accentText : _soft, fontSize: 13)),
                  ],
                ),
              ),
            ),
          ]),
        ),
        if (expired)
          Container(
            width: double.infinity,
            color: const Color(0xFFFFF4DB),
            padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
            child: Row(children: [
              const Text('👑', style: TextStyle(fontSize: 18)),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Your AI Companion plan has ended.',
                    style: TextStyle(
                        color: Color(0xFF7A5200), fontWeight: FontWeight.w600)),
              ),
              TextButton(
                onPressed: () async {
                  if (await AiCompanion.subscribe(context)) {
                    final t = await AiCompanion.activeUntil();
                    if (mounted) setState(() => _until = t);
                  }
                },
                child: Text(tr('Renew'),
                    style: TextStyle(
                        color: _deepText, fontWeight: FontWeight.w800)),
              ),
            ]),
          ),
        Expanded(
          // Messages run to the bottom, behind the input bar (like
          // WhatsApp); the list's end padding keeps the newest one clear.
          child: Stack(children: [
          Positioned.fill(
          child: Container(
          decoration: BoxDecoration(
            color: _page,
            image: DecorationImage(
              image: NetworkImage(_themeOf(_c).wallpaper),
              fit: BoxFit.cover,
              opacity: Theme.of(context).brightness == Brightness.dark ? 0.25 : 1,
            ),
          ),
          child: _loading
              ? const Center(child: CircularProgressIndicator(color: _brand))
              : (_msgs.isEmpty && !_typing)
                  ? _empty()
                  : ListView(
                      controller: _scroll,
                      reverse: true,
                      padding:
                          EdgeInsets.fromLTRB(12, 12, 12, 12 + _bottomBarH),
                      children: [
                        if (_typing) _typingRow(),
                        ...items,
                      ],
                    ),
          ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Column(
              key: _bottomBarKey,
              mainAxisSize: MainAxisSize.min,
              children: [
        if (_imageBytes != null)
          Container(
            color: _card,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            alignment: Alignment.centerLeft,
            child: Stack(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.memory(_imageBytes!,
                    width: 90, height: 90, fit: BoxFit.cover),
              ),
              Positioned(
                right: 2,
                top: 2,
                child: InkWell(
                  onTap: () => setState(() {
                    _image = null;
                    _imageBytes = null;
                  }),
                  child: const CircleAvatar(
                    radius: 12,
                    backgroundColor: Colors.black54,
                    child: Icon(Icons.close, size: 15, color: Colors.white),
                  ),
                ),
              ),
            ]),
          ),
        // Input, same as a normal chat: a round bar with + and send.
        Container(
          padding: EdgeInsets.fromLTRB(
              10, 8, 10, MediaQuery.paddingOf(context).bottom + 10),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.only(left: 4, right: 14),
                decoration: BoxDecoration(
                  color: _card,
                  borderRadius: BorderRadius.circular(30),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 8,
                        offset: Offset(0, 2))
                  ],
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  IconButton(
                    icon: Icon(Icons.add_rounded, color: _ink, size: 28),
                    onPressed: _sending ? null : _attach,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 2000,
                      textCapitalization: TextCapitalization.sentences,
                      style: TextStyle(color: _ink, fontSize: 15.5),
                      decoration: InputDecoration(
                        hintText: 'Message $_name',
                        hintStyle: TextStyle(color: _soft),
                        counterText: '',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                      ),
                    ),
                  ),
                ]),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              customBorder: const CircleBorder(),
              onTap: canSend ? _send : null,
              child: Container(
                width: 50,
                height: 50,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: canSend ? _themeOf(_c).sender : _line,
                ),
                child: _sending
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: CircularProgressIndicator(
                            strokeWidth: 2.4, color: Colors.white))
                    : const Icon(Icons.send_rounded,
                        color: Colors.white, size: 22),
              ),
            ),
          ]),
        ),
              ],
            ),
          ),
          ]),
        ),
      ]),
    );
  }
}


/// Three dots bouncing one after the other, like a real "typing" bubble.
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat();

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
                      color: Color.lerp(const Color(0xFFB9A6E6), const Color(0xFF7B3FE4), up),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              );
            }),
        ]),
      );
}

// ===================================================================
// Companion profile (styled like the My Space profile)
// ===================================================================
class AiCompanionProfilePage extends StatefulWidget {
  const AiCompanionProfilePage({super.key, required this.companion, this.until});
  final Map<String, dynamic> companion;
  final DateTime? until;

  @override
  State<AiCompanionProfilePage> createState() => _AiCompanionProfilePageState();
}

class _AiCompanionProfilePageState extends State<AiCompanionProfilePage> {
  late Map<String, dynamic> _c = widget.companion;
  late DateTime? _until = widget.until;
  bool _busy = false;

  String get _id => '${_c['id']}';
  String get _name => '${_c['name'] ?? 'Schatz AI'}';

  String _blocked(Object e) => '$e'.contains('only change your companion')
      ? 'You can only change the name once.'
      : '$e'.contains('row-level security') || '$e'.contains('42501')
          ? 'Renew your AI Companion plan to make changes.'
          : serverErrorText(e);

  Future<void> _update(Map<String, dynamic> v) async {
    final r = await SupaFlow.client
        .from('ai_companions')
        .update({...v, 'updated_at': DateTime.now().toUtc().toIso8601String()})
        .eq('id', _id)
        .select()
        .single();
    if (mounted) setState(() => _c = Map<String, dynamic>.from(r));
  }

  Future<void> _rename() async {
    final ctl = TextEditingController(text: _name);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _card,
        title: Text(tr('Rename companion'), style: TextStyle(color: _ink)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(tr('You can only change the name once.'),
              style: TextStyle(color: _soft, fontSize: 13)),
          const SizedBox(height: 8),
          TextField(
  textCapitalization: TextCapitalization.sentences,
          controller: ctl,
          autofocus: true,
          maxLength: 30,
          style: TextStyle(color: _ink),
          decoration: InputDecoration(hintText: tr('Name')),
        ),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(tr('Cancel'), style: TextStyle(color: _soft))),
          TextButton(
              onPressed: () => Navigator.pop(c, ctl.text.trim()),
              child: Text(tr('Save'))),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == _name) return;
    try {
      await _update({'name': name});
    } catch (e) {
      if (mounted) _say(context, _blocked(e));
    }
  }

  Future<void> _picture() async {
    final hasOwn = '${_c['avatar_path'] ?? ''}'.isNotEmpty;
    final v = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.photo_library_rounded, color: _brand),
            title: Text(tr('Choose a picture'), style: TextStyle(color: _ink)),
            onTap: () => Navigator.pop(c, 'pick'),
          ),
          if (hasOwn)
            ListTile(
              leading: const Icon(Icons.restart_alt_rounded, color: _brand),
              title: Text(tr('Use default picture'), style: TextStyle(color: _ink)),
              onTap: () => Navigator.pop(c, 'default'),
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (v == null || !mounted) return;
    final old = '${_c['avatar_path'] ?? ''}';
    try {
      if (v == 'pick') {
        final x = await ImagePicker().pickImage(
            source: ImageSource.gallery, imageQuality: 85, maxWidth: 800, maxHeight: 800);
        if (x == null) return;
        final bytes = await x.readAsBytes();
        if (bytes.length > 5 * 1024 * 1024) {
          if (mounted) _say(context, 'That image is too large (max 5 MB)');
          return;
        }
        setState(() => _busy = true);
        final n = x.name.toLowerCase();
        final ext = n.endsWith('.png') ? 'png' : n.endsWith('.webp') ? 'webp' : 'jpg';
        final path = '$currentUserUid/avatar_${DateTime.now().millisecondsSinceEpoch}.$ext';
        await SupaFlow.client.storage.from('ai-companion').uploadBinary(path, bytes,
            fileOptions: FileOptions(
                contentType: ext == 'jpg' ? 'image/jpeg' : 'image/$ext', upsert: false));
        await _update({'avatar_path': path});
      } else {
        setState(() => _busy = true);
        await _update({'avatar_path': null});
      }
      if (old.isNotEmpty) {
        try {
          await SupaFlow.client.storage.from('ai-companion').remove([old]);
        } catch (_) {}
      }
    } catch (e) {
      if (mounted) _say(context, _blocked(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _theme() async {
    final current = '${_c['chat_theme'] ?? 'theme3'}';
    final v = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: _card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Padding(
          // Clear of the phone's home bar.
          padding: EdgeInsets.fromLTRB(
              16, 22, 16, 28 + MediaQuery.paddingOf(c).bottom),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(4)),
            ),
            Text(tr('Chat theme'),
                style: TextStyle(color: _ink, fontSize: 17, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            // Same size as the theme picker in normal chats: all five in
            // one row.
            Row(children: [
              for (final e in _aiThemes.entries)
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.pop(c, e.key),
                    child: AspectRatio(
                      aspectRatio: 0.62,
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: e.key == current ? _brand : _line,
                              width: e.key == current ? 2.5 : 1),
                          image: DecorationImage(
                              image: NetworkImage(e.value.wallpaper),
                              fit: BoxFit.cover),
                        ),
                        padding: const EdgeInsets.all(6),
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: FractionallySizedBox(
                                  widthFactor: 0.65,
                                  child: Container(
                                      height: 10,
                                      decoration: BoxDecoration(
                                          color: e.value.receiver,
                                          borderRadius:
                                              BorderRadius.circular(6))),
                                ),
                              ),
                              const SizedBox(height: 4),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FractionallySizedBox(
                                  widthFactor: 0.65,
                                  child: Container(
                                      height: 10,
                                      decoration: BoxDecoration(
                                          color: e.value.sender,
                                          borderRadius:
                                              BorderRadius.circular(6))),
                                ),
                              ),
                            ]),
                      ),
                    ),
                  ),
                ),
            ]),
          ]),
        ),
      ),
    );
    if (v == null || v == current) return;
    try {
      await _update({'chat_theme': v});
    } catch (e) {
      if (mounted) _say(context, _blocked(e));
    }
  }

  Future<List<String>> _imagePaths() async {
    final rows = await SupaFlow.client
        .from('ai_companion_messages')
        .select('image_path')
        .eq('companion_id', _id)
        .not('image_path', 'is', null);
    return [
      for (final r in rows as List)
        if ('${r['image_path'] ?? ''}'.isNotEmpty) '${r['image_path']}'
    ];
  }

  Future<bool> _confirm(String title, String body, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: _card,
          title: Text(title, style: TextStyle(color: _ink)),
          content: Text(body, style: TextStyle(color: _soft)),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(tr('Cancel'), style: TextStyle(color: _soft))),
            TextButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(action, style: const TextStyle(color: Colors.red))),
          ],
        ),
      ) ==
      true;

  Future<void> _clear() async {
    if (!await _confirm(tr('Clear chat?'),
        'All messages with $_name will be deleted. This cannot be undone.', tr('Clear'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      final paths = await _imagePaths();
      await SupaFlow.client.from('ai_companion_messages').delete().eq('companion_id', _id);
      if (paths.isNotEmpty) {
        try {
          await SupaFlow.client.storage.from('ai-companion').remove(paths);
        } catch (_) {}
      }
      if (mounted) _say(context, tr('Chat cleared'));
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _delete() async {
    if (!await _confirm(
        'Delete $_name?',
        '$_name and all your messages will be deleted. This cannot be undone. '
            'Your plan stays active, so you can create a new companion.',
        tr('Delete'))) {
      return;
    }
    setState(() => _busy = true);
    try {
      final paths = await _imagePaths();
      final own = '${_c['avatar_path'] ?? ''}';
      if (own.isNotEmpty) paths.add(own);
      await SupaFlow.client.from('ai_companions').delete().eq('id', _id);
      if (paths.isNotEmpty) {
        try {
          await SupaFlow.client.storage.from('ai-companion').remove(paths);
        } catch (_) {}
      }
      if (mounted) Navigator.of(context).pop('deleted');
      return;
    } catch (e) {
      if (mounted) _say(context, serverErrorText(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  /// A profile row. With no [onTap] it is read-only: no arrow, no tap.
  Widget _row(Object icon, String title, String sub, VoidCallback? onTap,
          {bool divider = true}) =>
      InkWell(
        onTap: _busy || onTap == null ? null : onTap,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 15, 10),
            child: Row(children: [
              SizedBox(
                  width: 26,
                  child: icon is Widget
                      ? icon
                      : Icon(icon as IconData, color: const Color(0xFF935CCC), size: 24)),
              const SizedBox(width: 16),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      style: TextStyle(color: _ink, fontSize: 15, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(sub, style: TextStyle(color: _soft, fontSize: 13)),
                ]),
              ),
              if (onTap != null) Icon(Icons.keyboard_arrow_right, color: _soft, size: 24),
            ]),
          ),
          if (divider) Divider(thickness: 1, indent: 20, endIndent: 20, color: _line),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final k = _kind('${_c['kind']}');
    final region = '${_c['region'] ?? ''}';
    final top = MediaQuery.paddingOf(context).top;
    final traits = ((_c['traits'] as List?) ?? const [])
        .map((t) => _traits.where((x) => x.$1 == '$t').map((x) => x.$2).firstOrNull ?? '$t')
        .join(', ');
    return Scaffold(
      backgroundColor: AppPalette.c(0xFFE8EAEE),
      body: Stack(children: [
        Padding(
          padding: EdgeInsets.only(top: top + 100),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: _card,
              borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(30), topRight: Radius.circular(30)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(15, 80, 15, 12),
                child: Column(children: [
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(
                      child: Text(_name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: _ink, fontSize: 20, fontWeight: FontWeight.bold)),
                    ),
                    aiCompanionTag(),
                  ]),
                  const SizedBox(height: 4),
                  Text(
                      '${tr(k.title)} · ${_c['age_range'] ?? ''} · '
                      '${region.isEmpty ? '' : region[0].toUpperCase() + region.substring(1)}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: _soft, fontSize: 13)),
                  const SizedBox(height: 22),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(children: [
                        // Personality is fixed once the companion is created.
                        _row(Icons.tune_rounded, tr('Personality'), traits, null),
                        // The name can be changed once.
                        _row(Icons.drive_file_rename_outline_rounded, tr('Name'), _name,
                            ((_c['name_changes'] as num?) ?? 0) >= 1 ? null : _rename),
                        _row(Icons.account_circle_outlined, tr('Profile picture'),
                            '${_c['avatar_path'] ?? ''}'.isEmpty
                                ? tr('Default picture')
                                : tr('Your own picture'),
                            _picture),
                        _row(Icons.color_lens_outlined, tr('Chat theme'),
                            tr('Pick your preference'), _theme),
                        _row(
                            Icons.workspace_premium_rounded,
                            tr('My plan'),
                            _until == null
                                ? tr('Not active')
                                : 'Active until ${DateFormat('d MMM yyyy').format(_until!)}',
                            null),
                        _row(
                            const FaIcon(
                                FaIconData(IconData(0xf51a, // broom
                                    fontFamily: 'FontAwesomeSolid',
                                    fontPackage: 'font_awesome_flutter')),
                                color: Color(0xFF935CCC),
                                size: 22),
                            tr('Clear Chat'),
                            tr('Delete all messages in this chat'), _clear,
                            divider: false),
                        const SizedBox(height: 18),
                        InkWell(
                          onTap: _busy ? null : _delete,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
                            child: Row(children: [
                              const Icon(Icons.delete_outline_rounded,
                                  color: Colors.red, size: 24),
                              const SizedBox(width: 16),
                              Text(tr('Delete current companion'),
                                  style: const TextStyle(
                                      color: Colors.red,
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600)),
                            ]),
                          ),
                        ),
                      ]),
                    ),
                  ),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                    decoration: BoxDecoration(
                        color: _page, borderRadius: BorderRadius.circular(24)),
                    child: Row(children: [
                      const Icon(Icons.lock_outline_rounded,
                          color: Color(0xFF935CCC), size: 24),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(tr('Privacy'),
                              style: TextStyle(
                                  color: _ink, fontSize: 15, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 3),
                          Text(tr('Only you can see this chat'),
                              style: TextStyle(color: _soft, fontSize: 12)),
                        ]),
                      ),
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                            color: AppPalette.c(0xFFE8F8EC),
                            borderRadius: BorderRadius.circular(10)),
                        child: const Icon(Icons.lock_outline_rounded,
                            color: Color(0xFF2FBF4B), size: 22),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        ),
        Positioned(
          top: top + 8,
          left: 12,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => Navigator.of(context).maybePop(),
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(color: _chosen, shape: BoxShape.circle),
              child: const Icon(Icons.arrow_back_rounded, color: _brand),
            ),
          ),
        ),
        Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(top: top + 20),
            child: GestureDetector(
              onTap: _busy ? null : _picture,
              child: Stack(children: [
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(color: _card, shape: BoxShape.circle),
                  child: AiCompanionAvatar(companion: _c, size: 150, badge: false),
                ),
                if (_busy)
                  const Positioned.fill(
                      child: Center(child: CircularProgressIndicator(color: _brand))),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
