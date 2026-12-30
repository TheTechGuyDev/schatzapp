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

import '/auth/supabase_auth/auth_util.dart';
import '/stories/users_story/users_story_widget.dart';

/// Stories tab → Search: find people who posted stories you can see, by
/// name, username or phone number, and open their stories.
class StoriesSearchPage extends StatefulWidget {
  const StoriesSearchPage({super.key, this.width, this.height});
  final double? width;
  final double? height;

  static Future<void> open(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute(builder: (_) => const StoriesSearchPage()));

  @override
  State<StoriesSearchPage> createState() => _StoriesSearchPageState();
}

class _StoriesSearchPageState extends State<StoriesSearchPage> {
  static const _purple = Color(0xFF935CCC);
  static Color get _ink => AppPalette.c(0xFF111B21);
  static Color get _soft => AppPalette.c(0xFF667781);

  final _ctrl = TextEditingController();
  final Map<String, Map<String, dynamic>> _profiles = {};

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
    _loadProfiles();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  List<StoryGroupStruct> get _groups => FFAppState()
      .friendsStoriesList
      .where((g) => g.items.isNotEmpty)
      .toList();

  /// Usernames and phone numbers of everyone who has a story to show.
  Future<void> _loadProfiles() async {
    final ids = _groups.map((g) => g.userId).where((e) => e.isNotEmpty).toList();
    if (ids.isEmpty) return;
    try {
      final rows = await SupaFlow.client
          .from('profiles_public')
          .select('id, username, phone_number')
          .inFilter('id', ids);
      for (final r in rows as List) {
        _profiles['${r['id']}'] = Map<String, dynamic>.from(r as Map);
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  String _digits(String v) => v.replaceAll(RegExp(r'\D'), '');

  bool _matches(StoryGroupStruct g, String q) {
    if (q.isEmpty) return true;
    final p = _profiles[g.userId] ?? const {};
    final name = g.fullName.toLowerCase();
    final user = '${p['username'] ?? ''}'.toLowerCase();
    if (name.contains(q) || user.contains(q.replaceFirst('@', ''))) {
      return true;
    }
    final qd = _digits(q);
    if (qd.length >= 3) {
      final phone = _digits('${p['phone_number'] ?? ''}');
      // Match with or without the country code / leading 0.
      final local = qd.startsWith('0') ? qd.substring(1) : qd;
      if (phone.contains(qd) || (local.length >= 3 && phone.contains(local))) {
        return true;
      }
    }
    return false;
  }

  void _openGroup(StoryGroupStruct g) {
    final index = FFAppState()
        .friendsStoriesList
        .indexWhere((e) => e.userId == g.userId);
    if (index < 0) return;
    FocusScope.of(context).unfocus();
    context.pushNamed(
      UsersStoryWidget.routeName,
      queryParameters: {
        'groupIndex': serializeParam(index, ParamType.int),
        'currentUserId': serializeParam(currentUserUid, ParamType.String),
      }.withoutNulls,
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = _ctrl.text.trim().toLowerCase();
    final results = _groups.where((g) => _matches(g, q)).toList();
    return Scaffold(
      backgroundColor: AppPalette.surface,
      appBar: AppBar(
        backgroundColor: AppPalette.surface,
        surfaceTintColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: _ink, size: 28),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        titleSpacing: 0,
        title: Padding(
          padding: const EdgeInsets.only(right: 16),
          child: TextField(
  inputFormatters: [LengthLimitingTextInputFormatter(13)],
            controller: _ctrl,
            autofocus: true,
            textInputAction: TextInputAction.search,
            style: TextStyle(color: _ink, fontSize: 16),
            decoration: InputDecoration(
              hintText: tr('Search name, username or phone'),
              hintStyle: TextStyle(color: _soft),
              prefixIcon: Icon(Icons.search, color: _soft),
              suffixIcon: _ctrl.text.isEmpty
                  ? null
                  : IconButton(
                      icon: Icon(Icons.close_rounded, color: _soft),
                      onPressed: _ctrl.clear,
                    ),
              filled: true,
              fillColor: AppPalette.c(0xFFF2F0F5),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
      ),
      body: results.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  q.isEmpty
                      ? 'No stories from your friends right now.'
                      : 'No stories found for "${_ctrl.text.trim()}".',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _soft, fontSize: 15),
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: results.length,
              separatorBuilder: (_, __) => Divider(
                  height: 1, indent: 84, color: AppPalette.c(0xFFEDEDED)),
              itemBuilder: (context, i) {
                final g = results[i];
                final p = _profiles[g.userId] ?? const {};
                final user = '${p['username'] ?? ''}'.trim();
                final count = g.items.length;
                return ListTile(
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  onTap: () => _openGroup(g),
                  leading: Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: g.hasUnviewed ? _purple : AppPalette.c(0xFFCFCFCF),
                        width: 2.5,
                      ),
                    ),
                    child: CircleAvatar(
                      radius: 24,
                      backgroundColor: AppPalette.c(0xFFEFEBF2),
                      backgroundImage: g.avatarUrl.isNotEmpty
                          ? cachedNetworkImageProvider(g.avatarUrl)
                          : null,
                      child: g.avatarUrl.isEmpty
                          ? const Icon(Icons.person_outline,
                              color: _purple, size: 27)
                          : null,
                    ),
                  ),
                  title: Row(children: [
                    Flexible(
                      child: Text(
                        g.fullName.isNotEmpty ? g.fullName : 'SchatzApp user',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: _ink, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                    ),
                    VerifiedBadge(userId: g.userId, size: 15),
                  ]),
                  subtitle: Text(
                    '${user.isNotEmpty ? '@$user · ' : ''}$count ${count == 1 ? 'post' : 'posts'}',
                    style: TextStyle(color: _soft, fontSize: 13.5),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded,
                      color: Color(0xFFB0B0B0)),
                );
              },
            ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
