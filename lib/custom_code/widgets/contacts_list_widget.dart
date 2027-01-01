// Automatic FlutterFlow imports
import '/custom_code/phone_format.dart';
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

import 'package:share_plus/share_plus.dart';

class ContactsListWidget extends StatefulWidget {
  const ContactsListWidget({
    super.key,
    this.width,
    this.height,
    required this.currentUserId,
    this.query,
  });

  final double? width;
  final double? height;
  final String currentUserId;
  final String? query;

  @override
  State<ContactsListWidget> createState() => _ContactsListWidgetState();
}

class _ContactsListWidgetState extends State<ContactsListWidget> {
  late Future<List<ContactsDirectoryRow>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
    PresenceStore.tick.addListener(_onPresence);
  }

  void _onPresence() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    PresenceStore.tick.removeListener(_onPresence);
    super.dispose();
  }

  // Contacts you have blocked are left out of the list.
  Future<List<ContactsDirectoryRow>> _load() async {
    final rows = await ContactsDirectoryTable().queryRows(
      queryFn: (q) => q
          .eqOrNull('owner_id', widget.currentUserId)
          .order('saved_name', ascending: true),
    );
    try {
      final blocked = await SupaFlow.client
          .from('blocked_users')
          .select('blocked_id')
          .eq('blocker_id', widget.currentUserId);
      final ids = <String>{
        for (final r in blocked as List) r['blocked_id'] as String
      };
      if (ids.isEmpty) return dedupeContacts(rows, widget.currentUserId);
      return dedupeContacts(
          rows
              .where((r) =>
                  r.contactUserId == null || !ids.contains(r.contactUserId))
              .toList(),
          widget.currentUserId);
    } catch (_) {
      return dedupeContacts(rows, widget.currentUserId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);

    return Container(
      width: widget.width,
      height: widget.height,
      child: FutureBuilder<List<ContactsDirectoryRow>>(
        future: _future,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return Center(
              child: SizedBox(
                width: 40.0,
                height: 40.0,
                child: CircularProgressIndicator(
                  valueColor: AlwaysStoppedAnimation<Color>(theme.primary),
                ),
              ),
            );
          }

          final query = (widget.query ?? '').trim().toLowerCase();
          var rows = snapshot.data!;
          if (query.isNotEmpty) {
            rows = rows.where((row) {
              final name = (row.savedName ?? '').toLowerCase();
              final fullName = (row.fullName ?? '').toLowerCase();
              final phone = (row.phoneNumber ?? '').toLowerCase();
              return name.contains(query) ||
                  fullName.contains(query) ||
                  phone.contains(query);
            }).toList();
          }

          final showMySpace = query.isEmpty ||
              MySpace.name.toLowerCase().contains(query);
          if (rows.isEmpty && !showMySpace) {
            return Center(
              child: Text(
                query.isNotEmpty ? 'No contacts found' : 'No contacts yet',
                style: TextStyle(color: theme.secondaryText, fontSize: 14),
              ),
            );
          }

          final items = <Object>[];
          if (showMySpace) items.add(const MySpaceTile());
          if (query.isEmpty) items.add(const AiCompanionTile());
          String? lastLetter;
          for (final row in rows) {
            final name = (row.savedName ?? '').trim();
            final letter = name.isNotEmpty ? name[0].toUpperCase() : '#';
            if (letter != lastLetter) {
              items.add(letter);
              lastLetter = letter;
            }
            items.add(row);
          }

          return ListView.builder(
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            itemCount: items.length + 1,
            itemBuilder: (context, index) {
              if (index == items.length) {
                // Total at the bottom, e.g. "10,483 Friends".
                final total = snapshot.data!.length;
                return Padding(
                  padding: const EdgeInsets.fromLTRB(4, 18, 4, 40),
                  child: Center(
                    child: Text(
                      '${NumberFormat.decimalPattern().format(total)} '
                      '${total == 1 ? tr('Friend') : tr('Friends')}',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: theme.secondaryText),
                    ),
                  ),
                );
              }
              final item = items[index];
              if (item is Widget) return item;

              if (item is String) {
                return Container(
                  width: double.infinity,
                  color: theme.secondaryBackground,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Text(
                    item,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: theme.secondaryText,
                    ),
                  ),
                );
              }

              final row = item as ContactsDirectoryRow;
              final isRegistered = row.contactUserId != null;

              return InkWell(
                onTap: isRegistered
                    ? () async {
                        final conversationId = await findOrCreateConversation(
                          widget.currentUserId,
                          row.contactUserId!,
                        );
                        if (!context.mounted) return;
                        context.pushNamed(
                          'chatpage',
                          queryParameters: {
                            'conversationId': serializeParam(
                              conversationId,
                              ParamType.String,
                            ),
                            'otherUserId': serializeParam(
                              row.contactUserId,
                              ParamType.String,
                            ),
                            'displayName': serializeParam(
                              row.fullName ?? row.savedName,
                              ParamType.String,
                            ),
                            'displayAvatar': serializeParam(
                              row.avatarUrl,
                              ParamType.String,
                            ),
                          }.withoutNulls,
                        );
                      }
                    : null,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppPalette.c(0xFFEFEBF2),
                        ),
                        child: !isNoPhotoUrl(row.avatarUrl)
                            ? cachedNetworkImage(row.avatarUrl!, fit: BoxFit.cover)
                            : const Icon(Icons.person_outline,
                                color: Color(0xFF935CCC), size: 27),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            nameWithBadge(Text(
                              (row.savedName?.isNotEmpty ?? false)
                                  ? row.savedName!
                                  : prettyPhone(row.phoneNumber),
                              style: TextStyle(
                                fontWeight: FontWeight.w600,
                                fontSize: 15,
                                color: theme.primaryText,
                              ),
                            ), row.contactUserId, size: 15),
                            const SizedBox(height: 3),
                            if (isRegistered)
                              Text(
                                PresenceStore.isOnline(row.contactUserId)
                                    ? 'Online'
                                    : prettyPhone(row.phoneNumber),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.secondaryText,
                                ),
                              )
                            else ...[
                              Text(
                                prettyPhone(row.phoneNumber),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.secondaryText,
                                ),
                              ),
                              const SizedBox(height: 2),
                              InkWell(
                                onTap: () {
                                  Share.share(
                                    'Join me on SchatzApp! Download here: https://schatzapp.com/',
                                  );
                                },
                                child: Text(
                                  tr('Invite friend to SchatzApp'),
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: theme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
/// Last 10 digits of a phone number, so 0903..., 903... and 234903...
/// count as the same person.
String phoneKey(String? phone) {
  final d = (phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
  return d.length > 10 ? d.substring(d.length - 10) : d;
}

/// One row per person: the same SchatzApp user or the same number saved
/// twice shows once, keeping the saved name. Your own number is left out
/// (it is My Space, shown at the top).
List<ContactsDirectoryRow> dedupeContacts(
    List<ContactsDirectoryRow> rows, String me) {
  final seen = <String, int>{};
  final out = <ContactsDirectoryRow>[];
  for (final r in rows) {
    if (r.contactUserId != null && r.contactUserId == me) continue;
    final key = r.contactUserId ?? 'p:${phoneKey(r.phoneNumber)}';
    final pKey = 'p:${phoneKey(r.phoneNumber)}';
    final at = seen[key] ?? (pKey != 'p:' ? seen[pKey] : null);
    if (at != null) {
      final cur = out[at];
      final curNamed = (cur.savedName ?? '').trim().isNotEmpty;
      final newNamed = (r.savedName ?? '').trim().isNotEmpty;
      if (!curNamed && newNamed) out[at] = r;
      seen[key] = at;
      if (pKey != 'p:') seen[pKey] = at;
      continue;
    }
    seen[key] = out.length;
    if (pKey != 'p:') seen[pKey] = out.length;
    out.add(r);
  }
  // Only people saved with a name are friends; a number on its own
  // (someone who just opened a chat) is left out.
  return out.where(contactHasName).toList();
}

/// True when the contact was saved with a real name, not only a number.
bool contactHasName(ContactsDirectoryRow r) {
  final n = (r.savedName ?? '').trim();
  if (n.isEmpty || n.toLowerCase() == 'null') return false;
  return RegExp(r'[^0-9+\-() ]').hasMatch(n);
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
