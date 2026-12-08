// Automatic FlutterFlow imports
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

import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import '/auth/supabase_auth/auth_util.dart';

/// Brand icon for a link (Instagram, YouTube, X, ...); falls back to a
/// chain-link icon. SchatzApp profile links get the app's chat icon.
Widget profileLinkIcon(String url, {double size = 18, Color? color}) {
  final c = color ?? const Color(0xFF935CCC);
  final host = (Uri.tryParse(url.trim().toLowerCase().startsWith('http')
                  ? url.trim()
                  : 'https://${url.trim()}')
              ?.host ??
          '')
      .toLowerCase()
      .replaceFirst('www.', '');
  FaIconData? fa;
  bool has(String d) => host == d || host.endsWith('.$d');
  if (has('instagram.com') || has('instagr.am')) {
    fa = FontAwesomeIcons.instagram;
  } else if (has('facebook.com') || has('fb.com') || has('fb.me')) {
    fa = FontAwesomeIcons.facebook;
  } else if (has('youtube.com') || has('youtu.be')) {
    fa = FontAwesomeIcons.youtube;
  } else if (has('whatsapp.com') || has('wa.me')) {
    fa = FontAwesomeIcons.whatsapp;
  } else if (has('x.com') || has('twitter.com')) {
    fa = FontAwesomeIcons.xTwitter;
  } else if (has('tiktok.com')) {
    fa = FontAwesomeIcons.tiktok;
  } else if (has('linkedin.com') || has('lnkd.in')) {
    fa = FontAwesomeIcons.linkedin;
  } else if (has('t.me') || has('telegram.me') || has('telegram.org')) {
    fa = FontAwesomeIcons.telegram;
  } else if (has('snapchat.com')) {
    fa = FontAwesomeIcons.snapchat;
  } else if (has('github.com')) {
    fa = FontAwesomeIcons.github;
  } else if (has('threads.net') || has('threads.com')) {
    fa = FontAwesomeIcons.threads;
  } else if (has('spotify.com')) {
    fa = FontAwesomeIcons.spotify;
  } else if (has('discord.com') || has('discord.gg')) {
    fa = FontAwesomeIcons.discord;
  } else if (has('pinterest.com') || has('pin.it')) {
    fa = FontAwesomeIcons.pinterest;
  } else if (has('schatzapp.com')) {
    fa = const FaIconData(IconData(0xf075,
        fontFamily: 'FontAwesomeRegular',
        fontPackage: 'font_awesome_flutter'));
  }
  if (fa == null) return Icon(Icons.link, color: c, size: size + 2);
  return FaIcon(fa, color: c, size: size);
}

class ProfileLinksList extends StatefulWidget {
  const ProfileLinksList({
    super.key,
    this.width,
    this.height,
    required this.userId,
  });

  final double? width;
  final double? height;
  final String userId;

  /// Bump to make every visible list reload (after adding a link).
  static final ValueNotifier<int> refresh = ValueNotifier<int>(0);

  @override
  State<ProfileLinksList> createState() => _ProfileLinksListState();
}

class _ProfileLinksListState extends State<ProfileLinksList> {
  static const Color _purple = Color(0xFF935CCC);
  List<Map<String, dynamic>> _links = [];
  static final Map<String, List<Map<String, dynamic>>> _cache = {};

  bool get _isMine =>
      widget.userId.isNotEmpty && widget.userId == currentUserUid;

  @override
  void initState() {
    super.initState();
    ProfileLinksList.refresh.addListener(_load);
    _links = _cache[widget.userId] ?? [];
    _load();
  }

  @override
  void dispose() {
    ProfileLinksList.refresh.removeListener(_load);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ProfileLinksList old) {
    super.didUpdateWidget(old);
    if (old.userId != widget.userId) _load();
  }

  Future<void> _load() async {
    if (widget.userId.isEmpty) return;
    try {
      final dynamic res = _isMine
          // My own links: read with their ids so they can be deleted.
          ? await SupaFlow.client
              .from('links')
              .select('id, title, url')
              .eq('user_id', widget.userId)
              .order('created_at')
          : await SupaFlow.client
              .rpc('get_user_links', params: {'p_user': widget.userId});
      if (!mounted) return;
      setState(() => _links = _cache[widget.userId] = (res as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList());
    } catch (_) {}
  }

  Future<void> _delete(Map<String, dynamic> l) async {
    final id = (l['id'] ?? '').toString();
    if (id.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(tr('Delete link?')),
        content: Text('"${l['title'] ?? ''}" will be removed from your profile.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: Text(tr('Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('Delete'),
                  style: TextStyle(color: Color(0xFFDF1609)))),
        ],
      ),
    );
    if (ok != true) return;
    final before = List<Map<String, dynamic>>.from(_links);
    setState(() => _links.removeWhere((e) => e['id'] == l['id']));
    try {
      await SupaFlow.client
          .from('links')
          .delete()
          .eq('id', id)
          .eq('user_id', currentUserUid);
      ProfileLinksList.refresh.value++;
    } catch (e) {
      if (!mounted) return;
      setState(() => _links = before);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not delete: ${serverErrorText(e)}')));
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        alignment: Alignment.topCenter,
        child: _content(context),
      );

  Widget _content(BuildContext context) {
    if (_links.isEmpty) return const SizedBox(width: double.infinity);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(bottom: 4),
            child: Text(tr('Links'),
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: Color(0xFF8A8A8A))),
          ),
          ..._links.take(3).map((l) {
            final title = (l['title'] ?? '').toString();
            final url = (l['url'] ?? '').toString();
            return InkWell(
              onTap: () => launchURL(url),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                          color: AppPalette.c(0xFFEFEBF2), shape: BoxShape.circle),
                      child: profileLinkIcon(url),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 14)),
                          Text(url,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: _purple, fontSize: 12)),
                        ],
                      ),
                    ),
                    if (_isMine)
                      IconButton(
                        tooltip: 'Delete link',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _delete(l),
                        icon: const Icon(Icons.delete_outline_rounded,
                            color: Color(0xFFDF1609), size: 22),
                      ),
                  ],
                ),
              ),
            );
          }),
          Divider(
              thickness: 1.0, color: FlutterFlowTheme.of(context).alternate),
        ],
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
