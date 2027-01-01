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
import 'app_tr.dart';
// Begin custom widget code
// DO NOT REMOVE OR MODIFY THE CODE ABOVE!

import 'dart:async';
import 'package:google_fonts/google_fonts.dart';
import 'package:go_router/go_router.dart';
import '/flutter_flow/nav/nav.dart' show appNavigatorKey;
import '/custom_code/actions/join_agora_call.dart';

// Remembers when each call was connected, so the timer keeps counting while
// the call screen is minimized and shows the right time when it comes back.
class _CallClock {
  static final Map<String, DateTime> start = {};
  // When the outgoing call started dialing (for the 40 second cut-off).
  static final Map<String, DateTime> dialStart = {};
}

// Keeps a call honest while it is running, even when the call screen is
// minimized: pings the server every 20 seconds, reads the server's end time
// for the call, and shows the countdown warnings.
class _CallGuard {
  static String? _callId;
  static Timer? _tick;
  static Timer? _beat;
  static DateTime? _endsAt; // server time (UTC)
  static Duration _offset = Duration.zero; // server time minus phone time
  static bool _viaLink = false;
  static final Set<int> _warned = {};
  static bool _finalShown = false;

  // Bumped when the connection stayed down for 2 minutes.
  static final ValueNotifier<int> lostSignal = ValueNotifier<int>(0);

  // Last "muted by host" time already acted on, per call.
  static final Map<String, DateTime> mutedHandled = {};

  static DateTime serverNow() => DateTime.now().toUtc().add(_offset);

  static void start(String callId) {
    if (_callId == callId && _tick != null) return;
    stop();
    _callId = callId;
    _endsAt = null;
    _offset = Duration.zero;
    _viaLink = false;
    _warned.clear();
    _finalShown = false;
    AgoraCallManager.onReconnectTimeout = _handleLost;
    _beat = Timer.periodic(const Duration(seconds: 20), (_) => _heartbeat());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _check());
    _heartbeat();
  }

  static void stop() {
    _tick?.cancel();
    _beat?.cancel();
    _tick = null;
    _beat = null;
    _callId = null;
    _endsAt = null;
    if (AgoraCallManager.onReconnectTimeout == _handleLost) {
      AgoraCallManager.onReconnectTimeout = null;
    }
  }

  // Tells the server this phone's real Agora ID and channel, so the host's
  // Mute and Remove can be enforced on the Agora side later.
  static Future<void> _reportAgora(String id) async {
    final uid = AgoraCallManager.myUid;
    final channel = AgoraCallManager.channelName;
    if (uid == null || channel == null || channel.isEmpty) return;
    try {
      await SupaFlow.client.rpc('call_report_agora', params: {
        'p_call_id': id,
        'p_uid': uid,
        'p_channel': channel,
      });
    } catch (_) {}
  }

  static Future<void> _heartbeat() async {
    final id = _callId;
    if (id == null) return;
    _reportAgora(id);
    try {
      final res = await SupaFlow.client
          .rpc('call_heartbeat', params: {'p_call_id': id});
      if (_callId != id) return;
      final m = Map<String, dynamic>.from(res as Map);
      final now = DateTime.tryParse('${m['now']}');
      if (now != null) {
        _offset = now.toUtc().difference(DateTime.now().toUtc());
      }
      final e = m['ends_at'];
      _endsAt = e == null ? null : DateTime.tryParse('$e')?.toUtc();
      _viaLink = m['via_link'] == true;
      final st = '${m['status']}';
      if (st == 'ended' || st == 'missed' || st == 'declined') stop();
    } catch (_) {}
  }

  static void _toast(String t, {int seconds = 6}) {
    final ctx = appNavigatorKey.currentContext;
    if (ctx == null) return;
    ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
        SnackBar(content: Text(t), duration: Duration(seconds: seconds)));
  }

  static void _check() {
    final end = _endsAt;
    if (end == null) return;
    final remaining =
        end.difference(DateTime.now().toUtc().add(_offset)).inSeconds;
    final marks = _viaLink ? [300, 60] : [600, 60];
    if (remaining > 0) {
      final due =
          marks.where((m) => remaining <= m && !_warned.contains(m)).toList();
      if (due.isNotEmpty) {
        final smallest = due.reduce((a, b) => a < b ? a : b);
        _warned.addAll(due);
        _toast(smallest == 60
            ? 'Your call will end in 1 minute.'
            : 'Your call will end in ${smallest ~/ 60} minutes.');
      }
    } else if (!_finalShown) {
      _finalShown = true;
      _toast(
          _viaLink
              ? "Your call has reached its 45-minute time limit. You can start another call whenever you're ready."
              : 'Your call has reached its maximum duration.',
          seconds: 8);
    }
  }

  static void _handleLost() {
    final id = _callId;
    if (id == null) return;
    _toast('Connection lost. The call has ended.');
    lostSignal.value++;
    // If no call screen is open (minimized), end the call from here.
    Future.delayed(const Duration(seconds: 1), () async {
      if (_callId != id) return;
      stop();
      _CallBubble.hide();
      await endCall(id);
    });
  }
}

// The floating bubble shown while a call is minimized.
class _CallBubble {
  static OverlayEntry? _entry;

  static bool get isShowing => _entry != null;

  static void hide() {
    try {
      _entry?.remove();
    } catch (_) {}
    _entry = null;
  }

  static void show({
    required OverlayState overlay,
    required GoRouter router,
    required String callId,
    required String conversationId,
    required String name,
    required String avatar,
    required String callType,
    required String channel,
  }) {
    hide();
    _entry = OverlayEntry(
      builder: (_) => _BubbleBody(
        router: router,
        callId: callId,
        conversationId: conversationId,
        name: name,
        avatar: avatar,
        callType: callType,
        channel: channel,
      ),
    );
    overlay.insert(_entry!);
  }
}

class _BubbleBody extends StatefulWidget {
  const _BubbleBody({
    required this.router,
    required this.callId,
    required this.conversationId,
    required this.name,
    required this.avatar,
    required this.callType,
    required this.channel,
  });

  final GoRouter router;
  final String callId;
  final String conversationId;
  final String name;
  final String avatar;
  final String callType;
  final String channel;

  @override
  State<_BubbleBody> createState() => _BubbleBodyState();
}

class _BubbleBodyState extends State<_BubbleBody> {
  Offset? _pos;
  Timer? _tick;
  Timer? _poll;
  bool _closing = false;
  bool _ringing = false;
  int _n = 0;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => _checkEnded());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _checkEnded() async {
    if (_closing) return;
    final answeredAlready = _CallClock.start.containsKey(widget.callId);
    // Connected calls are checked every 2 seconds, dialing calls every second.
    if (answeredAlready && (_n++ % 2 != 0)) return;
    try {
      final row = await SupaFlow.client
          .from('calls')
          .select('status, ringing_at')
          .eq('id', widget.callId)
          .maybeSingle();
      final s = (row?['status'] ?? '').toString();
      if (!answeredAlready) {
        if (row?['ringing_at'] != null && !_ringing && mounted) {
          setState(() => _ringing = true);
        }
        if (s == 'answered') {
          _CallClock.start.putIfAbsent(widget.callId, () => DateTime.now());
          _CallClock.dialStart.remove(widget.callId);
          callTone('stop');
        } else if (s == 'ringing') {
          final st = _CallClock.dialStart[widget.callId];
          if (st != null && DateTime.now().difference(st).inSeconds >= 40) {
            await _end();
            return;
          }
        }
      }
      var removed = false;
      final me = SupaFlow.client.auth.currentUser?.id;
      if (me != null && s != 'ended' && s != 'missed' && s != 'declined') {
        final part = await SupaFlow.client
            .from('call_participants')
            .select('status')
            .eq('call_id', widget.callId)
            .eq('user_id', me)
            .maybeSingle();
        removed = part?['status']?.toString() == 'removed';
      }
      if (removed || s == 'ended' || s == 'missed' || s == 'declined') {
        _closing = true;
        callTone('stop');
        _CallClock.dialStart.remove(widget.callId);
        _CallGuard.stop();
        _CallBubble.hide();
        await leaveCallLocally();
      }
    } catch (_) {}
  }

  String _clock() {
    final st = _CallClock.start[widget.callId];
    final sec = st == null ? 0 : DateTime.now().difference(st).inSeconds;
    final h = sec ~/ 3600;
    final m = ((sec % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (sec % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String _label() {
    if (_CallClock.start.containsKey(widget.callId)) return _clock();
    return _ringing ? 'Ringing...' : 'Calling...';
  }

  void _open() {
    if (_closing) return;
    _closing = true;
    _CallBubble.hide();
    if (!_CallClock.start.containsKey(widget.callId)) {
      // Still dialing: go back to the calling screen.
      widget.router.pushNamed('ActiveCallScreen', queryParameters: {
        'callId': widget.callId,
        'conversationId': widget.conversationId,
        'calleeName': widget.name,
        'calleeAvatar': widget.avatar,
        'callType': widget.callType,
        'agoraChannelName': widget.channel,
        'agoraToken': 'rejoin',
        'agoraUid': '${AgoraCallManager.myUid ?? 0}',
      });
      return;
    }
    widget.router.pushNamed('ConnectedCallScreen', queryParameters: {
      'callId': widget.callId,
      'conversationId': widget.conversationId,
      'otherUserName': widget.name,
      'otherUserAvatar': widget.avatar,
      'callType': widget.callType,
      'agoraChannelName': widget.channel,
    });
  }

  Future<void> _end() async {
    if (_closing) return;
    _closing = true;
    callTone('stop');
    _CallClock.dialStart.remove(widget.callId);
    _CallGuard.stop();
    _CallBubble.hide();
    await endCall(widget.callId);
  }

  bool get _videoPip =>
      widget.callType == 'video' &&
      _CallClock.start.containsKey(widget.callId) &&
      AgoraCallManager.remoteUid != null;

  /// Video call: a small live video window (the other person), draggable.
  Widget _pip(Size size, double top) {
    const w = 118.0, h = 168.0;
    _pos = Offset(
      _pos!.dx.clamp(8.0, size.width - w - 8),
      _pos!.dy.clamp(top + 8, size.height - h - 20),
    );
    return Positioned(
      left: _pos!.dx,
      top: _pos!.dy,
      child: GestureDetector(
        onPanUpdate: (d) {
          final n = _pos! + d.delta;
          setState(() {
            _pos = Offset(
              n.dx.clamp(8.0, size.width - w - 8),
              n.dy.clamp(top + 8, size.height - h - 20),
            );
          });
        },
        onTap: _open,
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: w,
            height: h,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: Colors.black,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white, width: 2),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.35),
                    blurRadius: 14,
                    offset: const Offset(0, 5))
              ],
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                const IgnorePointer(
                    child: RemoteVideoRenderer(width: w, height: h)),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(8, 14, 6, 6),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black54],
                      ),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(_label(),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12)),
                        ),
                        GestureDetector(
                          onTap: _end,
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: const BoxDecoration(
                                color: Color(0xFFE5484D),
                                shape: BoxShape.circle),
                            child: const Icon(Icons.call_end_rounded,
                                color: Colors.white, size: 16),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final top = MediaQuery.of(context).padding.top;
    _pos ??= Offset(size.width - 200, top + 70);
    if (_videoPip) return _pip(size, top);
    final initial = widget.name.isNotEmpty ? widget.name[0].toUpperCase() : '?';
    return Positioned(
      left: _pos!.dx,
      top: _pos!.dy,
      child: GestureDetector(
        onPanUpdate: (d) {
          final n = _pos! + d.delta;
          setState(() {
            _pos = Offset(
              n.dx.clamp(8.0, size.width - 190),
              n.dy.clamp(top + 8, size.height - 120),
            );
          });
        },
        onTap: _open,
        child: Material(
          color: Colors.transparent,
          child: Container(
            height: 60,
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            decoration: BoxDecoration(
              color: const Color(0xFF935CCC),
              borderRadius: BorderRadius.circular(30),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.3),
                    blurRadius: 14,
                    offset: const Offset(0, 5))
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipOval(
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: widget.avatar.startsWith('http')
                        ? cachedNetworkImage(widget.avatar,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => Container(
                                color: Colors.white24,
                                alignment: Alignment.center,
                                child: Text(initial,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w800))))
                        : Container(
                            color: Colors.white24,
                            alignment: Alignment.center,
                            child: Text(initial,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w800))),
                  ),
                ),
                const SizedBox(width: 10),
                Text(_label(),
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 15)),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: _end,
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: const BoxDecoration(
                        color: Color(0xFFE5484D), shape: BoxShape.circle),
                    child: const Icon(Icons.call_end_rounded,
                        color: Colors.white, size: 20),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The call screen: used while ringing (connected = false) and during the
/// call (connected = true).
///
/// Light by default, dark when the app is dark.
class ModernCallView extends StatefulWidget {
  const ModernCallView({
    super.key,
    this.width,
    this.height,
    required this.callId,
    required this.conversationId,
    required this.otherUserName,
    required this.otherUserAvatar,
    required this.callType,
    required this.agoraChannelName,
    required this.connected,
  });

  final double? width;
  final double? height;
  final String callId;
  final String conversationId;
  final String otherUserName;
  final String otherUserAvatar;
  final String callType;
  final String agoraChannelName;
  final bool connected;

  @override
  State<ModernCallView> createState() => _ModernCallViewState();
}

class _ModernCallViewState extends State<ModernCallView>
    with SingleTickerProviderStateMixin {
  static const Color _purple = Color(0xFF935CCC);
  static const Color _red = Color(0xFFE5484D);

  late final AnimationController _pulse;
  Timer? _timer;
  Timer? _pollTimer;
  Timer? _hideTimer;
  int _seconds = 0;
  bool _muted = false;
  bool _speaker = false;
  bool _videoOff = false;
  late bool _isVideo;
  bool _hungUp = false;
  bool _ringingSeen = false;
  bool _keepTone = false;
  Timer? _dialTimer;
  bool _isGroup = false;
  final Map<String, String> _knownNames = {};
  // Group calls: the group chat's name and photo (empty when the call has
  // no group chat), loaded once.
  bool _gLoaded = false;
  String _gConvName = '';
  String _gConvAvatar = '';

  /// Title of the call screen. Group calls: the group's name, or the people
  /// in the call ("My Airte, My Rib +2 others"); otherwise the other person.
  String get _title {
    if (!_isGroup) return widget.otherUserName;
    if (_gConvName.isNotEmpty) return _gConvName;
    final me = SupaFlow.client.auth.currentUser?.id;
    final others = [
      for (final m in _members)
        if ('${m['id']}' != me)
          (_knownNames['${m['id']}'] ?? '${m['full_name'] ?? ''}').trim()
    ].where((n) => n.isNotEmpty).toList();
    return others.isEmpty ? widget.otherUserName : callNamesLine(others);
  }

  /// Photo of the call screen: the group's photo (or the group icon).
  String get _photo =>
      _isGroup ? _gConvAvatar : widget.otherUserAvatar.trim();

  /// "Started by TEMI" for people who did not start the group call.
  String get _startedBy {
    if (!_isGroup || _hostId.isEmpty || _iAmHost) return '';
    final n = (_knownNames[_hostId] ?? '').trim();
    final host = n.isNotEmpty
        ? n
        : '${_members.firstWhere((m) => '${m['id']}' == _hostId, orElse: () => const {})['full_name'] ?? ''}'
            .trim();
    return host.isEmpty ? '' : 'Started by ${callShortName(host)}';
  }
  List<Map<String, dynamic>> _members = [];
  // Each person's Agora ID, to show who is talking.
  final Map<String, int> _agoraOf = {};
  String _hostId = '';
  String _peerId = '';
  bool _viaLink = false;
  List<Map<String, dynamic>> _joinRequests = [];

  bool get _iAmHost {
    final me = SupaFlow.client.auth.currentUser?.id ?? '';
    return me.isNotEmpty && _hostId == me;
  }

  // Video upgrade request state.
  bool _myRequestPending = false;
  String? _incomingRequestName;
  String? _lastRequester;

  // Tap-to-hide controls (video mode).
  bool _controlsVisible = true;
  Offset? _downPos;
  DateTime? _downTime;

  @override
  void initState() {
    super.initState();
    _isVideo = widget.callType == 'video';
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    if (_CallBubble.isShowing) _CallBubble.hide();
    _CallGuard.start(widget.callId);
    AgoraCallManager.connection.addListener(_onConnection);
    _CallGuard.lostSignal.addListener(_onLost);
    if (widget.connected) {
      _CallClock.start.putIfAbsent(widget.callId, () => DateTime.now());
      _syncSeconds();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(_syncSeconds);
      });
    }
    if (widget.connected) {
      callTone('stop');
    } else {
      _CallClock.dialStart.putIfAbsent(widget.callId, () => DateTime.now());
      callTone('ringback');
      _dialTimer =
          Timer.periodic(const Duration(seconds: 1), (_) => _dialCheck());
      _dialCheck();
    }
    _poll();
    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) => _poll());
    _scheduleHide();
  }

  // While dialing: switches "Calling" to "Ringing" and cuts the call after
  // 40 seconds without an answer.
  Future<void> _dialCheck() async {
    if (_hungUp || widget.connected || !mounted) return;
    try {
      final row = await SupaFlow.client
          .from('calls')
          .select('status, ringing_at')
          .eq('id', widget.callId)
          .maybeSingle();
      if (row == null || !mounted || _hungUp) return;
      if (row['ringing_at'] != null && !_ringingSeen) {
        setState(() => _ringingSeen = true);
      }
      if ((row['status'] ?? '').toString() == 'ringing') {
        final st = _CallClock.dialStart[widget.callId];
        if (st != null && DateTime.now().difference(st).inSeconds >= 40) {
          await _end();
        }
      }
    } catch (_) {}
  }

  void _syncSeconds() {
    final st = _CallClock.start[widget.callId];
    _seconds = st == null ? 0 : DateTime.now().difference(st).inSeconds;
  }

  @override
  void dispose() {
    AgoraCallManager.connection.removeListener(_onConnection);
    _CallGuard.lostSignal.removeListener(_onLost);
    _timer?.cancel();
    _pollTimer?.cancel();
    _hideTimer?.cancel();
    _dialTimer?.cancel();
    if (!widget.connected && !_keepTone) callTone('stop');
    _pulse.dispose();
    super.dispose();
  }

  bool get _dark => Theme.of(context).brightness == Brightness.dark;
  Color get _ink => _dark ? Colors.white : const Color(0xFF1B1230);
  Color get _soft => _dark ? Colors.white70 : const Color(0xFF6B6480);
  bool get _videoLayout => _isVideo && widget.connected;

  String _clock() {
    final h = _seconds ~/ 3600;
    final m = ((_seconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (_seconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  void _toast(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  // ------------------------ connection ------------------------
  void _onConnection() {
    if (!mounted) return;
    if (AgoraCallManager.connection.value == 'rejoined') {
      _toast('You have rejoined the call.');
      AgoraCallManager.connection.value = 'connected';
    }
    setState(() {});
  }

  void _onLost() {
    if (!mounted || _hungUp) return;
    _end();
  }

  // ------------------------ polling ------------------------
  Future<void> _poll() async {
    try {
      final me = SupaFlow.client.auth.currentUser?.id;
      final call = await SupaFlow.client
          .from('calls')
          .select(
              'is_group, call_type, video_request_by, caller_id, callee_id, via_link, conversation_id')
          .eq('id', widget.callId)
          .maybeSingle();
      if (call == null || !mounted) return;

      final group = call['is_group'] == true;
      final type = (call['call_type'] ?? '').toString();
      final reqBy = call['video_request_by']?.toString();
      final hostId = (call['caller_id'] ?? '').toString();
      final via = call['via_link'] == true;
      // 1:1 call: the other person (for the verified badge).
      final peer = hostId == me
          ? (call['callee_id'] ?? '').toString()
          : hostId;
      if (mounted && peer != _peerId) setState(() => _peerId = peer);
      if (mounted && (hostId != _hostId || via != _viaLink)) {
        setState(() {
          _hostId = hostId;
          _viaLink = via;
        });
      }

      // Someone else asked to switch to video.
      if (reqBy != null && reqBy.isNotEmpty && reqBy != me && !_isVideo) {
        if (_lastRequester != reqBy || _incomingRequestName == null) {
          _lastRequester = reqBy;
          String name = widget.otherUserName;
          if (group) {
            try {
              // Saved name first, then business name, then their own name.
              final known = await callKnownNames([reqBy]);
              final n = (known[reqBy] ?? '').toString();
              if (n.isNotEmpty) name = n;
            } catch (_) {
              name = 'Someone';
            }
          }
          if (mounted) setState(() => _incomingRequestName = name);
        }
      } else if (_incomingRequestName != null) {
        if (mounted) setState(() => _incomingRequestName = null);
        _lastRequester = null;
      }

      // My own request: waiting, accepted, or declined.
      if (_myRequestPending) {
        if (type == 'video') {
          if (mounted) setState(() => _myRequestPending = false);
        } else if (reqBy == null || reqBy.isEmpty) {
          if (mounted) setState(() => _myRequestPending = false);
          _toast('Video request was declined');
        }
      } else if (reqBy != null && reqBy == me && !_isVideo) {
        if (mounted) setState(() => _myRequestPending = true);
      }

      if (group && me != null) {
        await _checkMyStatus(me);
        if (_hungUp) return;
        if (hostId == me) await _loadJoinRequests();
      }

      if (!group) {
        if (mounted && _isGroup) setState(() => _isGroup = false);
        return;
      }
      final parts = await SupaFlow.client
          .from('call_participants')
          .select('user_id, agora_uid')
          .eq('call_id', widget.callId)
          .not('joined_at', 'is', null)
          .filter('left_at', 'is', null);
      final ids = (parts as List).map((r) => r['user_id'] as String).toList();
      for (final r in parts) {
        final a = int.tryParse('${r['agora_uid'] ?? ''}');
        if (a != null && a != 0) _agoraOf['${r['user_id']}'] = a;
      }
      if (!_gLoaded) {
        _gLoaded = true;
        final cv = '${call['conversation_id'] ?? ''}';
        if (cv.isNotEmpty) {
          try {
            final conv = await SupaFlow.client
                .from('conversations')
                .select('name, avatar_url, type')
                .eq('id', cv)
                .maybeSingle();
            if (conv != null && '${conv['type']}' == 'group') {
              _gConvName = '${conv['name'] ?? ''}'.trim();
              _gConvAvatar = '${conv['avatar_url'] ?? ''}'.trim();
            }
          } catch (_) {}
        }
      }
      if (hostId.isNotEmpty && !ids.contains(hostId) &&
          !_knownNames.containsKey(hostId)) {
        _knownNames.addAll(await callKnownNames([hostId]));
      }
      List<Map<String, dynamic>> profs = [];
      if (ids.isNotEmpty) {
        final rows = await SupaFlow.client
            .from('profiles')
            .select('id, full_name, avatar_url')
            .inFilter('id', ids);
        profs = List<Map<String, dynamic>>.from(rows as List);
        final missing = ids.where((x) => !_knownNames.containsKey(x)).toList();
        if (missing.isNotEmpty) {
          _knownNames.addAll(await callKnownNames(missing));
        }
      }
      // Me first, shown as "You".
      profs.sort((a, b) => (a['id'] == me ? 0 : 1) - (b['id'] == me ? 0 : 1));
      if (mounted) {
        setState(() {
          _isGroup = true;
          _members = profs;
        });
      }
    } catch (_) {}
  }

  // ------------------------ host tools ------------------------
  Future<void> _checkMyStatus(String me) async {
    try {
      final r = await SupaFlow.client
          .from('call_participants')
          .select('status, host_muted_at')
          .eq('call_id', widget.callId)
          .eq('user_id', me)
          .maybeSingle();
      if (r == null) return;
      if (r['status']?.toString() == 'removed') {
        await _onRemoved();
        return;
      }
      final hm = DateTime.tryParse('${r['host_muted_at']}')?.toUtc();
      if (hm == null) return;
      final prev = _CallGuard.mutedHandled[widget.callId];
      final fresh = prev == null
          ? _CallGuard.serverNow().difference(hm).inSeconds < 20
          : hm.isAfter(prev);
      _CallGuard.mutedHandled[widget.callId] = hm;
      if (fresh) {
        if (!_muted) await _toggleMute();
        _toast('The host muted you');
      }
    } catch (_) {}
  }

  Future<void> _onRemoved() async {
    if (_hungUp) return;
    _hungUp = true;
    _CallGuard.stop();
    _CallClock.start.remove(widget.callId);
    _toast('You were removed from the call');
    await leaveCallLocally();
    _goToChatAfterCall();
  }

  Future<void> _loadJoinRequests() async {
    try {
      final rows = await SupaFlow.client
          .from('call_join_requests')
          .select('id, user_id')
          .eq('call_id', widget.callId)
          .eq('status', 'pending')
          .order('created_at');
      final list = rows as List;
      final ids = [for (final r in list) r['user_id'].toString()];
      final names = <String, String>{};
      if (ids.isNotEmpty) {
        final pr = await SupaFlow.client
            .from('profiles')
            .select('id, full_name, username')
            .inFilter('id', ids);
        for (final p in pr as List) {
          var n = (p['full_name'] ?? '').toString().trim();
          if (n.isEmpty) n = (p['username'] ?? '').toString();
          names[p['id'] as String] = n.isEmpty ? 'Someone' : n;
        }
        // Saved name first, then business name, then their own name.
        names.addAll(await callKnownNames(ids));
      }
      if (!mounted) return;
      setState(() {
        _joinRequests = [
          for (final r in list)
            {
              'id': r['id'].toString(),
              'name': names[r['user_id'].toString()] ?? 'Someone',
            }
        ];
      });
    } catch (_) {}
  }

  Future<void> _respond(Map<String, dynamic> req, bool approve) async {
    try {
      await SupaFlow.client.rpc('respond_call_join',
          params: {'p_request_id': req['id'], 'p_approve': approve});
    } catch (_) {
      _toast('Could not answer the request');
    }
    if (mounted) {
      setState(() => _joinRequests =
          _joinRequests.where((r) => r['id'] != req['id']).toList());
    }
  }

  void _addPeople() {
    // One-to-one: either person can add someone (it becomes a group call).
    if (_isGroup && !_iAmHost) {
      _toast('Only the person who started the call can add people');
      return;
    }
    showAddPeopleSheet(widget.callId, widget.agoraChannelName);
  }

  // ------------------------ video request ------------------------
  Future<void> _requestVideo() async {
    final me = SupaFlow.client.auth.currentUser?.id;
    if (me == null || _myRequestPending) return;
    try {
      await SupaFlow.client
          .from('calls')
          .update({'video_request_by': me}).eq('id', widget.callId);
      if (mounted) setState(() => _myRequestPending = true);
    } catch (_) {
      _toast('Could not send the video request');
    }
  }

  Future<void> _cancelRequest() async {
    try {
      await SupaFlow.client
          .from('calls')
          .update({'video_request_by': null}).eq('id', widget.callId);
    } catch (_) {}
    if (mounted) setState(() => _myRequestPending = false);
  }

  Future<void> _acceptRequest() async {
    try {
      await SupaFlow.client.from('calls').update({
        'call_type': 'video',
        'video_request_by': null,
      }).eq('id', widget.callId);
    } catch (_) {
      _toast('Could not switch to video');
    }
    if (mounted) setState(() => _incomingRequestName = null);
  }

  Future<void> _declineRequest() async {
    try {
      await SupaFlow.client
          .from('calls')
          .update({'video_request_by': null}).eq('id', widget.callId);
    } catch (_) {}
    if (mounted) setState(() => _incomingRequestName = null);
  }

  // ------------------------ controls hide ------------------------
  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!_videoLayout) return;
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _videoLayout) setState(() => _controlsVisible = false);
    });
  }

  void _onPointerUp(PointerUpEvent e, double screenH) {
    final d = _downPos;
    final t = _downTime;
    _downPos = null;
    _downTime = null;
    if (!_videoLayout || d == null || t == null) return;
    final quick = DateTime.now().difference(t).inMilliseconds < 300;
    final still = (e.position - d).distance < 12;
    if (!quick || !still) return;
    final inControlZone =
        _controlsVisible && (d.dy > screenH - 340 || d.dy < 100);
    if (inControlZone) {
      _scheduleHide();
      return;
    }
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  // ------------------------ actions ------------------------
  Future<void> _toggleMute() async {
    final v = await toggleMute();
    if (mounted) setState(() => _muted = v);
  }

  Future<void> _toggleScreenShare() async {
    if (AgoraCallManager.isSharingScreen) {
      await AgoraCallManager.stopScreenShare();
      if (mounted) setState(() {});
      return;
    }
    if (!widget.connected) {
      _toast('Wait until the call connects');
      return;
    }
    if (!_isVideo) {
      _toast('Switch to video to share your screen');
      return;
    }
    final err = await AgoraCallManager.startScreenShare();
    if (err != null) {
      _toast(err);
    } else {
      _toast('You are sharing your screen');
    }
    if (mounted) setState(() {});
  }

  Future<void> _toggleSpeaker() async {
    final v = await toggleSpeaker();
    if (mounted) setState(() => _speaker = v);
  }

  Future<void> _toggleVideo() async {
    if (!_isVideo) {
      await _requestVideo();
    } else {
      final off = await toggleVideo();
      if (mounted) setState(() => _videoOff = off);
    }
  }

  void _minimize() {
    final overlay = Navigator.of(context, rootNavigator: true).overlay;
    final router = GoRouter.of(context);
    if (overlay == null) {
      _toast('Could not minimize the call');
      return;
    }
    if (!widget.connected) _keepTone = true;
    _CallBubble.show(
      overlay: overlay,
      router: router,
      callId: widget.callId,
      conversationId: widget.conversationId,
      name: _title,
      avatar: _photo,
      callType: _isVideo ? 'video' : widget.callType,
      channel: widget.agoraChannelName,
    );
    // Go home (clears the call screens from the stack); the bubble brings
    // the call back.
    router.goNamed('HomePage');
  }

  /// Opens the chat with the call minimized into the floating window, so
  /// the user can go anywhere in the app; tapping the window brings the
  /// call back.
  void _openChat() {
    if (widget.conversationId.isEmpty) {
      _toast('This call has no chat');
      return;
    }
    final router = GoRouter.of(context);
    _minimize();
    Future.delayed(const Duration(milliseconds: 60), () {
      router.pushNamed('chatpage', queryParameters: {
        'conversationId': widget.conversationId,
        'otherUserId': '',
        'displayName': widget.otherUserName,
        'displayAvatar': widget.otherUserAvatar,
      });
    });
  }

  void _goToChatAfterCall() {
    if (!mounted) return;
    if (widget.conversationId.isEmpty) {
      context.goNamed('HomePage');
      return;
    }
    context.goNamed('chatpage', queryParameters: {
      'conversationId': widget.conversationId,
      'otherUserId': '',
      'displayName': widget.otherUserName,
      'displayAvatar': widget.otherUserAvatar,
    });
  }

  Future<void> _end() async {
    if (_hungUp) return;
    _hungUp = true;
    callTone('stop');
    _CallGuard.stop();
    _CallClock.start.remove(widget.callId);
    _CallClock.dialStart.remove(widget.callId);
    await endCall(widget.callId);
    _goToChatAfterCall();
  }

  Future<void> _onRemoteEnded() async {
    if (_hungUp) return;
    _hungUp = true;
    callTone('stop');
    _CallGuard.stop();
    _CallClock.start.remove(widget.callId);
    _CallClock.dialStart.remove(widget.callId);
    await leaveCallLocally();
    _goToChatAfterCall();
  }

  void _more() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
        decoration: BoxDecoration(
          color: _dark ? const Color(0xFF1F1433) : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: _soft.withOpacity(0.4),
                    borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 12),
            if (_isVideo)
              ListTile(
                leading: const Icon(Icons.cameraswitch_rounded, color: _purple),
                title: Text(tr('Switch camera'), style: TextStyle(color: _ink)),
                onTap: () async {
                  Navigator.pop(ctx);
                  await switchCamera();
                },
              ),
            ListTile(
              leading:
                  const Icon(Icons.person_add_alt_1_rounded, color: _purple),
              title: Text(tr('Add people'), style: TextStyle(color: _ink)),
              onTap: () {
                Navigator.pop(ctx);
                _addPeople();
              },
            ),
            if (_isGroup)
              ListTile(
                leading: const Icon(Icons.people_alt_outlined, color: _purple),
                title:
                    Text(tr('People in this call'), style: TextStyle(color: _ink)),
                onTap: () {
                  Navigator.pop(ctx);
                  showCallPeopleSheet(widget.callId);
                },
              ),
            if (_isGroup && _iAmHost)
              ListTile(
                leading: const Icon(Icons.link_rounded, color: _purple),
                title: Text(tr('Invitation link'), style: TextStyle(color: _ink)),
                onTap: () {
                  Navigator.pop(ctx);
                  showCallLinkControlsSheet(
                      widget.callId, widget.agoraChannelName);
                },
              ),
            if (widget.conversationId.isNotEmpty)
              ListTile(
                leading: const Icon(kSchatzChatIcon,
                    color: _purple),
                title: Text(tr('Open chat'), style: TextStyle(color: _ink)),
                onTap: () {
                  Navigator.pop(ctx);
                  _openChat();
                },
              ),
          ],
        ),
      ),
    );
  }

  // ------------------------ pieces ------------------------
  Widget _roundIcon(IconData icon, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: _dark ? Colors.white12 : Colors.white,
            shape: BoxShape.circle,
            boxShadow: _dark
                ? null
                : [
                    BoxShadow(
                        color: _purple.withOpacity(0.12),
                        blurRadius: 10,
                        offset: const Offset(0, 3))
                  ],
          ),
          child: Icon(icon, color: _ink, size: 22),
        ),
      );

  Widget _topBar() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        child: Row(
          children: [
            _roundIcon(Icons.keyboard_arrow_down_rounded, _minimize),
            const Spacer(),
            _roundIcon(Icons.person_add_alt_1_rounded, _addPeople),
            if (widget.conversationId.isNotEmpty) ...[
              const SizedBox(width: 10),
              _roundIcon(kSchatzChatIcon, _openChat),
            ],
          ],
        ),
      );

  // No photo: a person icon (a group icon for the group's own picture).
  Widget _initialBox(String initial, {bool group = false, double size = 0}) =>
      LayoutBuilder(
        builder: (_, c) => Container(
          color: _purple.withOpacity(0.2),
          alignment: Alignment.center,
          child: Icon(group ? Icons.groups_rounded : Icons.person_rounded,
              color: _purple,
              size: (c.maxWidth.isFinite ? c.maxWidth : 110) * 0.55),
        ),
      );

  Widget _avatar() {
    final url = _photo;
    final initial = _title.isNotEmpty ? _title[0].toUpperCase() : '?';
    return AnimatedBuilder(
      animation: Listenable.merge([_pulse, AgoraCallManager.speaking]),
      builder: (context, child) {
        // Ringing: pulses. 1:1 call: pulses while the other person talks.
        final otherTalking = !_isGroup &&
            AgoraCallManager.speaking.value.any((u) => u != 0);
        final p = (!widget.connected || otherTalking) ? _pulse.value : 0.0;
        return SizedBox(
          width: 170,
          height: 170,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 152 + 16 * p,
                height: 152 + 16 * p,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: _purple.withOpacity(0.08)),
              ),
              Container(
                width: 130 + 10 * p,
                height: 130 + 10 * p,
                decoration: BoxDecoration(
                    shape: BoxShape.circle, color: _purple.withOpacity(0.14)),
              ),
              child!,
            ],
          ),
        );
      },
      child: Container(
        width: 110,
        height: 110,
        decoration: BoxDecoration(
          // Group calls: square group photo.
          shape: _isGroup ? BoxShape.rectangle : BoxShape.circle,
          borderRadius: _isGroup ? BorderRadius.circular(28) : null,
          border: Border.all(color: Colors.white, width: 3),
          boxShadow: [
            BoxShadow(
                color: _purple.withOpacity(0.3),
                blurRadius: 24,
                offset: const Offset(0, 8))
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(_isGroup ? 25 : 60),
          child: url.startsWith('http')
              ? cachedNetworkImage(url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      _initialBox(initial, group: _isGroup))
              : _initialBox(initial, group: _isGroup),
        ),
      ),
    );
  }

  Widget _header() {
    final status = widget.connected
        ? _clock()
        : (_ringingSeen
            ? (_isVideo ? 'Video ringing...' : 'Ringing...')
            : (_isVideo ? 'Video calling...' : 'Calling...'));
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: nameWithBadge(
              Text(_title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.plusJakartaSans(
                      fontSize: 22, fontWeight: FontWeight.w800, color: _ink)),
              _isGroup ? '' : _peerId,
              size: 20),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.connected)
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(right: 6),
                decoration: const BoxDecoration(
                    color: Color(0xFF2FBF71), shape: BoxShape.circle),
              ),
            Text(status,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 15, fontWeight: FontWeight.w600, color: _soft)),
          ],
        ),
        if (_startedBy.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(_startedBy,
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 13, fontWeight: FontWeight.w600, color: _soft)),
        ],
      ],
    );
  }

  Widget _memberStrip() {
    if (!_isGroup || _members.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        children: [
          GestureDetector(
            onTap: () => showCallPeopleSheet(widget.callId),
            child: Text('${_members.length} in this call',
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 13, fontWeight: FontWeight.w700, color: _purple)),
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 84,
            child: ListView.separated(
              shrinkWrap: true,
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 24),
              itemCount: _members.length,
              separatorBuilder: (_, __) => const SizedBox(width: 4),
              itemBuilder: (_, i) {
                final m = _members[i];
                final uid = (m['id'] ?? '').toString();
                final isMe =
                    uid == SupaFlow.client.auth.currentUser?.id;
                final full = (_knownNames[uid] ?? m['full_name'] ?? '')
                    .toString();
                final name = isMe ? 'You' : callShortName(full);
                final url = (m['avatar_url'] ?? '').toString();
                final initial = name.isNotEmpty ? name[0].toUpperCase() : '?';
                final agora = _agoraOf[uid];
                return Column(
                  children: [
                    ValueListenableBuilder<Set<int>>(
                      valueListenable: AgoraCallManager.speaking,
                      builder: (_, talking, child) => SpeakingRing(
                        active: isMe
                            ? talking.contains(0)
                            : (agora != null && talking.contains(agora)),
                        size: 44,
                        child: child!,
                      ),
                      child: ClipOval(
                        child: SizedBox(
                          width: 44,
                          height: 44,
                          child: url.startsWith('http')
                              ? cachedNetworkImage(url,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) =>
                                      _initialBox(initial))
                              : _initialBox(initial),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    SizedBox(
                      width: 52,
                      child: Text(name,
                          maxLines: 1,
                          textAlign: TextAlign.center,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                              fontSize: 11, color: _ink)),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _control(
      {required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool active = false,
      bool danger = false}) {
    final bg = danger
        ? _red
        : active
            ? _purple
            : (_dark ? Colors.white12 : Colors.white);
    final fg = (danger || active) ? Colors.white : _ink;
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(24),
              boxShadow: _dark || danger
                  ? null
                  : [
                      BoxShadow(
                          color: _purple.withOpacity(0.12),
                          blurRadius: 14,
                          offset: const Offset(0, 5))
                    ],
            ),
            child: Icon(icon, color: fg, size: 30),
          ),
          const SizedBox(height: 8),
          Text(label,
              style: GoogleFonts.plusJakartaSans(
                  fontSize: 13, fontWeight: FontWeight.w600, color: _ink)),
        ],
      ),
    );
  }

  Widget _grid() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _control(
                  icon: _isVideo && !_videoOff
                      ? Icons.videocam_rounded
                      : Icons.videocam_off_rounded,
                  label: 'Video',
                  active: (_isVideo && !_videoOff) || _myRequestPending,
                  onTap: _toggleVideo),
              _control(
                  icon: _speaker
                      ? Icons.volume_up_rounded
                      : Icons.volume_down_rounded,
                  label: 'Speaker',
                  active: _speaker,
                  onTap: _toggleSpeaker),
              _control(
                  icon: _muted ? Icons.mic_off_rounded : Icons.mic_rounded,
                  label: 'Mute',
                  active: _muted,
                  onTap: _toggleMute),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _control(
                  icon: Icons.more_horiz_rounded, label: 'More', onTap: _more),
              _control(
                  icon: AgoraCallManager.isSharingScreen
                      ? Icons.stop_screen_share_rounded
                      : Icons.screen_share_rounded,
                  label: AgoraCallManager.isSharingScreen
                      ? 'Stop sharing'
                      : 'Share screen',
                  active: AgoraCallManager.isSharingScreen,
                  onTap: _toggleScreenShare),
              _control(
                  icon: Icons.call_end_rounded,
                  label: 'End',
                  danger: true,
                  onTap: _end),
            ],
          ),
        ],
      ),
    );
  }

  Widget _banner() {
    if (AgoraCallManager.connection.value == 'reconnecting') {
      return _bannerCard('Connection lost. Reconnecting…', const []);
    }
    if (_iAmHost && _joinRequests.isNotEmpty) {
      final r = _joinRequests.first;
      return _bannerCard(
        '${r['name']} wants to join the call',
        [
          _bannerBtn('Deny', _red, () => _respond(r, false)),
          const SizedBox(width: 10),
          _bannerBtn('Allow', const Color(0xFF2FBF71), () => _respond(r, true)),
        ],
      );
    }
    if (_incomingRequestName != null) {
      return _bannerCard(
        '$_incomingRequestName wants to switch to video',
        [
          _bannerBtn('Decline', _red, _declineRequest),
          const SizedBox(width: 10),
          _bannerBtn('Accept', const Color(0xFF2FBF71), _acceptRequest),
        ],
      );
    }
    if (_myRequestPending) {
      return _bannerCard(
        'Waiting for ${widget.otherUserName} to accept video...',
        [_bannerBtn('Cancel', _soft, _cancelRequest)],
      );
    }
    return const SizedBox.shrink();
  }

  Widget _bannerCard(String text, List<Widget> actions) => Container(
        margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _dark ? const Color(0xFF2A1C42) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
                color: Colors.black.withOpacity(0.18),
                blurRadius: 14,
                offset: const Offset(0, 4))
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text,
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                    fontSize: 14, fontWeight: FontWeight.w700, color: _ink)),
            const SizedBox(height: 10),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: actions),
          ],
        ),
      );

  Widget _bannerBtn(String label, Color color, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(14)),
          child: Text(label,
              style: const TextStyle(
                  color: Colors.white, fontWeight: FontWeight.w700)),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final showVideo = _videoLayout;
    final screenH = MediaQuery.of(context).size.height;
    final hideUi = showVideo && !_controlsVisible;
    return Listener(
      onPointerDown: (e) {
        _downPos = e.position;
        _downTime = DateTime.now();
      },
      onPointerUp: (e) => _onPointerUp(e, screenH),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: _dark
                        ? const [Color(0xFF120C1F), Color(0xFF1F1433)]
                        : const [Color(0xFFFFFFFF), Color(0xFFF1E8FB)],
                  ),
                ),
              ),
            ),
            if (showVideo)
              const Positioned.fill(
                child: SwappableCallVideos(
                    width: double.infinity, height: double.infinity),
              ),
            // Listens for the other side answering, ending, or switching to video.
            SizedBox(
              width: 1,
              height: 1,
              child: CallStatusListener(
                width: 1,
                height: 1,
                callId: widget.callId,
                onAnswered: () async {
                  if (!widget.connected) {
                    await goToConnectedCallScreen(
                      widget.callId,
                      widget.conversationId,
                      widget.otherUserName,
                      widget.otherUserAvatar,
                      widget.callType,
                      widget.agoraChannelName,
                    );
                  }
                },
                onEnded: _onRemoteEnded,
                onCallTypeChanged: (t) async {
                  await enableVideoMidCall();
                  if (mounted) {
                    setState(() {
                      _isVideo = true;
                      _myRequestPending = false;
                      _incomingRequestName = null;
                      _controlsVisible = true;
                    });
                    _scheduleHide();
                  }
                },
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: hideUi ? 0 : 1,
                    child: IgnorePointer(ignoring: hideUi, child: _topBar()),
                  ),
                  _banner(),
                  Expanded(
                    child: showVideo
                        ? Align(
                            alignment: Alignment.topCenter,
                            child: AnimatedOpacity(
                              duration: const Duration(milliseconds: 200),
                              opacity: hideUi ? 0 : 1,
                              child: Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: _header()),
                            ),
                          )
                        // Shrinks to fit small screens, so nothing
                        // overlaps the buttons.
                        : LayoutBuilder(
                            builder: (context, box) => Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: SizedBox(
                                  width: box.maxWidth,
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _avatar(),
                                      const SizedBox(height: 10),
                                      _header(),
                                      _memberStrip(),
                                      if (_isVideo && !widget.connected)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 14),
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            child: const SizedBox(
                                              width: 130,
                                              height: 170,
                                              child: AgoraVideoRenderer(
                                                  width: 130, height: 170),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                  AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: hideUi ? 0 : 1,
                    child: IgnorePointer(
                      ignoring: hideUi,
                      child: Container(
                        padding: const EdgeInsets.only(top: 14, bottom: 22),
                        decoration: BoxDecoration(
                          color: showVideo
                              ? (_dark ? Colors.black54 : Colors.white70)
                              : Colors.transparent,
                          borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(30)),
                        ),
                        child: _grid(),
                      ),
                    ),
                  ),
                ],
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
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!


/// Purple ring that zooms in and out around the photo of someone talking.
class SpeakingRing extends StatefulWidget {
  const SpeakingRing(
      {super.key, required this.active, required this.size, required this.child});
  final bool active;
  final double size;
  final Widget child;

  @override
  State<SpeakingRing> createState() => _SpeakingRingState();
}

class _SpeakingRingState extends State<SpeakingRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 650));

  @override
  void initState() {
    super.initState();
    if (widget.active) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant SpeakingRing old) {
    super.didUpdateWidget(old);
    if (widget.active && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const purple = Color(0xFF935CCC);
    final box = widget.size + 16;
    return SizedBox(
      width: box,
      height: box,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) {
          final t = Curves.easeInOut.transform(_c.value);
          return Stack(alignment: Alignment.center, children: [
            if (widget.active) ...[
              // Soft glow that grows and shrinks.
              Container(
                width: widget.size + 6 + 10 * t,
                height: widget.size + 6 + 10 * t,
                decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: purple.withOpacity(0.22 - 0.1 * t)),
              ),
              // Purple ring right around the photo.
              Container(
                width: widget.size + 6,
                height: widget.size + 6,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: purple, width: 2.5),
                ),
              ),
            ],
            Transform.scale(
                scale: widget.active ? 1 + 0.04 * t : 1, child: child),
          ]);
        },
        child: widget.child,
      ),
    );
  }
}
