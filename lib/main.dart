import 'dart:async';
import 'package:provider/provider.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'package:flutter/material.dart';
import '/custom_code/actions/firebase_phone.dart';
import '/custom_code/widgets/web_chrome.dart';

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'auth/supabase_auth/supabase_user_provider.dart';
import 'auth/supabase_auth/auth_util.dart';

import '/backend/supabase/supabase.dart';
import 'flutter_flow/flutter_flow_util.dart';
import 'flutter_flow/flutter_flow_theme.dart';
import 'flutter_flow/internationalization.dart';
import '/custom_code/actions/init_offline_store.dart' show initOfflineStore;
import '/custom_code/widgets/app_lock.dart' show AppLock, AppLockOverlay;
import '/custom_code/widgets/app_palette.dart' show AppPaletteScope;
import '/custom_code/widgets/schatzpay_requests.dart' show SchatzPayRequests;
import '/custom_code/widgets/catalogue.dart' show BizDisk;
import '/custom_code/actions/call_tone.dart'
    show unlockCallTones, preloadCallTones;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoRouter.optionURLReflectsImperativeAPIs = true;
  usePathUrlStrategy();

  await SupaFlow.initialize();
  // Firebase: SMS codes (and push notifications later).
  await FirebasePhone.init();

  // Offline store, outbox and connectivity checks (no waiting on network).
  initOfflineStore();

  await FFLocalizations.initialize();

  final appState = FFAppState(); // Initialize FFAppState
  await appState.initializePersistedState();
  // Saved business details, so business sections draw instantly.
  await BizDisk.init();
  // Lock before the first frame when this user has an App Password.
  await AppLock.preload();
  await FlutterFlowTheme.initialize();
  // Web: ringtone ready, so calls can ring (see unlockCallTones).
  unawaited(preloadCallTones());

  runApp(ChangeNotifierProvider(
    create: (context) => appState,
    child: MyApp(),
  ));
}

class MyApp extends StatefulWidget {
  // This widget is the root of your application.
  @override
  State<MyApp> createState() => _MyAppState();

  static _MyAppState of(BuildContext context) =>
      context.findAncestorStateOfType<_MyAppState>()!;
}

class MyAppScrollBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
      };

  // Android browsers (web preview, the installed web app): the browser sends
  // fewer touch points, so a swipe looked slow and stopped right away.
  // Use the iPhone-style speed reading and a stronger fling there.
  bool get _mobileWeb =>
      kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) {
    if (_mobileWeb) {
      return (PointerEvent e) => IOSScrollViewFlingVelocityTracker(e.kind);
    }
    return super.velocityTrackerBuilder(context);
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (_mobileWeb) return const _WebTouchScrollPhysics();
    return super.getScrollPhysics(context);
  }
}

/// Scrolling for phone browsers: glides after a swipe like a native app.
class _WebTouchScrollPhysics extends ClampingScrollPhysics {
  const _WebTouchScrollPhysics({super.parent});

  @override
  _WebTouchScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _WebTouchScrollPhysics(parent: buildParent(ancestor));

  @override
  double get minFlingVelocity => 30.0;

  @override
  double get maxFlingVelocity => 12000.0;

  @override
  double carriedMomentum(double existingVelocity) =>
      existingVelocity.sign *
      (existingVelocity.abs() * 0.6).clamp(0.0, 9000.0).toDouble();

  @override
  Simulation? createBallisticSimulation(
      ScrollMetrics position, double velocity) {
    // Keep the normal edge handling; give a swipe more push in the middle.
    return super.createBallisticSimulation(position, velocity * 1.6);
  }
}

class _MyAppState extends State<MyApp> {
  Locale? _locale = FFLocalizations.getStoredLocale();

  ThemeMode _themeMode = FlutterFlowTheme.themeMode;

  late AppStateNotifier _appStateNotifier;
  late GoRouter _router;
  String getRoute([RouteMatch? routeMatch]) {
    final RouteMatch lastMatch =
        routeMatch ?? _router.routerDelegate.currentConfiguration.last;
    final RouteMatchList matchList = lastMatch is ImperativeRouteMatch
        ? lastMatch.matches
        : _router.routerDelegate.currentConfiguration;
    return matchList.uri.path;
  }

  List<String> getRouteStack() =>
      _router.routerDelegate.currentConfiguration.matches
          .map((e) => getRoute(e))
          .toList();
  late Stream<BaseAuthUser> userStream;

  @override
  void initState() {
    super.initState();

    _appStateNotifier = AppStateNotifier.instance;
    _router = createRouter(_appStateNotifier);
    userStream = schatzAppSupabaseUserStream()
      ..listen((user) {
        _appStateNotifier.update(user);
      });
    jwtTokenStream.listen((_) {});
    Future.delayed(
      Duration(milliseconds: 3710),
      () => _appStateNotifier.stopShowingSplashImage(),
    );
  }

  void setLocale(String language) {
    safeSetState(() => _locale = createLocale(language));
    FFLocalizations.storeLocale(language);
  }

  void setThemeMode(ThemeMode mode) => safeSetState(() {
        _themeMode = mode;
        FlutterFlowTheme.saveThemeMode(mode);
      });

  ThemeData _appTheme(Brightness b) => ThemeData(
        brightness: b,
        useMaterial3: false,
        // SchatzApp purple instead of Flutter's default blue: field outlines,
        // cursors, text buttons, switches and the like.
        primaryColor: const Color(0xFF935CCC),
        colorScheme: (b == Brightness.dark
                ? const ColorScheme.dark()
                : const ColorScheme.light())
            .copyWith(
          primary: const Color(0xFF935CCC),
          secondary: const Color(0xFF935CCC),
        ),
        textSelectionTheme: const TextSelectionThemeData(
          cursorColor: Color(0xFF935CCC),
          selectionColor: Color(0x55935CCC),
          selectionHandleColor: Color(0xFF935CCC),
        ),
        // Every message bar (snackbar) in the app: SchatzApp purple, white text.
        snackBarTheme: const SnackBarThemeData(
          backgroundColor: Color(0xFF935CCC),
          contentTextStyle: TextStyle(color: Colors.white, fontSize: 14),
          actionTextColor: Colors.white,
        ),
        // Same rounded (pill) shape for every button in the app.
        elevatedButtonTheme: ElevatedButtonThemeData(
            style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)))),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)))),
        textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)))),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30)))),
        dialogTheme: DialogThemeData(
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20))),
        scaffoldBackgroundColor:
            b == Brightness.dark ? const Color(0xFF0B141A) : Colors.white,
        canvasColor:
            b == Brightness.dark ? const Color(0xFF111B21) : Colors.white,
      );

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: 'SchatzApp',
      scrollBehavior: MyAppScrollBehavior(),
      localizationsDelegates: [
        FFLocalizationsDelegate(),
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        FallbackMaterialLocalizationDelegate(),
        FallbackCupertinoLocalizationDelegate(),
      ],
      locale: _locale,
      supportedLocales: const [
        Locale('en'),
        Locale('de'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        Locale('fr'),
        Locale('it'),
        Locale('pl'),
        Locale('ro'),
        Locale('ko'),
        Locale('ja'),
      ],
      theme: _appTheme(Brightness.light),
      darkTheme: _appTheme(Brightness.dark),
      themeMode: _themeMode,
      routerConfig: _router,
      // App Password lock screen on top of every page.
      // Very large or very small phone font sizes are kept within a range
      // the layouts fit (some Android phones scale text a lot).
      builder: (context, child) {
        // Browser bars (Safari top and bottom) follow the app background.
        if (kIsWeb) {
          final bg = FlutterFlowTheme.of(context).secondaryBackground;
          WidgetsBinding.instance.addPostFrameCallback(
              (_) => setWebChromeColor(bg.toARGB32()));
        }
        return MediaQuery.withClampedTextScaling(
        minScaleFactor: 0.85,
        maxScaleFactor: 1.15,
        child: AppPaletteScope(
          // First taps unlock call sounds in the browser.
          child: Listener(
            onPointerDown: (_) => unlockCallTones(),
            child: AppLockOverlay(
                child: SchatzPayRequests(
                    child: _NarrowPhoneScale(
                        child: child ?? const SizedBox.shrink()))),
          ),
        ),
      );
      },
    );
  }
}

/// Narrow Android phones (under 390 wide, e.g. 360) get the whole app drawn
/// at a 390-wide layout and scaled down to fit, so every screen keeps the
/// same proportions instead of overflowing or squeezing.
class _NarrowPhoneScale extends StatelessWidget {
  const _NarrowPhoneScale({required this.child});
  final Widget child;

  static const double _designWidth = 390;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final w = mq.size.width;
    if (kIsWeb || w <= 0 || w >= _designWidth - 1) return child;
    final s = w / _designWidth;
    final size = mq.size / s;
    return MediaQuery(
      data: mq.copyWith(
        size: size,
        devicePixelRatio: mq.devicePixelRatio * s,
        padding: mq.padding / s,
        viewPadding: mq.viewPadding / s,
        viewInsets: mq.viewInsets / s,
        systemGestureInsets: mq.systemGestureInsets / s,
      ),
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          minHeight: 0,
          maxWidth: double.infinity,
          maxHeight: double.infinity,
          child: Transform.scale(
            scale: s,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
