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
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import '/auth/supabase_auth/auth_util.dart';

const _cxPurple = Color(0xFF935CCC);
Color get _cxInk => AppPalette.c(0xFF111B21);
Color get _cxSoft => AppPalette.c(0xFF667781);
Color get _cxLine => AppPalette.c(0xFFECE7F3);

void _cxSay(BuildContext context, String t) {
  final ctx = appNavigatorKey.currentContext ?? context;
  ScaffoldMessenger.of(ctx)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(t)));
}

/// Extra chat actions: share location, share a contact, schedule a message,
/// clear chat, export chat, share a contact's profile.
class ChatExtras {
  // ------------------------------------------------------------ location
  static Future<void> shareLocation(
      BuildContext context, String conversationId) async {
    try {
      if (!kIsWeb && !await Geolocator.isLocationServiceEnabled()) {
        _cxSay(context, 'Turn on location on your phone first');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _cxSay(context, 'Allow location access to share where you are');
        return;
      }
      _cxSay(context, 'Getting your location...');
      final pos = await Geolocator.getCurrentPosition(
        locationSettings:
            const LocationSettings(accuracy: LocationAccuracy.high),
      ).timeout(const Duration(seconds: 20));
      final lat = pos.latitude.toStringAsFixed(6);
      final lng = pos.longitude.toStringAsFixed(6);
      final ok = await sendTextMessage(
        conversationId,
        currentUserUid,
        '📍 My location\nhttps://maps.google.com/?q=$lat,$lng',
        null,
        null,
        null,
      );
      if (ok) _cxSay(context, 'Location shared');
    } catch (e) {
      _cxSay(context, 'Could not get your location. Please try again.');
    }
  }

  // ------------------------------------------- pick a number (airtime/data)
  /// Opens saved and phone contacts; returns the chosen number as digits
  /// (Nigerian +234 numbers are turned into the local 0... form).
  static Future<String?> pickPhoneNumber(BuildContext context) async {
    final picked = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _ContactPickerSheet(),
    );
    final raw = picked?['phone'] ?? '';
    var digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) {
      if (picked != null) _cxSay(context, 'This contact has no phone number');
      return null;
    }
    if (digits.startsWith('234') && digits.length == 13) {
      digits = '0${digits.substring(3)}';
    }
    return digits;
  }

  // ------------------------------------------------------- share contact
  static Future<void> shareContact(
      BuildContext context, String conversationId) async {
    final picked = await showModalBottomSheet<Map<String, String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _ContactPickerSheet(),
    );
    if (picked == null) return;
    final name = picked['name'] ?? '';
    final phone = picked['phone'] ?? '';
    final ok = await sendTextMessage(
      conversationId,
      currentUserUid,
      '👤 Contact\n$name${phone.isNotEmpty ? '\n$phone' : ''}',
      null,
      null,
      null,
    );
    if (ok) _cxSay(context, 'Contact shared');
  }

  // --------------------------------------------------- schedule message
  static Future<void> scheduleMessage(
      BuildContext context, String conversationId) async {
    final done = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ScheduleMessageSheet(conversationId: conversationId),
    );
    if (done == true) {
      _cxSay(context, 'Message scheduled. It will be sent automatically.');
    }
  }

  /// Sends any of my scheduled messages that are due (backup for the
  /// server timer). Called by Home every minute while the app is open.
  static Future<void> flushDue() async {
    try {
      await SupaFlow.client.rpc('send_due_scheduled_messages');
    } catch (_) {}
  }

  // ---------------------------------------------------------- clear chat
  static Future<void> clearChat(
      BuildContext context, String conversationId) async {
    // Same "clear for me" used on the contact profile.
    await clearChatHistory(context, conversationId, currentUserUid);
  }

  // --------------------------------------------------------- export chat
  static Future<void> exportChat(
      BuildContext context, String conversationId, String chatName) async {
    _cxSay(context, 'Preparing chat export...');
    try {
      final rows = await SupaFlow.client
          .from('messages')
          .select(
              'sender_id, content, message_type, media_url, created_at, deleted_for_user_ids')
          .eq('conversation_id', conversationId)
          .order('created_at', ascending: true)
          .limit(10000);
      // Skip messages I cleared or deleted for myself.
      final list = (rows as List).cast<Map>().where((r) {
        final d = r['deleted_for_user_ids'];
        return !(d is List && d.map((e) => '$e').contains(currentUserUid));
      }).toList();
      final ids = {for (final r in list) '${r['sender_id']}'}..remove('');
      final names = <String, String>{};
      if (ids.isNotEmpty) {
        final ps = await SupaFlow.client
            .from('profiles_public')
            .select('id, full_name, username')
            .inFilter('id', ids.toList());
        for (final p in ps as List) {
          final n = '${p['full_name'] ?? ''}'.trim();
          names['${p['id']}'] =
              n.isNotEmpty ? n : '${p['username'] ?? 'Member'}';
        }
        // Saved name first, then business name, then their own name.
        names.addAll(await callKnownNames(ids.toList()));
      }
      names[currentUserUid] = 'You';
      final df = DateFormat('dd/MM/yyyy, HH:mm');
      final b = StringBuffer('SchatzApp chat with $chatName\n\n');
      for (final r in list) {
        final t = DateTime.tryParse('${r['created_at']}')?.toLocal();
        final who = names['${r['sender_id']}'] ?? 'Member';
        final type = '${r['message_type'] ?? 'text'}';
        final text = type == 'text'
            ? '${r['content'] ?? ''}'
            : '<$type> ${r['media_url'] ?? r['content'] ?? ''}';
        b.writeln('${t == null ? '' : df.format(t)} - $who: $text');
      }
      final safe = chatName.replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '').trim();
      final file = XFile.fromData(
        utf8.encode(b.toString()),
        mimeType: 'text/plain',
        name: 'SchatzApp Chat with ${safe.isEmpty ? 'contact' : safe}.txt',
      );
      await Share.shareXFiles([file], subject: 'SchatzApp chat with $chatName');
    } catch (e) {
      _cxSay(context, 'Could not export the chat: ${serverErrorText(e)}');
    }
  }

  // ------------------------------------------------ share contact profile
  static final Map<String, String> _shareText = {};

  static Future<String> _buildShareText(String userId) async {
    final p = await SupaFlow.client
        .from('profiles_public')
        .select('full_name, username')
        .eq('id', userId)
        .maybeSingle();
    final name = await businessOrName(
        userId, '${p?['full_name'] ?? 'A SchatzApp user'}');
    final user = '${p?['username'] ?? ''}'.trim();
    final link = user.isNotEmpty
        ? 'https://schatzapp.com/?u=${Uri.encodeComponent(user)}'
        : 'https://schatzapp.com/';
    return '$name is on SchatzApp${user.isNotEmpty ? ' (@$user)' : ''}. '
        'Chat with them here: $link';
  }

  /// Loads the share text early, so the share sheet opens straight from the
  /// tap (browsers block sharing that starts after a network wait).
  static Future<void> prefetchShare(String userId) async {
    if (userId.isEmpty || _shareText.containsKey(userId)) return;
    try {
      _shareText[userId] = await _buildShareText(userId);
    } catch (_) {}
  }

  static Future<void> shareProfile(BuildContext context, String userId) async {
    try {
      final text = _shareText[userId] ?? await _buildShareText(userId);
      _shareText[userId] = text;
      try {
        await Share.share(text, subject: 'SchatzApp contact');
      } catch (_) {
        // No share sheet (some browsers): copy the link instead.
        await Clipboard.setData(ClipboardData(text: text));
        _cxSay(context, tr('Contact link copied'));
      }
    } catch (e) {
      _cxSay(context, serverErrorText(e));
    }
  }

  /// Asks, then blocks the contact.
  static Future<bool> blockContact(
      BuildContext context, String userId, String name) async {
    if (userId.isEmpty) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('${tr('Block')} $name?'),
        content: Text(tr(
            'They will not be able to call you or send you messages.')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: Text(tr('Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(d, true),
              child: Text(tr('Block'),
                  style: const TextStyle(color: Color(0xFFE91414)))),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
    try {
      final existing = await SupaFlow.client
          .from('blocked_users')
          .select('id')
          .eq('blocker_id', currentUserUid)
          .eq('blocked_id', userId)
          .limit(1);
      if ((existing as List).isEmpty) {
        await SupaFlow.client.from('blocked_users').insert({
          'blocker_id': currentUserUid,
          'blocked_id': userId,
        });
      }
      _cxSay(context, '$name ${tr('is blocked')}');
      return true;
    } catch (e) {
      _cxSay(context, serverErrorText(e));
      return false;
    }
  }

  /// Picks a reason, then reports the contact to SchatzApp.
  static Future<void> reportContact(
      BuildContext context, String userId, String name) async {
    if (userId.isEmpty) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        title: Text('${tr('Report')} $name'),
        children: [
          for (final r in const [
            'Spam',
            'Harassment',
            'Scam or fraud',
            'Inappropriate content',
            'Other'
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(d, r),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(tr(r)),
              ),
            ),
        ],
      ),
    );
    if (reason == null || !context.mounted) return;
    try {
      await SupaFlow.client.from('user_reports').insert({
        'reporter_id': currentUserUid,
        'reported_user_id': userId,
        'reason': reason,
      });
      _cxSay(context, tr('Thanks, your report was sent'));
    } catch (e) {
      _cxSay(context, serverErrorText(e));
    }
  }
}

// ======================================================= contact picker

class _ContactPickerSheet extends StatefulWidget {
  const _ContactPickerSheet();
  @override
  State<_ContactPickerSheet> createState() => _ContactPickerSheetState();
}

class _ContactPickerSheetState extends State<_ContactPickerSheet> {
  final _search = TextEditingController();
  List<Map<String, String>> _contacts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await SupaFlow.client
          .from('contacts')
          .select('saved_name, phone_number')
          .eq('owner_id', currentUserUid)
          .order('saved_name');
      _contacts = [
        for (final r in rows as List)
          {
            'name': '${r['saved_name'] ?? ''}'.trim(),
            'phone': '${r['phone_number'] ?? ''}'.trim(),
          }
      ]..removeWhere((c) => c['name']!.isEmpty && c['phone']!.isEmpty);
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _fromDevice() async {
    try {
      final c = await FlutterContacts.native
          .showPicker(properties: {ContactProperty.phone});
      if (c == null || !mounted) return;
      final phone = c.phones.isNotEmpty ? c.phones.first.number : '';
      Navigator.pop(context, {
        'name': c.displayName ?? 'Contact',
        'phone': phone,
      });
    } catch (_) {
      _cxSay(context, 'Could not open your phone contacts');
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _search.text.trim().toLowerCase();
    final list = _contacts
        .where((c) =>
            q.isEmpty ||
            c['name']!.toLowerCase().contains(q) ||
            c['phone']!.contains(q))
        .toList();
    return Container(
      height: MediaQuery.sizeOf(context).height * 0.75,
      padding: EdgeInsets.fromLTRB(
          16, 10, 16, MediaQuery.of(context).viewInsets.bottom + 12),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: Column(
        children: [
          Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                  color: AppPalette.handle,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 12),
          Text(tr('Share a contact'),
              style: TextStyle(
                  color: _cxInk, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          TextField(
  inputFormatters: [LengthLimitingTextInputFormatter(13)],
  textCapitalization: TextCapitalization.sentences,
            controller: _search,
            decoration: InputDecoration(
              hintText: tr('Search name or number'),
              prefixIcon: Icon(Icons.search, color: _cxSoft),
              filled: true,
              fillColor: AppPalette.c(0xFFF2F0F5),
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(26),
                  borderSide: BorderSide.none),
            ),
          ),
          if (!kIsWeb) ...[
            const SizedBox(height: 8),
            ListTile(
              onTap: _fromDevice,
              leading: CircleAvatar(
                  backgroundColor: AppPalette.c(0xFFF3EEF9),
                  child: Icon(Icons.contact_phone_outlined, color: _cxPurple)),
              title: Text(tr('Pick from phone contacts'),
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ],
          Divider(height: 1, color: _cxLine),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: _cxPurple))
                : list.isEmpty
                    ? Center(
                        child: Text(tr('No saved contacts'),
                            style: TextStyle(color: _cxSoft)))
                    : ListView.builder(
                        itemCount: list.length,
                        itemBuilder: (_, i) {
                          final c = list[i];
                          final name =
                              c['name']!.isNotEmpty ? c['name']! : c['phone']!;
                          return ListTile(
                            onTap: () => Navigator.pop(context, {
                              'name': name,
                              'phone': c['phone']!,
                            }),
                            leading: CircleAvatar(
                              backgroundColor: AppPalette.c(0xFFF3EEF9),
                              child: Text(
                                  name.isNotEmpty ? name[0].toUpperCase() : '?',
                                  style: const TextStyle(
                                      color: _cxPurple,
                                      fontWeight: FontWeight.w700)),
                            ),
                            title: Text(name),
                            subtitle: c['phone']!.isNotEmpty
                                ? Text(c['phone']!)
                                : null,
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

// ==================================================== schedule message

class _ScheduleMessageSheet extends StatefulWidget {
  const _ScheduleMessageSheet({required this.conversationId});
  final String conversationId;
  @override
  State<_ScheduleMessageSheet> createState() => _ScheduleMessageSheetState();
}

class _ScheduleMessageSheetState extends State<_ScheduleMessageSheet> {
  final _text = TextEditingController();
  late DateTime _date;
  late TimeOfDay _time;
  bool _saving = false;
  String? _error;
  List<Map<String, dynamic>> _pending = [];

  @override
  void initState() {
    super.initState();
    final soon = DateTime.now().add(const Duration(hours: 1));
    _date = DateTime(soon.year, soon.month, soon.day);
    _time = TimeOfDay(hour: soon.hour, minute: 0);
    _loadPending();
  }

  Future<void> _loadPending() async {
    try {
      final rows = await SupaFlow.client
          .from('scheduled_messages')
          .select('id, content, send_at')
          .eq('conversation_id', widget.conversationId)
          .eq('sender_id', currentUserUid)
          .eq('status', 'scheduled')
          .order('send_at');
      if (mounted) {
        setState(() => _pending = (rows as List)
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList());
      }
    } catch (_) {}
  }

  DateTime get _when =>
      DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);

  Future<void> _save() async {
    if (_text.text.trim().isEmpty) {
      setState(() => _error = 'Write the message');
      return;
    }
    if (_when.isBefore(DateTime.now().add(const Duration(minutes: 1)))) {
      setState(() => _error = 'Pick a time at least a minute from now');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await SupaFlow.client.rpc('schedule_message', params: {
        'p_conversation_id': widget.conversationId,
        'p_content': _text.text.trim(),
        'p_send_at': _when.toUtc().toIso8601String(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = serverErrorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final df = DateFormat('EEE d MMM');
    return Container(
      padding: EdgeInsets.fromLTRB(
          20, 10, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: AppPalette.handle,
                      borderRadius: BorderRadius.circular(2))),
            ),
            const SizedBox(height: 12),
            Text(tr('Schedule a message'),
                style: TextStyle(
                    color: _cxInk, fontSize: 19, fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            TextField(
  textCapitalization: TextCapitalization.sentences,
              controller: _text,
              minLines: 2,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: tr('Write your message'),
                filled: true,
                fillColor: AppPalette.c(0xFFF6F3F9),
                border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(20),
                    borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final now = DateTime.now();
                      final d = await showDatePicker(
                        context: context,
                        initialDate: _date,
                        firstDate: DateTime(now.year, now.month, now.day),
                        lastDate: now.add(const Duration(days: 365)),
                      );
                      if (d != null) setState(() => _date = d);
                    },
                    icon: const Icon(Icons.calendar_today_rounded,
                        size: 18, color: _cxPurple),
                    label: Text(df.format(_date),
                        style: TextStyle(color: _cxInk)),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        side: BorderSide(color: _cxLine)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final t = await showTimePicker(
                          context: context, initialTime: _time);
                      if (t != null) setState(() => _time = t);
                    },
                    icon: const Icon(Icons.schedule_rounded,
                        size: 18, color: _cxPurple),
                    label: Text(_time.format(context),
                        style: TextStyle(color: _cxInk)),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        side: BorderSide(color: _cxLine)),
                  ),
                ),
              ],
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style: const TextStyle(color: Color(0xFFDF1609))),
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _cxPurple,
                  foregroundColor: Colors.white,
                  elevation: 0,
                ),
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            strokeWidth: 2.5, color: Colors.white))
                    : Text(tr('Schedule'),
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
            if (_pending.isNotEmpty) ...[
              const SizedBox(height: 18),
              Text(tr('Scheduled in this chat'),
                  style: TextStyle(
                      color: _cxSoft,
                      fontSize: 13,
                      fontWeight: FontWeight.w700)),
              for (final p in _pending)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading:
                      const Icon(Icons.schedule_send_rounded, color: _cxPurple),
                  title: Text('${p['content']}',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(DateFormat('EEE d MMM, h:mm a')
                      .format(DateTime.parse('${p['send_at']}').toLocal())),
                  trailing: IconButton(
                    tooltip: 'Cancel',
                    icon: const Icon(Icons.close_rounded,
                        color: Color(0xFFDF1609)),
                    onPressed: () async {
                      try {
                        await SupaFlow.client.rpc('cancel_scheduled_message',
                            params: {'p_id': p['id']});
                      } catch (_) {}
                      _loadPending();
                    },
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
