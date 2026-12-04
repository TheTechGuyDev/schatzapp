/// Apps: the screen never slides, nothing to correct.
double keyboardPan() => 0;

/// Calls [onChange] when the browser slides the page; nothing in apps.
void Function() listenKeyboardPan(void Function() onChange) => () {};
