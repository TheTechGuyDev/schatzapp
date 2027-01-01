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

import '/custom_code/actions/index.dart';

class HideFromPicker extends StatefulWidget {
  const HideFromPicker({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
    required this.onDone,
  });

  final double? width;
  final double? height;
  final String currentUserId;
  final Future Function() onDone;

  @override
  State<HideFromPicker> createState() => _HideFromPickerState();
}

class _HideFromPickerState extends State<HideFromPicker> {
  bool _loading = true;
  bool _grown = false;
  List<Map<String, dynamic>> _friends = [];
  Set<String> _hiddenIds = {};
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final rows = await SupaFlow.client
        .from('contacts')
        .select(
            'contact_user_id, saved_name, profiles!contacts_contact_user_id_fkey(full_name, avatar_url)')
        .eq('owner_id', widget.currentUserId)
        .not('contact_user_id', 'is', null);

    // One row per person (the same person can be saved twice, e.g. as
    // 090... and 23490...). Prefer the name I saved them under.
    await BusinessBadges.load(
        [for (final r in rows) '${r['contact_user_id'] ?? ''}']);
    final seen = <String>{};
    final friends = <Map<String, dynamic>>[];
    for (final row in rows) {
      if (row['profiles'] == null) continue;
      final id = row['contact_user_id'] as String;
      if (!seen.add(id)) continue;
      final saved = ((row['saved_name'] as String?) ?? '').trim();
      friends.add({
        'id': id,
        'fullName': saved.isNotEmpty
            ? saved
            : BusinessBadges.name(id) ??
                (row['profiles']['full_name'] as String?) ??
                '',
        'avatarUrl': (row['profiles']['avatar_url'] as String?) ?? '',
      });
    }
    friends.sort((a, b) => (a['fullName'] as String)
        .toLowerCase()
        .compareTo((b['fullName'] as String).toLowerCase()));

    final hiddenList = await getHiddenFromList(widget.currentUserId);

    if (!mounted) return;
    setState(() {
      _friends = friends;
      _hiddenIds = hiddenList.map((h) => h.id).toSet();
      _loading = false;
    });
  }

  Future<void> _toggle(String friendId) async {
    final isHidden = _hiddenIds.contains(friendId);
    setState(() {
      if (isHidden) {
        _hiddenIds.remove(friendId);
      } else {
        _hiddenIds.add(friendId);
      }
    });

    if (isHidden) {
      await unhideStatusFrom(widget.currentUserId, friendId);
    } else {
      await hideStatusFrom(widget.currentUserId, friendId);
    }

    final refreshed = await getHiddenFromList(widget.currentUserId);
    FFAppState().hiddenList = refreshed;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _friends
        .where((f) => (f['fullName'] as String)
            .toLowerCase()
            .contains(_searchQuery.toLowerCase()))
        .toList();

    // Opens at about 60% of the screen and grows to nearly full height
    // once the list is scrolled.
    final screenH = MediaQuery.sizeOf(context).height;
    final baseH = (widget.height ?? screenH * 0.62).clamp(320.0, screenH * 0.92);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      width: widget.width,
      height: _grown ? screenH * 0.92 : baseH,
      child: Container(
        decoration: BoxDecoration(
          color: AppPalette.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppPalette.handle,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(tr('Hide story from'),
                      style:
                          TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  InkWell(
                    onTap: () async {
                      await widget.onDone();
                    },
                    child: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Container(
                decoration: BoxDecoration(
                  color: AppPalette.c(0xFFF0F0F0),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: TextField(
  inputFormatters: [LengthLimitingTextInputFormatter(13)],
  textCapitalization: TextCapitalization.sentences,
                  onChanged: (value) => setState(() => _searchQuery = value),
                  decoration: InputDecoration(
                    hintText: tr('Search contacts...'),
                    prefixIcon: Icon(Icons.search),
                    border: InputBorder.none,
                    contentPadding:
                        EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : filtered.isEmpty
                      ? Center(child: Text(tr('No contacts found')))
                      : NotificationListener<ScrollUpdateNotification>(
                          onNotification: (n) {
                            if (!_grown && n.metrics.pixels > 8) {
                              setState(() => _grown = true);
                            }
                            return false;
                          },
                          child: ListView.builder(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 8),
                          itemCount: filtered.length,
                          itemBuilder: (context, i) {
                            final friend = filtered[i];
                            final hidden = _hiddenIds.contains(friend['id']);
                            return ListTile(
                              leading: CircleAvatar(
                                radius: 22,
                                backgroundImage:
                                    (friend['avatarUrl'] as String).isNotEmpty
                                        ? cachedNetworkImageProvider(friend['avatarUrl'])
                                        : null,
                              ),
                              title: nameWithBadge(Text(friend['fullName']), '${friend['id']}', size: 15),
                              trailing: Switch(
                                value: hidden,
                                activeColor: const Color(0xFF935CCC),
                                onChanged: (_) => _toggle(friend['id']),
                              ),
                              onTap: () => _toggle(friend['id']),
                            );
                          },
                        )),
            ),
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
