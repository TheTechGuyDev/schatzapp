import 'dart:async';

import 'package:flutter/material.dart';

import '/backend/supabase/supabase.dart';
import 'catalogue.dart' show BusinessPublicCache;

/// Who has an active Business plan (verified badge) and their business
/// name. Loaded in batches and kept for the session.
class BusinessBadges {
  static final Map<String, String> _names = {}; // verified -> business name
  static final Set<String> _checked = {};
  static final Set<String> _pending = {};
  static Timer? _timer;
  static Completer<void>? _batch;
  static final ValueNotifier<int> version = ValueNotifier(0);

  static bool verified(String? uid) => _names.containsKey(uid ?? '');

  /// The business name, when they have an active plan and set one.
  static String? name(String? uid) {
    final n = _names[uid ?? ''];
    return (n == null || n.isEmpty) ? null : n;
  }

  static bool checked(String? uid) => _checked.contains(uid ?? '');

  /// Load these users (only the ones not checked yet).
  static Future<void> load(Iterable<String> ids) {
    for (final id in ids) {
      if (id.isNotEmpty && !id.startsWith('ai-') && !_checked.contains(id)) {
        _pending.add(id);
      }
    }
    if (_pending.isEmpty) return Future.value();
    _batch ??= Completer<void>();
    final c = _batch!;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 40), _run);
    return c.future;
  }

  static Future<void> _run() async {
    final ids = _pending.take(500).toList();
    _pending.removeAll(ids);
    final c = _batch;
    _batch = null;
    try {
      final rows = await SupaFlow.client
          .rpc('business_badges', params: {'p_ids': ids});
      var warm = 0;
      for (final r in (rows as List)) {
        final uid = '${r['user_id']}';
        _names[uid] = '${r['business_name'] ?? ''}'.trim();
        // Fetch their business details now, so their profile shows the
        // business section straight away when opened.
        if (warm++ < 15 && BusinessPublicCache.peek(uid).$1 == false) {
          BusinessPublicCache.get(uid);
        }
      }
      _checked.addAll(ids);
      version.value++;
    } catch (_) {
      // Function not there yet or offline: try again next time.
    }
    c?.complete();
    if (_pending.isNotEmpty) {
      _batch ??= Completer<void>();
      _timer = Timer(const Duration(milliseconds: 40), _run);
    }
  }
}

/// Small verified badge after a name. Shows nothing unless the user has
/// an active Business plan.
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key, required this.userId, this.size = 16, this.gap = 4});
  final String? userId;
  final double size;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final id = userId ?? '';
    if (id.isEmpty) return const SizedBox.shrink();
    if (!BusinessBadges.checked(id)) BusinessBadges.load([id]);
    return ValueListenableBuilder<int>(
      valueListenable: BusinessBadges.version,
      builder: (_, __, ___) => BusinessBadges.verified(id)
          ? Padding(
              padding: EdgeInsets.only(left: gap),
              child: Icon(Icons.verified_rounded,
                  color: const Color(0xFF935CCC), size: size),
            )
          : const SizedBox.shrink(),
    );
  }
}

/// A name followed by the verified badge (shown only with an active
/// Business plan).
Widget nameWithBadge(Widget name, String? userId, {double size = 15}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: name),
        VerifiedBadge(userId: userId, size: size),
      ],
    );
