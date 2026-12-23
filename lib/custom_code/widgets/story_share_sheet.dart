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
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:http/http.dart' as http;
import '/custom_code/actions/index.dart' as actions;

const _purple = Color(0xFF935CCC);

/// Share a story: to my own story, to people I already chat with, or to
/// other apps.
Future<void> showStoryShareSheet(BuildContext context, StoryItemStruct item,
    {String ownerName = ''}) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _StoryShareSheet(item: item, ownerName: ownerName),
  );
}

class _StoryShareSheet extends StatefulWidget {
  const _StoryShareSheet({required this.item, required this.ownerName});
  final StoryItemStruct item;
  final String ownerName;

  @override
  State<_StoryShareSheet> createState() => _StoryShareSheetState();
}

class _StoryShareSheetState extends State<_StoryShareSheet> {
  bool _loading = true;
  List<Map<String, dynamic>> _chats = [];
  final Set<String> _sending = {};
  final Set<String> _sent = {};
  String _q = '';
  bool _preparing = false;

  String? get _me => SupaFlow.client.auth.currentUser?.id;

  @override
  void initState() {
    super.initState();
    _loadChats();
  }

  /// People I already chat with (one-to-one chats), newest first.
  Future<void> _loadChats() async {
    final me = _me;
    if (me == null) return;
    try {
      final rows = await SupaFlow.client
          .from('chat_list_view')
          .select()
          .order('last_message_at', ascending: false);
      final list = <Map<String, dynamic>>[];
      final ids = <String>[];
      for (final r in rows as List) {
        final m = Map<String, dynamic>.from(r as Map);
        if (m['type'] == 'group') continue;
        final other = (m['other_user_id'] ?? '').toString();
        if (other.isEmpty || other == me) continue;
        list.add(m);
        ids.add(other);
      }
      // Use the names I saved them as.
      final saved = <String, String>{};
      if (ids.isNotEmpty) {
        try {
          final c = await SupaFlow.client
              .from('contacts')
              .select('contact_user_id, saved_name')
              .eq('owner_id', me)
              .inFilter('contact_user_id', ids);
          for (final r in c) {
            final n = (r['saved_name'] ?? '').toString().trim();
            if (n.isNotEmpty) saved['${r['contact_user_id']}'] = n;
          }
        } catch (_) {}
      }
      for (final m in list) {
        final other = '${m['other_user_id']}';
        m['_name'] = saved[other] ??
            (m['other_user_name'] ??
                    m['display_name'] ??
                    m['full_name'] ??
                    m['name'] ??
                    '')
                .toString();
        m['_avatar'] = (m['other_user_avatar'] ??
                m['display_avatar'] ??
                m['avatar_url'] ??
                '')
            .toString();
      }
      if (mounted) setState(() => _chats = list);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  void _toast(String t) {
    final m = ScaffoldMessenger.maybeOf(appNavigatorKey.currentContext ?? context);
    m?.hideCurrentSnackBar();
    m?.showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _sendTo(Map<String, dynamic> chat) async {
    final me = _me;
    final other = '${chat['other_user_id']}';
    if (me == null || _sending.contains(other) || _sent.contains(other)) {
      return;
    }
    setState(() => _sending.add(other));
    try {
      await actions.shareStoryToContact(
        me,
        other,
        widget.item.mediaUrl,
        widget.item.mediaType,
        caption: widget.item.caption,
      );
      _sent.add(other);
      StoryShareCounts.record(widget.item.id);
    } catch (_) {
      _toast(tr('Could not send. Try again.'));
    }
    if (mounted) setState(() => _sending.remove(other));
  }

  Future<void> _toMyStory() async {
    final item = widget.item;
    final me = _me;
    Navigator.of(context).pop();
    if (me == null) return;
    _toast(tr('Sharing to your story...'));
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
      StoryShareCounts.record(item.id);
      _toast(tr('Shared to your story'));
    } catch (_) {
      _toast(tr('Could not share. Try again.'));
    }
  }

  /// Sends the real photo / video file to other apps (WhatsApp, Instagram,
  /// Files...). Text stories go as text.
  Future<void> _toOtherApps() async {
    final item = widget.item;
    final who = widget.ownerName.trim();
    final credit = who.isEmpty
        ? tr('Shared from SchatzApp')
        : '${tr('Shared from SchatzApp')} · $who';
    final caption = item.caption.trim();
    final text = [if (caption.isNotEmpty) caption, credit].join('\n\n');
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box == null ? null : box.localToGlobal(Offset.zero) & box.size;
    final url = item.mediaUrl.trim();
    if (url.isEmpty) {
      try {
        await Share.share(text, subject: 'SchatzApp', sharePositionOrigin: origin);
        StoryShareCounts.record(item.id);
      } catch (_) {}
      return;
    }
    if (mounted) setState(() => _preparing = true);
    try {
      final res = await http.get(Uri.parse(url));
      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        throw Exception('download failed');
      }
      final isVideo = item.mediaType == 'video';
      final isVoice = item.mediaType == 'voice';
      final type = res.headers['content-type'] ??
          (isVideo ? 'video/mp4' : isVoice ? 'audio/mpeg' : 'image/jpeg');
      var ext = url.split('?').first.split('.').last.toLowerCase();
      if (ext.length > 5 || ext.contains('/')) {
        ext = isVideo ? 'mp4' : isVoice ? 'm4a' : 'jpg';
      }
      final file = XFile.fromData(
        res.bodyBytes,
        mimeType: type,
        name: 'SchatzApp_${DateTime.now().millisecondsSinceEpoch}.$ext',
      );
      if (mounted) setState(() => _preparing = false);
      await Share.shareXFiles([file],
          text: text, subject: 'SchatzApp', sharePositionOrigin: origin);
      StoryShareCounts.record(item.id);
    } catch (_) {
      if (mounted) setState(() => _preparing = false);
      _toast(tr('Could not share this file. Try again.'));
    }
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            children: [
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                    color: AppPalette.c(0xFFEFEBF2), shape: BoxShape.circle),
                child: Icon(icon, color: _purple, size: 26),
              ),
              const SizedBox(height: 6),
              Text(label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 12,
                      color: FlutterFlowTheme.of(context).primaryText)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    final q = _q.toLowerCase();
    final shown = q.isEmpty
        ? _chats
        : _chats
            .where((c) => '${c['_name']}'.toLowerCase().contains(q))
            .toList();
    return KeyboardLift(
      child: Container(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        decoration: BoxDecoration(
          color: theme.secondaryBackground,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: AppPalette.handle,
                    borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                child: Text(tr('Share'),
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: theme.primaryText)),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    _action(Icons.add_circle_outline_rounded,
                        tr('My story'), _toMyStory),
                    _action(
                        _preparing
                            ? Icons.hourglass_top_rounded
                            : Icons.ios_share_rounded,
                        _preparing ? tr('Preparing...') : tr('Other apps'),
                        _preparing ? () {} : _toOtherApps),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: TextField(
  inputFormatters: [LengthLimitingTextInputFormatter(13)],
  textCapitalization: TextCapitalization.sentences,
                  onChanged: (v) => setState(() => _q = v),
                  decoration: InputDecoration(
                    hintText: tr('Search chats'),
                    prefixIcon: const Icon(Icons.search, color: _purple),
                    filled: true,
                    fillColor: AppPalette.c(0xFFEFEBF2),
                    contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              Flexible(
                child: _loading
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(color: _purple),
                      )
                    : shown.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(tr('No chats yet'),
                                style: TextStyle(color: theme.secondaryText)),
                          )
                        : ListView.builder(
                            shrinkWrap: true,
                            itemCount: shown.length,
                            itemBuilder: (context, i) {
                              final c = shown[i];
                              final other = '${c['other_user_id']}';
                              final avatar = '${c['_avatar']}';
                              final hasPhoto = avatar.startsWith('http');
                              final sending = _sending.contains(other);
                              final sent = _sent.contains(other);
                              return ListTile(
                                leading: CircleAvatar(
                                  radius: 22,
                                  backgroundColor: AppPalette.c(0xFFEFEBF2),
                                  backgroundImage:
                                      hasPhoto ? NetworkImage(avatar) : null,
                                  child: hasPhoto
                                      ? null
                                      : const Icon(Icons.person_outline,
                                          color: _purple, size: 24),
                                ),
                                title: Text(
                                  '${c['_name']}'.isEmpty
                                      ? tr('Unknown')
                                      : '${c['_name']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: theme.primaryText),
                                ),
                                trailing: SizedBox(
                                  height: 34,
                                  child: ElevatedButton(
                                    onPressed: (sending || sent)
                                        ? null
                                        : () => _sendTo(c),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: _purple,
                                      disabledBackgroundColor:
                                          AppPalette.c(0xFFEFEBF2),
                                      foregroundColor: Colors.white,
                                      disabledForegroundColor: _purple,
                                      elevation: 0,
                                      shape: const StadiumBorder(),
                                    ),
                                    child: sending
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: _purple))
                                        : Text(sent ? tr('Sent') : tr('Send')),
                                  ),
                                ),
                              );
                            },
                          ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!


/// How many times each story was shared. Counted on the server.
class StoryShareCounts {
  StoryShareCounts._();
  static final ValueNotifier<Map<String, int>> values =
      ValueNotifier<Map<String, int>>({});
  static final Set<String> _loading = {};

  static int of(String statusId) {
    if (statusId.isEmpty) return 0;
    if (!values.value.containsKey(statusId)) load(statusId);
    return values.value[statusId] ?? 0;
  }

  static Future<void> load(String statusId) async {
    if (statusId.isEmpty || !_loading.add(statusId)) return;
    try {
      final r = await SupaFlow.client
          .from('statuses')
          .select('share_count')
          .eq('id', statusId)
          .maybeSingle();
      values.value = {
        ...values.value,
        statusId: (r?['share_count'] as num?)?.toInt() ?? 0,
      };
    } catch (_) {
    } finally {
      _loading.remove(statusId);
    }
  }

  static Future<void> record(String statusId) async {
    if (statusId.isEmpty) return;
    values.value = {...values.value, statusId: (values.value[statusId] ?? 0) + 1};
    try {
      final n = await SupaFlow.client
          .rpc('record_status_share', params: {'p_status_id': statusId});
      if (n is num) values.value = {...values.value, statusId: n.toInt()};
    } catch (_) {}
  }
}
