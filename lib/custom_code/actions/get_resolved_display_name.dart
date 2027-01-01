// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/actions/index.dart'; // Imports other custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
import '/custom_code/widgets/business_badges.dart';
// Begin custom action code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

/// Whether I saved this person with a name (true), or we show their own
/// chosen name (false, shown italic and light). Filled by
/// getResolvedDisplayName.
class ResolvedNames {
  static final Map<String, bool> _saved = {};
  static bool isSaved(String? userId) => _saved[userId ?? ''] ?? true;
  static bool known(String? userId) => _saved.containsKey(userId ?? '');
}

/// The name to show for someone: their business name when they have an
/// active business plan, otherwise [fallback] (their own name).
Future<String> businessOrName(String? userId, String fallback) async {
  final id = (userId ?? '').trim();
  if (id.isEmpty) return fallback;
  try {
    await BusinessBadges.load([id]);
    final biz = (BusinessBadges.name(id) ?? '').trim();
    if (biz.isNotEmpty) return biz;
  } catch (_) {}
  return fallback;
}

Future<String> getResolvedDisplayName(
  String currentUserId,
  String otherUserId,
) async {
  String clean(String name) {
    final cleaned = name.replaceAll(RegExp(r'\s+'), ' ').trim();
    return cleaned;
  }

  try {
    final contactRows = await SupaFlow.client
        .from('contacts')
        .select('saved_name')
        .eq('owner_id', currentUserId)
        .eq('contact_user_id', otherUserId)
        .limit(1);
    if (contactRows.isNotEmpty) {
      final saved = (contactRows.first['saved_name'] as String?) ?? '';
      if (clean(saved).isNotEmpty) {
        ResolvedNames._saved[otherUserId] = true;
        return clean(saved);
      }
    }
    ResolvedNames._saved[otherUserId] = false;

    // Not saved: an active business shows its business name.
    await BusinessBadges.load([otherUserId]);
    final biz = BusinessBadges.name(otherUserId);
    if (biz != null) return clean(biz);

    final profileRows = await SupaFlow.client
        .from('profiles')
        .select('full_name, username')
        .eq('id', otherUserId)
        .limit(1);
    if (profileRows.isNotEmpty) {
      // Their own chosen name first; the username only if they have none.
      final full = (profileRows.first['full_name'] as String?) ?? '';
      if (clean(full).isNotEmpty && clean(full).toLowerCase() != 'null') {
        return clean(full);
      }
      final uname = (profileRows.first['username'] as String?) ?? '';
      if (clean(uname).isNotEmpty) return clean(uname);
    }
  } catch (_) {}
  return 'Unknown';
}
// Set your action name, define your arguments and return parameter,
// and then add the boilerplate code using the `</>` button on the right!
