import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import '/auth/supabase_auth/auth_util.dart';
import '/backend/supabase/supabase.dart';
import '/custom_code/actions/find_or_create_conversation.dart';
import '/flutter_flow/cached_image.dart';
import 'app_palette.dart';
import '/custom_code/actions/get_resolved_display_name.dart' show businessOrName;

/// A shared contact is sent as "👤 Contact\n<name>\n<phone>".
/// Returns {name, phone} for such a message, otherwise null.
Map<String, String>? sharedContactOf(String text) {
  final lines = text.split('\n');
  if (lines.length < 2 || lines.first.trim() != '👤 Contact') return null;
  return {
    'name': lines[1].trim(),
    'phone': lines.length > 2 ? lines[2].trim() : '',
  };
}

/// Shared contact card: photo, name, then "Message" when the contact is on
/// SchatzApp (opens the chat with them) or "Invite friend" when not.
class SharedContactCard extends StatefulWidget {
  const SharedContactCard(
      {super.key, required this.name, required this.phone, required this.isOwn});
  final String name;
  final String phone;
  final bool isOwn;

  @override
  State<SharedContactCard> createState() => _SharedContactCardState();
}

class _SharedContactCardState extends State<SharedContactCard> {
  static final Map<String, Map<String, String>?> _cache = {};
  Map<String, String>? _user; // {id, name, avatar} when on SchatzApp
  bool _loaded = false;
  bool _busy = false;

  String get _digits => widget.phone.replaceAll(RegExp(r'[^0-9]'), '');

  @override
  void initState() {
    super.initState();
    _find();
  }

  Future<void> _find() async {
    final d = _digits;
    if (d.length < 7) {
      setState(() => _loaded = true);
      return;
    }
    if (_cache.containsKey(d)) {
      setState(() {
        _user = _cache[d];
        _loaded = true;
      });
      return;
    }
    final tail = d.length > 9 ? d.substring(d.length - 9) : d;
    Map<String, String>? found;
    try {
      final rows = await SupaFlow.client
          .from('profiles')
          .select('id, full_name, avatar_url, phone_number')
          .ilike('phone_number', '%$tail')
          .limit(10);
      for (final r in rows as List) {
        final p = '${r['phone_number'] ?? ''}'.replaceAll(RegExp(r'[^0-9]'), '');
        if (p.endsWith(tail)) {
          found = {
            'id': '${r['id']}',
            'name': (await businessOrName(
                    '${r['id']}', '${r['full_name'] ?? ''}'))
                .trim(),
            'avatar': '${r['avatar_url'] ?? ''}'.trim(),
          };
          break;
        }
      }
    } catch (_) {}
    _cache[d] = found;
    if (mounted) {
      setState(() {
        _user = found;
        _loaded = true;
      });
    }
  }

  String get _first {
    final n = widget.name.trim();
    return n.isEmpty ? 'there' : n.split(' ').first;
  }

  Future<void> _tap() async {
    final u = _user;
    if (u == null) {
      await Share.share(
          'Hi $_first, I am on SchatzApp. Join me! Download it here: https://schatzapp.com/');
      return;
    }
    if (u['id'] == currentUserUid || _busy) return;
    _busy = true;
    try {
      final conv = await findOrCreateConversation(currentUserUid, u['id']!);
      if (!mounted) return;
      context.pushNamed('chatpage', queryParameters: {
        'conversationId': conv,
        'otherUserId': u['id']!,
        'displayName': widget.name.isNotEmpty ? widget.name : u['name']!,
        'displayAvatar': u['avatar']!,
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not open the chat')));
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.isOwn ? Colors.white : AppPalette.ink;
    final soft = widget.isOwn ? Colors.white70 : AppPalette.soft;
    final line = widget.isOwn ? Colors.white24 : AppPalette.black12;
    final avatar = _user?['avatar'] ?? '';
    final hasPhoto = avatar.startsWith('http');
    final label = !_loaded
        ? ' '
        : (_user != null ? 'Message' : 'Invite friend');
    return SizedBox(
      width: 240,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: _loaded ? _tap : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(2, 4, 2, 10),
              child: Row(children: [
                ClipOval(
                  child: Container(
                    width: 46,
                    height: 46,
                    color: widget.isOwn
                        ? Colors.white24
                        : AppPalette.c(0xFFEFEBF2),
                    child: hasPhoto
                        ? cachedNetworkImage(avatar,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) =>
                                Icon(Icons.person_rounded, color: soft, size: 26))
                        : Icon(Icons.person_rounded, color: soft, size: 26),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.name.isNotEmpty ? widget.name : widget.phone,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                              color: fg,
                              fontSize: 16,
                              fontWeight: FontWeight.w700)),
                      if (widget.phone.isNotEmpty && widget.name.isNotEmpty)
                        Text(widget.phone,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: soft, fontSize: 12)),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: soft, size: 24),
              ]),
            ),
          ),
          Container(height: 1, color: line),
          InkWell(
            onTap: _loaded ? _tap : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(label,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                      color: fg, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}
