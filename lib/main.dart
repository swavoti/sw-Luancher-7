import 'dart:async';
import 'dart:ui';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:installed_apps/app_info.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swavoti/screens/workspace.dart';
import 'package:swavoti/screens/edit_icons_page.dart';
import 'package:swavoti/screens/home_settings.dart';
import 'package:swavoti/screens/wallpaper_page.dart';
import 'package:swavoti/screens/welcome_screen.dart';
import 'package:swavoti/screens/gesture_demo_page.dart';
import 'package:swavoti/screens/weather_page.dart';
import 'package:swavoti/services/app_database_service.dart';
import 'package:swavoti/services/launcher_service.dart';
import 'package:swavoti/services/lightweight_mode.dart';
import 'package:swavoti/services/oem_style_service.dart';
import 'package:swavoti/widgets/search_widget.dart';

final RouteObserver<ModalRoute<dynamic>> launcherRouteObserver =
    RouteObserver<ModalRoute<dynamic>>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Crash isolation: Prevent Red Screen of Death on widget build failures
  ErrorWidget.builder = (FlutterErrorDetails details) {
    debugPrint('UI Error caught: ${details.exception}');
    return const SizedBox.shrink(); // Fail silently to keep launcher alive
  };

  // Crash isolation: Catch async unhandled exceptions
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('Async Error caught: $error');
    return true; // Prevent app crash
  };

  // Make status bar and navigation bar transparent for edge-to-edge
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ),
  );
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

  // Warm up SharedPreferences before runApp so it's already in the instance
  // cache when the widget tree first builds. This eliminates one async round-
  // trip from the hot path and is safe because ensureInitialized() is called
  // above.
  SharedPreferences.getInstance().then((prefs) {
    LightweightMode.apply(
      prefs.getBool(LightweightMode.preferenceKey) ?? false,
    );
    runApp(const SwavotiApp());
  });
}

class SwavotiApp extends StatefulWidget {
  const SwavotiApp({super.key});

  @override
  State<SwavotiApp> createState() => _SwavotiAppState();
}

class _SwavotiAppState extends State<SwavotiApp> with WidgetsBindingObserver {
  SharedPreferences? _prefs;
  bool _welcomeCompleted = false;
  Map<String, AppInfo> _appCache = {};
  ColorScheme? _lightDynamicColor;
  ColorScheme? _darkDynamicColor;
  bool _dynamicThemingEnabled = true;
  final GlobalKey<WorkspaceState> _workspaceKey = GlobalKey<WorkspaceState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    OemStyleService.instance.addListener(_onOemStyleChanged);
    _hydrate();
  }

  void _onOemStyleChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (state == AppLifecycleState.resumed) {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      final prevShape = prefs.getString('icon_shape') ?? 'Circle';
      final prevCols = prefs.getInt('grid_columns') ?? 4;
      final prevThemed = prefs.getBool('themed_icons_enabled') ?? false;
      final prevDynamic = prefs.getBool('dynamic_theming_enabled') ?? true;
      final prevDrawerMode = prefs.getString('drawer_scroll_mode') ?? 'horizontal';
      final prevDots = prefs.getBool('notification_dots_enabled') ?? false;
      final prevWallpaper = prefs.getString('saved_wallpaper_path') ?? '';
      final prevPack = AppDatabaseService.currentIconPack;
      final prevSearchVisible = SearchWidget.isVisible;
      final prevSearchColor = SearchWidget.colorVariant;

      await prefs.reload();
      _prefs = prefs;
      await OemStyleService.instance.load(prefs: prefs);
      _dynamicThemingEnabled = prefs.getBool('dynamic_theming_enabled') ?? true;
      LightweightMode.apply(
        prefs.getBool(LightweightMode.preferenceKey) ?? false,
      );
      SearchWidget.syncFromPrefs(prefs);
      if (prevSearchVisible != SearchWidget.isVisible ||
          prevSearchColor != SearchWidget.colorVariant) {
        SearchWidget.configRevision.value++;
      }
      final savedPack = prefs.getString('icon_pack') ?? '';
      if (prevPack != savedPack) {
        AppDatabaseService.currentIconPack = savedPack;
        await AppDatabaseService.clearIconCache();
        await LauncherService.invalidateCompositorIcons();
        if (mounted) setState(() {});
        // Re-warm icons with the new pack while the user is on home.
        if (!LightweightMode.isEnabled && _appCache.isNotEmpty) {
          AppDatabaseService.prefetchIcons(_appCache.keys.toList());
        }
      }
      final settingsChanged =
          prevPack != savedPack ||
          prevShape != (prefs.getString('icon_shape') ?? 'Circle') ||
          prevCols != (prefs.getInt('grid_columns') ?? 4) ||
          prevThemed != (prefs.getBool('themed_icons_enabled') ?? false) ||
          prevDynamic != (prefs.getBool('dynamic_theming_enabled') ?? true) ||
          prevDrawerMode !=
              (prefs.getString('drawer_scroll_mode') ?? 'horizontal') ||
          prevDots != (prefs.getBool('notification_dots_enabled') ?? false) ||
          prevWallpaper != (prefs.getString('saved_wallpaper_path') ?? '');
      if (settingsChanged) {
        await _workspaceKey.currentState?.refreshLauncherSettings();
      }
    }
  }

  Future<void> _refreshDynamicPalette() async {
    try {
      final palette = await DynamicColorPlugin.getCorePalette();
      if (mounted && palette != null) {
        final newLight = palette.toColorScheme().harmonized();
        final newDark = palette
            .toColorScheme(brightness: Brightness.dark)
            .harmonized();
        if (newLight != _lightDynamicColor || newDark != _darkDynamicColor) {
          setState(() {
            _lightDynamicColor = newLight;
            _darkDynamicColor = newDark;
          });
        }
      }
    } on Exception catch (error) {
      debugPrint('Could not refresh dynamic colors: $error');
    }
  }

  void _refreshAfterSettingsChanged() {
    final prefs = _prefs;
    if (prefs != null) {
      LightweightMode.apply(
        prefs.getBool(LightweightMode.preferenceKey) ?? false,
      );
      _dynamicThemingEnabled = prefs.getBool('dynamic_theming_enabled') ?? true;
    }
    _workspaceKey.currentState?.refreshLauncherSettings();
    _refreshDynamicPalette();
    setState(() {});
  }

  @override
  void didHaveMemoryPressure() {
    super.didHaveMemoryPressure();
    // Native OS memory pressure signal: trim unreferenced image decodes
    // but preserve the primary home icon cache and DO NOT force root setState(),
    // ensuring zero stutter or blank flicker when the user swipes home.
    debugPrint('OS Memory Pressure Received! Trimming excess image decodes...');
    PaintingBinding.instance.imageCache.clear();
  }

  @override
  void dispose() {
    OemStyleService.instance.removeListener(_onOemStyleChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Paint a transparent frame FIRST (0ms), then load data in the background.
  /// This is the Nova technique: never block the first frame for I/O.
  Future<void> _hydrate() async {
    // SharedPreferences is already warm from the pre-runApp call in main().
    final prefs = await SharedPreferences.getInstance();
    await OemStyleService.instance.load(prefs: prefs);
    LightweightMode.apply(
      prefs.getBool(LightweightMode.preferenceKey) ?? false,
    );
    AppDatabaseService.currentIconPack = prefs.getString('icon_pack') ?? "";
    final dynamicThemingEnabled = prefs.getBool('dynamic_theming_enabled') ?? true;

    // Show the UI immediately with whatever we have.
    final welcomeCompleted = prefs.getBool('welcome_completed') ?? false;
    if (mounted) {
      setState(() {
        _prefs = prefs;
        _welcomeCompleted = welcomeCompleted;
        _dynamicThemingEnabled = dynamicThemingEnabled;
      });
    }
    if (!welcomeCompleted) return;

    // Load app metadata and fresh sync concurrently — both happen off-frame.
    final cachedApps = await AppDatabaseService.getAppMetadata();
    final appCache = {for (final app in cachedApps) app.packageName: app};

    if (mounted) setState(() => _appCache = appCache);
    if (PlatformDispatcher.instance.defaultRouteName == '/') {
      unawaited(EditIconsPage.prefetchPreviewIcons());
    }
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _prefs;
    if (prefs == null) {
      return const MaterialApp(
        title: 'Go Launcher 7',
        home: Scaffold(backgroundColor: Colors.transparent),
        debugShowCheckedModeBanner: false,
      );
    }

    return DynamicColorBuilder(
      builder: (ColorScheme? lightDynamic, ColorScheme? darkDynamic) {
        ColorScheme lightColorScheme;
        ColorScheme darkColorScheme;

        lightDynamic = _lightDynamicColor ?? lightDynamic;
        darkDynamic = _darkDynamicColor ?? darkDynamic;
        final useDynamic =
            OemStyleService.instance.allowDynamicColors &&
            _dynamicThemingEnabled &&
            lightDynamic != null &&
            darkDynamic != null;
        if (useDynamic) {
          lightColorScheme = lightDynamic.harmonized();
          darkColorScheme = darkDynamic.harmonized();
        } else {
          lightColorScheme = OemStyleService.instance.lightColorScheme();
          darkColorScheme = OemStyleService.instance.darkColorScheme();
        }

        final initialRouteName = PlatformDispatcher.instance.defaultRouteName;

        Widget resolveRootHome() {
          switch (initialRouteName) {
            case '/gesture_demo':
              return const GestureDemoPage();
            case '/weather':
              return const WeatherPage();
            case '/settings':
              return HomeSettings(
                onSettingsChanged: _refreshAfterSettingsChanged,
              );
            case '/edit_icons':
              return const EditIconsPage(backgroundWallpaperPath: '');
            default:
              return _welcomeCompleted
                  ? PopScope(
                      canPop: false,
                      child: Workspace(
                        key: _workspaceKey,
                        prefs: prefs,
                        appCache: _appCache,
                      ),
                    )
                  : WelcomeScreen(
                      onFinished: (enabled) {
                        LightweightMode.apply(enabled);
                        setState(() => _welcomeCompleted = true);
                      },
                    );
          }
        }

        return MaterialApp(
          title: 'Go Launcher 7',
          navigatorObservers: [
            UnfocusOnPageCloseObserver(),
            launcherRouteObserver,
          ],
          routes: {
            '/gesture_demo': (context) => const GestureDemoPage(),
            '/weather': (context) => const WeatherPage(),
            '/settings': (context) =>
                HomeSettings(onSettingsChanged: _refreshAfterSettingsChanged),
            '/wallpaper': (context) => WallpaperPage(
              onWallpaperApplied: _refreshAfterSettingsChanged,
            ),
            '/edit_icons': (context) => EditIconsPage(
              backgroundWallpaperPath: '',
              onSettingsApplied: () async {
                await _workspaceKey.currentState?.refreshLauncherSettings();
              },
            ),
          },
          theme: ThemeData(
            colorScheme: lightColorScheme,
            scaffoldBackgroundColor: Colors.transparent,
            useMaterial3: true,
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
              },
            ),
          ),
          themeMode: ThemeMode.system,
          themeAnimationDuration: const Duration(milliseconds: 400),
          themeAnimationCurve: Curves.easeInOutCubicEmphasized,
          darkTheme: ThemeData(
            colorScheme: darkColorScheme,
            scaffoldBackgroundColor: Colors.transparent,
            useMaterial3: true,
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
              },
            ),
          ),
          onGenerateInitialRoutes: (String initialRoute) {
            return <Route<dynamic>>[
              MaterialPageRoute<void>(
                settings: RouteSettings(name: initialRouteName),
                builder: (_) => resolveRootHome(),
              ),
            ];
          },
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}

class UnfocusOnPageCloseObserver extends NavigatorObserver {
  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final focus = FocusManager.instance.primaryFocus;
      if (focus?.hasFocus ?? false) focus!.unfocus();
    });
  }
}

class FadePageTransitionsBuilder extends PageTransitionsBuilder {
  const FadePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(opacity: animation, child: child);
  }
}
