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

import 'package:flutter/material.dart';

class ChatSearchField extends StatefulWidget {
  const ChatSearchField({
    super.key,
    this.width,
    this.height,
    required this.onQueryChanged,
    required this.onClose,
  });

  final double? width;
  final double? height;
  final Future Function(String query) onQueryChanged;
  final Future Function() onClose;

  @override
  State<ChatSearchField> createState() => _ChatSearchFieldState();
}

class _ChatSearchFieldState extends State<ChatSearchField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _close() {
    _controller.clear();
    _focus.unfocus();
    widget.onQueryChanged('');
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: widget.height ?? 45,
      child: Container(
        decoration: BoxDecoration(
          color: AppPalette.c(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: AppPalette.black26),
        ),
        child: Row(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 10),
              child: Icon(Icons.search, color: AppPalette.black54, size: 24),
            ),
            Expanded(
              child: TextField(
  textCapitalization: TextCapitalization.sentences,
                controller: _controller,
                focusNode: _focus,
                maxLength: 150,
                textInputAction: TextInputAction.search,
                onChanged: (v) => widget.onQueryChanged(v),
                style: TextStyle(fontSize: 15, color: AppPalette.black87),
                decoration: InputDecoration(
                  isDense: true,
                  counterText: '',
                  border: InputBorder.none,
                  hintText: tr('Search messages'),
                ),
              ),
            ),
            GestureDetector(
              onTap: _close,
              child: Container(
                margin: const EdgeInsets.only(right: 8),
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppPalette.black12,
                ),
                child: Icon(Icons.close, size: 16, color: AppPalette.black87),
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
