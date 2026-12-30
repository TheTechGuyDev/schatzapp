// Automatic FlutterFlow imports
import '/backend/schema/structs/index.dart';
import '/flutter_flow/ff_builtin_enums.dart';
import '/backend/supabase/supabase.dart';
import '/flutter_flow/flutter_flow_theme.dart';
import '/flutter_flow/flutter_flow_util.dart';
import '/custom_code/widgets/index.dart'; // Imports other custom widgets
import '/custom_code/actions/index.dart'; // Imports custom actions
import '/flutter_flow/custom_functions.dart'; // Imports custom functions
import 'package:flutter/material.dart' hide RepeatMode;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:go_router/go_router.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

/// True where the floating glass nav is used: iPhone/iPad and the web.
/// Android keeps the original bottom TabBar.
bool useGlassNavBar() =>
    kIsWeb || defaultTargetPlatform == TargetPlatform.iOS;

/// Space kept clear above the bottom edge of the screen (the iPhone home
/// bar line / browser bar). Browsers often report 0, so they get a fixed
/// minimum.
double bottomSafeGap(BuildContext context) {
  final pad = MediaQuery.viewPaddingOf(context).bottom;
  // Android buttons / gesture bar: stay fully above them.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return pad > 0 ? pad : 6.0;
  }
  if (pad > 0) return pad * 0.75;
  return kIsWeb ? 20.0 : 6.0;
}

/// Where the floating nav bar sits above the bottom edge.
/// On iPhone the gap between the nav and the home bar line equals the gap
/// between that line and the bottom edge (line: 5 high, 8 above the edge,
/// so the nav sits 8 above the line's top, 21 from the edge).
double navBarBottom(BuildContext context) {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 14.0 + bottomSafeGap(context);
  }
  final pad = MediaQuery.viewPaddingOf(context).bottom;
  // Home bar reported (installed iPhone app): 34 high, line near its bottom.
  if (pad > 0) return pad * 0.62;
  return 21.0;
}

/// Height of the floating nav bar on Home.
const double kGlassNavHeight = 68.0;

/// Bottom space a scrolling list needs so its last row can scroll up
/// past the floating nav bar (0 where the nav is not floating).
double navBarClearance(BuildContext context) => useGlassNavBar()
    ? kGlassNavHeight + navBarBottom(context) + 12.0
    : 0.0;

/// Gap under chat message input bars.
double chatInputBottom(BuildContext context) => 10.0 + bottomSafeGap(context);

/// One tab in [GlassNavBar].
/// Lets other screens (e.g. the chat drawer) ask Home to open a tab:
/// 0 Chats, 1 Calls, 2 Wallets, 3 Stories, 4 Profile.
/// The app's chat icon (same as the Chats tab), for use everywhere.
const IconData kSchatzChatIcon = IconData(0xf075,
    fontFamily: 'FontAwesomeRegular', fontPackage: 'font_awesome_flutter');

final ValueNotifier<int?> homeTabRequest = ValueNotifier<int?>(null);

class GlassNavItem {
  const GlassNavItem({required this.icon, required this.label});
  final Widget icon;
  final String label;
}

/// iOS-style floating glass tab bar: blurred translucent pill, a highlight
/// that slides with the TabController (including mid-swipe), a small bounce
/// on the selected icon, and the unread badges from [HomeTabBadges].
class GlassNavBar extends StatelessWidget {
  const GlassNavBar({
    super.key,
    required this.controller,
    required this.items,
    required this.currentUserId,
    this.height = 68.0,
    this.onTap,
  });

  final TabController controller;
  final List<GlassNavItem> items;
  final String currentUserId;
  final double height;
  final ValueChanged<int>? onTap;

  static const Color _purple = Color(0xFF935CCC);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final glass = dark
        ? const Color(0xFF1C1C1E).withValues(alpha: 0.62)
        : Colors.white.withValues(alpha: 0.70);
    final border = dark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.white.withValues(alpha: 0.85);
    final highlight = dark
        ? Colors.white.withValues(alpha: 0.14)
        : _purple.withValues(alpha: 0.13);
    final idle = dark ? Colors.white : const Color(0xFF111B21);

    return Container(
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(height / 2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.45 : 0.14),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(height / 2),
        // Android browsers: blur is very slow there and made every page lag,
        // so the bar is just see-through.
        child: BackdropFilter(
          enabled: !(kIsWeb && defaultTargetPlatform == TargetPlatform.android),
          filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
          child: Container(
            decoration: BoxDecoration(
              color: glass,
              borderRadius: BorderRadius.circular(height / 2),
              border: Border.all(color: border, width: 1),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: dark ? 0.06 : 0.35),
                  Colors.white.withValues(alpha: 0.0),
                ],
              ),
            ),
            padding: const EdgeInsets.all(5),
            child: LayoutBuilder(
              builder: (context, box) {
                final n = items.length;
                final slot = box.maxWidth / n;
                return AnimatedBuilder(
                  animation: controller.animation ?? controller,
                  builder: (context, _) {
                    final raw = controller.animation?.value ??
                        controller.index.toDouble();
                    // A tab that is not on the bar (Profile) is open.
                    final offBar = raw > n - 1 + 0.01;
                    final pos = raw.clamp(0.0, (n - 1).toDouble());
                    final selected = offBar ? -1 : pos.round();
                    return Stack(
                      clipBehavior: Clip.none,
                      children: [
                        // Sliding highlight capsule.
                        if (!offBar)
                        Positioned(
                          left: pos * slot,
                          top: 0,
                          bottom: 0,
                          width: slot,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: highlight,
                              borderRadius:
                                  BorderRadius.circular((height - 10) / 2),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            for (var i = 0; i < n; i++)
                              Expanded(
                                child: _GlassTab(
                                  item: items[i],
                                  selected: i == selected,
                                  activeColor: _purple,
                                  idleColor: idle,
                                  onTap: () {
                                    if (controller.index != i) {
                                      controller.animateTo(i,
                                          duration: const Duration(
                                              milliseconds: 320),
                                          curve: Curves.easeOutCubic);
                                    }
                                    onTap?.call(i);
                                  },
                                ),
                              ),
                          ],
                        ),
                        // Unread badges, aligned to the same 5 slots.
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 2,
                          height: 20,
                          child: HomeTabBadges(
                            width: box.maxWidth,
                            height: 20,
                            currentUserId: currentUserId,
                            selectedTab: controller.index,
                            tabCount: n,
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _GlassTab extends StatelessWidget {
  const _GlassTab({
    required this.item,
    required this.selected,
    required this.activeColor,
    required this.idleColor,
    required this.onTap,
  });

  final GlassNavItem item;
  final bool selected;
  final Color activeColor;
  final Color idleColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? activeColor : idleColor;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedScale(
              scale: selected ? 1.12 : 1.0,
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutBack,
              child: IconTheme(
                data: IconThemeData(color: color, size: 24),
                child: item.icon,
              ),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: TextStyle(
                fontFamily: 'Plus Jakarta Sans',
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: color,
                height: 1.1,
              ),
              child: Text(item.label,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    );
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!


/// Bottom nav for the chat drawer: same look as Home's nav bar.
/// Tapping an item goes back to Home on that tab.
class DrawerNavBar extends StatefulWidget {
  const DrawerNavBar({super.key, required this.currentUserId});
  final String currentUserId;

  @override
  State<DrawerNavBar> createState() => _DrawerNavBarState();
}

class _DrawerNavBarState extends State<DrawerNavBar>
    with SingleTickerProviderStateMixin {
  late final TabController _ctrl =
      TabController(length: 5, vsync: this, initialIndex: 0);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _go(int i) {
    homeTabRequest.value = i;
    final nav = Navigator.of(context);
    final router = GoRouter.of(context);
    Scaffold.maybeOf(context)?.closeDrawer();
    // Also leave pages opened on top of the router's pages (e.g. the AI
    // chat); otherwise Home changes tab underneath and stays hidden.
    nav.popUntil((r) => r.settings is Page || r.isFirst);
    router.goNamed('HomePage');
  }

  @override
  Widget build(BuildContext context) {
    const fa = 'font_awesome_flutter';
    final items = [
      GlassNavItem(
          label: 'Chats',
          icon: const FaIcon(FaIconData(IconData(0xf075,
              fontFamily: 'FontAwesomeRegular', fontPackage: fa)))),
      const GlassNavItem(label: 'Calls', icon: Icon(Icons.call_outlined)),
      GlassNavItem(
          label: 'Wallets',
          icon: const SchatzWalletIcon()),
      GlassNavItem(
          label: 'Stories',
          icon: const FaIcon(FaIconData(IconData(0xf592,
              fontFamily: 'FontAwesomeBrands', fontPackage: fa)))),
    ];
    return GlassNavBar(
      controller: _ctrl,
      items: items,
      currentUserId: widget.currentUserId,
      height: 62,
      onTap: _go,
    );
  }
}

/// Your own picture at the top of Chats; opens your Profile (which is no
/// longer on the bottom bar).
const Color _kAvatarPurple = Color(0xFF935CCC);

class MyAvatarButton extends StatefulWidget {
  const MyAvatarButton({
    super.key,
    this.width,
    this.height,
    this.size = 34,
    required this.onTap,
  });

  final double? width;
  final double? height;
  final double size;
  final VoidCallback onTap;

  @override
  State<MyAvatarButton> createState() => _MyAvatarButtonState();
}

class _MyAvatarButtonState extends State<MyAvatarButton> {
  static String _cachedUrl = '';
  static String _cachedName = '';
  String _url = _cachedUrl;
  String _name = _cachedName;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final me = SupaFlow.client.auth.currentUser?.id;
    if (me == null) return;
    try {
      final r = await SupaFlow.client
          .from('profiles')
          .select('avatar_url, full_name')
          .eq('id', me)
          .maybeSingle();
      _cachedUrl = (r?['avatar_url'] ?? '').toString();
      _cachedName = (r?['full_name'] ?? '').toString();
      if (mounted) {
        setState(() {
          _url = _cachedUrl;
          _name = _cachedName;
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    final hasUrl = _url.toLowerCase().startsWith('http');
    final initial = _name.trim().isEmpty ? '' : _name.trim()[0].toUpperCase();
    return Semantics(
      button: true,
      label: 'Profile',
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: s,
          height: s,
          padding: const EdgeInsets.all(2),
          decoration: const BoxDecoration(
            shape: BoxShape.circle,
            color: _kAvatarPurple,
          ),
          child: ClipOval(
            child: Container(
              color: const Color(0xFFEFE7F8),
              alignment: Alignment.center,
              child: hasUrl
                  ? cachedNetworkImage(
                      _url,
                      width: s,
                      height: s,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const Icon(Icons.person, color: _kAvatarPurple, size: 18),
                    )
                  : (initial.isEmpty
                      ? const Icon(Icons.person, color: _kAvatarPurple, size: 18)
                      : Text(initial,
                          style: const TextStyle(
                              color: _kAvatarPurple, fontWeight: FontWeight.w700))),
            ),
          ),
        ),
      ),
    );
  }
}

/// Outline wallet (flap on top, round clasp), drawn to match the design.
/// Takes its colour and size from the surrounding IconTheme like an Icon.
class SchatzWalletIcon extends StatelessWidget {
  const SchatzWalletIcon({super.key, this.size, this.color});

  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final s = size ?? theme.size ?? 24;
    return SizedBox(
      width: s,
      height: s,
      child: CustomPaint(
        painter: _WalletOutlinePainter(
            color ?? theme.color ?? const Color(0xFF384B57)),
      ),
    );
  }
}

class _WalletOutlinePainter extends CustomPainter {
  _WalletOutlinePainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24.0;
    Offset p(double x, double y) => Offset(x * k, y * k);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.9 * k
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Body with the top line running past it, and the folded flap.
    final body = Path()
      ..moveTo(p(20.3, 4.7).dx, p(20.3, 4.7).dy)
      ..lineTo(p(4.8, 4.7).dx, p(4.8, 4.7).dy)
      ..quadraticBezierTo(2.6 * k, 4.7 * k, 2.6 * k, 6.9 * k)
      ..lineTo(2.6 * k, 17.1 * k)
      ..quadraticBezierTo(2.6 * k, 19.3 * k, 4.8 * k, 19.3 * k)
      ..lineTo(19.2 * k, 19.3 * k)
      ..quadraticBezierTo(21.4 * k, 19.3 * k, 21.4 * k, 17.1 * k)
      ..lineTo(21.4 * k, 10.3 * k)
      ..quadraticBezierTo(21.4 * k, 8.1 * k, 19.2 * k, 8.1 * k)
      ..lineTo(4.8 * k, 8.1 * k)
      ..arcToPoint(p(4.8, 4.7),
          radius: Radius.circular(1.7 * k), clockwise: true);
    canvas.drawPath(body, stroke);

    // Clasp.
    canvas.drawCircle(
        p(18.0, 13.7), 1.3 * k, stroke..strokeWidth = 1.3 * k);
  }

  @override
  bool shouldRepaint(covariant _WalletOutlinePainter old) =>
      old.color != color;
}
