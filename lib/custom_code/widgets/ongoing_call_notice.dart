import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '/backend/supabase/supabase.dart';
import '/custom_code/actions/go_to_connected_call_screen.dart';
import '/flutter_flow/cached_image.dart';
import 'app_palette.dart';
import 'call_names.dart';

/// Top of the Calls tab: group calls you left that are still going on, with
/// a Join button to go back in. Checks every 15 seconds.
class OngoingCallNotice extends StatefulWidget {
  const OngoingCallNotice({super.key});

  @override
  State<OngoingCallNotice> createState() => _OngoingCallNoticeState();
}

class _OngoingCallNoticeState extends State<OngoingCallNotice> {
  static const _purple = Color(0xFF935CCC);
  List<Map<String, dynamic>> _calls = const [];
  final Map<String, String> _titles = {};
  Timer? _timer;
  String? _joining;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final rows = await SupaFlow.client.rpc('my_ongoing_group_calls');
      final list = [
        for (final r in rows as List) Map<String, dynamic>.from(r as Map)
      ];
      for (final c in list) {
        final id = '${c['call_id']}';
        final g = '${c['group_name'] ?? ''}'.trim();
        if (g.isNotEmpty) {
          _titles[id] = g;
        } else if (!_titles.containsKey(id)) {
          final ids = [for (final x in (c['people'] as List? ?? const [])) '$x'];
          final names = await callKnownNames(ids);
          _titles[id] = callNamesLine(
              [for (final i in ids) if ((names[i] ?? '').isNotEmpty) names[i]!]);
        }
      }
      if (mounted) setState(() => _calls = list);
    } catch (_) {}
  }

  Future<void> _join(Map<String, dynamic> c) async {
    final id = '${c['call_id']}';
    if (_joining != null) return;
    setState(() => _joining = id);
    try {
      final r = Map<String, dynamic>.from(await SupaFlow.client
          .rpc('rejoin_group_call', params: {'p_call_id': id}) as Map);
      await goToConnectedCallScreen(
        id,
        r['conversation_id']?.toString(),
        _titles[id] ?? 'Group call',
        '${c['group_avatar'] ?? ''}',
        '${r['call_type'] ?? 'voice'}',
        '${r['agora_channel_name'] ?? ''}',
      );
    } catch (e) {
      if (mounted) {
        final msg = '$e'.contains('ended')
            ? 'This call has ended'
            : 'Could not join the call';
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(msg)));
      }
      _load();
    } finally {
      if (mounted) setState(() => _joining = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_calls.isEmpty) return const SizedBox.shrink();
    return Column(children: [for (final c in _calls) _tile(c)]);
  }

  Widget _tile(Map<String, dynamic> c) {
    final id = '${c['call_id']}';
    final video = '${c['call_type']}' == 'video';
    final n = (c['in_call'] as num?)?.toInt() ?? 1;
    final avatar = '${c['group_avatar'] ?? ''}';
    final title = (_titles[id] ?? '').isNotEmpty ? _titles[id]! : 'Group call';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: _purple.withOpacity(0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _purple.withOpacity(0.35)),
      ),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 44,
            height: 44,
            color: _purple.withOpacity(0.18),
            child: avatar.startsWith('http')
                ? cachedNetworkImage(avatar,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.groups_rounded, color: _purple))
                : const Icon(Icons.groups_rounded, color: _purple),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                    color: AppPalette.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Row(children: [
              Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                      color: Color(0xFF2FBF71), shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                    '${video ? 'Ongoing video call' : 'Ongoing call'} · $n in call',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: AppPalette.soft, fontSize: 12.5)),
              ),
            ]),
          ]),
        ),
        const SizedBox(width: 8),
        ElevatedButton.icon(
          onPressed: _joining == null ? () => _join(c) : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2FBF71),
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20)),
          ),
          icon: _joining == id
              ? const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white))
              : Icon(video ? Icons.videocam_rounded : Icons.call_rounded,
                  size: 16),
          label: const Text('Join',
              style: TextStyle(fontWeight: FontWeight.w700)),
        ),
      ]),
    );
  }
}
