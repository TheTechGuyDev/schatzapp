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

import 'dart:async';
import 'package:flutter/material.dart';

/// Locks the wallet (PIN needed again) after 1 minute away from it:
/// on another tab (chats, calls, stories) or outside the app.
class WalletAutoLock {
  static const Duration timeout = Duration(minutes: 1);

  /// True while the Wallets tab is the one on screen.
  static bool onWallet = false;

  /// Left the wallet (another tab, or the app went to the background).
  static void left() {
    FFAppState().lastBackgroundedAt = DateTime.now();
  }

  /// Back on the wallet: lock it first if the minute has passed.
  static void entered() {
    check();
    FFAppState().lastBackgroundedAt = null;
  }

  /// Locks the wallet when it has been away for 1 minute or more.
  static void check() {
    final app = FFAppState();
    final last = app.lastBackgroundedAt;
    if (last == null || app.walletLocked || app.hasPinSetup != true) return;
    if (DateTime.now().difference(last) >= timeout) {
      app.update(() => app.walletLocked = true);
    }
  }
}

class WalletLockObserver extends StatefulWidget {
  const WalletLockObserver({super.key, this.width, this.height});

  final double? width;
  final double? height;

  @override
  State<WalletLockObserver> createState() => _WalletLockObserverState();
}

class _WalletLockObserverState extends State<WalletLockObserver>
    with WidgetsBindingObserver {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Locks it in the background too, so the balance never flashes when
    // the user comes back to the Wallets tab.
    _tick = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!WalletAutoLock.onWallet) WalletAutoLock.check();
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // Out of the app: start the minute (if it wasn't already running
      // because the user was on another tab).
      if (WalletAutoLock.onWallet ||
          FFAppState().lastBackgroundedAt == null) {
        WalletAutoLock.left();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (WalletAutoLock.onWallet) {
        WalletAutoLock.entered();
      } else {
        WalletAutoLock.check();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(width: widget.width, height: widget.height);
  }
}
// Set your widget name, define your parameter, and then add the
// boilerplate code using the `</>` button on the right!
