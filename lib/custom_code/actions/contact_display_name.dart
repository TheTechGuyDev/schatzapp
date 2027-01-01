import '/backend/supabase/supabase.dart';
import '/custom_code/actions/get_resolved_display_name.dart' show businessOrName;

/// Name to show for another user: the name I saved them under in my
/// contacts, otherwise the name on their profile. Cached for the session.
final Map<String, String> contactDisplayNameCache = {};

Future<String> contactDisplayName(String userId) async {
  final me = SupaFlow.client.auth.currentUser?.id ?? '';
  if (userId.isEmpty) return '';
  String clean(String? s) => (s ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
  try {
    if (me.isNotEmpty) {
      final c = await SupaFlow.client
          .from('contacts')
          .select('saved_name')
          .eq('owner_id', me)
          .eq('contact_user_id', userId)
          .limit(1);
      if (c.isNotEmpty && clean(c.first['saved_name']).isNotEmpty) {
        return contactDisplayNameCache[userId] = clean(c.first['saved_name']);
      }
    }
    // Not saved: an active business shows its business name.
    final biz = (await businessOrName(userId, '')).trim();
    if (biz.isNotEmpty) return contactDisplayNameCache[userId] = biz;
    final p = await SupaFlow.client
        .from('profiles')
        .select('full_name, username')
        .eq('id', userId)
        .limit(1);
    if (p.isNotEmpty) {
      final full = clean(p.first['full_name']);
      final uname = clean(p.first['username']);
      final n = full.isNotEmpty ? full : uname;
      if (n.isNotEmpty) return contactDisplayNameCache[userId] = n;
    }
  } catch (_) {}
  return contactDisplayNameCache[userId] ?? '';
}
