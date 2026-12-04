import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// How far the browser (Safari on iPhone) slid the whole page up to make
/// room for the keyboard.
double keyboardPan() {
  final vv = web.window.visualViewport;
  if (vv == null) return 0;
  final v = vv.offsetTop;
  return v > 0 ? v : 0;
}

/// Calls [onChange] whenever the visible part of the page moves or
/// changes size (keyboard opening/closing). Returns a function to stop.
void Function() listenKeyboardPan(void Function() onChange) {
  final vv = web.window.visualViewport;
  if (vv == null) return () {};
  final handler = ((web.Event _) => onChange()).toJS;
  vv.addEventListener('scroll', handler);
  vv.addEventListener('resize', handler);
  return () {
    vv.removeEventListener('scroll', handler);
    vv.removeEventListener('resize', handler);
  };
}
