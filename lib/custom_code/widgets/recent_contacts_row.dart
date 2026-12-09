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
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import '/app_state.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class RecentContactsRow extends StatefulWidget {
  const RecentContactsRow({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
    required this.onSelect,
  });

  final double? width;
  final double? height;
  final String currentUserId;
  final Future Function() onSelect;

  @override
  State<RecentContactsRow> createState() => _RecentContactsRowState();
}

class _RecentContactsRowState extends State<RecentContactsRow> {
  bool _loading = true;
  List<_RecentContact> _contacts = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  // Numbers are compared on their last 10 digits, so 0812..., 812... and
  // 234812... all count as the same number.
  String _key(String raw) {
    var d = raw.replaceAll(RegExp(r'[^0-9]'), '');
    d = d.replaceFirst(RegExp(r'^0+'), '');
    return d.length > 10 ? d.substring(d.length - 10) : d;
  }

  Future<void> _load() async {
    try {
      final ownProfile = await SupaFlow.client
          .from('profiles')
          .select('id, phone_number, full_name, avatar_url')
          .eq('id', widget.currentUserId)
          .maybeSingle();
      final ownKey = _key((ownProfile?['phone_number'] ?? '').toString());

      final txRows = await SupaFlow.client
          .from('wallet_transactions')
          .select('metadata, type, created_at')
          .eq('user_id', widget.currentUserId)
          .inFilter('type', ['airtime', 'data'])
          .order('created_at', ascending: false)
          .limit(300);

      // Numbers removed with a long press stay hidden until bought for again.
      final hidden = await _loadHidden();

      // Walk purchases oldest to newest and keep at most [_max] numbers. When
      // the list is full, a new number replaces one that was only bought for
      // once (the oldest of those); if none, the least used, oldest number.
      final rows = List<Map<String, dynamic>>.from(txRows).reversed;
      final rawByKey = <String, String>{};
      final count = <String, int>{};
      final lastUse = <String, int>{};
      final kept = <String>[];
      var seq = 0;
      for (final row in rows) {
        final metadata = row['metadata'];
        if (metadata is! Map) continue;
        final raw = (metadata['recipientPhone'] ?? '').toString().trim();
        if (raw.isEmpty) continue;
        final k = _key(raw);
        if (k.length < 7) continue;
        final at = DateTime.tryParse('${row['created_at'] ?? ''}')
                ?.millisecondsSinceEpoch ??
            0;
        final hiddenAt = hidden[k];
        if (hiddenAt != null && at <= hiddenAt) continue;
        seq++;
        rawByKey[k] = raw;
        count[k] = (count[k] ?? 0) + 1;
        lastUse[k] = seq;
        if (kept.contains(k)) continue;
        if (kept.length >= _max) {
          final onceOnly = kept.where((x) => (count[x] ?? 0) <= 1).toList()
            ..sort((x, y) => (lastUse[x] ?? 0).compareTo(lastUse[y] ?? 0));
          String victim;
          if (onceOnly.isNotEmpty) {
            victim = onceOnly.first;
          } else {
            final all = List<String>.from(kept)
              ..sort((x, y) {
                final c = (count[x] ?? 0).compareTo(count[y] ?? 0);
                return c != 0
                    ? c
                    : (lastUse[x] ?? 0).compareTo(lastUse[y] ?? 0);
              });
            victim = all.first;
          }
          kept.remove(victim);
        }
        kept.add(k);
      }
      // Most recent first.
      final order = List<String>.from(kept)
        ..sort((x, y) => (lastUse[y] ?? 0).compareTo(lastUse[x] ?? 0));

      // Find registered users for these numbers (match on the last digits).
      final profileByKey = <String, Map<String, dynamic>>{};
      if (order.isNotEmpty) {
        try {
          final filter = order.map((k) => 'phone_number.ilike.%$k').join(',');
          final found = await SupaFlow.client
              .from('profiles')
              .select('id, full_name, avatar_url, phone_number')
              .or(filter);
          for (final p in List<Map<String, dynamic>>.from(found)) {
            final k = _key((p['phone_number'] ?? '').toString());
            if (k.isNotEmpty) profileByKey[k] = p;
          }
        } catch (_) {}
      }

      // Saved contacts, matched on the last digits, give the saved name and
      // photo (numbers are often saved as 0903..., +234 903... and so on).
      final contactByKey = <String, Map<String, dynamic>>{};
      try {
        final saved = await SupaFlow.client
            .from('contacts_directory')
            .select('saved_name, phone_number, avatar_url, contact_user_id')
            .eq('owner_id', widget.currentUserId);
        for (final c in List<Map<String, dynamic>>.from(saved)) {
          final k = _key((c['phone_number'] ?? '').toString());
          if (k.length < 7) continue;
          final cur = contactByKey[k];
          final named = ((c['saved_name'] ?? '').toString()).trim().isNotEmpty;
          if (cur == null ||
              (((cur['saved_name'] ?? '').toString()).trim().isEmpty &&
                  named)) {
            contactByKey[k] = c;
          }
        }
      } catch (_) {}

      final resolved = <_RecentContact>[];
      final seenPeople = <String>{};
      for (final k in order) {
        // One entry per person, even if bought for in different formats.
        final personId = (contactByKey[k]?['contact_user_id'] ??
                profileByKey[k]?['id'] ??
                '')
            .toString();
        if (personId.isNotEmpty && !seenPeople.add(personId)) continue;
        final saved = contactByKey[k];
        if (saved != null &&
            !(ownKey.isNotEmpty && k == ownKey) &&
            ((saved['saved_name'] ?? '').toString()).trim().isNotEmpty) {
          var photo = (saved['avatar_url'] ?? '').toString();
          if (!photo.startsWith('http')) {
            photo = (profileByKey[k]?['avatar_url'] ?? '').toString();
          }
          resolved.add(_RecentContact(
            key: k,
            phoneNumber: rawByKey[k]!,
            displayName: (saved['saved_name'] ?? '').toString().trim(),
            avatarUrl: photo,
          ));
          continue;
        }
        final raw = rawByKey[k]!;
        if (ownKey.isNotEmpty && k == ownKey) {
          resolved.add(_RecentContact(
            key: k,
            phoneNumber: raw,
            displayName: 'Me',
            avatarUrl: (ownProfile?['avatar_url'] ?? '').toString(),
          ));
          continue;
        }
        final match = profileByKey[k];
        if (match != null) {
          var name = (match['full_name'] ?? '').toString();
          try {
            final resolvedName = await getResolvedDisplayName(
                widget.currentUserId, (match['id'] ?? '').toString());
            if (resolvedName.trim().isNotEmpty) name = resolvedName;
          } catch (_) {}
          resolved.add(_RecentContact(
            key: k,
            phoneNumber: raw,
            displayName: name,
            avatarUrl: (match['avatar_url'] ?? '').toString(),
          ));
        } else {
          // Not on SchatzApp: show the number itself.
          resolved.add(_RecentContact(
            key: k,
            phoneNumber: raw,
            displayName: raw,
            avatarUrl: '',
            isUnknown: true,
          ));
        }
      }

      if (!mounted) return;
      setState(() {
        _contacts = resolved;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  static const int _max = 6;
  String? _deleting; // key showing the delete icon

  String get _prefsKey => 'recent_contacts_hidden_${widget.currentUserId}';

  Future<Map<String, int>> _loadHidden() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return {};
      final m = jsonDecode(raw);
      if (m is! Map) return {};
      return m.map((k, v) => MapEntry('$k', (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  Future<void> _remove(_RecentContact c) async {
    setState(() {
      _contacts.removeWhere((x) => x.key == c.key);
      _deleting = null;
    });
    try {
      final p = await SharedPreferences.getInstance();
      final m = await _loadHidden();
      m[c.key] = DateTime.now().millisecondsSinceEpoch;
      await p.setString(_prefsKey, jsonEncode(m));
    } catch (_) {}
  }

  void _handleTap(String phone) {
    FFAppState().update(() {
      FFAppState().recentContactSelectedPhone = phone;
    });
    widget.onSelect();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading || _contacts.isEmpty) {
      return const SizedBox.shrink();
    }
    final accent = FlutterFlowTheme.of(context).primary;

    return SizedBox(
      width: widget.width,
      height: widget.height,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: _contacts.map((contact) {
            return Padding(
              padding:
                  const EdgeInsetsDirectional.fromSTEB(0.0, 0.0, 15.0, 0.0),
              child: GestureDetector(
                onTap: () {
                  if (_deleting != null) {
                    setState(() => _deleting = null);
                    return;
                  }
                  _handleTap(contact.phoneNumber);
                },
                onLongPress: () => setState(() => _deleting = contact.key),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                    CircleAvatar(
                      radius: 24.5,
                      backgroundColor: AppPalette.c(0xFFEFEBF2),
                      backgroundImage:
                          (contact.avatarUrl.toLowerCase().startsWith('http') &&
                                  !contact.avatarUrl
                                      .toLowerCase()
                                      .contains('unsplash.com'))
                              ? cachedNetworkImageProvider(contact.avatarUrl)
                              : null,
                      child:
                          (contact.avatarUrl.toLowerCase().startsWith('http') &&
                                  !contact.avatarUrl
                                      .toLowerCase()
                                      .contains('unsplash.com'))
                              ? null
                              : const Icon(Icons.person_outline,
                                  color: Color(0xFF935CCC), size: 28),
                    ),
                        if (_deleting == contact.key)
                          Positioned(
                            top: -6,
                            right: -6,
                            child: GestureDetector(
                              onTap: () => _remove(contact),
                              child: Container(
                                width: 24,
                                height: 24,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE53935),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                      color: AppPalette.surface, width: 2),
                                ),
                                child: const Icon(Icons.delete_outline,
                                    color: Colors.white, size: 13),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: 68,
                      child: Text(
                        contact.displayName,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: contact.isUnknown ? 11 : 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _RecentContact {
  _RecentContact({
    required this.key,
    required this.phoneNumber,
    required this.displayName,
    required this.avatarUrl,
    this.isUnknown = false,
  });

  final String key;
  final String phoneNumber;
  final String displayName;
  final String avatarUrl;
  final bool isUnknown;
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
