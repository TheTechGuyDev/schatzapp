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

import '/auth/supabase_auth/auth_util.dart';

/// Quiet Hours bottom sheet: Do Not Disturb on/off with From / Until times.
/// Saves profiles.do_not_disturb_enabled, do_not_disturb_start,
/// do_not_disturb_end ("HH:mm" local time).
class DoNotDisturbSheet extends StatefulWidget {
  const DoNotDisturbSheet({super.key, this.width, this.height});

  final double? width;
  final double? height;

  @override
  State<DoNotDisturbSheet> createState() => _DoNotDisturbSheetState();
}

class _DoNotDisturbSheetState extends State<DoNotDisturbSheet> {
  static const _purple = Color(0xFF935CCC);
  static Color get _ink => AppPalette.c(0xFF111B21);
  static Color get _soft => AppPalette.c(0xFF667781);
  static Color get _tint => AppPalette.c(0xFFEFEBF2);

  bool _enabled = false;
  TimeOfDay _start = const TimeOfDay(hour: 22, minute: 0);
  TimeOfDay _end = const TimeOfDay(hour: 7, minute: 0);
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  TimeOfDay? _parse(dynamic v) {
    final p = '${v ?? ''}'.split(':');
    if (p.length < 2) return null;
    final h = int.tryParse(p[0]), m = int.tryParse(p[1]);
    if (h == null || m == null) return null;
    return TimeOfDay(hour: h, minute: m);
  }

  String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _load() async {
    try {
      final row = await SupaFlow.client
          .from('profiles')
          .select(
              'do_not_disturb_enabled, do_not_disturb_start, do_not_disturb_end')
          .eq('id', currentUserUid)
          .maybeSingle();
      if (row != null) {
        _enabled = row['do_not_disturb_enabled'] == true;
        _start = _parse(row['do_not_disturb_start']) ?? _start;
        _end = _parse(row['do_not_disturb_end']) ?? _end;
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pick(bool isStart) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: isStart ? _start : _end,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: Theme.of(context).colorScheme.copyWith(primary: _purple),
        ),
        child: child!,
      ),
    );
    if (picked == null) return;
    setState(() => isStart ? _start = picked : _end = picked);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await SupaFlow.client.from('profiles').update({
        'do_not_disturb_enabled': _enabled,
        'do_not_disturb_start': _fmt(_start),
        'do_not_disturb_end': _fmt(_end),
      }).eq('id', currentUserUid);
      if (!mounted) return;
      Navigator.of(context).pop(true);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(_enabled
              ? 'Do Not Disturb on, ${_start.format(context)} to ${_end.format(context)}'
              : 'Do Not Disturb off')));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(serverErrorText(e))));
    }
  }

  Widget _timeTile(String label, TimeOfDay t, bool isStart) {
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: _enabled ? () => _pick(isStart) : null,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
          decoration: BoxDecoration(
            color: _enabled ? _tint : AppPalette.c(0xFFF5F5F7),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: _soft, fontSize: 13)),
              const SizedBox(height: 4),
              Text(
                t.format(context),
                style: TextStyle(
                  color: _enabled ? _ink : _soft,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
          20, 12, 20, 20 + MediaQuery.of(context).padding.bottom),
      child: _loading
          ? const SizedBox(
              height: 220,
              child: Center(
                  child: CircularProgressIndicator(color: _purple)))
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 44,
                    height: 4,
                    decoration: BoxDecoration(
                        color: AppPalette.c(0xFFD9D9DE),
                        borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                          color: _tint, shape: BoxShape.circle),
                      child: const Icon(Icons.nightlight_round,
                          color: _purple, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr('Do Not Disturb'),
                              style: TextStyle(
                                  color: _ink,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700)),
                          SizedBox(height: 2),
                          Text(tr('Silence notifications during these hours.'),
                              style: TextStyle(color: _soft, fontSize: 13)),
                        ],
                      ),
                    ),
                    Switch(
                      value: _enabled,
                      activeColor: Colors.white,
                      activeTrackColor: _purple,
                      onChanged: (v) => setState(() => _enabled = v),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    _timeTile('From', _start, true),
                    const SizedBox(width: 12),
                    _timeTile('Until', _end, false),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  _enabled
                      ? 'Calls and messages stay silent every day from ${_start.format(context)} to ${_end.format(context)}.'
                      : 'Turn on to choose quiet hours.',
                  style: TextStyle(color: _soft, fontSize: 12.5),
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: _saving ? null : _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _purple,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(26)),
                    ),
                    child: _saving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 2.5, color: Colors.white))
                        : Text(tr('Save'),
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                ),
              ],
            ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
