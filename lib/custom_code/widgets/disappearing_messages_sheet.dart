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

/// Disappearing messages for one chat (WhatsApp-style): Off, 24 hours,
/// 7 days, 90 days. Applies to new messages for everyone in the chat.
/// Stored in conversations.disappearing_seconds via the
/// set_disappearing_messages RPC.
class DisappearingMessagesSheet extends StatefulWidget {
  const DisappearingMessagesSheet({
    super.key,
    this.width,
    this.height,
    required this.conversationId,
  });

  final double? width;
  final double? height;
  final String conversationId;

  /// conversation id -> seconds (0 = off). Shared with [DisappearingLabel].
  static final ValueNotifier<Map<String, int>> values =
      ValueNotifier<Map<String, int>>({});

  static const options = <int, String>{
    0: 'Off',
    86400: '24 hours',
    604800: '7 days',
    7776000: '90 days',
  };

  static String label(int seconds) => options[seconds] ?? 'Off';

  static Future<int> load(String conversationId) async {
    try {
      final row = await SupaFlow.client
          .from('conversations')
          .select('disappearing_seconds')
          .eq('id', conversationId)
          .maybeSingle();
      final v = (row?['disappearing_seconds'] as num?)?.toInt() ?? 0;
      values.value = {...values.value, conversationId: v};
      return v;
    } catch (_) {
      return values.value[conversationId] ?? 0;
    }
  }

  @override
  State<DisappearingMessagesSheet> createState() =>
      _DisappearingMessagesSheetState();
}

class _DisappearingMessagesSheetState extends State<DisappearingMessagesSheet> {
  static const _purple = Color(0xFF935CCC);
  static Color get _ink => AppPalette.c(0xFF111B21);
  static Color get _soft => AppPalette.c(0xFF667781);

  int _value = 0;
  bool _loading = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    DisappearingMessagesSheet.load(widget.conversationId).then((v) {
      if (mounted) setState(() {
        _value = v;
        _loading = false;
      });
    });
  }

  Future<void> _choose(int seconds) async {
    if (_saving || seconds == _value) return;
    final before = _value;
    setState(() {
      _value = seconds;
      _saving = true;
    });
    try {
      await SupaFlow.client.rpc('set_disappearing_messages', params: {
        'p_conversation_id': widget.conversationId,
        'p_seconds': seconds,
      });
      DisappearingMessagesSheet.values.value = {
        ...DisappearingMessagesSheet.values.value,
        widget.conversationId: seconds,
      };
      if (!mounted) return;
      Navigator.of(context).pop(seconds);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(seconds == 0
              ? 'Disappearing messages turned off'
              : 'New messages will disappear after ${DisappearingMessagesSheet.label(seconds)}')));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _value = before;
        _saving = false;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(serverErrorText(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppPalette.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      padding: EdgeInsets.fromLTRB(
          20, 12, 20, 16 + MediaQuery.of(context).padding.bottom),
      child: Column(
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
                    color: AppPalette.c(0xFFEFEBF2), shape: BoxShape.circle),
                child: const Icon(Icons.timer_outlined,
                    color: _purple, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(tr('Disappearing messages'),
                    style: TextStyle(
                        color: _ink,
                        fontSize: 17,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            tr('New messages in this chat will disappear for everyone after the time you choose. Messages already sent are not affected.'),
            style: TextStyle(color: _soft, fontSize: 13, height: 1.4),
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 30),
              child: Center(child: CircularProgressIndicator(color: _purple)),
            )
          else
            for (final e in DisappearingMessagesSheet.options.entries)
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _choose(e.key),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(e.value,
                            style: TextStyle(
                                color: _ink,
                                fontSize: 15.5,
                                fontWeight: FontWeight.w500)),
                      ),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _value == e.key
                                ? _purple
                                : const Color(0xFFB8BEC4),
                            width: 2,
                          ),
                        ),
                        child: _value == e.key
                            ? Center(
                                child: Container(
                                  width: 11,
                                  height: 11,
                                  decoration: const BoxDecoration(
                                      color: _purple, shape: BoxShape.circle),
                                ),
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

/// Current Disappearing messages value for a chat ("Off", "24 hours", ...).
class DisappearingLabel extends StatefulWidget {
  const DisappearingLabel({
    super.key,
    this.width,
    this.height,
    required this.conversationId,
    this.style,
  });

  final double? width;
  final double? height;
  final String conversationId;
  final TextStyle? style;

  @override
  State<DisappearingLabel> createState() => _DisappearingLabelState();
}

class _DisappearingLabelState extends State<DisappearingLabel> {
  @override
  void initState() {
    super.initState();
    if (widget.conversationId.isNotEmpty) {
      DisappearingMessagesSheet.load(widget.conversationId);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, int>>(
      valueListenable: DisappearingMessagesSheet.values,
      builder: (context, map, _) => Text(
        DisappearingMessagesSheet.label(map[widget.conversationId] ?? 0),
        style: widget.style,
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
