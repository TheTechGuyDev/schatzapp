import 'package:web/web.dart' as web;

String? _last;
int _base = 0xFFFFFFFF;
int? _override;

/// The app background; Safari/PWA top and bottom bars follow it.
void setWebChromeColor(int argb) {
  _base = argb;
  _apply(_override ?? argb);
}

/// A screen that fills the top edge with its own colour (e.g. the wallet
/// welcome) sets it here; pass null to go back to the app background.
void setWebChromeOverride(int? argb) {
  _override = argb;
  _apply(argb ?? _base);
}

void _apply(int argb) {
  final hex = '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
  if (hex == _last) return;
  _last = hex;
  try {
    final metas = web.document.querySelectorAll('meta[name="theme-color"]');
    for (var i = 0; i < metas.length; i++) {
      (metas.item(i) as web.Element).setAttribute('content', hex);
    }
    web.document.documentElement?.setAttribute(
        'style', 'background-color: $hex;');
    web.document.body?.setAttribute('style', 'background-color: $hex;');
  } catch (_) {}
}

/// iPhone/Android browser keyboard is showing (the visible area is much
/// shorter than the window). Flutter web does not report it as an inset.
bool webKeyboardOpen() {
  try {
    final vv = web.window.visualViewport;
    if (vv == null) return false;
    return web.window.innerHeight - vv.height > 120;
  } catch (_) {
    return false;
  }
}
