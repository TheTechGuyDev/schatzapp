import 'package:web/web.dart' as web;

String? _last;

void setWebChromeColor(int argb) {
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
