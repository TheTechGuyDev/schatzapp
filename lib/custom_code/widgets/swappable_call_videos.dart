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
import '/custom_code/actions/join_agora_call.dart' show AgoraCallManager;
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

class SwappableCallVideos extends StatefulWidget {
  const SwappableCallVideos({
    Key? key,
    this.width,
    this.height,
  }) : super(key: key);

  final double? width;
  final double? height;

  @override
  State<SwappableCallVideos> createState() => _SwappableCallVideosState();
}

class _SwappableCallVideosState extends State<SwappableCallVideos> {
  static const double _smallW = 150.0;
  static const double _smallH = 200.0;
  static const double _margin = 8.0;

  final GlobalKey _localKey = GlobalKey();
  final GlobalKey _remoteKey = GlobalKey();
  bool _isLocalFullScreen = false;
  Offset? _pos;

  void _swap() {
    setState(() {
      _isLocalFullScreen = !_isLocalFullScreen;
    });
  }

  @override
  Widget build(BuildContext context) {
    // 3 or more people: everyone on screen (grid), like group video apps.
    return ValueListenableBuilder<List<int>>(
      valueListenable: AgoraCallManager.remoteUids,
      builder: (context, uids, _) => uids.length >= 2
          ? GroupVideoGrid(uids: uids)
          : _oneToOne(context),
    );
  }

  Widget _oneToOne(BuildContext context) {
    final Widget bigWidget = _isLocalFullScreen
        ? LocalVideoRenderer(
            key: _localKey,
            width: double.infinity,
            height: double.infinity,
          )
        : RemoteVideoRenderer(
            key: _remoteKey,
            width: double.infinity,
            height: double.infinity,
          );

    final Widget smallWidget = _isLocalFullScreen
        ? RemoteVideoRenderer(
            key: _remoteKey,
            width: _smallW,
            height: _smallH,
          )
        : LocalVideoRenderer(
            key: _localKey,
            width: _smallW,
            height: _smallH,
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width;
        final h = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : MediaQuery.of(context).size.height;
        final maxX = (w - _smallW - _margin).clamp(_margin, double.infinity);
        final maxY = (h - _smallH - _margin).clamp(_margin, double.infinity);

        _pos ??= Offset(maxX, ((h - _smallH) * 0.175).clamp(_margin, maxY));
        final pos = Offset(
          _pos!.dx.clamp(_margin, maxX),
          _pos!.dy.clamp(_margin, maxY),
        );

        return SizedBox(
          width: widget.width,
          height: widget.height,
          child: Stack(
            children: [
              Positioned.fill(child: bigWidget),
              Positioned(
                left: pos.dx,
                top: pos.dy,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18.0),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: _smallW,
                    height: _smallH,
                    child: Stack(
                      children: [
                        Positioned.fill(child: smallWidget),
                        // The video is a native platform view that steals
                        // touches, so an invisible layer on top catches the
                        // tap (swap) and the drag (move).
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _swap,
                            onPanUpdate: (d) {
                              setState(() {
                                final n = (_pos ?? pos) + d.delta;
                                _pos = Offset(
                                  n.dx.clamp(_margin, maxX),
                                  n.dy.clamp(_margin, maxY),
                                );
                              });
                            },
                            child: const SizedBox.expand(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
/// Group video: everyone in a grid (2 columns standing up, more columns
/// when the phone is turned). Tap someone to make them big, with everyone
/// else in a row at the bottom; tap the big video to go back to the grid.
/// Your own camera is the small window you can drag.
class GroupVideoGrid extends StatefulWidget {
  const GroupVideoGrid({super.key, required this.uids});
  final List<int> uids;

  @override
  State<GroupVideoGrid> createState() => _GroupVideoGridState();
}

class _GroupVideoGridState extends State<GroupVideoGrid> {
  int? _focus;
  Offset? _selfPos;
  static const double _gap = 4;

  Widget _tile(int uid, {double radius = 14}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          RemoteVideoRenderer(
            key: ValueKey('grid-$uid'),
            uid: uid,
            width: double.infinity,
            height: double.infinity,
          ),
          // Video views catch touches, so a clear layer takes the tap.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _focus = _focus == uid ? null : uid),
              child: const SizedBox.expand(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _grid(double w, double h, bool landscape) {
    final n = widget.uids.length;
    final cols = landscape
        ? (n <= 2 ? 2 : (n <= 6 ? 3 : 4))
        : (n <= 2 ? 1 : (n <= 6 ? 2 : 3));
    final rows = (n / cols).ceil();
    final cw = (w - _gap * (cols + 1)) / cols;
    final ch = (h - _gap * (rows + 1)) / rows;
    return Stack(
      children: [
        for (var i = 0; i < n; i++)
          Positioned(
            left: _gap + (i % cols) * (cw + _gap),
            top: _gap + (i ~/ cols) * (ch + _gap),
            width: cw,
            height: ch,
            child: _tile(widget.uids[i]),
          ),
      ],
    );
  }

  Widget _spotlight(double w, double h, bool landscape) {
    final others = widget.uids.where((u) => u != _focus).toList();
    const tw = 86.0, th = 116.0;
    return Stack(
      children: [
        Positioned.fill(child: _tile(_focus!, radius: 0)),
        Positioned(
          left: 0,
          right: 0,
          bottom: landscape ? 12 : 150,
          height: th,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: others.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) => SizedBox(
                width: tw, height: th, child: _tile(others[i], radius: 12)),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_focus != null && !widget.uids.contains(_focus)) _focus = null;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final landscape = w > h;
      const sw = 96.0, sh = 128.0;
      final maxX = (w - sw - 8).clamp(8.0, double.infinity);
      final maxY = (h - sh - 8).clamp(8.0, double.infinity);
      _selfPos ??= Offset(maxX, landscape ? 12 : h * 0.12);
      final pos = Offset(
          _selfPos!.dx.clamp(8.0, maxX), _selfPos!.dy.clamp(8.0, maxY));
      return Container(
        color: Colors.black,
        child: Stack(
          children: [
            Positioned.fill(
              child: SafeArea(
                child: _focus == null
                    ? LayoutBuilder(
                        builder: (context, b) =>
                            _grid(b.maxWidth, b.maxHeight, landscape))
                    : LayoutBuilder(
                        builder: (context, b) =>
                            _spotlight(b.maxWidth, b.maxHeight, landscape)),
              ),
            ),
            // My camera.
            Positioned(
              left: pos.dx,
              top: pos.dy,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: sw,
                  height: sh,
                  child: Stack(
                    children: [
                      const Positioned.fill(
                        child: LocalVideoRenderer(
                            width: sw, height: sh),
                      ),
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (d) => setState(() {
                            final n = (_selfPos ?? pos) + d.delta;
                            _selfPos = Offset(
                                n.dx.clamp(8.0, maxX), n.dy.clamp(8.0, maxY));
                          }),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
