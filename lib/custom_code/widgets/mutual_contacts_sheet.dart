// Automatic FlutterFlow imports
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

/// People both of you have saved (worked out by the server, which can see
/// both contact lists; only people in MY contacts are ever returned).
Future<List<Map<String, dynamic>>> fetchMutualContacts(String otherId) async {
  if (otherId.isEmpty) return [];
  try {
    final r = await SupaFlow.client
        .rpc('mutual_contacts', params: {'p_other': otherId});
    if (r is List) {
      return [for (final x in r) Map<String, dynamic>.from(x as Map)];
    }
  } catch (_) {}
  return [];
}

Future<void> showMutualContacts(BuildContext context, String otherId) async {
  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _MutualSheet(otherId: otherId),
  );
}

class _MutualSheet extends StatelessWidget {
  const _MutualSheet({required this.otherId});
  final String otherId;

  @override
  Widget build(BuildContext context) {
    final theme = FlutterFlowTheme.of(context);
    return Container(
      constraints:
          BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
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
                  color: const Color(0xFFD9D9D9),
                  borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text(tr('Mutual Contacts'),
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: theme.primaryText)),
            ),
            Flexible(
              child: FutureBuilder<List<Map<String, dynamic>>>(
                future: fetchMutualContacts(otherId),
                builder: (context, snap) {
                  if (!snap.hasData) {
                    return const Padding(
                      padding: EdgeInsets.all(30),
                      child: CircularProgressIndicator(
                          color: Color(0xFF935CCC)),
                    );
                  }
                  final list = snap.data!;
                  if (list.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(30),
                      child: Text(tr('No mutual contacts yet'),
                          style: TextStyle(color: theme.secondaryText)),
                    );
                  }
                  return ListView.builder(
                    shrinkWrap: true,
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final m = list[i];
                      final name = (m['name'] ?? '').toString();
                      final avatar = (m['avatar_url'] ?? '').toString();
                      final hasPhoto = avatar.startsWith('http');
                      return ListTile(
                        leading: CircleAvatar(
                          radius: 22,
                          backgroundColor: const Color(0xFFEFEBF2),
                          backgroundImage:
                              hasPhoto ? NetworkImage(avatar) : null,
                          child: hasPhoto
                              ? null
                              : const Icon(Icons.person_rounded,
                                  color: Color(0xFF935CCC)),
                        ),
                        title: Text(name.isEmpty ? tr('Unknown') : name,
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: theme.primaryText)),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
