import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swavoti/services/launcher_service.dart';
import 'package:swavoti/services/navigation_settings_service.dart';
import 'package:swavoti/services/oem_style_service.dart';
import 'package:swavoti/services/app_lock_service.dart';
import 'package:swavoti/screens/widget_bottomsheet.dart';
import 'package:swavoti/widgets/icon_shape_clipper.dart';
import 'package:swavoti/widgets/widget_host.dart';
import 'package:swavoti/widgets/widget_display.dart';
import 'package:swavoti/widgets/search_widget.dart';
import 'package:swavoti/screens/search_settings.dart';
import 'package:swavoti/main.dart' show launcherRouteObserver;
import 'package:swavoti/services/app_database_service.dart';
import 'package:swavoti/services/lightweight_mode.dart';

export 'package:swavoti/widgets/widget_host.dart' show LauncherItem;

class HomeScreen extends StatefulWidget {
  final SharedPreferences prefs;
  final Map<String, AppInfo> appCache;
  final Map<String, int> notifications;
  final VoidCallback onSettingsChanged;
  final void Function(Map<String, dynamic>)? onAddAppToHomeScreen;
  final void Function(String packageName)? onDragStarted;
  final VoidCallback? onDragEnded;

  const HomeScreen({
    super.key,
    required this.prefs,
    required this.appCache,
    required this.notifications,
    required this.onSettingsChanged,
    this.onAddAppToHomeScreen,
    this.onDragStarted,
    this.onDragEnded,
  });

  @override
  State<HomeScreen> createState() => HomeScreenState();
}

class HomeScreenState extends State<HomeScreen>
    with WidgetsBindingObserver, RouteAware, TickerProviderStateMixin {
  List<LauncherItem> _items = [];
  bool _isDragging = false;
  bool _isWorkspaceOverviewMode = false;
  LauncherItem? _openedFolderItem;
  Offset? _openedFolderPos;
  int _openedFolderPageIndex = 0;
  PageController? _folderPageController;
  bool _isRenamingFolderInline = false;
  TextEditingController? _folderRenameController;
  FocusNode? _folderRenameFocusNode;
  Offset? _dragStartPos;

  // Launcher3 contextual popup menu state
  LauncherItem? _contextMenuItem;
  Offset? _contextMenuPos;
  Size? _contextMenuSize;
  String _iconShape = 'Circle';
  final GlobalKey _repaintBoundaryKey = GlobalKey();
  final Map<String, GlobalKey> _itemIconKeys = {};

  // Smooth home entrance blur settle-in (alpha/scale/translation run natively on RenderThread)
  late final AnimationController _homeEnterController;
  late Animation<double> _homeEnterBlur;
  StreamSubscription<String>? _homeEventsSubscription;

  // Split-screen preloaded apps
  List<AppInfo> _allDeviceApps = [];
  bool _isLoadingDeviceApps = false;
  bool _supportsSplitScreen = false;
  String? _editingWidgetId;
  WidgetCapabilities _editingWidgetCapabilities = const WidgetCapabilities();

  // Grid Configuration
  int _columns = 4;
  final int _rows = 5;

  // Always 3 workspace pages minimum
  static const int _minPages = 3;
  int _currentWorkspacePage = 0;
  double _lastSentWallpaperOffset = -1.0;
  int _lastWallpaperOffsetMs = 0;
  late final ValueNotifier<int> _pageIndexNotifier;
  late final PageController _workspaceController;

  int get _totalPages {
    if (_items.isEmpty) return _minPages;
    int maxPage = _items.fold<int>(
      0,
      (max, item) => item.page > max && item.page >= 0 ? item.page : max,
    );
    // at least _minPages, always one extra blank at end
    return (maxPage + 2).clamp(_minPages, 999);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    // These are pure synchronous reads from SharedPreferences (already in
    // memory) — zero I/O, safe to call in initState.
    _loadSettingsSync();
    _loadItemsSync();
    _pageIndexNotifier = ValueNotifier<int>(0);
    _workspaceController = PageController(initialPage: 0);
    _workspaceController.addListener(_onWorkspaceScroll);

    _homeEnterController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 190),
      value: 1.0,
    );
    _applyNavEnterSpec();
    NavigationSettingsService.instance.addListener(_onNavSettingsChanged);
    OemStyleService.instance.addListener(_onOemStyleChanged);
    unawaited(NavigationSettingsService.instance.load());

    _homeEventsSubscription = LauncherService.homeEventsStream.listen((event) {
      if (!mounted) return;
      if (event == 'onHomeLeave') {
        _applyNavEnterSpec();
        final spec = NavigationSettingsService.instance.effectiveSpec;
        if (spec.duration == Duration.zero) {
          _homeEnterController.value = 1.0;
        } else {
          _homeEnterController.value = 0.0;
        }
      } else if (event == 'onHomeEnter') {
        _applyNavEnterSpec();
        final spec = NavigationSettingsService.instance.effectiveSpec;
        if (spec.duration == Duration.zero) {
          _homeEnterController.value = 1.0;
        } else {
          _homeEnterController.forward(from: 0.0);
        }
      }
    });

    // Defer any work that touches platform channels until after the first
    // frame is fully painted.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(WidgetHostController.instance.preloadCatalog());
      if (!LightweightMode.isEnabled) {
        _preloadSplitScreenApps();
      } else {
        // Lightweight mode: skip the full app list, but still warm the
        // icons the drawer shows on its first page.
        _preloadLightweightDrawerIcons();
      }
      LauncherService.supportsSplitScreen().then((value) {
        if (mounted) setState(() => _supportsSplitScreen = value);
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) {
      launcherRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {}

  @override
  void didPopNext() {}

  void setExternalOverlayOpen(bool isOpen) {}

  GlobalKey _getIconKey(String itemId) =>
      _itemIconKeys.putIfAbsent(itemId, () => GlobalKey());

  Rect? _measureItemIconBounds(String itemId) {
    final key = _itemIconKeys[itemId];
    final renderBox = key?.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox != null && renderBox.attached && renderBox.hasSize) {
      return renderBox.localToGlobal(Offset.zero) & renderBox.size;
    }
    return null;
  }

  @override
  void didHaveMemoryPressure() {
    WidgetHostController.instance.onMemoryPressure();
  }

  /// Number of icons warmed in lightweight mode (≈ first drawer page).
  static const int _lightweightIconPrefetchCount = 48;

  /// Warm AppDatabaseService's shared icon cache while the user sits on the
  /// home screen, so the app drawer opens with icons already decoded in RAM.
  void _warmDrawerIcons(List<AppInfo> apps) {
    if (apps.isEmpty) return;
    final packages = apps.map((a) => a.packageName);
    final targets = LightweightMode.isEnabled
        ? packages.take(_lightweightIconPrefetchCount).toList()
        : packages.toList();
    Future<void>.delayed(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      unawaited(AppDatabaseService.loadIconsBatch(targets));
    });
  }

  Future<void> _preloadLightweightDrawerIcons() async {
    try {
      final apps = await AppDatabaseService.getAppMetadata();
      if (apps.isEmpty || !mounted) return;
      final hidden = widget.prefs.getStringList('hidden_apps') ?? [];
      final showHidden = widget.prefs.getBool('show_hidden_apps') ?? false;
      final processed = _filterAndSortAppsIsolate(
        apps,
        hidden: showHidden ? const [] : hidden,
      );
      _warmDrawerIcons(processed);
    } catch (e) {
      debugPrint('Error preloading lightweight drawer icons: $e');
    }
  }

  Future<void> _preloadSplitScreenApps() async {
    if (_isLoadingDeviceApps) return;
    _isLoadingDeviceApps = true;

    try {
      // 1. Silent fast path: retrieve metadata from SQLite cache (names + package names only, < 1MB RAM)
      var apps = await AppDatabaseService.getAppMetadata();

      // 2. If SQLite is empty, query OS launchable apps without icons (withIcon: false)
      if (apps.isEmpty) {
        apps = await InstalledApps.getInstalledApps(
          excludeSystemApps: false,
          excludeNonLaunchableApps: true,
          withIcon: false,
        );
      }

      // Check hidden apps preferences
      final prefs = widget.prefs;
      final hidden = prefs.getStringList('hidden_apps') ?? [];
      final showHidden = prefs.getBool('show_hidden_apps') ?? false;

      // 3. Process, filter and sort inside an isolated background task (Isolate.run).
      // Runs in an isolated memory heap, consuming < 2MB RAM and terminating immediately.
      if (apps.isNotEmpty) {
        final processed = await Isolate.run(
          () => _filterAndSortAppsIsolate(
            apps,
            hidden: showHidden ? const [] : hidden,
          ),
        );

        if (mounted) {
          setState(() {
            _allDeviceApps = processed;
            _isLoadingDeviceApps = false;
          });
          // 3b. Preload icons too, so the drawer opens fully painted.
          _warmDrawerIcons(processed);
        }
      }

      // 4. Background sync with OS to catch any newly installed or uninstalled packages
      AppDatabaseService.syncAppsBackground()
          .then((freshApps) async {
            if (!mounted || freshApps.isEmpty) return;
            final freshProcessed = await Isolate.run(
              () => _filterAndSortAppsIsolate(
                freshApps,
                hidden: showHidden ? const [] : hidden,
              ),
            );
            if (mounted) {
              setState(() {
                _allDeviceApps = freshProcessed;
              });
              // Already-cached icons are skipped; only new installs load.
              _warmDrawerIcons(freshProcessed);
            }
          })
          .catchError((_) {});
    } catch (e) {
      debugPrint('Error preloading split screen apps: $e');
    } finally {
      if (mounted) {
        setState(() => _isLoadingDeviceApps = false);
      }
    }
  }

  static List<AppInfo> _filterAndSortAppsIsolate(
    List<AppInfo> list, {
    List<String> hidden = const [],
  }) {
    final hiddenSet = hidden.toSet();
    final filtered = list.where((a) {
      if (a.packageName == 'co.za.launcher3.swavoti') return false;
      if (hiddenSet.contains(a.packageName)) return false;
      return a.isLaunchableApp;
    }).toList();
    filtered.sort(
      (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    );
    return filtered;
  }

  void _onOemStyleChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _onNavSettingsChanged() {
    if (mounted) {
      _applyNavEnterSpec();
    }
  }

  void _applyNavEnterSpec() {
    final nav = NavigationSettingsService.instance;
    final spec = nav.effectiveSpec;
    _homeEnterController.duration = spec.duration == Duration.zero
        ? const Duration(milliseconds: 1)
        : spec.duration;
    final curved = CurvedAnimation(
      parent: _homeEnterController,
      curve: spec.curve,
    );
    _homeEnterBlur = Tween<double>(
      begin: nav.effectiveBeginBlurSigma,
      end: 0.0,
    ).animate(curved);
  }

  @override
  void dispose() {
    NavigationSettingsService.instance.removeListener(_onNavSettingsChanged);
    OemStyleService.instance.removeListener(_onOemStyleChanged);
    launcherRouteObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    _workspaceController.removeListener(_onWorkspaceScroll);
    _homeEventsSubscription?.cancel();
    _homeEnterController.dispose();
    _pageIndexNotifier.dispose();
    _workspaceController.dispose();
    _folderPageController?.dispose();
    _folderRenameController?.dispose();
    _folderRenameFocusNode?.dispose();
    super.dispose();
  }

  /// Called every scroll frame. When the user drags left-to-right past the
  /// beginning of page 0 the PageController offset goes negative — at that
  /// point we push the Discover page. Using the controller offset is far more
  /// reliable than OverscrollNotification with BouncingScrollPhysics on Android.
  void _onWorkspaceScroll() {
    if (!_workspaceController.hasClients) return;

    // Smooth, throttled native Android wallpaper parallax (no MethodChannel flood)
    final page = _workspaceController.page ?? 0.0;
    if (_totalPages > 1) {
      final wallpaperOffset = (page / (_totalPages - 1)).clamp(0.0, 1.0);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final isEdge = wallpaperOffset <= 0.001 || wallpaperOffset >= 0.999;
      if (!isEdge &&
          ((wallpaperOffset - _lastSentWallpaperOffset).abs() < 0.004 ||
              (nowMs - _lastWallpaperOffsetMs) < 16)) {
        return;
      }
      _lastSentWallpaperOffset = wallpaperOffset;
      _lastWallpaperOffsetMs = nowMs;
      LauncherService.setWallpaperOffset(wallpaperOffset);
    }
  }

  void _loadSettingsSync() {
    _iconShape = widget.prefs.getString('icon_shape') ?? 'Circle';
    _columns = (widget.prefs.getInt('grid_columns') ?? 4).clamp(3, 6);
    SearchWidget.syncFromPrefs(widget.prefs);
  }

  Future<void> _reloadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    // Pull out the default-wallpaper check BEFORE setState so we never
    // call async methods inside a setState closure.
    final needsDefaultLayout =
        (prefs.getStringList('launcher_items') ?? []).isEmpty ||
        !(prefs.getStringList('launcher_items') ?? []).any(
          (s) => s.contains('"page":-1'),
        );
    if (needsDefaultLayout) {
      _applyDefaultWallpaper();
    }
    if (!mounted) return;
    setState(() {
      _iconShape = prefs.getString('icon_shape') ?? 'Circle';
      _columns = (prefs.getInt('grid_columns') ?? 4).clamp(3, 6);
      _loadItemsFromPrefs(prefs);
      for (final item in _items) {
        if (item.page >= 0) {
          item.spanX = item.spanX.clamp(1, _columns);
          item.spanY = item.spanY.clamp(1, _rows);
          item.x = item.x.clamp(0, _columns - item.spanX);
          item.y = item.y.clamp(0, _rows - item.spanY);
        }
      }
    });
  }

  Future<void> refreshSettings() => _reloadSettings();

  void _loadItemsFromPrefs(SharedPreferences prefs) {
    final data = prefs.getStringList('launcher_items') ?? [];
    final loadedItems = data
        .map((item) => LauncherItem.fromJson(jsonDecode(item)))
        .toList();

    // Seed the default layout ONLY on genuine first run (no stored items).
    // The previous guard keyed off the dock ("page":-1), so deleting a dock
    // icon — or moving one up to the workspace — regenerated and overwrote
    // the user's entire home screen. Never key destruction off a sub-element.
    if (loadedItems.isEmpty) {
      // Dock
      final dock = [
        'com.google.android.dialer',
        'com.google.android.apps.messaging',
        'com.android.chrome',
        'com.google.android.youtube',
      ];
      for (int i = 0; i < 4; i++) {
        loadedItems.add(
          LauncherItem(
            id: 'dock_$i',
            type: 'app',
            packageName: dock[i],
            label: 'App',
            x: i,
            y: 0,
            page: -1,
          ),
        );
      }

      // Page 0: Google Search widget at top (x: 0, y: 0, spanX: 4, spanY: 1)
      loadedItems.add(
        LauncherItem(
          id: 'p0_search_widget',
          type: 'search_widget',
          packageName: '',
          label: 'Search',
          x: 0,
          y: 0,
          spanX: _columns.clamp(1, 4),
          spanY: 1,
          page: 0,
        ),
      );

      // Page 0: 7 removable items below the search widget
      final page0Items = _buildDefaultPage0Items();
      for (int i = 0; i < page0Items.length; i++) {
        final item = page0Items[i];
        item.x = i % _columns;
        item.y = 1 + (i ~/ _columns);
        item.page = 0;
        loadedItems.add(item);
      }

      // Page 1: 4 real user apps from the actual device, placed in a clean
      // left-to-right row. Excludes dock apps, Page 0 apps, and system-only packages.
      final excludedPackages = {
        'com.google.android.dialer',
        'com.google.android.apps.messaging',
        'com.android.chrome',
        'com.google.android.youtube',
        ...page0Items
            .where((i) => i.type == 'app' && i.packageName.isNotEmpty)
            .map((i) => i.packageName),
      };
      final userApps = widget.appCache.values
          .where(
            (app) =>
                !excludedPackages.contains(app.packageName) &&
                !app.packageName.startsWith('android') &&
                app.packageName != 'co.za.launcher3.swavoti',
          )
          .toList();

      // Pick up to 4, in alphabetical order for consistency
      userApps.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      final page1Pick = userApps.take(4).toList();

      for (int i = 0; i < page1Pick.length; i++) {
        loadedItems.add(
          LauncherItem(
            id: 'p1_app_$i',
            type: 'app',
            packageName: page1Pick[i].packageName,
            label: page1Pick[i].name,
            x: i, // clean left-to-right: 0, 1, 2, 3
            y: 0,
            page: 1,
          ),
        );
      }

      _items = loadedItems;
      _saveItems();
      return;
    }

    final defaultTimeWidget = loadedItems
        .where(
          (item) =>
              item.id == 'time_weather_default' &&
              item.type == 'time_weather_widget' &&
              item.spanX > 2,
        )
        .firstOrNull;
    var migratedTimeWidget = false;
    if (defaultTimeWidget != null) {
      final targetSpanX = 2.clamp(1, _columns);
      final targetSpanY = 2.clamp(1, _rows);
      final slot = WidgetGridSolver.findFirstFreeSlot(
        items: loadedItems
            .where((item) => item.id != defaultTimeWidget.id)
            .toList(),
        page: defaultTimeWidget.page,
        spanX: targetSpanX,
        spanY: targetSpanY,
        columns: _columns,
        rows: _rows,
        preferredX: 1,
        preferredY: 0,
      );
      if (slot != null) {
        defaultTimeWidget
          ..x = slot.$1
          ..y = slot.$2
          ..spanX = targetSpanX
          ..spanY = targetSpanY;
        migratedTimeWidget = true;
      }
    }

    _items = loadedItems;
    if (migratedTimeWidget) {
      _saveItems();
    }
  }

  List<LauncherItem> _buildDefaultPage0Items() {
    final cache = widget.appCache;
    final items = <LauncherItem>[];
    final usedPackages = <String>{};

    bool isGoogleApp(String pkg) {
      return pkg.startsWith('com.google.') ||
          pkg == 'com.android.vending' ||
          pkg == 'com.android.chrome';
    }

    // (a) 1 Google folder containing all installed Google apps
    final googleApps = cache.values
        .where((app) => isGoogleApp(app.packageName))
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    items.add(
      LauncherItem(
        id: 'p0_google_folder',
        type: 'folder',
        packageName: '',
        label: 'Google',
        x: 0,
        y: 1,
        page: 0,
        folderApps: googleApps.map((a) => a.packageName).toList(),
      ),
    );

    AppInfo? pickApp(
      List<String> preferredPackages,
      bool Function(AppInfo app) fallbackMatcher,
    ) {
      for (final pkg in preferredPackages) {
        final app = cache[pkg];
        if (app != null && !usedPackages.contains(pkg)) {
          return app;
        }
      }
      final candidates = cache.values
          .where(
            (app) =>
                !usedPackages.contains(app.packageName) &&
                app.packageName != 'co.za.launcher3.swavoti' &&
                fallbackMatcher(app),
          )
          .toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      return candidates.firstOrNull;
    }

    void addAppItem(String id, AppInfo app) {
      usedPackages.add(app.packageName);
      items.add(
        LauncherItem(
          id: id,
          type: 'app',
          packageName: app.packageName,
          label: app.name,
          x: 0,
          y: 1,
          page: 0,
        ),
      );
    }

    // (b) Play Store if installed
    final playStore = cache['com.android.vending'];
    if (playStore != null) {
      addAppItem('p0_play_store', playStore);
    }

    // (c) OEM Phone app
    final phoneApp = pickApp(
      const [
        'com.samsung.android.dialer',
        'com.miui.dialer',
        'com.google.android.dialer',
        'com.android.dialer',
        'com.oneplus.dialer',
        'com.oplus.dialer',
        'com.coloros.dialer',
        'com.asus.dialer',
      ],
      (app) {
        final pkg = app.packageName.toLowerCase();
        final name = app.name.toLowerCase();
        return pkg.contains('dialer') ||
            pkg.contains('phone') ||
            name == 'phone';
      },
    );
    if (phoneApp != null) {
      addAppItem('p0_oem_phone', phoneApp);
    }

    // (c) 4 OEM apps: Camera, Gallery/Photos, Messages, Browser/Settings/Clock
    final oemCategories = <(String, List<String>, bool Function(AppInfo))>[
      (
        'p0_oem_camera',
        const [
          'com.sec.android.app.camera',
          'com.miui.camera',
          'com.google.android.GoogleCamera',
          'com.android.camera',
          'com.android.camera2',
          'com.oplus.camera',
          'com.oneplus.camera',
          'com.motorola.camera3',
          'com.sonyericsson.android.camera',
        ],
        (app) {
          final pkg = app.packageName.toLowerCase();
          final name = app.name.toLowerCase();
          return pkg.contains('camera') || name == 'camera';
        },
      ),
      (
        'p0_oem_gallery',
        const [
          'com.sec.android.gallery3d',
          'com.miui.gallery',
          'com.google.android.apps.photos',
          'com.coloros.gallery3d',
          'com.oneplus.gallery',
          'com.android.gallery3d',
        ],
        (app) {
          final pkg = app.packageName.toLowerCase();
          final name = app.name.toLowerCase();
          return pkg.contains('gallery') ||
              pkg.contains('photos') ||
              name == 'gallery' ||
              name == 'photos';
        },
      ),
      (
        'p0_oem_messages',
        const [
          'com.samsung.android.messaging',
          'com.miui.mms',
          'com.google.android.apps.messaging',
          'com.android.mms',
          'com.android.messaging',
        ],
        (app) {
          final pkg = app.packageName.toLowerCase();
          final name = app.name.toLowerCase();
          return pkg.contains('messaging') ||
              pkg.contains('.mms') ||
              name == 'messages';
        },
      ),
      (
        'p0_oem_browser_or_settings',
        const [
          'com.sec.android.app.sbrowser',
          'com.mi.globalbrowser',
          'com.android.browser',
          'com.android.chrome',
          'com.android.settings',
          'com.sec.android.app.clockpackage',
          'com.google.android.deskclock',
          'com.android.deskclock',
        ],
        (app) {
          final pkg = app.packageName.toLowerCase();
          final name = app.name.toLowerCase();
          return pkg.contains('browser') ||
              pkg.contains('settings') ||
              pkg.contains('clock') ||
              name == 'settings' ||
              name == 'clock';
        },
      ),
    ];

    for (final (id, preferred, matcher) in oemCategories) {
      if (items.length >= 7) break;
      final app = pickApp(preferred, matcher);
      if (app != null) {
        addAppItem(id, app);
      }
    }

    // Fallback: fill up to 7 items total with other installed apps
    if (items.length < 7) {
      final remaining = cache.values
          .where(
            (app) =>
                !usedPackages.contains(app.packageName) &&
                !app.packageName.startsWith('android') &&
                app.packageName != 'co.za.launcher3.swavoti',
          )
          .toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      var fallbackIdx = 0;
      for (final app in remaining) {
        if (items.length >= 7) break;
        addAppItem('p0_fallback_${fallbackIdx++}', app);
      }
    }

    return items.take(7).toList();
  }

  Future<void> _applyDefaultWallpaper() async {
    try {
      final assetPath = 'assets/wallpapers/default_wallpaper.jpg';
      final ByteData data = await rootBundle.load(assetPath);
      final Uint8List bytes = data.buffer.asUint8List();
      final success = await LauncherService.setWallpaper(bytes, 1);
      if (success) {
        await widget.prefs.setString('saved_wallpaper_path', assetPath);
      }
    } catch (e) {
      debugPrint('Failed to set default wallpaper: $e');
    }
  }

  void _loadItemsSync() {
    _loadItemsFromPrefs(widget.prefs);
  }

  Future<AppInfo?> _getAppInfo(String packageName) async {
    final cache = widget.appCache;
    if (cache.containsKey(packageName)) return cache[packageName];
    final info = await InstalledApps.getAppInfo(packageName);
    if (info != null) cache[packageName] = info;
    return info;
  }

  Future<void> _saveItems() async {
    final prefs = await SharedPreferences.getInstance();
    final data = _items.map((item) => jsonEncode(item.toJson())).toList();
    await prefs.setStringList('launcher_items', data);
  }

  Widget _buildHomeAppIcon(AppInfo app, double size) {
    Widget buildIcon(Uint8List? bytes) {
      final isThemed = widget.prefs.getBool('themed_icons_enabled') ?? false;
      final colors = Theme.of(context).colorScheme;

      Widget iconWidget = bytes != null && bytes.isNotEmpty
          ? Image.memory(
              bytes,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              gaplessPlayback: true,
            )
          : Icon(Icons.android, size: size);

      if (isThemed) {
        final monoCached = AppDatabaseService.getCachedMonochromeIcon(
          app.packageName,
        );
        if (monoCached != null) {
          return IconShapeClipper(
            shape: _iconShape,
            size: size,
            child: Container(
              width: size,
              height: size,
              color: colors.surfaceContainerHighest,
              alignment: Alignment.center,
              child: ColorFiltered(
                colorFilter: ColorFilter.mode(colors.primary, BlendMode.srcIn),
                child: SizedBox(
                  width: size * 0.58,
                  height: size * 0.58,
                  child: Image.memory(
                    monoCached,
                    width: size * 0.58,
                    height: size * 0.58,
                    fit: BoxFit.contain,
                    cacheWidth: (size * 2).round(),
                  ),
                ),
              ),
            ),
          );
        }

        return FutureBuilder<Uint8List?>(
          future: AppDatabaseService.getMonochromeIcon(app.packageName),
          builder: (context, snapshot) {
            final mono = snapshot.data;
            if (mono != null) {
              return IconShapeClipper(
                shape: _iconShape,
                size: size,
                child: Container(
                  width: size,
                  height: size,
                  color: colors.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: ColorFiltered(
                    colorFilter: ColorFilter.mode(
                      colors.primary,
                      BlendMode.srcIn,
                    ),
                    child: SizedBox(
                      width: size * 0.58,
                      height: size * 0.58,
                      child: Image.memory(
                        mono,
                        width: size * 0.58,
                        height: size * 0.58,
                        fit: BoxFit.contain,
                        cacheWidth: (size * 2).round(),
                      ),
                    ),
                  ),
                ),
              );
            }
            return IconShapeClipper(
              shape: _iconShape,
              size: size,
              child: iconWidget,
            );
          },
        );
      }

      return IconShapeClipper(shape: _iconShape, size: size, child: iconWidget);
    }

    final cachedIcon = AppDatabaseService.getCachedIcon(app.packageName);
    if (cachedIcon != null) return buildIcon(cachedIcon);

    return FutureBuilder<Uint8List?>(
      future: AppDatabaseService.stableIconFuture(app.packageName),
      builder: (context, snapshot) => buildIcon(snapshot.data ?? app.icon),
    );
  }

  void _openWidgetsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) => WidgetBottomSheet(
        appCache: widget.appCache,
        onWidgetSelected: (widgetData) async {
          Navigator.pop(context);
          final id = await WidgetHostController.instance.allocateAndBindWidget(
            widgetData,
          );
          if (id != null && mounted) {
            addWidgetToWorkspace(widgetData, id);
          }
        },
      ),
    );
  }

  void _openSplitScreenPicker() {
    if (_allDeviceApps.isEmpty) {
      _preloadSplitScreenApps();
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return _SplitScreenPickerSheet(
          apps: _allDeviceApps.isNotEmpty
              ? _allDeviceApps
              : widget.appCache.values.toList(),
          iconShape: _iconShape,
          onFetchApps: _preloadSplitScreenApps,
        );
      },
    );
  }

  void _addNewItem(LauncherItem item) {
    setState(() {
      _items.add(item);
    });
    _saveItems();
  }

  LauncherItem? _dockItemAt(int x, {String? excludingId}) {
    for (final item in _items) {
      if (item.page == -1 && item.x == x && item.id != excludingId) {
        return item;
      }
    }
    return null;
  }

  bool _canAcceptDockDrop(Map<String, dynamic> data, int x) {
    final isWidgetType =
        data['type'] == 'widget' ||
        data['type'] == 'widget_preview' ||
        data['type'] == 'time_weather_widget' ||
        data['type'] == 'search_widget';
    if (isWidgetType) return false;

    LauncherItem? source;
    if (data['id'] is String) {
      for (final item in _items) {
        if (item.id == data['id']) {
          source = item;
          break;
        }
      }
      if (source == null ||
          source.type == 'widget' ||
          source.type == 'time_weather_widget' ||
          source.type == 'search_widget') {
        return false;
      }
    }
    if (source == null && data['type'] != 'app') return false;

    final packageName = source?.type == 'app'
        ? source!.packageName
        : data['packageName'];
    final isApp = source?.type == 'app' || data['type'] == 'app';
    if (isApp && packageName is! String) return false;

    final target = _dockItemAt(x, excludingId: source?.id);
    if (target == null) return true;
    if (!isApp) return false;
    if (target.type == 'app') return target.packageName != packageName;
    if (target.type != 'folder') return false;

    final folderApps = target.folderApps ?? const <String>[];
    return folderApps.length < 8 && !folderApps.contains(packageName);
  }

  void _acceptDockDrop(Map<String, dynamic> data, int x) {
    LauncherItem? source;
    if (data['id'] is String) {
      for (final item in _items) {
        if (item.id == data['id']) {
          source = item;
          break;
        }
      }
    }

    final packageName = source?.type == 'app'
        ? source!.packageName
        : data['packageName'];
    final label = data['label'];
    final target = _dockItemAt(x, excludingId: source?.id);

    setState(() {
      final sourceFolderId = data['source_folder_id'];
      if (sourceFolderId is String) {
        final sourceFolder = _items.where((item) => item.id == sourceFolderId);
        if (sourceFolder.isNotEmpty) {
          final folder = sourceFolder.first;
          folder.folderApps?.remove(packageName);
          if (folder.folderApps?.isEmpty == true) {
            _items.remove(folder);
          }
        }
      }

      if (target != null && packageName is String) {
        if (target.type == 'app') {
          target.type = 'folder';
          target.label = 'Unnamed text';
          target.folderApps = [target.packageName, packageName];
        } else {
          target.folderApps ??= [];
          target.folderApps!.add(packageName);
        }
        if (source != null) _items.remove(source);
      } else if (source != null) {
        source.x = x;
        source.y = 0;
        source.page = -1;
      } else if (data['type'] == 'app' && packageName is String) {
        _items.add(
          LauncherItem(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            type: 'app',
            packageName: packageName,
            label: label is String ? label : 'App',
            x: x,
            y: 0,
            page: -1,
          ),
        );
      }
    });
    _saveItems();
  }

  void _removeItem(LauncherItem item) {
    if (item.appWidgetId != null) {
      unawaited(WidgetHostController.instance.deleteWidget(item.appWidgetId));
    }
    setState(() {
      if (_editingWidgetId == item.id) {
        _editingWidgetId = null;
      }
      _items.remove(item);
    });
    _saveItems();
  }

  void addAppToWorkspace(String packageName, String label) {
    for (int y = 0; y < _rows; y++) {
      for (int x = 0; x < _columns; x++) {
        final isOccupied = _items.any(
          (item) =>
              item.page == _currentWorkspacePage &&
              x >= item.x &&
              x < item.x + item.spanX &&
              y >= item.y &&
              y < item.y + item.spanY,
        );

        if (!isOccupied) {
          _addNewItem(
            LauncherItem(
              id: DateTime.now().millisecondsSinceEpoch.toString(),
              type: 'app',
              packageName: packageName,
              label: label,
              x: x,
              y: y,
              page: _currentWorkspacePage,
            ),
          );
          return;
        }
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('No space left on this workspace page!')),
    );
  }

  void addWidgetToWorkspace(
    Map<String, dynamic> widgetData,
    int widgetId, {
    int? targetX,
    int? targetY,
    int? targetPage,
  }) {
    final (spanX, spanY) = WidgetHostController.defaultSpanForWidgetData(
      widgetData,
      columns: _columns,
      rows: _rows,
    );
    final preferredPage = targetPage ?? _currentWorkspacePage;
    final pagesToTry = <int>[
      preferredPage,
      if (targetX == null)
        for (int p = 0; p < _totalPages; p++)
          if (p != preferredPage) p,
    ];

    for (final page in pagesToTry) {
      final slot = WidgetGridSolver.findFirstFreeSlot(
        items: _items,
        page: page,
        spanX: spanX,
        spanY: spanY,
        columns: _columns,
        rows: _rows,
        preferredX: page == preferredPage ? targetX : null,
        preferredY: page == preferredPage ? targetY : null,
      );
      if (slot != null) {
        final created = LauncherItem(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          type: 'widget',
          packageName: widgetData['providerPackage'] as String? ?? '',
          className: widgetData['providerClass'] as String?,
          appWidgetId: widgetId,
          x: slot.$1,
          y: slot.$2,
          spanX: spanX,
          spanY: spanY,
          page: page,
          label: widgetData['label'] as String? ?? 'Widget',
        );
        setState(() {
          _items.add(created);
        });
        _saveItems();
        if (page != _currentWorkspacePage && _workspaceController.hasClients) {
          _workspaceController.animateToPage(
            page,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
          );
        }
        _beginWidgetEdit(created);
        return;
      }

      // If dropped onto occupied cells that have room to shift neighbors aside, nudge them!
      if (page == preferredPage && targetX != null && targetY != null) {
        final created = LauncherItem(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          type: 'widget',
          packageName: widgetData['providerPackage'] as String? ?? '',
          className: widgetData['providerClass'] as String?,
          appWidgetId: widgetId,
          x: targetX.clamp(0, _columns - spanX),
          y: targetY.clamp(0, _rows - spanY),
          spanX: spanX,
          spanY: spanY,
          page: page,
          label: widgetData['label'] as String? ?? 'Widget',
        );
        final nudged = WidgetGridSolver.tryApplyWidgetRect(
          items: _items,
          target: created,
          page: page,
          newX: created.x,
          newY: created.y,
          newSpanX: spanX,
          newSpanY: spanY,
          columns: _columns,
          rows: _rows,
        );
        if (nudged) {
          setState(() {
            _items.add(created);
          });
          _saveItems();
          _beginWidgetEdit(created);
          return;
        }
      }
    }

    unawaited(WidgetHostController.instance.deleteWidget(widgetId));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Not enough free cells for $spanX×$spanY widget on this page.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final statusBarHeight = MediaQuery.of(context).padding.top;

    return Stack(
      children: [
        // The Workspace
        GestureDetector(
          onLongPressStart: (details) {
            HapticFeedback.mediumImpact();
            setState(() {
              _editingWidgetId = null;
              _isWorkspaceOverviewMode = false;
              _contextMenuItem = LauncherItem(
                id: '__home_menu__',
                type: 'home_menu',
                packageName: '',
                x: 0,
                y: 0,
                page: _currentWorkspacePage,
                label: 'Home',
              );
              _contextMenuPos = details.globalPosition;
              _contextMenuSize = const Size(8, 8);
            });
          },
          onTap: (_isWorkspaceOverviewMode || _editingWidgetId != null)
              ? () => setState(() {
                  _isWorkspaceOverviewMode = false;
                  _editingWidgetId = null;
                })
              : null,
          child: AnimatedBuilder(
            animation: _homeEnterController,
            builder: (context, child) {
              final blur = _homeEnterBlur.value;
              if (blur <= 0.05) return child!;
              return ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                child: child,
              );
            },
            child: RepaintBoundary(
                key: _repaintBoundaryKey,
                child: Container(
              color: Colors.transparent,
                child: Column(
                  children: [
                    SizedBox(height: statusBarHeight + 16),
                    // Workspace Grid (edge-to-edge PageView with native Android physics)
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          const pageInset = 8.0;
                          final cellWidth =
                              (constraints.maxWidth - pageInset * 2) / _columns;
                          final cellHeight = constraints.maxHeight / _rows;

                          return ScrollConfiguration(
                            behavior: const _HomeAndroidScrollBehavior(),
                            child: PageView.builder(
                              physics: const PageScrollPhysics(
                                parent: ClampingScrollPhysics(),
                              ),
                              controller: _workspaceController,
                              itemCount: _totalPages,
                              onPageChanged: (index) {
                                _currentWorkspacePage = index;
                                _pageIndexNotifier.value = index;
                                if (_editingWidgetId != null) {
                                  setState(() => _editingWidgetId = null);
                                }
                              },
                              itemBuilder: (context, index) {
                                final pageIndex = index;
                                final pageItems = _items
                                    .where((i) => i.page == pageIndex)
                                    .toList();

                                return _WorkspaceGridPage(
                                  key: ValueKey('workspace_page_$pageIndex'),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: pageInset,
                                    ),
                                    child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      if (_editingWidgetId != null &&
                                          pageIndex == _currentWorkspacePage)
                                        Positioned.fill(
                                          child: WorkspaceResizeGridOverlay(
                                            columns: _columns,
                                            rows: _rows,
                                            activeItem: pageItems
                                                .where(
                                                  (i) =>
                                                      i.id == _editingWidgetId,
                                                )
                                                .firstOrNull,
                                          ),
                                        ),
                                      // Drop targets
                                      for (int y = 0; y < _rows; y++)
                                        for (int x = 0; x < _columns; x++)
                                          Positioned(
                                            key: ValueKey(
                                              'cell_${pageIndex}_${x}_$y',
                                            ),
                                            left: x * cellWidth,
                                            top: y * cellHeight,
                                            width: cellWidth,
                                            height: cellHeight,
                                            child: DragTarget<Map<String, dynamic>>(
                                              onWillAcceptWithDetails: (details) {
                                                final data = details.data;
                                                final spanX =
                                                    (data['spanX'] as int? ?? 1)
                                                        .clamp(1, _columns);
                                                final spanY =
                                                    (data['spanY'] as int? ?? 1)
                                                        .clamp(1, _rows);
                                                final itemId =
                                                    data['id'] as String?;
                                                final type =
                                                    data['type'] as String?;

                                                final isWidget =
                                                    type == 'widget' ||
                                                    type == 'widget_preview' ||
                                                    type ==
                                                        'time_weather_widget' ||
                                                    type == 'search_widget';

                                                if (isWidget) {
                                                  final targetX = x.clamp(
                                                    0,
                                                    _columns - spanX,
                                                  );
                                                  final targetY = y.clamp(
                                                    0,
                                                    _rows - spanY,
                                                  );
                                                  final dummyTarget =
                                                      itemId != null
                                                      ? (_items
                                                                .where(
                                                                  (i) =>
                                                                      i.id ==
                                                                      itemId,
                                                                )
                                                                .firstOrNull ??
                                                            LauncherItem(
                                                              id: itemId,
                                                              type:
                                                                  type ??
                                                                  'widget',
                                                              packageName: '',
                                                              x: targetX,
                                                              y: targetY,
                                                              spanX: spanX,
                                                              spanY: spanY,
                                                              page: pageIndex,
                                                              label: '',
                                                            ))
                                                      : LauncherItem(
                                                          id: '__preview__',
                                                          type: 'widget',
                                                          packageName: '',
                                                          x: targetX,
                                                          y: targetY,
                                                          spanX: spanX,
                                                          spanY: spanY,
                                                          page: pageIndex,
                                                          label: '',
                                                        );
                                                  return WidgetGridSolver.tryApplyWidgetRect(
                                                    items: _items,
                                                    target: dummyTarget,
                                                    page: pageIndex,
                                                    newX: targetX,
                                                    newY: targetY,
                                                    newSpanX: spanX,
                                                    newSpanY: spanY,
                                                    columns: _columns,
                                                    rows: _rows,
                                                    dryRun: true,
                                                  );
                                                }

                                                if (x >= _columns ||
                                                    y >= _rows) {
                                                  return false;
                                                }
                                                final itemAtCell = _items
                                                    .where(
                                                      (i) =>
                                                          i.page == pageIndex &&
                                                          i.x <= x &&
                                                          x < i.x + i.spanX &&
                                                          i.y <= y &&
                                                          y < i.y + i.spanY &&
                                                          i.id != itemId,
                                                    )
                                                    .firstOrNull;
                                                if (itemAtCell != null &&
                                                    itemAtCell.isAnyWidget) {
                                                  return false;
                                                }
                                                return true;
                                              },
                                              onAcceptWithDetails: (details) {
                                                final data = details.data;
                                                if (!_isDragging && data['id'] != null) {
                                                  return;
                                                }
                                                final spanX =
                                                    (data['spanX'] as int? ?? 1)
                                                        .clamp(1, _columns);
                                                final spanY =
                                                    (data['spanY'] as int? ?? 1)
                                                        .clamp(1, _rows);
                                                final targetX = x.clamp(
                                                  0,
                                                  _columns - spanX,
                                                );
                                                final targetY = y.clamp(
                                                  0,
                                                  _rows - spanY,
                                                );

                                                if (data['id'] != null) {
                                                  final itemId =
                                                      data['id'] as String;
                                                  final item = _items
                                                      .firstWhere(
                                                        (i) => i.id == itemId,
                                                      );
                                                  if (item.isAnyWidget) {
                                                    final moved =
                                                        WidgetGridSolver.tryApplyWidgetRect(
                                                          items: _items,
                                                          target: item,
                                                          page: pageIndex,
                                                          newX: targetX,
                                                          newY: targetY,
                                                          newSpanX: item.spanX,
                                                          newSpanY: item.spanY,
                                                          columns: _columns,
                                                          rows: _rows,
                                                        );
                                                    if (moved) {
                                                      setState(() {});
                                                      _saveItems();
                                                      _beginWidgetEdit(item);
                                                    }
                                                    return;
                                                  }
                                                  setState(() {
                                                    // Check if there's already an item at target position
                                                    final existingIdx = _items
                                                        .indexWhere(
                                                          (i) =>
                                                              i.id != itemId &&
                                                              i.page ==
                                                                  pageIndex &&
                                                              i.x == targetX &&
                                                              i.y == targetY,
                                                        );
                                                    if (existingIdx != -1) {
                                                      final target =
                                                          _items[existingIdx];
                                                      if (target.type ==
                                                              'app' &&
                                                          item.type == 'app') {
                                                        target.type = 'folder';
                                                        target.label =
                                                            'Unnamed text';
                                                        target.folderApps = [
                                                          target.packageName,
                                                          item.packageName,
                                                        ];
                                                        _items.remove(item);
                                                      } else if (target.type ==
                                                              'folder' &&
                                                          item.type == 'app') {
                                                        target.folderApps ??=
                                                            [];
                                                        if (target
                                                                .folderApps!
                                                                .length <
                                                            8) {
                                                          if (!target
                                                              .folderApps!
                                                              .contains(
                                                                item.packageName,
                                                              )) {
                                                            target.folderApps!.add(
                                                              item.packageName,
                                                            );
                                                          }
                                                          _items.remove(item);
                                                        } else {
                                                          item.x = targetX;
                                                          item.y = targetY;
                                                          item.page = pageIndex;
                                                        }
                                                      } else {
                                                        item.x = targetX;
                                                        item.y = targetY;
                                                        item.page = pageIndex;
                                                      }
                                                    } else {
                                                      item.x = targetX;
                                                      item.y = targetY;
                                                      item.page = pageIndex;
                                                    }
                                                  });
                                                  _saveItems();
                                                } else if (data['type'] ==
                                                    'app') {
                                                  final existingIdx = _items
                                                      .indexWhere(
                                                        (i) =>
                                                            i.page ==
                                                                pageIndex &&
                                                            i.x == targetX &&
                                                            i.y == targetY,
                                                      );
                                                  setState(() {
                                                    if (data['source_folder_id'] !=
                                                        null) {
                                                      final folder = _items
                                                          .firstWhere(
                                                            (i) =>
                                                                i.id ==
                                                                data['source_folder_id'],
                                                          );
                                                      folder.folderApps?.remove(
                                                        data['packageName'],
                                                      );
                                                      if (folder
                                                              .folderApps
                                                              ?.isEmpty ==
                                                          true) {
                                                        _items.remove(folder);
                                                      }
                                                    }

                                                    if (existingIdx != -1) {
                                                      final target =
                                                          _items[existingIdx];
                                                      if (target.type ==
                                                          'app') {
                                                        target.type = 'folder';
                                                        target.label =
                                                            'Unnamed text';
                                                        target.folderApps = [
                                                          target.packageName,
                                                          data['packageName'],
                                                        ];
                                                        _saveItems();
                                                      } else if (target.type ==
                                                          'folder') {
                                                        target.folderApps ??=
                                                            [];
                                                        if (target
                                                                .folderApps!
                                                                .length <
                                                            8) {
                                                          if (!target
                                                              .folderApps!
                                                              .contains(
                                                                data['packageName'],
                                                              )) {
                                                            target.folderApps!.add(
                                                              data['packageName'],
                                                            );
                                                          }
                                                          _saveItems();
                                                        }
                                                      }
                                                    } else {
                                                      _addNewItem(
                                                        LauncherItem(
                                                          id: DateTime.now()
                                                              .millisecondsSinceEpoch
                                                              .toString(),
                                                          type: 'app',
                                                          packageName:
                                                              data['packageName'],
                                                          label: data['label'],
                                                          x: targetX,
                                                          y: targetY,
                                                          page: pageIndex,
                                                        ),
                                                      );
                                                    }
                                                  });
                                                } else if (data['type'] ==
                                                    'widget_preview') {
                                                  final messenger =
                                                      ScaffoldMessenger.maybeOf(
                                                        context,
                                                      );
                                                  WidgetHostController.instance
                                                      .allocateAndBindWidget(
                                                        data,
                                                      )
                                                      .then((id) {
                                                        if (id != null) {
                                                          addWidgetToWorkspace(
                                                            data,
                                                            id,
                                                            targetX: targetX,
                                                            targetY: targetY,
                                                            targetPage:
                                                                pageIndex,
                                                          );
                                                        } else {
                                                          messenger?.showSnackBar(
                                                            const SnackBar(
                                                              content: Text(
                                                                'Widget permission was not granted.',
                                                              ),
                                                            ),
                                                          );
                                                        }
                                                      });
                                                }
                                              },
                                              builder: (context, candidateData, _) {
                                                if (candidateData.isNotEmpty) {
                                                  final data =
                                                      candidateData.first;
                                                  final spanX =
                                                      (data?['spanX'] as int? ??
                                                              1)
                                                          .clamp(1, _columns);
                                                  final spanY =
                                                      (data?['spanY'] as int? ??
                                                              1)
                                                          .clamp(1, _rows);
                                                  final targetX = x.clamp(
                                                    0,
                                                    _columns - spanX,
                                                  );
                                                  final targetY = y.clamp(
                                                    0,
                                                    _rows - spanY,
                                                  );
                                                  final offsetX =
                                                      (targetX - x) * cellWidth;
                                                  final offsetY =
                                                      (targetY - y) *
                                                      cellHeight;

                                                  return Transform.translate(
                                                    offset: Offset(
                                                      offsetX,
                                                      offsetY,
                                                    ),
                                                    child: OverflowBox(
                                                      alignment:
                                                          Alignment.topLeft,
                                                      minWidth: 0,
                                                      minHeight: 0,
                                                      maxWidth:
                                                          spanX * cellWidth,
                                                      maxHeight:
                                                          spanY * cellHeight,
                                                      child: Container(
                                                        width:
                                                            spanX * cellWidth,
                                                        height:
                                                            spanY * cellHeight,
                                                        margin:
                                                            const EdgeInsets.all(
                                                              4,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color:
                                                              Theme.of(context)
                                                                  .colorScheme
                                                                  .primary
                                                                  .withValues(
                                                                    alpha: 0.22,
                                                                  ),
                                                          border: Border.all(
                                                            color:
                                                                Theme.of(
                                                                      context,
                                                                    )
                                                                    .colorScheme
                                                                    .primary
                                                                    .withValues(
                                                                      alpha:
                                                                          0.85,
                                                                    ),
                                                            width: 2,
                                                          ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                16,
                                                              ),
                                                        ),
                                                      ),
                                                    ),
                                                  );
                                                }
                                                return const SizedBox.shrink();
                                              },
                                            ),
                                          ),

                                      // Placed Items
                                      ...pageItems.map((item) {
                                        return Positioned(
                                          key: ValueKey('grid_item_${item.id}'),
                                          left: item.x * cellWidth,
                                          top: item.y * cellHeight,
                                          width: item.spanX * cellWidth,
                                          height: item.spanY * cellHeight,
                                          child: RepaintBoundary(
                                            child: item.isAnyWidget
                                              ? _buildPlacedWidgetSlot(
                                                  item,
                                                  cellWidth,
                                                  cellHeight,
                                                )
                                              : LongPressDraggable<
                                                  Map<String, dynamic>
                                                >(
                                                  data: item.toJson(),
                                                  delay: const Duration(
                                                    milliseconds: 240,
                                                  ),
                                                  onDragStarted: () {
                                                    _dragStartPos = null;
                                                    _showItemContextMenuAtItem(item);
                                                    HapticFeedback.mediumImpact();
                                                  },
                                                  onDragUpdate: (details) {
                                                    _dragStartPos ??= details.globalPosition;
                                                    if ((details.globalPosition - _dragStartPos!).distance > 12) {
                                                      if (_contextMenuItem != null) {
                                                        _hideContextMenu();
                                                      }
                                                      if (!_isDragging) {
                                                        setState(
                                                          () => _isDragging = true,
                                                        );
                                                        widget.onDragStarted?.call(
                                                          item.type == 'app'
                                                              ? item.packageName
                                                              : '',
                                                        );
                                                      }
                                                    }
                                                  },
                                                  onDragEnd: (details) {
                                                    // A plain long-press release also ends the
                                                    // drag. Only tear the menu down if the user
                                                    // actually dragged the icon.
                                                    final wasDragging = _isDragging;
                                                    setState(
                                                      () => _isDragging = false,
                                                    );
                                                    _dragStartPos = null;
                                                    if (wasDragging) {
                                                      _hideContextMenu();
                                                    }
                                                    widget.onDragEnded?.call();
                                                  },
                                                  onDraggableCanceled: (_, _) {
                                                    final wasDragging = _isDragging;
                                                    setState(
                                                      () => _isDragging = false,
                                                    );
                                                    _dragStartPos = null;
                                                    if (wasDragging) {
                                                      _hideContextMenu();
                                                    }
                                                    widget.onDragEnded?.call();
                                                  },
                                                  feedback: Material(
                                                    color: Colors.transparent,
                                                    child: SizedBox(
                                                      width:
                                                          item.spanX *
                                                          cellWidth,
                                                      height:
                                                          item.spanY *
                                                          cellHeight,
                                                      child: _buildItemContent(
                                                        item,
                                                        cellWidth,
                                                        cellHeight,
                                                        isFeedback: true,
                                                      ),
                                                    ),
                                                  ),
                                                  childWhenDragging:
                                                      const SizedBox.shrink(),
                                                  child: GestureDetector(
                                                    onTap: () {
                                                      _hideContextMenu();
                                                      if (item.type == 'app') {
                                                        final bounds =
                                                            _measureItemIconBounds(
                                                              item.id,
                                                            );
                                                        AppLockService.launchApp(
                                                          context,
                                                          item.packageName,
                                                          sourceBounds: bounds,
                                                        );
                                                      }
                                                    },
                                                    onLongPress: () =>
                                                        _showItemContextMenuAtItem(
                                                          item,
                                                        ),
                                                    child: _buildItemContent(
                                                      item,
                                                      cellWidth,
                                                      cellHeight,
                                                    ),
                                                  ),
                                                ),
                                              ), // RepaintBoundary
                                        );
                                      }),

                                      // Edge drag prev page
                                      if (_isDragging && pageIndex > 0)
                                        Positioned(
                                          left: 0,
                                          top: 0,
                                          bottom: 0,
                                          width: 24,
                                          child:
                                              DragTarget<Map<String, dynamic>>(
                                                onWillAcceptWithDetails: (_) {
                                                  _workspaceController
                                                      .previousPage(
                                                        duration:
                                                            const Duration(
                                                              milliseconds: 380,
                                                            ),
                                                        curve: Curves.easeInOut,
                                                      );
                                                  return false;
                                                },
                                                builder:
                                                    (
                                                      context,
                                                      candidateData,
                                                      _,
                                                    ) {
                                                      return Container(
                                                        color:
                                                            candidateData
                                                                .isNotEmpty
                                                            ? Colors.white
                                                                  .withValues(
                                                                    alpha: 0.2,
                                                                  )
                                                            : Colors
                                                                  .transparent,
                                                      );
                                                    },
                                              ),
                                        ),

                                      // Edge drag next page
                                      if (_isDragging &&
                                          pageIndex < _totalPages - 1)
                                        Positioned(
                                          right: 0,
                                          top: 0,
                                          bottom: 0,
                                          width: 24,
                                          child:
                                              DragTarget<Map<String, dynamic>>(
                                                onWillAcceptWithDetails: (_) {
                                                  _workspaceController.nextPage(
                                                    duration: const Duration(
                                                      milliseconds: 380,
                                                    ),
                                                    curve: Curves.easeInOut,
                                                  );
                                                  return false;
                                                },
                                                builder:
                                                    (
                                                      context,
                                                      candidateData,
                                                      _,
                                                    ) {
                                                      return Container(
                                                        color:
                                                            candidateData
                                                                .isNotEmpty
                                                            ? Colors.white
                                                                  .withValues(
                                                                    alpha: 0.2,
                                                                  )
                                                            : Colors
                                                                  .transparent,
                                                      );
                                                    },
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ),

                    // ── Pill Dot Page Indicators ──────────────────────────────
                    const SizedBox(height: 18),
                    ValueListenableBuilder<int>(
                      valueListenable: _pageIndexNotifier,
                      builder: (context, currentPage, _) => Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Workspace pill dots
                          ...List.generate(_totalPages, (index) {
                            final isActive = currentPage == index;
                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeOutCubic,
                              margin: const EdgeInsets.symmetric(horizontal: 3),
                              width: isActive ? 22 : 8,
                              height: 8,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(4),
                                color: isActive
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.35),
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ── App Dock (Apps on top, Search Pill below - Pixel Launcher style) ──
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Dock Apps Row
                          SizedBox(
                            height: 92,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final cellWidth = constraints.maxWidth / 4;
                                final dockItems = _items
                                    .where((i) => i.page == -1)
                                    .toList();

                                return Stack(
                                  children: [
                                    for (int x = 0; x < 4; x++)
                                      Positioned(
                                        left: x * cellWidth,
                                        top: 0,
                                        width: cellWidth,
                                        height: 92,
                                        child: DragTarget<Map<String, dynamic>>(
                                          onWillAcceptWithDetails: (details) =>
                                              _dockItemAt(x) == null &&
                                              _canAcceptDockDrop(
                                                details.data,
                                                x,
                                              ),
                                          onAcceptWithDetails: (details) {
                                            _acceptDockDrop(details.data, x);
                                          },
                                          builder:
                                              (
                                                context,
                                                candidateData,
                                                rejectedData,
                                              ) {
                                                return Container(
                                                  margin: const EdgeInsets.all(
                                                    6,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          16,
                                                        ),
                                                    border: Border.all(
                                                      color:
                                                          candidateData
                                                              .isNotEmpty
                                                          ? Theme.of(context)
                                                                .colorScheme
                                                                .primary
                                                                .withValues(
                                                                  alpha: 0.5,
                                                                )
                                                          : Colors.transparent,
                                                      width: 2,
                                                    ),
                                                  ),
                                                );
                                              },
                                        ),
                                      ),

                                    ...dockItems.map((item) {
                                      return Positioned(
                                        key: ValueKey('dock_item_${item.id}'),
                                        left: item.x * cellWidth,
                                        top: 0,
                                        width: cellWidth,
                                        height: 92,
                                        child: DragTarget<Map<String, dynamic>>(
                                          onWillAcceptWithDetails: (details) =>
                                              _canAcceptDockDrop(
                                                details.data,
                                                item.x,
                                              ),
                                          onAcceptWithDetails: (details) =>
                                              _acceptDockDrop(
                                                details.data,
                                                item.x,
                                              ),
                                          builder: (context, candidateData, _) =>
                                              LongPressDraggable<
                                                Map<String, dynamic>
                                              >(
                                                data: item.toJson(),
                                                delay: const Duration(
                                                  milliseconds: 240,
                                                ),
                                                onDragStarted: () {
                                                  _dragStartPos = null;
                                                  _showItemContextMenuAtItem(item);
                                                  HapticFeedback.mediumImpact();
                                                },
                                                onDragUpdate: (details) {
                                                  _dragStartPos ??= details.globalPosition;
                                                  if ((details.globalPosition - _dragStartPos!).distance > 12) {
                                                    if (_contextMenuItem != null) {
                                                      _hideContextMenu();
                                                    }
                                                    if (!_isDragging) {
                                                      setState(
                                                        () => _isDragging = true,
                                                      );
                                                      widget.onDragStarted?.call(
                                                        item.type == 'app'
                                                            ? item.packageName
                                                            : '',
                                                      );
                                                    }
                                                  }
                                                },
                                                onDragEnd: (details) {
                                                  // Keep the menu alive on a pure
                                                  // long-press release (no movement).
                                                  final wasDragging = _isDragging;
                                                  setState(
                                                    () => _isDragging = false,
                                                  );
                                                  _dragStartPos = null;
                                                  if (wasDragging) {
                                                    _hideContextMenu();
                                                  }
                                                  widget.onDragEnded?.call();
                                                },
                                                onDraggableCanceled: (_, _) {
                                                  final wasDragging = _isDragging;
                                                  setState(
                                                    () => _isDragging = false,
                                                  );
                                                  _dragStartPos = null;
                                                  if (wasDragging) {
                                                    _hideContextMenu();
                                                  }
                                                  widget.onDragEnded?.call();
                                                },
                                                feedback: Material(
                                                  color: Colors.transparent,
                                                  child: Opacity(
                                                    opacity: 0.75,
                                                    child: _buildItemContent(
                                                      item,
                                                      cellWidth,
                                                      92,
                                                      isFeedback: true,
                                                    ),
                                                  ),
                                                ),
                                                childWhenDragging:
                                                    const SizedBox.shrink(),
                                                child: GestureDetector(
                                                  onTap: () {
                                                    _hideContextMenu();
                                                    final bounds =
                                                        _measureItemIconBounds(
                                                          item.id,
                                                        );
                                                    AppLockService.launchApp(
                                                      context,
                                                      item.packageName,
                                                      sourceBounds: bounds,
                                                    );
                                                  },
                                                  onLongPress: () =>
                                                      _showItemContextMenuAtItem(
                                                        item,
                                                      ),
                                                  child: _buildItemContent(
                                                    item,
                                                    cellWidth,
                                                    92,
                                                  ),
                                                ),
                                              ),
                                        ),
                                      );
                                    }),
                                  ],
                                );
                              },
                            ),
                          ),
                          // Search Widget in Dock (respects live SearchSettings)
                          ValueListenableBuilder<int>(
                            valueListenable: SearchWidget.configRevision,
                            builder: (context, _, _) {
                              if (!SearchWidget.isVisible) {
                                return const SizedBox.shrink();
                              }
                              return Padding(
                                padding: const EdgeInsets.only(top: 14),
                                child: SearchWidget(
                                  key: const ValueKey('dock_search_pill'),
                                  onRemove: () {},
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: 10 + MediaQuery.paddingOf(context).bottom),
                  ],
                ),
              ),
            ),
            ),
          ),

        // In-page Folder Overlay (supports dragging apps directly onto home screen)
        if (_openedFolderItem != null)
          Positioned.fill(child: _buildFolderOverlay()),

        // Launcher3 Anchored Contextual Popup Menu
        if (_contextMenuItem != null && _contextMenuPos != null) ...[
          if (!_isDragging)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _hideContextMenu,
                child: const SizedBox.expand(),
              ),
            ),
          _buildLauncher3ContextMenu(context),
        ],
      ],
    );
  }

  Widget _buildItemContent(
    LauncherItem item,
    double cellWidth,
    double cellHeight, {
    bool isFeedback = false,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    if (item.isAnyWidget) {
      return WidgetDisplay(
        item: item,
        cellWidth: cellWidth,
        cellHeight: cellHeight,
        currentPage: _currentWorkspacePage,
        isFeedback: isFeedback,
        isEditing: false,
        onRemove: () => _removeItem(item),
        onExitEdit: () => setState(() => _editingWidgetId = null),
        onResetSize: () => _resetWidgetSize(item),
      );
    }
    final bool isDock = item.page == -1;
    final double maxByWidth =
        (cellWidth * (isDock ? 0.68 : 0.70)).clamp(58.0, 68.0);
    final double maxByHeight =
        (cellHeight - (isDock ? 24.0 : 28.0)).clamp(54.0, 68.0);
    final double iconSize =
        maxByWidth < maxByHeight ? maxByWidth : maxByHeight;
    final EdgeInsets itemPadding =
        EdgeInsets.symmetric(horizontal: 4, vertical: isDock ? 2 : 4);
    final double labelGap = isDock ? 3.0 : 5.0;
    final double labelFontSize = isDock ? 11.0 : 12.0;

    if (item.type == 'folder') {
      return GestureDetector(
        onTap: () {
          final renderObject = _itemIconKeys[item.id]?.currentContext?.findRenderObject();
          final pos = renderObject is RenderBox
              ? renderObject.localToGlobal(Offset.zero)
              : null;
          _folderPageController?.dispose();
          _folderPageController = PageController(initialPage: 0);
          setState(() {
            _openedFolderItem = item;
            _openedFolderPos = pos;
            _openedFolderPageIndex = 0;
          });
        },
        child: Container(
          padding: itemPadding,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              KeyedSubtree(
                key: isFeedback ? null : _getIconKey(item.id),
                child: IconShapeClipper(
                  shape: _iconShape,
                  size: iconSize,
                  child: Container(
                    width: iconSize,
                    height: iconSize,
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest
                        .withValues(alpha: 0.85),
                    alignment: Alignment.center,
                    child: _buildFolderPreviewGrid(item, iconSize),
                  ),
                ),
              ),
              SizedBox(height: labelGap),
              Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: labelFontSize,
                  shadows: const [
                    Shadow(
                      blurRadius: 4.0,
                      color: Colors.black54,
                      offset: Offset(1.0, 1.0),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    } else {
      Widget buildAppIcon(AppInfo app, int notificationCount) {
        final showNotificationDots =
            widget.prefs.getBool('notification_dots_enabled') ?? false;
        return Container(
          padding: itemPadding,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                children: [
                  SizedBox(
                    key: isFeedback ? null : _getIconKey(item.id),
                    width: iconSize,
                    height: iconSize,
                    child: _buildHomeAppIcon(app, iconSize),
                  ),
                  if (showNotificationDots && notificationCount > 0)
                    Positioned(
                      right: 0,
                      top: 0,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: colorScheme.error,
                          shape: BoxShape.circle,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 16,
                          minHeight: 16,
                        ),
                        child: Text(
                          '$notificationCount',
                          style: TextStyle(
                            color: colorScheme.onError,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: labelGap),
              Text(
                app.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: labelFontSize,
                  shadows: const [
                    Shadow(
                      blurRadius: 4.0,
                      color: Colors.black54,
                      offset: Offset(1.0, 1.0),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }

      final cachedApp = widget.appCache[item.packageName];
      if (cachedApp != null) {
        return buildAppIcon(
          cachedApp,
          widget.notifications[item.packageName] ?? 0,
        );
      }

      return FutureBuilder<AppInfo?>(
        future: _getAppInfo(item.packageName),
        builder: (context, snapshot) {
          if (!snapshot.hasData || snapshot.data == null) {
            return const SizedBox.shrink();
          }
          return buildAppIcon(
            snapshot.data!,
            widget.notifications[item.packageName] ?? 0,
          );
        },
      );
    }
  }

  Widget _buildFolderPreviewGrid(LauncherItem item, double iconSize) {
    final apps = (item.folderApps ?? <String>[]).take(4).toList();
    if (apps.isEmpty) {
      return Icon(
        Icons.folder_rounded,
        color: Theme.of(context).colorScheme.primary,
        size: iconSize * 0.46,
      );
    }
    if (apps.length == 1) {
      return Center(
        child: _buildMiniFolderIcon(apps[0], iconSize * 0.50),
      );
    }
    if (apps.length == 2) {
      return Center(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _buildMiniFolderIcon(apps[0], iconSize * 0.39),
            const SizedBox(width: 4),
            _buildMiniFolderIcon(apps[1], iconSize * 0.39),
          ],
        ),
      );
    }
    final miniSize = iconSize * 0.36;
    if (apps.length == 3) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _buildMiniFolderIcon(apps[0], miniSize),
                const SizedBox(width: 3),
                _buildMiniFolderIcon(apps[1], miniSize),
              ],
            ),
            const SizedBox(height: 3),
            _buildMiniFolderIcon(apps[2], miniSize),
          ],
        ),
      );
    }
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildMiniFolderIcon(apps[0], miniSize),
              const SizedBox(width: 3),
              _buildMiniFolderIcon(apps[1], miniSize),
            ],
          ),
          const SizedBox(height: 3),
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildMiniFolderIcon(apps[2], miniSize),
              const SizedBox(width: 3),
              _buildMiniFolderIcon(apps[3], miniSize),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMiniFolderIcon(String pkg, double size) {
    final cachedIcon = AppDatabaseService.getCachedIcon(pkg);
    if (cachedIcon != null && cachedIcon.isNotEmpty) {
      return _buildMiniIconBytesWidget(cachedIcon, size);
    }
    final cachedApp = widget.appCache[pkg];
    if (cachedApp != null) {
      return _buildHomeAppIcon(cachedApp, size);
    }
    return FutureBuilder<Uint8List?>(
      future: AppDatabaseService.stableIconFuture(pkg),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null && bytes.isNotEmpty) {
          return _buildMiniIconBytesWidget(bytes, size);
        }
        return SizedBox(width: size, height: size);
      },
    );
  }

  Widget _buildMiniIconBytesWidget(Uint8List icon, double size) {
    return IconShapeClipper(
      shape: _iconShape,
      size: size,
      child: Image.memory(
        icon,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * 3).round(),
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
      ),
    );
  }

  Widget _buildFolderOverlay() {
    if (_openedFolderItem == null) return const SizedBox.shrink();

    final folder = _items.firstWhere(
      (i) => i.id == _openedFolderItem!.id,
      orElse: () => _openedFolderItem!,
    );
    final folderApps = folder.folderApps ?? <String>[];

    if (folderApps.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _openedFolderItem != null) {
          setState(() {
            _openedFolderItem = null;
            _openedFolderPos = null;
          });
        }
      });
      return const SizedBox.shrink();
    }

    final screenSize = MediaQuery.of(context).size;
    final cs = Theme.of(context).colorScheme;
    final oem = OemStyleService.instance;
    final style = oem.effectiveStyle;
    final double folderRadius = switch (style) {
      OemStyle.oneUi => 24.0,
      OemStyle.hyperOs => 20.0,
      OemStyle.stock => 28.0,
    };
    final bool useBlur = style != OemStyle.stock;
    final Color folderTitleColor =
        style == OemStyle.oneUi ? Colors.white : cs.onSurface;
    final BoxDecoration folderDecoration = switch (style) {
      OemStyle.oneUi => oem.contextMenuDecoration(context, forceDark: true),
      OemStyle.hyperOs => oem.contextMenuDecoration(context),
      OemStyle.stock => BoxDecoration(
          color: cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(folderRadius),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.38),
              blurRadius: 28,
              offset: const Offset(0, 10),
            ),
          ],
        ),
    };

    const folderWidth = 340.0;
    const folderHeight = 420.0;

    // Anchor near tapped folder icon
    final maxTop = (screenSize.height - folderHeight - 16.0).clamp(
      48.0,
      double.infinity,
    );
    double top;
    if (_openedFolderPos != null) {
      if (_openedFolderPos!.dy > screenSize.height * 0.5) {
        top = (_openedFolderPos!.dy - folderHeight + 48.0).clamp(48.0, maxTop);
      } else {
        top = (_openedFolderPos!.dy - 24.0).clamp(48.0, maxTop);
      }
    } else {
      top = ((screenSize.height - folderHeight) / 2).clamp(48.0, maxTop);
    }

    final maxLeft = (screenSize.width - folderWidth - 16.0).clamp(
      16.0,
      double.infinity,
    );
    final left = ((screenSize.width - folderWidth) / 2).clamp(16.0, maxLeft);

    const appsPerPage = 12; // 4 columns x 3 rows
    final pageCount = ((folderApps.length - 1) ~/ appsPerPage) + 1;
    final currentPage = _openedFolderPageIndex.clamp(0, pageCount - 1);

    return IgnorePointer(
      ignoring: _isDragging,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        opacity: _isDragging ? 0.0 : 1.0,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  if (_isRenamingFolderInline) {
                    _commitInlineFolderRename(folder);
                  }
                  setState(() {
                    _openedFolderItem = null;
                    _openedFolderPos = null;
                    _isRenamingFolderInline = false;
                  });
                },
                child: Container(color: Colors.black.withValues(alpha: 0.55)),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              child: TweenAnimationBuilder<double>(
                duration: const Duration(milliseconds: 380),
                curve: Curves.easeOutCubic,
                tween: Tween(begin: 0.0, end: 1.0),
                builder: (context, anim, child) {
                  return Transform.scale(
                    scale: 0.86 + 0.14 * anim,
                    alignment: _openedFolderPos != null &&
                            _openedFolderPos!.dy > screenSize.height * 0.5
                        ? Alignment.bottomCenter
                        : Alignment.topCenter,
                    child: Opacity(
                      opacity: anim.clamp(0.0, 1.0),
                      child: child,
                    ),
                  );
                },
                child: Material(
                  color: Colors.transparent,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(folderRadius),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(
                        sigmaX: useBlur ? (style == OemStyle.hyperOs ? 24 : 20) : 0,
                        sigmaY: useBlur ? (style == OemStyle.hyperOs ? 24 : 20) : 0,
                      ),
                      child: Container(
                        width: folderWidth,
                        height: folderHeight,
                        decoration: folderDecoration,
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: _isRenamingFolderInline
                                        ? TextField(
                                            controller: _folderRenameController,
                                            focusNode: _folderRenameFocusNode,
                                            autofocus: true,
                                            textInputAction: TextInputAction.done,
                                            style: Theme.of(context)
                                                .textTheme
                                                .titleLarge
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: folderTitleColor,
                                                ),
                                            cursorColor: folderTitleColor,
                                            decoration: InputDecoration(
                                              isDense: true,
                                              hintText: 'Folder name',
                                              hintStyle: TextStyle(
                                                color: folderTitleColor
                                                    .withValues(alpha: 0.5),
                                              ),
                                              contentPadding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 6,
                                                  ),
                                              filled: true,
                                              fillColor: folderTitleColor
                                                  .withValues(alpha: 0.12),
                                              border: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                borderSide: BorderSide.none,
                                              ),
                                              focusedBorder: OutlineInputBorder(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                borderSide: BorderSide(
                                                  color: folderTitleColor
                                                      .withValues(alpha: 0.45),
                                                  width: 1.2,
                                                ),
                                              ),
                                            ),
                                            onSubmitted: (_) =>
                                                _commitInlineFolderRename(
                                                  folder,
                                                ),
                                          )
                                        : GestureDetector(
                                            onTap: () =>
                                                _startInlineFolderRename(
                                                  folder,
                                                ),
                                            child: Text(
                                              folder.label.isNotEmpty
                                                  ? folder.label
                                                  : 'Folder',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleLarge
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w600,
                                                    color: folderTitleColor,
                                                  ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      _isRenamingFolderInline
                                          ? Icons.check_rounded
                                          : Icons.edit_outlined,
                                      size: 20,
                                      color: folderTitleColor,
                                    ),
                                    tooltip: _isRenamingFolderInline
                                        ? 'Save Name'
                                        : 'Rename Folder',
                                    onPressed: () {
                                      if (_isRenamingFolderInline) {
                                        _commitInlineFolderRename(folder);
                                      } else {
                                        _startInlineFolderRename(folder);
                                      }
                                    },
                                  ),
                                  IconButton(
                                    icon: Icon(
                                      Icons.close,
                                      size: 20,
                                      color: folderTitleColor,
                                    ),
                                    tooltip: 'Close',
                                    onPressed: () {
                                      setState(() {
                                        _isRenamingFolderInline = false;
                                        _openedFolderItem = null;
                                        _openedFolderPos = null;
                                      });
                                    },
                                  ),
                                ],
                              ),
                            ),
                          Expanded(
                            child: PageView.builder(
                              itemCount: pageCount,
                              controller: _folderPageController ??=
                                  PageController(initialPage: currentPage),
                              onPageChanged: (idx) {
                                setState(() {
                                  _openedFolderPageIndex = idx;
                                });
                              },
                              itemBuilder: (context, pageIndex) {
                                final pageApps = folderApps
                                    .skip(pageIndex * appsPerPage)
                                    .take(appsPerPage)
                                    .toList();
                                return Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 8,
                                  ),
                                  child: GridView.builder(
                                    physics:
                                        const NeverScrollableScrollPhysics(),
                                    gridDelegate:
                                        const SliverGridDelegateWithFixedCrossAxisCount(
                                      crossAxisCount: 4,
                                      mainAxisSpacing: 10,
                                      crossAxisSpacing: 8,
                                      childAspectRatio: 0.72,
                                    ),
                                    itemCount: pageApps.length,
                                    itemBuilder: (context, idx) {
                                      return _buildFolderAppItem(
                                        folder,
                                        pageApps[idx],
                                      );
                                    },
                                  ),
                                );
                              },
                            ),
                          ),
                          if (pageCount > 1)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: List.generate(pageCount, (idx) {
                                  final isCurrent = idx == currentPage;
                                  return AnimatedContainer(
                                    duration:
                                        const Duration(milliseconds: 200),
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 3,
                                    ),
                                    width: isCurrent ? 14 : 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: isCurrent
                                          ? cs.primary
                                          : cs.outlineVariant
                                              .withValues(alpha: 0.4),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  );
                                }),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFolderAppItem(LauncherItem folder, String pkg) {
    final cachedApp = widget.appCache[pkg];

    Widget contentForApp(AppInfo? app) {
      final appName = app?.name ?? pkg;
      final showNotificationDots =
          widget.prefs.getBool('notification_dots_enabled') ?? false;
      final notificationCount = widget.notifications[pkg] ?? 0;

      final appIconWidget = Stack(
        clipBehavior: Clip.none,
        children: [
          app != null
              ? _buildHomeAppIcon(app, 62)
              : FutureBuilder<AppInfo?>(
                  future: _getAppInfo(pkg),
                  builder: (context, snapshot) {
                    if (snapshot.hasData && snapshot.data != null) {
                      return _buildHomeAppIcon(snapshot.data!, 62);
                    }
                    return IconShapeClipper(
                      shape: _iconShape,
                      size: 62,
                      child: Container(
                        width: 62,
                        height: 62,
                        color: Theme.of(
                          context,
                        ).colorScheme.surfaceContainerHighest,
                        child: const Icon(Icons.android, size: 34),
                      ),
                    );
                  },
                ),
          if (showNotificationDots && notificationCount > 0)
            Positioned(
              right: 0,
              top: 0,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.error,
                  shape: BoxShape.circle,
                ),
                constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
                child: Text(
                  '$notificationCount',
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.onError,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
        ],
      );

      final tileContent = SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            appIconWidget,
            const SizedBox(height: 6),
            Text(
              appName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                    color: OemStyleService.instance.isOneUi
                        ? Colors.white
                        : null,
                  ),
            ),
          ],
        ),
      );

      return LongPressDraggable<Map<String, dynamic>>(
        data: {
          'type': 'app',
          'packageName': pkg,
          'label': appName,
          'source_folder_id': folder.id,
        },
        delay: const Duration(milliseconds: 150),
        onDragStarted: () {
          _hideContextMenu();
          setState(() {
            _isDragging = true;
          });
          widget.onDragStarted?.call(pkg);
        },
        onDragEnd: (_) {
          _hideContextMenu();
          setState(() {
            _isDragging = false;
            _openedFolderItem = null;
          });
          widget.onDragEnded?.call();
        },
        onDraggableCanceled: (_, _) {
          _hideContextMenu();
          setState(() {
            _isDragging = false;
            _openedFolderItem = null;
          });
          widget.onDragEnded?.call();
        },
        feedback: Material(
          color: Colors.transparent,
          child: SizedBox(
            width: 72,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Opacity(opacity: 0.85, child: appIconWidget),
                const SizedBox(height: 6),
                Text(
                  appName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    shadows: [
                      Shadow(
                        blurRadius: 4.0,
                        color: Colors.black87,
                        offset: Offset(1.0, 1.0),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        childWhenDragging: const SizedBox(width: 72, height: 80),
        child: Builder(
          builder: (itemCtx) => GestureDetector(
            onTap: () {
              final renderBox = itemCtx.findRenderObject() as RenderBox?;
              final bounds = (renderBox != null && renderBox.hasSize)
                  ? (renderBox.localToGlobal(Offset.zero) & renderBox.size)
                  : null;
              final folderBounds = _measureItemIconBounds(folder.id);
              setState(() {
                _openedFolderItem = null;
              });
              AppLockService.launchApp(
                context,
                pkg,
                sourceBounds: bounds,
                returnBounds: folderBounds,
              );
            },
            child: tileContent,
          ),
        ),
      );
    }

    if (cachedApp != null) {
      return contentForApp(cachedApp);
    }

    return FutureBuilder<AppInfo?>(
      future: _getAppInfo(pkg),
      builder: (context, snapshot) {
        return contentForApp(snapshot.data);
      },
    );
  }

  void _startInlineFolderRename(LauncherItem folder) {
    _folderRenameController ??= TextEditingController();
    _folderRenameFocusNode ??= FocusNode();
    _folderRenameController!.text = folder.label;
    _folderRenameController!.selection = TextSelection(
      baseOffset: 0,
      extentOffset: folder.label.length,
    );
    setState(() {
      _isRenamingFolderInline = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _folderRenameFocusNode?.requestFocus();
      }
    });
  }

  void _commitInlineFolderRename(LauncherItem folder) {
    final newName = (_folderRenameController?.text ?? '').trim();
    setState(() {
      if (newName.isNotEmpty) {
        folder.label = newName;
      }
      _isRenamingFolderInline = false;
    });
    if (newName.isNotEmpty) {
      _saveItems();
    }
  }

  void _renameFolder(LauncherItem folder) {
    setState(() {
      _openedFolderItem = folder;
      _openedFolderPageIndex = 0;
    });
    _startInlineFolderRename(folder);
  }

  void _hideContextMenu() {
    if (_contextMenuItem != null) {
      setState(() {
        _contextMenuItem = null;
        _contextMenuPos = null;
        _contextMenuSize = null;
      });
    }
  }

  void _showItemContextMenuAtItem(LauncherItem item) {
    HapticFeedback.selectionClick();
    final screenSize = MediaQuery.of(context).size;

    double itemX = 0;
    double itemY = 0;
    double itemW = 80;
    double itemH = 80;

    if (item.page == -1) {
      final dockCellW = screenSize.width / 4;
      itemX = item.x * dockCellW;
      itemY = screenSize.height - 180;
      itemW = dockCellW;
      itemH = 76;
    } else {
      final cellW = screenSize.width / _columns;
      final gridH = screenSize.height - 240;
      final cellH = gridH / _rows;
      itemX = item.x * cellW;
      itemY = 48 + item.y * cellH;
      itemW = item.spanX * cellW;
      itemH = item.spanY * cellH;
    }

    setState(() {
      _contextMenuItem = item;
      _contextMenuPos = Offset(itemX, itemY);
      _contextMenuSize = Size(itemW, itemH);
    });
    if (item.type == 'app' && item.packageName.isNotEmpty) {
      unawaited(
        LauncherService.getAppShortcuts(item.packageName).then((_) {
          if (mounted && _contextMenuItem?.id == item.id) {
            setState(() {});
          }
        }),
      );
    }
  }

  Widget _buildLauncher3ContextMenu(BuildContext context) {
    final item = _contextMenuItem!;
    final pos = _contextMenuPos!;
    final itemSize = _contextMenuSize ?? const Size(80, 80);
    final screenSize = MediaQuery.of(context).size;
    final cs = Theme.of(context).colorScheme;
    final oem = OemStyleService.instance;
    final style = oem.effectiveStyle;
    final double menuRadius = oem.menuBorderRadius;
    final bool isOneUi = style == OemStyle.oneUi;
    final bool isHyperOs = style == OemStyle.hyperOs;
    final Color primaryTextColor = isOneUi ? Colors.white : cs.onSurface;
    final Color secondaryTextColor =
        isOneUi ? Colors.white70 : cs.onSurfaceVariant;
    final Color destructiveColor =
        isOneUi ? const Color(0xFFFF8A80) : cs.error;
    final Color dividerClr = isOneUi
        ? Colors.white.withValues(alpha: 0.14)
        : (isHyperOs
            ? oem.dividerColor(context)
            : cs.outlineVariant.withValues(alpha: 0.45));

    final shortcuts = item.type == 'app'
        ? (LauncherService.getCachedAppShortcuts(item.packageName) ?? const [])
        : const <Map<String, dynamic>>[];
    final double popupWidth = item.type == 'app' ? 254.0 : 204.0;
    final double estimatedHeight = item.type == 'app'
        ? (128.0 + shortcuts.length * 46.0)
        : 220.0;
    final left = (pos.dx + (itemSize.width - popupWidth) / 2).clamp(
      16.0,
      screenSize.width - popupWidth - 16.0,
    );
    final showAbove = pos.dy > screenSize.height * 0.45;
    final top = (showAbove
            ? pos.dy - estimatedHeight - 12.0
            : pos.dy + itemSize.height + 12.0)
        .clamp(48.0, screenSize.height - estimatedHeight - 20.0);

    Widget buildFooterAction({
      required IconData icon,
      required String label,
      required Color color,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: color),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: color,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (item.type == 'app') {
      final menuBody = Container(
        width: popupWidth,
        decoration: oem.contextMenuDecoration(context, forceDark: isOneUi),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(40, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      item.label,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: primaryTextColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.info_outline_rounded,
                      size: 20,
                      color: primaryTextColor.withValues(alpha: 0.9),
                    ),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 32,
                      minHeight: 32,
                    ),
                    tooltip: 'App info',
                    onPressed: () {
                      _hideContextMenu();
                      LauncherService.openAppInfo(item.packageName);
                    },
                  ),
                ],
              ),
            ),
            if (shortcuts.isNotEmpty) ...[
              for (final sc in shortcuts)
                InkWell(
                  onTap: () {
                    final scId = sc['id'] as String? ?? '';
                    _hideContextMenu();
                    LauncherService.launchAppShortcut(item.packageName, scId);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.92),
                            shape: BoxShape.circle,
                          ),
                          clipBehavior: Clip.antiAlias,
                          alignment: Alignment.center,
                          child: sc['icon'] is Uint8List
                              ? Image.memory(
                                  sc['icon'] as Uint8List,
                                  width: 24,
                                  height: 24,
                                  fit: BoxFit.contain,
                                )
                              : const Icon(
                                  Icons.bolt_rounded,
                                  size: 18,
                                  color: Colors.black87,
                                ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            sc['shortLabel'] as String? ?? '',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w400,
                              color: primaryTextColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 4),
            ],
            Divider(height: 1, thickness: 0.8, color: dividerClr),
            Container(
              color: Colors.black.withValues(alpha: 0.18),
              child: Row(
                children: [
                  buildFooterAction(
                    icon: Icons.check_circle_outline_rounded,
                    label: 'Select',
                    color: primaryTextColor,
                    onTap: () {
                      _hideContextMenu();
                      setState(() => _isWorkspaceOverviewMode = true);
                    },
                  ),
                  buildFooterAction(
                    icon: Icons.delete_outline_rounded,
                    label: 'Remove',
                    color: primaryTextColor,
                    onTap: () {
                      _hideContextMenu();
                      _removeItem(item);
                    },
                  ),
                  buildFooterAction(
                    icon: Icons.remove_circle_outline_rounded,
                    label: 'Uninstall',
                    color: primaryTextColor,
                    onTap: () {
                      _hideContextMenu();
                      LauncherService.uninstallApp(item.packageName);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      );

      return Positioned(
        left: left,
        top: top,
        child: IgnorePointer(
          ignoring: _isDragging,
          child: TweenAnimationBuilder<double>(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            tween: Tween(begin: 0.0, end: 1.0),
            builder: (context, anim, child) {
              return Transform.scale(
                scale: 0.86 + 0.14 * anim,
                alignment:
                    showAbove ? Alignment.bottomCenter : Alignment.topCenter,
                child: Opacity(
                  opacity: anim.clamp(0.0, 1.0),
                  child: child,
                ),
              );
            },
            child: Material(
              color: Colors.transparent,
              elevation: style == OemStyle.stock ? 12 : 0,
              shadowColor: Colors.black54,
              borderRadius: BorderRadius.circular(menuRadius),
              clipBehavior: Clip.antiAlias,
              child: style == OemStyle.stock
                  ? menuBody
                  : BackdropFilter(
                      filter: ImageFilter.blur(
                        sigmaX: isHyperOs ? 24 : 20,
                        sigmaY: isHyperOs ? 24 : 20,
                      ),
                      child: menuBody,
                    ),
            ),
          ),
        ),
      );
    }

    final actions = <Widget>[
      if (item.isAnyWidget) ...[
        _buildPopupTile(
          icon: Icons.close_rounded,
          label: 'Remove',
          color: destructiveColor,
          onTap: () {
            _hideContextMenu();
            _removeItem(item);
          },
        ),
      ] else if (item.type == 'folder') ...[
        _buildPopupTile(
          icon: Icons.edit_outlined,
          label: 'Rename folder',
          color: primaryTextColor,
          onTap: () {
            _hideContextMenu();
            _renameFolder(item);
          },
        ),
        _buildPopupTile(
          icon: Icons.close_rounded,
          label: 'Remove folder',
          color: destructiveColor,
          onTap: () {
            _hideContextMenu();
            _removeItem(item);
          },
        ),
      ] else if (item.type == 'home_menu') ...[
        _buildPopupTile(
          icon: Icons.wallpaper_rounded,
          label: 'Wallpaper',
          color: primaryTextColor,
          onTap: () async {
            _hideContextMenu();
            await Navigator.of(context).pushNamed('/wallpaper');
            if (mounted) widget.onSettingsChanged();
          },
        ),
        _buildPopupTile(
          icon: Icons.widgets_rounded,
          label: 'Widgets',
          color: primaryTextColor,
          onTap: () {
            _hideContextMenu();
            _openWidgetsSheet();
          },
        ),
        if (_supportsSplitScreen)
          _buildPopupTile(
            icon: Icons.splitscreen_rounded,
            label: 'Split Screen',
            color: primaryTextColor,
            onTap: () {
              _hideContextMenu();
              _openSplitScreenPicker();
            },
          ),
        _buildPopupTile(
          icon: Icons.settings_rounded,
          label: 'Home Settings',
          color: primaryTextColor,
          onTap: () async {
            _hideContextMenu();
            await LauncherService.openHomeSettingsActivity();
          },
        ),
      ],
    ];

    final menuBody = Container(
      width: popupWidth,
      decoration: oem.contextMenuDecoration(context, forceDark: isOneUi),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (int i = 0; i < actions.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                color: dividerClr,
              ),
            actions[i],
          ],
        ],
      ),
    );

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        ignoring: _isDragging,
        child: TweenAnimationBuilder<double>(
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          tween: Tween(begin: 0.0, end: 1.0),
          builder: (context, anim, child) {
            return Transform.scale(
              scale: 0.84 + 0.16 * anim,
              alignment:
                  showAbove ? Alignment.bottomCenter : Alignment.topCenter,
              child: Opacity(
                opacity: anim.clamp(0.0, 1.0),
                child: child,
              ),
            );
          },
          child: Material(
            color: Colors.transparent,
            elevation: style == OemStyle.stock ? 12 : 0,
            shadowColor: Colors.black54,
            borderRadius: BorderRadius.circular(menuRadius),
            clipBehavior: Clip.antiAlias,
            child: style == OemStyle.stock
                ? menuBody
                : BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: isHyperOs ? 24 : 18,
                      sigmaY: isHyperOs ? 24 : 18,
                    ),
                    child: menuBody,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildPopupTile({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlacedWidgetSlot(
    LauncherItem item,
    double cellWidth,
    double cellHeight,
  ) {
    final isEditing = _editingWidgetId == item.id;

    final draggableCore = LongPressDraggable<Map<String, dynamic>>(
      data: item.toJson(),
      delay: const Duration(milliseconds: 240),
      onDragStarted: () {
        _dragStartPos = null;
        _showItemContextMenuAtItem(item);
        HapticFeedback.mediumImpact();
        if (item.appWidgetId != null) {
          unawaited(
            WidgetHostController.instance.captureWidgetSnapshot(
              item.appWidgetId!,
            ),
          );
        }
      },
      onDragUpdate: (details) {
        _dragStartPos ??= details.globalPosition;
        if ((details.globalPosition - _dragStartPos!).distance > 12) {
          if (_contextMenuItem != null) {
            _hideContextMenu();
          }
          if (!_isDragging) {
            setState(() {
              _isDragging = true;
              _editingWidgetId = null;
            });
            widget.onDragStarted?.call('');
          }
        }
      },
      onDragEnd: (details) {
        final wasDragging = _isDragging;
        setState(() => _isDragging = false);
        _dragStartPos = null;
        if (wasDragging) {
          _hideContextMenu();
        }
        widget.onDragEnded?.call();
      },
      onDraggableCanceled: (_, _) {
        setState(() => _isDragging = false);
        _dragStartPos = null;
        widget.onDragEnded?.call();
      },
      feedback: Material(
        color: Colors.transparent,
        child: Container(
          width: item.spanX * cellWidth,
          height: item.spanY * cellHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.28),
                blurRadius: 18,
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: _buildItemContent(
            item,
            cellWidth,
            cellHeight,
            isFeedback: true,
          ),
        ),
      ),
      childWhenDragging: const SizedBox.shrink(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isEditing ? () => setState(() => _editingWidgetId = null) : null,
        onLongPress: isEditing ? null : () => _showItemContextMenuAtItem(item),
        child: KeyedSubtree(
          key: _getIconKey(item.id),
          child: WidgetDisplay(
          item: item,
          cellWidth: cellWidth,
          cellHeight: cellHeight,
          currentPage: _currentWorkspacePage,
          suppressInnerPointers: isEditing,
          onRemove: () => _removeItem(item),
          onExitEdit: () => setState(() => _editingWidgetId = null),
          onResetSize: () => _resetWidgetSize(item),
          onConfigure: () => _configureWidget(item),
          ),
        ),
      ),
    );

    if (!isEditing) {
      return draggableCore;
    }

    return Launcher3ResizeFrame(
      item: item,
      cellWidth: cellWidth,
      cellHeight: cellHeight,
      capabilities: _editingWidgetCapabilities,
      onRemove: () => _removeItem(item),
      onExitEdit: () => setState(() => _editingWidgetId = null),
      onResetSize: () => _resetWidgetSize(item),
      onResizeStep: (edge, stepDelta) =>
          _handleWidgetResizeStep(item, edge, stepDelta),
      onResizeCommit: _saveItems,
      onConfigure: () => _configureWidget(item),
      child: draggableCore,
    );
  }

  void _beginWidgetEdit(LauncherItem item) {
    if (!item.isAnyWidget) return;
    HapticFeedback.selectionClick();

    // Synchronously compute initial capabilities so that for search widget,
    // only horizontal handles & the pen button show immediately with zero flicker.
    final WidgetCapabilities initialCaps;
    if (item.type == 'search_widget') {
      initialCaps = WidgetCapabilities(
        configurable: true,
        resizeHorizontal: true,
        resizeVertical: false,
        defaultSpanX: _columns.clamp(1, 4),
        defaultSpanY: 1,
      );
    } else if (item.type == 'time_weather_widget') {
      initialCaps = WidgetCapabilities(
        configurable: true,
        resizeHorizontal: true,
        resizeVertical: true,
        defaultSpanX: 2.clamp(1, _columns),
        defaultSpanY: 2,
      );
    } else {
      initialCaps = const WidgetCapabilities();
    }

    setState(() {
      _editingWidgetId = item.id;
      _editingWidgetCapabilities = initialCaps;
    });
    WidgetHostController.instance.getCapabilities(item, columns: _columns).then(
      (capabilities) {
        if (!mounted || _editingWidgetId != item.id) return;
        setState(() {
          _editingWidgetCapabilities = capabilities;
        });
      },
    );
  }

  void _configureWidget(LauncherItem item) {
    HapticFeedback.lightImpact();
    setState(() => _editingWidgetId = null);
    if (item.type == 'search_widget') {
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const SearchSettingsScreen()),
      );
    } else if (item.type == 'time_weather_widget') {
      unawaited(LauncherService.openWeatherActivity());
    } else if (item.type == 'widget' && item.appWidgetId != null) {
      unawaited(LauncherService.configureWidget(item.appWidgetId!));
    }
  }

  bool handleBackPress() {
    if (_editingWidgetId != null) {
      setState(() => _editingWidgetId = null);
      return true;
    }
    if (_isWorkspaceOverviewMode) {
      setState(() => _isWorkspaceOverviewMode = false);
      return true;
    }
    if (_contextMenuItem != null) {
      _hideContextMenu();
      return true;
    }
    return false;
  }

  bool _handleWidgetResizeStep(
    LauncherItem item,
    WidgetResizeEdge edge,
    int stepDelta,
  ) {
    int newX = item.x;
    int newY = item.y;
    int newSpanX = item.spanX;
    int newSpanY = item.spanY;

    switch (edge) {
      case WidgetResizeEdge.right:
        newSpanX += stepDelta;
      case WidgetResizeEdge.left:
        newX += stepDelta;
        newSpanX -= stepDelta;
      case WidgetResizeEdge.bottom:
        newSpanY += stepDelta;
      case WidgetResizeEdge.top:
        newY += stepDelta;
        newSpanY -= stepDelta;
    }

    final applied = WidgetGridSolver.tryApplyWidgetRect(
      items: _items,
      target: item,
      page: item.page,
      newX: newX,
      newY: newY,
      newSpanX: newSpanX,
      newSpanY: newSpanY,
      columns: _columns,
      rows: _rows,
    );

    if (applied && mounted) {
      setState(() {});
    }
    return applied;
  }

  void _resetWidgetSize(LauncherItem item) {
    final targetSpanX = _editingWidgetCapabilities.defaultSpanX.clamp(
      1,
      _columns,
    );
    final targetSpanY = _editingWidgetCapabilities.defaultSpanY.clamp(1, _rows);
    final targetX = item.x.clamp(0, _columns - targetSpanX);
    final targetY = item.y.clamp(0, _rows - targetSpanY);

    final applied = WidgetGridSolver.tryApplyWidgetRect(
      items: _items,
      target: item,
      page: item.page,
      newX: targetX,
      newY: targetY,
      newSpanX: targetSpanX,
      newSpanY: targetSpanY,
      columns: _columns,
      rows: _rows,
    );
    if (applied) {
      HapticFeedback.lightImpact();
      setState(() {});
      _saveItems();
    }
  }
}

class _HomeAndroidScrollBehavior extends ScrollBehavior {
  const _HomeAndroidScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return StretchingOverscrollIndicator(
      axisDirection: details.direction,
      child: child,
    );
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}

class _WorkspaceGridPage extends StatefulWidget {
  final Widget child;
  const _WorkspaceGridPage({super.key, required this.child});

  @override
  State<_WorkspaceGridPage> createState() => _WorkspaceGridPageState();
}

class _WorkspaceGridPageState extends State<_WorkspaceGridPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _SplitScreenPickerSheet extends StatefulWidget {
  final List<AppInfo> apps;
  final String iconShape;
  final Future<void> Function() onFetchApps;

  const _SplitScreenPickerSheet({
    required this.apps,
    required this.iconShape,
    required this.onFetchApps,
  });

  @override
  State<_SplitScreenPickerSheet> createState() =>
      _SplitScreenPickerSheetState();
}

class _SplitScreenPickerSheetState extends State<_SplitScreenPickerSheet> {
  late List<AppInfo> _apps;
  late List<AppInfo> _filteredApps;
  final TextEditingController _searchController = TextEditingController();
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _apps = List.from(widget.apps);
    _filteredApps = List.from(_apps);
    _searchController.addListener(_onSearchChanged);

    if (_apps.isEmpty) {
      _isLoading = true;
      InstalledApps.getInstalledApps(
            excludeSystemApps: false,
            excludeNonLaunchableApps: true,
            withIcon: false,
          )
          .then((apps) {
            if (!mounted) return;
            apps.sort(
              (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
            );
            setState(() {
              _apps = apps;
              _filteredApps = List.from(_apps);
              _isLoading = false;
            });
          })
          .catchError((_) {
            if (!mounted) return;
            setState(() => _isLoading = false);
          });
    }
  }

  @override
  void didUpdateWidget(covariant _SplitScreenPickerSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.apps.length != oldWidget.apps.length) {
      setState(() {
        _apps = List.from(widget.apps);
        _filter();
      });
    }
  }

  void _onSearchChanged() {
    _filter();
  }

  void _filter() {
    final query = _searchController.text.trim().toLowerCase();
    setState(() {
      if (query.isEmpty) {
        _filteredApps = List.from(_apps);
      } else {
        _filteredApps = _apps
            .where((a) => a.name.toLowerCase().contains(query))
            .toList();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaceColor = theme.colorScheme.surface;

    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      maxChildSize: 0.95,
      minChildSize: 0.35,
      expand: false,
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: surfaceColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 12),
              // Drag handle
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.4,
                    ),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Select App for Split Screen',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (_filteredApps.isNotEmpty)
                      Text(
                        '${_filteredApps.length} apps',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              // Search input
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: 'Search apps...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () => _searchController.clear(),
                          )
                        : null,
                    filled: true,
                    fillColor: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.5),
                    contentPadding: const EdgeInsets.symmetric(
                      vertical: 0,
                      horizontal: 16,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              Expanded(
                child: _isLoading && _filteredApps.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : _filteredApps.isEmpty
                    ? Center(
                        child: Text(
                          'No apps found',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.builder(
                        controller: scrollController,
                        itemCount: _filteredApps.length,
                        // Strict memory constraint: only decode visible tiles (< 2MB RAM)
                        itemBuilder: (context, index) {
                          final app = _filteredApps[index];
                          return _SplitScreenTile(
                            app: app,
                            iconShape: widget.iconShape,
                            onTap: () async {
                              final launch = AppLockService.launchApp(
                                context,
                                app.packageName,
                                splitScreen: true,
                              );
                              Navigator.pop(context);
                              await launch;
                            },
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SplitScreenTile extends StatelessWidget {
  final AppInfo app;
  final String iconShape;
  final VoidCallback onTap;

  const _SplitScreenTile({
    required this.app,
    required this.iconShape,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cachedIcon = AppDatabaseService.getCachedIcon(app.packageName);

    Widget buildIconWidget(Uint8List? bytes) {
      return IconShapeClipper(
        shape: iconShape,
        size: 42,
        child: bytes != null && bytes.isNotEmpty
            ? Image.memory(
                bytes,
                width: 42,
                height: 42,
                fit: BoxFit.cover,
                cacheWidth: 100, // Strict RAM control: decode max 100px width
                cacheHeight: 100,
              )
            : const Icon(Icons.android, size: 42),
      );
    }

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
      leading: cachedIcon != null
          ? buildIconWidget(cachedIcon)
          : FutureBuilder<Uint8List?>(
              future: AppDatabaseService.loadIcon(app.packageName),
              builder: (context, snapshot) {
                return buildIconWidget(snapshot.data ?? app.icon);
              },
            ),
      title: Text(
        app.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      onTap: onTap,
    );
  }
}
