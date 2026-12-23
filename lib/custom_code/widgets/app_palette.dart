import 'package:flutter/material.dart';

/// Colours that follow Light / Dark mode for screens that were designed
/// with fixed light-mode colours. In light mode every colour stays exactly
/// as designed; in dark mode dark text turns light and light backgrounds
/// turn dark.
class AppPalette {
  AppPalette._();

  /// Set by the app on every theme build.
  static bool dark = false;

  static const Map<int, int> _darkMap = {
    // Text and icons (dark -> light)
    0xFF111B21: 0xFFE9EDEF,
    0xFF3F4A52: 0xFFB8C2C9,
    0xFF1B1230: 0xFFEDE7F6,
    0xFF2A1F3F: 0xFFE2DAF0,
    0xFF2D2D2D: 0xFFE0E0E0,
    0xFF000000: 0xFFE9EDEF,
    0xDD000000: 0xDEFFFFFF, // black87
    0x8A000000: 0xB3FFFFFF, // black54
    // Secondary text (grey -> lighter grey)
    0xFF667781: 0xFF8696A0,
    0xFF6B7280: 0xFF9AA3AE,
    0xFF6B6480: 0xFFA99FBF,
    // Backgrounds and cards (light -> dark)
    0xFFFFFFFF: 0xFF111B21,
    0xFFEFEBF2: 0xFF2A2535,
    0xFFF0F0F0: 0xFF1F2C34,
    0xFFF1F5F9: 0xFF1F2C34,
    0xFFF2EEF8: 0xFF2A2535,
    0xFFF2EEF7: 0xFF2A2535,
    0xFDF6F6FB: 0xFD1F2C34,
    0xFFE9DDF5: 0xFF33294A,
    0xFFE4DAEF: 0xFF33294A,
    0xFFE1D5EA: 0xFF33294A,
    0xFFE3DCEC: 0xFF33294A,
    // Lines and borders
    0xFFE5E7EB: 0xFF2A3942,
    0xFFE9EDEF: 0xFF2A3942,
    0xFFE0E3E7: 0xFF2A3942,
    0xFFE2E0E4: 0xFF2A3942,
    0xFFE6E6E6: 0xFF2A3942,
    0xFFD9D9D9: 0xFF3B4A54,
  };

  /// The colour [argb] in light mode, its dark-mode partner in dark mode.
  static Color c(int argb) {
    if (!dark) return Color(argb);
    final m = _darkMap[argb];
    if (m != null) return Color(m);
    return Color(_auto(argb));
  }

  /// Dark-mode partner worked out from the colour itself: light greys and
  /// soft tints become dark surfaces, near-black text becomes light.
  /// Bright brand / status colours (purple, red, green...) stay as they are.
  static int _auto(int argb) {
    final a = (argb >> 24) & 0xFF;
    if (a == 0) return argb;
    final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
    final mx = [r, g, b].reduce((x, y) => x > y ? x : y);
    final mn = [r, g, b].reduce((x, y) => x < y ? x : y);
    final sat = mx - mn;
    final lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255;
    // Light surfaces (white, greys, soft lavender / blue tints).
    if (lum > 0.80 && sat <= 45) {
      final tinted = sat > 12 && b >= r && b >= g; // lavender / blue tint
      final rgb = tinted
          ? 0x2A2535
          : lum > 0.95
              ? 0x1F2C34
              : 0x2A3942;
      return (a << 24) | rgb;
    }
    // Near-black text / icons (not see-through shadows or overlays).
    if (lum < 0.22 && sat <= 40 && a >= 0xC0) {
      return (a << 24) | 0xE9EDEF;
    }
    return argb;
  }

  /// Would this colour change in dark mode?
  static bool changes(int argb) {
    if (_darkMap.containsKey(argb)) return true;
    return _auto(argb) != argb;
  }

  /// Card / sheet / page background (white in light mode).
  static Color get surface => c(0xFFFFFFFF);

  /// Main text (near black in light mode).
  static Color get ink => c(0xFF111B21);

  /// Soft grey text.
  static Color get soft => c(0xFF667781);

  /// Colors.black87 / black54 used as text or icon colour.
  static Color get black87 => c(0xDD000000);
  static Color get black54 => c(0x8A000000);
  static Color get black45 => Color(dark ? 0xFF8696A0 : 0x73000000);
  static Color get black38 => Color(dark ? 0x99FFFFFF : 0x61000000);
  static Color get black26 => Color(dark ? 0x52FFFFFF : 0x42000000);
  static Color get black12 => Color(dark ? 0x26FFFFFF : 0x1F000000);

  /// Drag handle on bottom sheets: clearly visible in light and dark mode.
  static Color get handle => Color(dark ? 0x80FFFFFF : 0xFFD5CFDD);
}

/// Rebuilds every screen when Light / Dark changes, so the colours above
/// update everywhere at once.
class AppPaletteScope extends StatefulWidget {
  const AppPaletteScope({super.key, required this.child});
  final Widget child;

  @override
  State<AppPaletteScope> createState() => _AppPaletteScopeState();
}

class _AppPaletteScopeState extends State<AppPaletteScope> {
  bool? _last;

  void _rebuildAll(Element e) {
    e.markNeedsBuild();
    e.visitChildren(_rebuildAll);
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    AppPalette.dark = dark;
    if (_last != null && _last != dark) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) (context as Element).visitChildren(_rebuildAll);
      });
    }
    _last = dark;
    return widget.child;
  }
}

/// Sharp dark outline + soft glow, so white text stays readable on any
/// photo or video (light or dark).
const List<Shadow> kOnMediaTextShadows = [
  Shadow(offset: Offset(0, 1), blurRadius: 1.5, color: Color(0xE6000000)),
  Shadow(offset: Offset(0, 0), blurRadius: 6, color: Color(0x99000000)),
];
