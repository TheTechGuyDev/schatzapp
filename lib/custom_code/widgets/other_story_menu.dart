// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/flutter_flow/nav/nav.dart';
import 'package:flutter/material.dart';
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:google_fonts/google_fonts.dart';
import '/custom_code/actions/index.dart' as actions;
import 'hidden_stories_section.dart' show HiddenStoriesSection;

/// ⋮ menu on someone else's story: Get notifications, Repost, Save, Hide.
/// Every option closes the menu right away. Pops with 'hidden' after Hide
/// so the story viewer can close.
class OtherStoryMenu extends StatefulWidget {
  const OtherStoryMenu({
    super.key,
    this.width,
    this.height,
    required this.item,
    required this.ownerId,
    required this.ownerName,
  });

  final double? width;
  final double? height;
  final StoryItemStruct? item;
  final String ownerId;
  final String ownerName;

  @override
  State<OtherStoryMenu> createState() => _OtherStoryMenuState();
}

class _OtherStoryMenuState extends State<OtherStoryMenu> {
  bool? _subscribed;
  bool _isHidden = false;

  String? get _me => SupaFlow.client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    actions.StoryOwnerPrefs.tick.addListener(_onPrefs);
    _loadSubscription();
    _loadHidden();
  }

  Future<void> _loadHidden() async {
    final me = _me;
    if (me == null || widget.ownerId.isEmpty) return;
    try {
      final r = await SupaFlow.client
          .from('story_hidden_users')
          .select('hidden_user_id')
          .eq('user_id', me)
          .eq('hidden_user_id', widget.ownerId)
          .maybeSingle();
      if (mounted) setState(() => _isHidden = r != null);
    } catch (_) {}
  }

  Future<void> _unhide() async {
    final me = _me;
    Navigator.of(context).pop();
    if (me == null) return;
    try {
      await SupaFlow.client
          .from('story_hidden_users')
          .delete()
          .eq('user_id', me)
          .eq('hidden_user_id', widget.ownerId);
      HiddenStoriesSection.unhiddenIds.add(widget.ownerId);
      HiddenStoriesSection.refresh.value++;
      _toast('${tr('Stories from')} $_name ${tr('are visible again')}');
    } catch (_) {
      _toast(tr('Could not save. Try again.'));
    }
  }

  Future<void> _loadSubscription() async {
    final me = _me;
    if (me == null || widget.ownerId.isEmpty) return;
    try {
      final r = await SupaFlow.client
          .from('story_subscriptions')
          .select('owner_id')
          .eq('user_id', me)
          .eq('owner_id', widget.ownerId)
          .maybeSingle();
      if (mounted) setState(() => _subscribed = r != null);
    } catch (_) {
      if (mounted) setState(() => _subscribed = false);
    }
  }

  void _toast(String text) {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null) return;
    ScaffoldMessenger.of(ctx)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  String get _name =>
      widget.ownerName.trim().isEmpty ? tr('this person') : widget.ownerName;

  Future<void> _toggleNotify() async {
    final me = _me;
    final on = !(_subscribed ?? false);
    Navigator.of(context).pop();
    if (me == null) return;
    try {
      if (on) {
        await SupaFlow.client.from('story_subscriptions').upsert(
            {'user_id': me, 'owner_id': widget.ownerId},
            onConflict: 'user_id,owner_id');
        _toast('${tr("You'll be notified when")} $_name ${tr('posts a story')}');
      } else {
        await SupaFlow.client
            .from('story_subscriptions')
            .delete()
            .eq('user_id', me)
            .eq('owner_id', widget.ownerId);
        _toast(tr('Story notifications turned off'));
      }
    } catch (e) {
      _toast(tr('Could not save. Try again.'));
    }
  }

  Future<void> _repost() async {
    final item = widget.item;
    final me = _me;
    Navigator.of(context).pop();
    if (item == null || me == null) return;
    _toast(tr('Reposting...'));
    try {
      final id = await actions.postStory(
        me,
        item.mediaUrl,
        item.mediaType,
        item.caption,
        item.backgroundColor,
        <String>[],
        item.fontIndex,
        24,
        '',
      );
      try {
        final edits = item.mediaType == 'video'
            ? await actions.StoryVideoEdits.forStatus(item.id)
            : null;
        await SupaFlow.client.from('statuses').update({
          'reposted_from': item.id,
          if (edits != null && !edits.isEmpty) 'media_edits': edits.toJson(),
        }).eq('id', id);
      } catch (_) {}
      _toast(tr('Reposted to your story'));
    } catch (e) {
      _toast(tr('Could not repost. Try again.'));
    }
  }

  Future<void> _save() async {
    final item = widget.item;
    Navigator.of(context).pop();
    if (item == null) return;
    _toast(tr('Saving...'));
    final msg = await actions.saveStoryWithWatermark(
      item.mediaUrl,
      item.mediaType,
      item.caption,
      item.backgroundColor,
    );
    _toast(msg);
  }

  Future<void> _hide() async {
    final me = _me;
    if (me == null) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop('hidden');
    try {
      await SupaFlow.client.from('story_hidden_users').upsert(
          {'user_id': me, 'hidden_user_id': widget.ownerId},
          onConflict: 'user_id,hidden_user_id');
      // Taken out of the list once the story viewer has closed.
      Future.delayed(const Duration(milliseconds: 700), () {
        FFAppState().update(() {
          FFAppState()
              .friendsStoriesList
              .removeWhere((g) => g.userId == widget.ownerId);
        });
      });
      HiddenStoriesSection.refresh.value++;
      _toast('${tr('Stories from')} $_name ${tr('are hidden')}');
    } catch (_) {
      _toast(tr('Could not save. Try again.'));
    }
  }

  Widget _row(IconData icon, String label, VoidCallback onTap,
      {Color? color}) {
    final c = color ?? FlutterFlowTheme.of(context).primaryText;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(icon, color: c, size: 19),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.plusJakartaSans(
                    color: c, fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onPrefs() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    actions.StoryOwnerPrefs.tick.removeListener(_onPrefs);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only when the owner allows downloads (Story Settings).
    final canSave = widget.item != null &&
        actions.StoryOwnerPrefs.allowsDownload(widget.ownerId);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => Navigator.of(context).pop(),
      child: SafeArea(
        child: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 16, 0),
            child: GestureDetector(
              onTap: () {},
              child: Container(
                width: 230,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: FlutterFlowTheme.of(context).alternate,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [
                    BoxShadow(blurRadius: 2, color: Color(0x33000000))
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _row(
                      _subscribed == true
                          ? Icons.notifications_off_outlined
                          : Icons.notifications_none_rounded,
                      _subscribed == true
                          ? tr('Turn off notifications')
                          : tr('Get notifications'),
                      _toggleNotify,
                    ),
                    _row(Icons.repeat, tr('Repost'), _repost),
                    if (canSave)
                      _row(Icons.file_download_outlined, tr('Save'), _save),
                    if (_isHidden)
                      _row(Icons.visibility_outlined, tr('Unhide'), _unhide,
                          color: const Color(0xFF935CCC))
                    else
                      _row(Icons.hide_image_outlined, tr('Hide'), _hide,
                          color: const Color(0xFFDF1609)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
