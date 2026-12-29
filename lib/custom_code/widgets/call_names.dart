import '/backend/supabase/supabase.dart';
import 'business_badges.dart';

/// Short name for call screens, at most 8 letters.
/// A first word over 3 letters stands alone ("Kesta", "Christop",
/// "Temidayo"); a short first word takes the next word too ("Mr John",
/// "Mrs John").
String callShortName(String name) {
  final words = name
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return '';
  String out;
  if (words.first.length > 3 || words.length == 1) {
    out = words.first;
  } else {
    out = '${words[0]} ${words[1]}';
  }
  return out.length > 8 ? out.substring(0, 8).trimRight() : out;
}

/// Names as this user knows them: the saved contact name first, then the
/// person's own name, then the username.
Future<Map<String, String>> callKnownNames(List<String> ids) async {
  final me = SupaFlow.client.auth.currentUser?.id;
  final out = <String, String>{};
  final want = ids.where((e) => e.isNotEmpty).toSet().toList();
  if (want.isEmpty) return out;
  try {
    if (me != null) {
      final rows = await SupaFlow.client
          .from('contacts')
          .select('contact_user_id, saved_name')
          .eq('owner_id', me)
          .inFilter('contact_user_id', want);
      for (final r in rows as List) {
        final n = '${r['saved_name'] ?? ''}'.trim();
        if (n.isNotEmpty) out['${r['contact_user_id']}'] = n;
      }
    }
    // Not saved: an active business shows its business name.
    await BusinessBadges.load(want.where((e) => !out.containsKey(e)));
    for (final id in want) {
      final b = BusinessBadges.name(id);
      if (!out.containsKey(id) && b != null) out[id] = b;
    }
    final rest = want.where((e) => !out.containsKey(e)).toList();
    if (rest.isNotEmpty) {
      final rows = await SupaFlow.client
          .from('profiles')
          .select('id, full_name, username')
          .inFilter('id', rest);
      for (final r in rows as List) {
        final full = '${r['full_name'] ?? ''}'.trim();
        final user = '${r['username'] ?? ''}'.trim();
        out['${r['id']}'] =
            full.isNotEmpty && full.toLowerCase() != 'null' ? full : user;
      }
    }
  } catch (_) {}
  return out;
}

/// "Kesta, Mr John and Temidayo" / "Kesta, Mr John, Temidayo +4 others".
String callNamesLine(List<String> names) {
  final shown = names.take(3).map(callShortName).toList();
  final more = names.length - shown.length;
  if (more > 0) {
    return '${shown.join(', ')} +$more ${more == 1 ? 'other' : 'others'}';
  }
  if (shown.length <= 1) return shown.join();
  return '${shown.sublist(0, shown.length - 1).join(', ')} and ${shown.last}';
}
