import '/custom_code/widgets/app_palette.dart';
import '/custom_code/widgets/business_badges.dart';
// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:google_fonts/google_fonts.dart';
import '/custom_code/actions/index.dart' as actions;
import '/stories/users_story/users_story_widget.dart';

/// "Hidden stories": people whose stories I chose to hide (story "..." >
/// Hide). Their stories never show in the main list or For You; they are
/// only here. Closed by default; it closes again when I have been away from
/// the Stories tab for more than 30 seconds.
class HiddenStoriesSection extends StatefulWidget {
  const HiddenStoriesSection({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
    this.isActive = true,
  });
  final double? width;
  final double? height;
  final String currentUserId;

  /// True while the Stories tab is the one on screen.
  final bool isActive;

  /// People unhidden from the story menu while their story was open.
  static final Set<String> unhiddenIds = <String>{};
  static final ValueNotifier<int> refresh = ValueNotifier<int>(0);

  @override
  State<HiddenStoriesSection> createState() => _HiddenStoriesSectionState();
}

class _HiddenStoriesSectionState extends State<HiddenStoriesSection> {
  static bool _open = false;
  static DateTime? _leftAt;

  List<Map<String, String>> _people = [];
  List<StoryGroupStruct> _groups = [];

  @override
  void initState() {
    super.initState();
    _collapseIfAway();
    HiddenStoriesSection.refresh.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(covariant HiddenStoriesSection old) {
    super.didUpdateWidget(old);
    if (old.isActive && !widget.isActive) _leftAt = DateTime.now();
    if (!old.isActive && widget.isActive) {
      _collapseIfAway();
      _load();
    }
  }

  @override
  void dispose() {
    _leftAt = DateTime.now();
    HiddenStoriesSection.refresh.removeListener(_load);
    super.dispose();
  }

  void _collapseIfAway() {
    final t = _leftAt;
    if (t != null && DateTime.now().difference(t).inSeconds > 30) {
      _open = false;
    }
    _leftAt = null;
  }

  Future<void> _load() async {
    final me = widget.currentUserId;
    if (me.isEmpty) return;
    try {
      final rows = await SupaFlow.client
          .from('story_hidden_users')
          .select('hidden_user_id')
          .eq('user_id', me);
      final ids = [for (final r in rows) '${r['hidden_user_id']}'];
      if (ids.isEmpty) {
        if (mounted) setState(() => _people = []);
        return;
      }
      final profiles = await SupaFlow.client
          .from('profiles')
          .select('id, full_name, avatar_url')
          .inFilter('id', ids);
      final saved = await SupaFlow.client
          .from('contacts')
          .select('contact_user_id, saved_name')
          .eq('owner_id', me)
          .inFilter('contact_user_id', ids);
      final savedBy = <String, String>{};
      for (final c in saved) {
        final n = '${c['saved_name'] ?? ''}'.trim();
        if (n.isNotEmpty) savedBy['${c['contact_user_id']}'] = n;
      }
      await BusinessBadges.load([for (final p in profiles) '${p['id']}']);
      final people = [
        for (final p in profiles)
          {
            'id': '${p['id']}',
            'name': savedBy['${p['id']}'] ??
                BusinessBadges.name('${p['id']}') ??
                ('${p['full_name'] ?? ''}'.trim().isEmpty
                    ? 'SchatzApp user'
                    : '${p['full_name']}'),
            'avatar': '${p['avatar_url'] ?? ''}',
          }
      ]..sort((a, b) => a['name']!.toLowerCase().compareTo(b['name']!.toLowerCase()));
      final groups = await actions.getHiddenStoryGroups(me);
      if (!mounted) return;
      setState(() {
        _people = people;
        _groups = groups;
      });
    } catch (_) {}
  }

  StoryGroupStruct? _groupOf(String id) {
    for (final g in _groups) {
      if (g.userId == id && g.items.isNotEmpty) return g;
    }
    return null;
  }

  Future<void> _open1(String id) async {
    final g = _groupOf(id);
    if (g == null) return;
    // The viewer reads the Stories list, so add this person for the visit
    // only and take them out again afterwards.
    final list = FFAppState().friendsStoriesList;
    final index = list.length;
    FFAppState().update(() => FFAppState().addToFriendsStoriesList(g));
    await context.pushNamed(
      UsersStoryWidget.routeName,
      queryParameters: {
        'groupIndex': serializeParam(index, ParamType.int),
        'currentUserId':
            serializeParam(widget.currentUserId, ParamType.String),
      }.withoutNulls,
    );
    if (!mounted) return;
    // Unhidden while watching: reload, so their stories stay in the list.
    if (HiddenStoriesSection.unhiddenIds.remove(id)) {
      final fresh =
          await actions.getFriendsStories(widget.currentUserId, false);
      FFAppState().update(() => FFAppState().friendsStoriesList = fresh);
      return;
    }
    FFAppState().update(() {
      FFAppState()
          .friendsStoriesList
          .removeWhere((x) => x.userId == id);
    });
  }

  Future<void> _unhide(String id) async {
    try {
      await SupaFlow.client
          .from('story_hidden_users')
          .delete()
          .eq('user_id', widget.currentUserId)
          .eq('hidden_user_id', id);
    } catch (_) {}
    setState(() => _people.removeWhere((p) => p['id'] == id));
    // Bring their stories back into the main list.
    final fresh =
        await actions.getFriendsStories(widget.currentUserId, false);
    FFAppState().update(() => FFAppState().friendsStoriesList = fresh);
  }

  @override
  Widget build(BuildContext context) {
    if (_people.isEmpty) return const SizedBox.shrink();
    final theme = FlutterFlowTheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: () => setState(() => _open = !_open),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 32, 0, 12),
            child: Row(children: [
              Expanded(
                child: Text('Hidden stories',
                    style: GoogleFonts.plusJakartaSans(
                        color: theme.secondaryText,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
              Icon(
                  _open
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  color: theme.primaryText),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: !_open
              ? const SizedBox(width: double.infinity)
              : Column(children: [
                  for (final p in _people)
                    _row(theme, p, _groupOf(p['id']!)),
                ]),
        ),
      ],
    );
  }

  Widget _row(FlutterFlowTheme theme, Map<String, String> p,
      StoryGroupStruct? g) {
    final has = g != null;
    String sub = 'No new stories';
    if (has) {
      final n = g.items.length;
      sub = '$n ${n == 1 ? 'story' : 'stories'}';
    }
    return InkWell(
      onTap: has ? () => _open1(p['id']!) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                  color: has
                      ? theme.secondaryText.withOpacity(0.5)
                      : Colors.transparent,
                  width: 2),
            ),
            child: CircleAvatar(
              radius: 27,
              backgroundColor: AppPalette.c(0xFFEFEBF2),
              backgroundImage: (p['avatar'] ?? '').startsWith('http')
                  ? NetworkImage(p['avatar']!)
                  : null,
              child: (p['avatar'] ?? '').startsWith('http')
                  ? null
                  : const Icon(Icons.person_outline,
                      color: Color(0xFF935CCC), size: 30),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                nameWithBadge(Text(p['name']!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                        color: theme.primaryText,
                        fontSize: 16,
                        fontWeight: FontWeight.w600)), p['id'], size: 15),
                const SizedBox(height: 3),
                Text(sub,
                    style: GoogleFonts.plusJakartaSans(
                        color: theme.secondaryText, fontSize: 13)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _unhide(p['id']!),
            child: const Text('Unhide',
                style: TextStyle(color: Color(0xFF935CCC))),
          ),
        ]),
      ),
    );
  }
}
