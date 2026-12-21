// Automatic FlutterFlow imports
import '/flutter_flow/flutter_flow_util.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'web_chrome.dart' as web_chrome;

/// Code / PIN boxes on iPhone and Android browsers.
/// pin_code_fields closes and reopens the keyboard on every tap when it
/// thinks no keyboard is showing, and in a browser it never sees the
/// keyboard, so the keyboard jumped up and down. On the web this sits over
/// the boxes and just focuses them; elsewhere it does nothing.
class PinTapFix extends StatelessWidget {
  const PinTapFix({super.key, required this.focusNode, required this.child});

  final FocusNode? focusNode;
  final Widget child;

  void _tap() {
    final n = focusNode;
    if (n == null) return;
    if (!n.hasFocus) {
      n.requestFocus();
    } else if (!web_chrome.webKeyboardOpen()) {
      // Focused but the keyboard was closed (e.g. "Done"): open it again.
      n.unfocus();
      Future.delayed(const Duration(milliseconds: 60), n.requestFocus);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb) return child;
    return Stack(children: [
      child,
      Positioned.fill(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _tap,
        ),
      ),
    ]);
  }
}
