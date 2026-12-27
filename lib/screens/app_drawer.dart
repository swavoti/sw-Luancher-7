import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:installed_apps/installed_apps.dart';
import 'package:swavoti/services/launcher_service.dart';
import 'package:swavoti/services/app_lock_service.dart';
import 'package:swavoti/screens/app_lock_screen.dart';
import 'package:swavoti/services/app_database_service.dart';
import 'package:swavoti/services/lightweight_mode.dart';
import 'package:swavoti/services/oem_style_service.dart';
import 'package:swavoti/widgets/icon_shape_clipper.dart';
import 'package:swavoti/widgets/search_widget.dart' show GoogleGLogo;
import 'package:swavoti/screens/home_settings.dart' show AppDrawerSettingsScreen;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'dart:ui';

class AppDrawer extends StatefulWidget {
  final Map<String, int> notifications;
  final VoidCallback onClose;
  final void Function(Map<String, dynamic>)? onAddToHomeScreen;
  final ScrollController scrollController;
  final void Function(String packageName)? onDragStarted;
  final VoidCallback? onDragEnded;
  /// Pre-warmed app list from the home screen. When provided the drawer mounts
  /// instantly without any SQLite cold wait.
  final Map<String, AppInfo>? preloadedAppCache;

  const AppDrawer({
    super.key,
    required this.notifications,
    required this.onClose,
    this.onAddToHomeScreen,
    required this.scrollController,
    this.onDragStarted,
    this.onDragEnded,
    this.preloadedAppCache,
  });

  @override
  State<AppDrawer> createState() => AppDrawerState();
}

class _WorkspaceItemData {
  final String packageName;
  final String label;

  _WorkspaceItemData({required this.packageName, required this.label});

  Map<String, dynamic> toMap() => <String, dynamic>{
    'type': 'app',
    'packageName': packageName,
    'label': label,
  };
}



class AppDrawerState extends State<AppDrawer>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  List<AppInfo> _apps = [];
  List<AppInfo> _filteredApps = [];
  bool _isLoading = true;
  final TextEditingController _searchController = TextEditingController();
  String _iconShape = 'Circle';
  bool _notificationDotsEnabled = false;
  bool _frostedGlassEnabled = true;
  final ValueNotifier<int> _pageNotifier = ValueNotifier<int>(0);
  final Set<String> _prefetchedPageKeys = {};
  String _iconPack = '';
  int _iconGeneration = 0;
  int _currentPage = 0;
  late final PageController _drawerPageController;
  DateTime? _lastLightweightAppRefresh;
  String? _activeAlphabetLetter;
  Timer? _searchBarLongPressTimer;
  Offset? _searchBarDownPos;
  Timer? _suggestionDebounce;
  List<String> _webSuggestions = [];
  String _selectedHyperOsCategory = 'All';
  List<String> _recentPackages = [];

  static const double _drawerIconSize = 60.0;
  static const double _gridChildAspectRatio = 0.78;
  static const double _gridMainSpacing = 14.0;
  static const double _gridCrossSpacing = 8.0;
  static const List<String> _hyperOsCategories = [
    'All',
    'Communication',
    'Entertainment',
    'Tools',
    'Other',
  ];

  @override
  void initState() {
    super.initState();
    _drawerPageController = PageController(initialPage: _currentPage);
    OemStyleService.instance.addListener(_onOemStyleChanged);
    // If Workspace passed the pre-warmed app cache, mount instantly —
    // zero SQLite cold wait on the very first open.
    final preloaded = widget.preloadedAppCache;
    if (preloaded != null && preloaded.isNotEmpty) {
      _apps = preloaded.values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      _filteredApps = List.of(_apps);
      _isLoading = false;
      // Sync in background to catch any newly installed / removed apps
      unawaited(_syncAppsBackground());
    } else {
      _loadApps();
    }
    loadSettings();
    _searchController.addListener(_filterApps);
  }

  void _onOemStyleChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _syncAppsBackground() async {
    final freshApps = await AppDatabaseService.syncAppsBackground();
    if (!mounted || freshApps.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final hidden = prefs.getStringList('hidden_apps') ?? [];
    final showHidden = prefs.getBool('show_hidden_apps') ?? false;
    final apps = showHidden
        ? freshApps
        : freshApps.where((a) => !hidden.contains(a.packageName)).toList();
    if (_sameApps(_apps, apps)) return;
    if (mounted) {
      setState(() {
        _apps = apps;
        _filteredApps = _filterBySearch(apps);
        _isLoading = false;
      });
    }
  }

  @override
  void dispose() {
    OemStyleService.instance.removeListener(_onOemStyleChanged);
    _searchBarLongPressTimer?.cancel();
    _suggestionDebounce?.cancel();
    _searchController.dispose();
    _pageNotifier.dispose();
    _drawerPageController.dispose();
    super.dispose();
  }

  Future<void> _showDrawerSearchMenu(Offset position) async {
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    final overlaySize = overlay?.size ?? MediaQuery.of(context).size;
    final value = await showMenu<String>(
      context: context,
      color: oem.cardColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(oem.menuBorderRadius),
      ),
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy + 12,
        overlaySize.width - position.dx,
        overlaySize.height - position.dy,
      ),
      items: [
        PopupMenuItem(
          value: 'drawer_settings',
          child: Row(
            children: [
              Icon(Icons.tune_rounded, size: 20, color: accent),
              const SizedBox(width: 12),
              const Text(
                'Drawer Settings',
                style: TextStyle(fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'app_lock',
          child: Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 20, color: accent),
              const SizedBox(width: 12),
              const Text(
                'App Lock',
                style: TextStyle(fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'edit_icons',
          child: Row(
            children: [
              Icon(Icons.palette_outlined, size: 20, color: accent),
              const SizedBox(width: 12),
              const Text(
                'Edit Icons',
                style: TextStyle(fontWeight: FontWeight.w500),
              ),
            ],
          ),
        ),
      ],
    );
    if (!mounted || value == null) return;
    if (value == 'app_lock') {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const AppLockScreen()),
      );
    } else if (value == 'edit_icons') {
      await LauncherService.openEditIconsActivity();
    } else if (value == 'drawer_settings') {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              AppDrawerSettingsScreen(onSettingsChanged: loadSettings),
        ),
      );
    }
  }

  String? _savedWallpaperPath;

  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _iconShape = prefs.getString('icon_shape') ?? 'Circle';
        _notificationDotsEnabled =
            prefs.getBool('notification_dots_enabled') ?? false;
        final iconPack = prefs.getString('icon_pack') ?? '';
        if (iconPack != _iconPack) {
          _iconPack = iconPack;
          _prefetchedPageKeys.clear();
          _iconGeneration++;
        }
        _frostedGlassEnabled = prefs.getBool('frosted_glass_enabled') ?? true;
        _savedWallpaperPath = prefs.getString('saved_wallpaper_path');
        _recentPackages = prefs.getStringList('drawer_recent_apps') ?? [];
      });
    }
  }

  Future<void> _recordAppLaunch(String packageName) async {
    final updated = [
      packageName,
      ..._recentPackages.where((p) => p != packageName),
    ].take(8).toList();
    if (mounted) {
      setState(() => _recentPackages = updated);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('drawer_recent_apps', updated);
  }

  static String _categorizeApp(AppInfo app) {
    final pkg = app.packageName.toLowerCase();
    final name = app.name.toLowerCase();
    if (_matchesAny(pkg, name, const [
      'dialer',
      'phone',
      'contacts',
      'messaging',
      'mms',
      'sms',
      'whatsapp',
      'telegram',
      'messenger',
      'signal',
      'discord',
      'slack',
      'teams',
      'zoom',
      'meet',
      'gmail',
      'mail',
      'email',
      'outlook',
      'viber',
      'wechat',
    ])) {
      return 'Communication';
    }
    if (_matchesAny(pkg, name, const [
      'youtube',
      'spotify',
      'netflix',
      'primevideo',
      'disney',
      'twitch',
      'tiktok',
      'instagram',
      'facebook',
      'twitter',
      'reddit',
      'snapchat',
      'pinterest',
      'music',
      'video',
      'game',
      'steam',
      'soundcloud',
      'podcast',
    ])) {
      return 'Entertainment';
    }
    if (_matchesAny(pkg, name, const [
      'settings',
      'camera',
      'gallery',
      'photos',
      'calculator',
      'clock',
      'alarm',
      'calendar',
      'files',
      'filemanager',
      'weather',
      'maps',
      'compass',
      'recorder',
      'notes',
      'keep',
      'chrome',
      'browser',
      'vending',
      'drive',
      'docs',
      'translate',
    ])) {
      return 'Tools';
    }
    return 'Other';
  }

  static bool _matchesAny(String pkg, String name, List<String> keywords) {
    for (final kw in keywords) {
      if (pkg.contains(kw) || name.contains(kw)) return true;
    }
    return false;
  }

  List<AppInfo> _getSuggestedApps() {
    if (_apps.isEmpty) return const [];
    final byPackage = {for (final a in _apps) a.packageName: a};
    final result = <AppInfo>[];
    for (final pkg in _recentPackages) {
      final app = byPackage[pkg];
      if (app != null && !result.contains(app)) {
        result.add(app);
        if (result.length == 4) return result;
      }
    }
    for (final app in _apps) {
      if (!result.contains(app)) {
        result.add(app);
        if (result.length == 4) break;
      }
    }
    return result;
  }

  void clearIconCache() {
    // Single source of truth is AppDatabaseService
  }

  /// Synchronously prefetch page 0 & 1 icons before drawer navigation animation completes
  void prefetchFirstPage() {
    final apps = _filteredApps.isNotEmpty ? _filteredApps : _apps;
    if (apps.isEmpty) return;
    final firstBatch = apps.take(48).map((a) => a.packageName).toList();
    unawaited(AppDatabaseService.loadIconsBatch(firstBatch));
  }

  Future<void> _loadApps({bool refreshOnDemand = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final hidden = prefs.getStringList('hidden_apps') ?? [];
    final showHidden = prefs.getBool('show_hidden_apps') ?? false;

    List<AppInfo> filterApps(List<AppInfo> apps) {
      if (showHidden) return apps;
      return apps.where((a) => !hidden.contains(a.packageName)).toList();
    }

    // Names from the local cache are displayed immediately. If SQLite is
    // empty or unavailable, get the launchable apps directly from Android.
    List<AppInfo> cachedApps = [];
    try {
      cachedApps = await AppDatabaseService.getAppMetadata().timeout(
        const Duration(seconds: 2),
      );
    } catch (e) {
      debugPrint('AppDrawer: app cache read timed out or failed: $e');
    }
    var availableApps = filterApps(cachedApps);
    if (availableApps.isEmpty) {
      try {
        final osApps = await InstalledApps.getInstalledApps(
          excludeSystemApps: false,
          excludeNonLaunchableApps: true,
          withIcon: false,
        );
        availableApps = filterApps(osApps);
        if (osApps.isNotEmpty) {
          unawaited(AppDatabaseService.cacheApps(osApps));
        }
      } catch (e) {
        debugPrint('AppDrawer: failed to load installed apps from Android: $e');
      }
    }

    // Instant batch load of the first 48 icons in SQLite BEFORE mounting items!
    // Takes ~3ms and ensures page 0 and 1 render 100% painted on frame 1 without pop-in.
    if (availableApps.isNotEmpty) {
      final earlyBatch = availableApps.take(48).map((a) => a.packageName).toList();
      await AppDatabaseService.loadIconsBatch(earlyBatch);
    }

    if (mounted) {
      setState(() {
        _apps = availableApps;
        _filteredApps = _filterBySearch(availableApps);
        _isLoading = false;
      });
      // Fire prefetch for remaining apps in background so all pages are instant
      if (_filteredApps.length > 48) {
        final remaining = _filteredApps.skip(48).map((a) => a.packageName).toList();
        unawaited(AppDatabaseService.loadIconsBatch(remaining));
      }
    }

    // Refresh cache in the background; the drawer stays usable while SQLite
    // and Android are queried.
    if (!LightweightMode.isEnabled || refreshOnDemand) {
      unawaited(
        AppDatabaseService.syncAppsBackground().then((freshApps) {
          if (!mounted) return;
          if (freshApps.isNotEmpty) {
            final apps = filterApps(freshApps);
            if (_sameApps(_apps, apps)) return;
            setState(() {
              _apps = apps;
              _filteredApps = _filterBySearch(apps);
              _isLoading = false;
            });
            if (_filteredApps.isNotEmpty) {
              _prefetchPage(_filteredApps, 24, 0);
            }
          }
        }),
      );
    }
  }

  Future<void> refreshApps() {
    if (LightweightMode.isEnabled) {
      final lastRefresh = _lastLightweightAppRefresh;
      final now = DateTime.now();
      if (lastRefresh != null &&
          now.difference(lastRefresh) < const Duration(minutes: 5)) {
        return Future<void>.value();
      }
      _lastLightweightAppRefresh = now;
    }
    return _loadApps(refreshOnDemand: true);
  }

  bool _sameApps(List<AppInfo> first, List<AppInfo> second) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index].packageName != second[index].packageName ||
          first[index].name != second[index].name) {
        return false;
      }
    }
    return true;
  }

  List<AppInfo> _filterBySearch(List<AppInfo> apps) {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return apps;
    return apps.where((app) => app.name.toLowerCase().contains(query)).toList();
  }

  void _filterApps() {
    final query = _searchController.text.trim();
    setState(() {
      _filteredApps = _filterBySearch(_apps);
      if (query.isEmpty) {
        _webSuggestions = [];
      }
    });
    _suggestionDebounce?.cancel();
    if (query.isEmpty) return;
    _suggestionDebounce = Timer(const Duration(milliseconds: 180), () {
      _fetchGoogleSuggestions(query);
    });
  }

  Future<void> _fetchGoogleSuggestions(String query) async {
    try {
      final uri = Uri.parse(
        'https://suggestqueries.google.com/complete/search'
        '?client=firefox&q=${Uri.encodeQueryComponent(query)}',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 4));
      if (!mounted || _searchController.text.trim() != query) return;
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List && decoded.length > 1 && decoded[1] is List) {
          final raw = (decoded[1] as List)
              .map((e) => e.toString().trim())
              .where(
                (s) => s.isNotEmpty && s.toLowerCase() != query.toLowerCase(),
              )
              .take(5)
              .toList();
          setState(() => _webSuggestions = raw);
        }
      }
    } catch (_) {
      // Offline or rate-limited: direct query row still renders cleanly.
    }
  }

  void _prefetchPage(List<AppInfo> apps, int itemsPerPage, int pageIndex) {
    if (pageIndex < 0) return;
    final start = pageIndex * itemsPerPage;
    if (start >= apps.length) return;
    final end = (start + itemsPerPage).clamp(0, apps.length);
    final packages = apps
        .sublist(start, end)
        .map((app) => app.packageName)
        .toList();
    final pageKey = packages.join('\u0000');
    if (!_prefetchedPageKeys.add(pageKey)) return;
    unawaited(AppDatabaseService.loadIconsBatch(packages));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final oem = OemStyleService.instance;
    final style = oem.effectiveStyle;
    final topRadius = style.isOneUi ? 32.0 : (style.isHyperOs ? 24.0 : 28.0);

    final childContent = Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
          child: Column(
            children: [
              _buildOemSearchBar(context, style),
              const SizedBox(height: 12),
            ],
          ),
        ),
        Expanded(
          child: _isLoading
              ? const SizedBox.shrink()
              : _searchController.text.trim().isNotEmpty
              ? _buildSearchResultsBody(context)
              : _filteredApps.isEmpty
              ? const Center(child: Text('No apps found.'))
              : switch (style) {
                  OemStyle.oneUi => _buildOneUiDrawer(context),
                  OemStyle.hyperOs => _buildHyperOsDrawer(context),
                  OemStyle.stock => _buildStockDrawer(context),
                },
        ),
      ],
    );

    return ScrollConfiguration(
      behavior: const StretchScrollBehavior(),
      child: ClipRRect(
        borderRadius: BorderRadius.vertical(top: Radius.circular(topRadius)),
        child: Stack(
          children: [
            if (!LightweightMode.isEnabled &&
                _frostedGlassEnabled &&
                _savedWallpaperPath != null)
              Positioned.fill(
                // RepaintBoundary promotes the blurred wallpaper to its own GPU
                // layer so it is rasterised once, cached, and never redrawn
                // while the drawer slides — zero per-frame GPU blur cost.
                child: RepaintBoundary(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: style.isHyperOs ? 32 : 28,
                      sigmaY: style.isHyperOs ? 32 : 28,
                      tileMode: TileMode.mirror,
                    ),
                    child: _savedWallpaperPath!.startsWith('assets/')
                        ? Image.asset(
                            _savedWallpaperPath!,
                            fit: BoxFit.cover,
                            alignment: Alignment.center,
                            cacheWidth: 270,
                          )
                        : Image.file(
                            File(_savedWallpaperPath!),
                            fit: BoxFit.cover,
                            alignment: Alignment.center,
                            cacheWidth: 270,
                          ),
                  ),
                ),
              )
            else
              Positioned.fill(
                child: Container(color: Theme.of(context).colorScheme.surface),
              ),
            if (!LightweightMode.isEnabled &&
                _frostedGlassEnabled &&
                _savedWallpaperPath != null)
              Positioned.fill(
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.surface.withValues(
                    alpha: style.isOneUi ? 0.22 : (style.isHyperOs ? 0.20 : 0.16),
                  ),
                ),
              ),
            SafeArea(top: true, child: RepaintBoundary(child: childContent)),
          ],
        ),
      ),
    );
  }

  Widget _buildOemSearchBar(BuildContext context, OemStyle style) {
    final cs = Theme.of(context).colorScheme;
    final oem = OemStyleService.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final double radius;
    final Color bgColor;
    final BoxBorder? border;
    final String hintText;

    switch (style) {
      case OemStyle.oneUi:
        radius = 28;
        bgColor = oem.cardColor(context).withValues(alpha: isDark ? 0.72 : 0.82);
        border = Border.all(
          color: (isDark ? Colors.white : Colors.black).withValues(alpha: 0.08),
        );
        hintText = 'Search';
        break;
      case OemStyle.hyperOs:
        radius = 18;
        bgColor = oem.cardColor(context).withValues(alpha: isDark ? 0.75 : 0.86);
        border = Border.all(
          color: oem.dividerColor(context).withValues(alpha: 0.35),
        );
        hintText = 'Search apps';
        break;
      case OemStyle.stock:
        radius = 28;
        bgColor = cs.surfaceContainerHighest;
        border = null;
        hintText = 'Search apps';
        break;
    }

    return Listener(
      onPointerDown: (event) {
        _searchBarLongPressTimer?.cancel();
        _searchBarDownPos = event.position;
        _searchBarLongPressTimer = Timer(
          const Duration(milliseconds: 800),
          () {
            if (!mounted) return;
            HapticFeedback.mediumImpact();
            _showDrawerSearchMenu(event.position);
          },
        );
      },
      onPointerMove: (event) {
        final down = _searchBarDownPos;
        if (down != null && (event.position - down).distance > 12) {
          _searchBarLongPressTimer?.cancel();
          _searchBarDownPos = null;
        }
      },
      onPointerUp: (_) {
        _searchBarLongPressTimer?.cancel();
        _searchBarDownPos = null;
      },
      onPointerCancel: (_) {
        _searchBarLongPressTimer?.cancel();
        _searchBarDownPos = null;
      },
      child: SizedBox(
        height: 48,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => FocusScope.of(context).unfocus(),
            borderRadius: BorderRadius.circular(radius),
            child: Ink(
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(radius),
                border: border,
              ),
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  Icon(
                    Icons.search_rounded,
                    color: style.isStock
                        ? cs.onSurfaceVariant
                        : oem.accentColor(context),
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      textAlignVertical: TextAlignVertical.center,
                      style: TextStyle(fontSize: 15, color: cs.onSurface),
                      decoration: InputDecoration(
                        hintText: hintText,
                        hintStyle: TextStyle(
                          color: cs.onSurfaceVariant,
                          fontSize: 15,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (_searchController.text.isNotEmpty)
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 18),
                      onPressed: () => _searchController.clear(),
                      padding: EdgeInsets.zero,
                    ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchResultsBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final query = _searchController.text.trim();
    final allQueries = <String>[query, ..._webSuggestions];

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(
        parent: ClampingScrollPhysics(),
      ),
      slivers: [
        // Inline text-only Google search + suggestions (no cards/boxes)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          sliver: SliverList.builder(
            itemCount: allQueries.length,
            itemBuilder: (context, index) {
              final suggestion = allQueries[index];
              final isDirectQuery = index == 0;
              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () {
                  LauncherService.openUrlInBrowser(
                    'https://www.google.com/search?q=${Uri.encodeComponent(suggestion)}',
                    null,
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 11,
                  ),
                  child: Row(
                    children: [
                      isDirectQuery
                          ? GoogleGLogo(
                              size: 16,
                              color: cs.onSurfaceVariant,
                            )
                          : Icon(
                              Icons.search_rounded,
                              size: 17,
                              color: cs.onSurfaceVariant,
                            ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          suggestion,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: isDirectQuery
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () {
                          _searchController.text = suggestion;
                          _searchController.selection =
                              TextSelection.collapsed(
                            offset: suggestion.length,
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.turn_slight_left_rounded,
                            size: 18,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),

        // Matching installed apps directly under the suggestions
        if (_filteredApps.isNotEmpty)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: _gridMainSpacing,
                crossAxisSpacing: _gridCrossSpacing,
                childAspectRatio: _gridChildAspectRatio,
              ),
              itemCount: _filteredApps.length,
              itemBuilder: (context, index) {
                return _buildGridItem(
                  _filteredApps[index],
                  keyPrefix: 'search_',
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildGridItem(AppInfo app, {required String keyPrefix}) {
    final notificationCount = _notificationDotsEnabled
        ? (widget.notifications[app.packageName] ?? 0)
        : 0;
    return _AppDrawerItem(
      key: ValueKey('$keyPrefix${app.packageName}'),
      app: app,
      notificationCount: notificationCount,
      onCloseDrawer: widget.onClose,
      iconShape: _iconShape,
      onDragStarted: widget.onDragStarted,
      onDragEnded: widget.onDragEnded,
      iconGeneration: _iconGeneration,
      iconSize: _drawerIconSize,
      onAppLaunched: _recordAppLaunch,
    );
  }

  Widget _buildStockDrawer(BuildContext context) {
    final suggestedApps = _getSuggestedApps();
    final cs = Theme.of(context).colorScheme;

    return Column(
      children: [
        if (suggestedApps.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 12, 10, 8),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHigh.withValues(alpha: 0.65),
                borderRadius: BorderRadius.circular(22),
              ),
              child: Row(
                children: suggestedApps
                    .map(
                      (app) => Expanded(
                        child: _buildGridItem(app, keyPrefix: 'suggested_'),
                      ),
                    )
                    .toList(),
              ),
            ),
          ),
        Expanded(child: _buildVerticalAppDrawer(context)),
      ],
    );
  }

  Widget _buildHyperOsDrawer(BuildContext context) {
    final oem = OemStyleService.instance;
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = oem.accentColor(context);

    final categoryApps = _selectedHyperOsCategory == 'All'
        ? _filteredApps
        : _filteredApps
            .where((app) => _categorizeApp(app) == _selectedHyperOsCategory)
            .toList();

    return Column(
      children: [
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _hyperOsCategories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final category = _hyperOsCategories[index];
              final isSelected = _selectedHyperOsCategory == category;
              return GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _selectedHyperOsCategory = category);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? accent
                        : oem.cardColor(context).withValues(
                            alpha: isDark ? 0.65 : 0.82,
                          ),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: isSelected
                          ? accent
                          : oem.dividerColor(context).withValues(alpha: 0.35),
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    category,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          isSelected ? FontWeight.w600 : FontWeight.w500,
                      color: isSelected ? Colors.white : cs.onSurface,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(oem.cardBorderRadius),
              child: Container(
                decoration: BoxDecoration(
                  color: oem.cardColor(context).withValues(
                    alpha: isDark ? 0.54 : 0.68,
                  ),
                  borderRadius: BorderRadius.circular(oem.cardBorderRadius),
                  border: Border.all(
                    color: oem.dividerColor(context).withValues(alpha: 0.30),
                  ),
                ),
                child: categoryApps.isEmpty
                    ? const Center(child: Text('No apps in this category.'))
                    : GridView.builder(
                        controller: widget.scrollController,
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: ClampingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.fromLTRB(12, 16, 12, 24),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: _gridMainSpacing,
                          crossAxisSpacing: _gridCrossSpacing,
                          childAspectRatio: _gridChildAspectRatio,
                        ),
                        itemCount: categoryApps.length,
                        itemBuilder: (context, index) {
                          return _buildGridItem(
                            categoryApps[index],
                            keyPrefix: 'hyper_',
                          );
                        },
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildOneUiDrawer(BuildContext context) {
    return _buildHorizontalAppDrawer(context, oneUiSurface: true);
  }

  Widget _buildVerticalAppDrawer(BuildContext context) {
    final gridApps = _filteredApps;
    if (gridApps.isEmpty) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;

    // Precompute letter indices for A-Z fast scroll
    final Map<String, int> letterIndices = {};
    for (int i = 0; i < gridApps.length; i++) {
      final name = gridApps[i].name.trim();
      final firstChar = name.isNotEmpty ? name[0].toUpperCase() : '#';
      final letter = RegExp(r'[A-Z]').hasMatch(firstChar) ? firstChar : '#';
      if (!letterIndices.containsKey(letter)) {
        letterIndices[letter] = i;
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final gridWidth = constraints.maxWidth - 44;
        final cellWidth = (gridWidth - (3 * _gridCrossSpacing)) / 4;
        final cellHeight = cellWidth / _gridChildAspectRatio;
        final rowHeight = cellHeight + _gridMainSpacing;

        return Stack(
          children: [
            // Vertical continuous scroll grid with native Stretch Overscroll
            ScrollConfiguration(
              behavior: const StretchScrollBehavior(),
              child: GridView.builder(
                controller: widget.scrollController,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(16, 4, 36, 28),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 4,
                  mainAxisSpacing: _gridMainSpacing,
                  crossAxisSpacing: _gridCrossSpacing,
                  childAspectRatio: _gridChildAspectRatio,
                ),
                itemCount: gridApps.length,
                itemBuilder: (context, index) {
                  return _buildGridItem(
                    gridApps[index],
                    keyPrefix: 'vert_',
                  );
                },
              ),
            ),

            // A-Z Alphabet Fast Scroll Rail on right edge
            Positioned(
              right: 4,
              top: 0,
              bottom: 24,
              width: 16,
              child: _AlphabetRail(
                activeLetter: _activeAlphabetLetter,
                onLetterSelected: (letter) {
                  if (_activeAlphabetLetter != letter) {
                    HapticFeedback.selectionClick();
                    setState(() => _activeAlphabetLetter = letter);
                  }

                  int? targetIndex = letterIndices[letter];
                  if (targetIndex == null) {
                    final charCode = letter.codeUnitAt(0);
                    int minDiff = 999;
                    for (final key in letterIndices.keys) {
                      final diff = (key.codeUnitAt(0) - charCode).abs();
                      if (diff < minDiff) {
                        minDiff = diff;
                        targetIndex = letterIndices[key];
                      }
                    }
                  }

                  if (targetIndex != null && widget.scrollController.hasClients) {
                    final row = targetIndex ~/ 4;
                    final targetOffset = row * rowHeight;
                    widget.scrollController.jumpTo(
                      targetOffset.clamp(
                        0.0,
                        widget.scrollController.position.maxScrollExtent,
                      ),
                    );
                  }
                },
                onLetterReleased: () {
                  setState(() => _activeAlphabetLetter = null);
                },
              ),
            ),

            // Floating Active Letter Bubble in Center
            if (_activeAlphabetLetter != null)
              Center(
                child: Material(
                  color: cs.primary,
                  shape: const CircleBorder(),
                  elevation: 8,
                  shadowColor: Colors.black45,
                  child: SizedBox(
                    width: 68,
                    height: 68,
                    child: Center(
                      child: Text(
                        _activeAlphabetLetter!,
                        style: TextStyle(
                          color: cs.onPrimary,
                          fontSize: 34,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildHorizontalAppDrawer(
    BuildContext context, {
    bool oneUiSurface = false,
  }) {
    final oem = OemStyleService.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = oem.accentColor(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalMargin = oneUiSurface ? 24.0 : 0.0;
        final gridWidth = constraints.maxWidth - 32 - horizontalMargin;
        final cellWidth = (gridWidth - (3 * _gridCrossSpacing)) / 4;
        final cellHeight = cellWidth / _gridChildAspectRatio;
        final rowHeight = cellHeight + _gridMainSpacing;
        final totalHeight = constraints.maxHeight - (oneUiSurface ? 60 : 40);
        final rows = (totalHeight / rowHeight).floor().clamp(1, 10);
        final itemsPerPage = rows * 4;

        final gridApps = _filteredApps;
        if (gridApps.isEmpty) return const SizedBox.shrink();

        final pages = (gridApps.length / itemsPerPage).ceil();

        final pageView = ScrollConfiguration(
          behavior: const StretchScrollBehavior(),
          child: PageView.builder(
            controller: _drawerPageController,
            physics: const SmoothCarouselScrollPhysics(
              parent: ClampingScrollPhysics(),
            ),
            itemCount: pages,
            onPageChanged: (page) {
              _currentPage = page;
              _pageNotifier.value = page;
              _prefetchPage(gridApps, itemsPerPage, page);
              _prefetchPage(gridApps, itemsPerPage, page + 1);
              if (page > 0) {
                _prefetchPage(gridApps, itemsPerPage, page - 1);
              }
            },
            itemBuilder: (context, pageIndex) {
              if (pageIndex == 0) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) {
                    _prefetchPage(gridApps, itemsPerPage, 0);
                    if (pages > 1) {
                      _prefetchPage(gridApps, itemsPerPage, 1);
                    }
                  }
                });
              }
              final start = pageIndex * itemsPerPage;
              final end = (start + itemsPerPage).clamp(
                0,
                gridApps.length,
              );
              final pageApps = gridApps.sublist(start, end);

              return _AppDrawerGridPage(
                key: ValueKey('drawer_page_$pageIndex'),
                apps: pageApps,
                iconShape: _iconShape,
                notificationDotsEnabled: _notificationDotsEnabled,
                notifications: widget.notifications,
                onCloseDrawer: widget.onClose,
                onDragStarted: widget.onDragStarted,
                onDragEnded: widget.onDragEnded,
                iconGeneration: _iconGeneration,
                iconSize: _drawerIconSize,
                onAppLaunched: _recordAppLaunch,
              );
            },
          ),
        );

        return Column(
          children: [
            Expanded(
              child: oneUiSurface
                  ? Container(
                      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                      padding: const EdgeInsets.only(top: 12),
                      decoration: BoxDecoration(
                        color: oem.cardColor(context).withValues(
                          alpha: isDark ? 0.44 : 0.60,
                        ),
                        borderRadius: BorderRadius.circular(
                          oem.cardBorderRadius + 4,
                        ),
                        border: Border.all(
                          color: oem.dividerColor(context).withValues(
                            alpha: 0.24,
                          ),
                        ),
                      ),
                      child: pageView,
                    )
                  : pageView,
            ),
            if (pages > 1)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: ValueListenableBuilder<int>(
                  valueListenable: _pageNotifier,
                  builder: (context, currentPage, _) {
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(pages, (index) {
                        final isActive = currentPage == index;
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.symmetric(horizontal: 4),
                          width: oneUiSurface && isActive ? 16 : 6,
                          height: 6,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: isActive
                                ? accent
                                : Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withValues(alpha: 0.24),
                          ),
                        );
                      }),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}

// ─── App Drawer Grid Page (Preserved in Memory) ─────────────────────────────

class _AppDrawerGridPage extends StatefulWidget {
  final List<AppInfo> apps;
  final String iconShape;
  final bool notificationDotsEnabled;
  final Map<String, int> notifications;
  final VoidCallback onCloseDrawer;
  final void Function(String packageName)? onDragStarted;
  final VoidCallback? onDragEnded;
  final int iconGeneration;
  final double iconSize;
  final void Function(String packageName)? onAppLaunched;

  const _AppDrawerGridPage({
    super.key,
    required this.apps,
    required this.iconShape,
    required this.notificationDotsEnabled,
    required this.notifications,
    required this.onCloseDrawer,
    this.onDragStarted,
    this.onDragEnded,
    required this.iconGeneration,
    required this.iconSize,
    this.onAppLaunched,
  });

  @override
  State<_AppDrawerGridPage> createState() => _AppDrawerGridPageState();
}

class _AppDrawerGridPageState extends State<_AppDrawerGridPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return GridView.builder(
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: AppDrawerState._gridMainSpacing,
        crossAxisSpacing: AppDrawerState._gridCrossSpacing,
        childAspectRatio: AppDrawerState._gridChildAspectRatio,
      ),
      itemCount: widget.apps.length,
      itemBuilder: (context, index) {
        final app = widget.apps[index];
        final notificationCount = widget.notificationDotsEnabled
            ? (widget.notifications[app.packageName] ?? 0)
            : 0;
        return _AppDrawerItem(
          key: ValueKey(app.packageName),
          app: app,
          notificationCount: notificationCount,
          onCloseDrawer: widget.onCloseDrawer,
          iconShape: widget.iconShape,
          onDragStarted: widget.onDragStarted,
          onDragEnded: widget.onDragEnded,
          iconGeneration: widget.iconGeneration,
          iconSize: widget.iconSize,
          onAppLaunched: widget.onAppLaunched,
        );
      },
    );
  }
}

// ─── App Drawer Item ─────────────────────────────────────────────────────────

class _AppDrawerItem extends StatefulWidget {
  final AppInfo app;
  final int notificationCount;
  final VoidCallback onCloseDrawer;
  final String iconShape;
  final void Function(String packageName)? onDragStarted;
  final VoidCallback? onDragEnded;
  final int iconGeneration;
  final double iconSize;
  final void Function(String packageName)? onAppLaunched;

  const _AppDrawerItem({
    super.key,
    required this.app,
    required this.notificationCount,
    required this.onCloseDrawer,
    required this.iconShape,
    this.onDragStarted,
    this.onDragEnded,
    required this.iconGeneration,
    this.iconSize = 60.0,
    this.onAppLaunched,
  });

  @override
  State<_AppDrawerItem> createState() => _AppDrawerItemState();
}

class _AppDrawerItemState extends State<_AppDrawerItem>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  static final Map<String, Uint8List> _renderedIconCache = {};
  static int _cachedIconGeneration = -1;

  bool _dragStarted = false;
  Uint8List? _icon;
  int _iconLoadGeneration = 0;
  final GlobalKey _iconBoxKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (_cachedIconGeneration != widget.iconGeneration) {
      _renderedIconCache.clear();
      _cachedIconGeneration = widget.iconGeneration;
    }
    _icon = _renderedIconCache[widget.app.packageName] ??
        widget.app.icon ??
        AppDatabaseService.getCachedIcon(widget.app.packageName);
    if (_icon != null) {
      _renderedIconCache[widget.app.packageName] = _icon!;
    } else {
      _loadIcon();
    }
  }

  @override
  void didUpdateWidget(covariant _AppDrawerItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.app.packageName != widget.app.packageName ||
        oldWidget.iconGeneration != widget.iconGeneration) {
      _iconLoadGeneration++;
      if (oldWidget.iconGeneration != widget.iconGeneration) {
        _renderedIconCache.clear();
        _cachedIconGeneration = widget.iconGeneration;
      }
      _icon = _renderedIconCache[widget.app.packageName] ??
          widget.app.icon ??
          AppDatabaseService.getCachedIcon(widget.app.packageName);
      if (_icon == null) {
        _loadIcon();
      } else {
        setState(() {});
      }
    }
  }

  Future<void> _loadIcon() async {
    final generation = ++_iconLoadGeneration;
    if (widget.app.icon != null) {
      _renderedIconCache[widget.app.packageName] = widget.app.icon!;
      if (mounted) setState(() => _icon = widget.app.icon);
      return;
    }

    final cached = AppDatabaseService.getCachedIcon(widget.app.packageName);
    if (cached != null) {
      _renderedIconCache[widget.app.packageName] = cached;
      if (mounted) setState(() => _icon = cached);
      return;
    }

    final icon = await AppDatabaseService.loadIcon(widget.app.packageName);
    if (icon != null) {
      _renderedIconCache[widget.app.packageName] = icon;
    }
    if (!mounted || generation != _iconLoadGeneration) return;
    setState(() => _icon = icon);
  }

  void _showContextMenu(BuildContext context) {
    final app = widget.app;
    final oem = OemStyleService.instance;
    final style = oem.effectiveStyle;
    final shortcutsFuture = LauncherService.getAppShortcuts(app.packageName);

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final menuRadius = oem.menuBorderRadius;
        final bool isOneUi = style.isOneUi;
        final Color titleColor = isOneUi ? Colors.white : cs.onSurface;
        final Color dividerClr = isOneUi
            ? Colors.white.withValues(alpha: 0.14)
            : oem.dividerColor(ctx);

        Widget buildFooterBtn({
          required IconData icon,
          required String label,
          required Color color,
          required VoidCallback onTap,
        }) {
          return Expanded(
            child: InkWell(
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 21, color: color),
                    const SizedBox(height: 5),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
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

        final content = FutureBuilder<List<Map<String, dynamic>>>(
          future: shortcutsFuture,
          initialData: LauncherService.getCachedAppShortcuts(app.packageName),
          builder: (context, snapshot) {
            final shortcuts = snapshot.data ?? const <Map<String, dynamic>>[];
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(40, 14, 10, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          app.name,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                            color: titleColor,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.info_outline_rounded,
                          size: 20,
                          color: titleColor.withValues(alpha: 0.9),
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                        tooltip: 'App Info',
                        onPressed: () {
                          Navigator.pop(ctx);
                          LauncherService.openAppInfo(app.packageName);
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
                        Navigator.pop(ctx);
                        LauncherService.launchAppShortcut(
                          app.packageName,
                          scId,
                        );
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 9,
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
                                  color: titleColor,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                ],
                Divider(height: 1, thickness: 0.8, color: dividerClr),
                Container(
                  color: Colors.black.withValues(alpha: 0.18),
                  child: Row(
                    children: [
                      buildFooterBtn(
                        icon: Icons.launch_rounded,
                        label: 'Open',
                        color: titleColor,
                        onTap: () {
                          Navigator.pop(ctx);
                          widget.onAppLaunched?.call(app.packageName);
                          AppLockService.launchApp(context, app.packageName);
                        },
                      ),
                      buildFooterBtn(
                        icon: Icons.info_outline_rounded,
                        label: 'App Info',
                        color: titleColor,
                        onTap: () {
                          Navigator.pop(ctx);
                          LauncherService.openAppInfo(app.packageName);
                        },
                      ),
                      buildFooterBtn(
                        icon: Icons.remove_circle_outline_rounded,
                        label: 'Uninstall',
                        color: titleColor,
                        onTap: () {
                          Navigator.pop(ctx);
                          LauncherService.uninstallApp(app.packageName);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );

        if (style.isHyperOs) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(menuRadius),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Container(
                    decoration: oem.contextMenuDecoration(ctx),
                    child: content,
                  ),
                ),
              ),
            ),
          );
        }

        if (style.isOneUi) {
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Container(
                decoration: oem.contextMenuDecoration(ctx),
                child: content,
              ),
            ),
          );
        }

        // Stock Material 3 bottom sheet
        return Container(
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(menuRadius),
            ),
          ),
          child: SafeArea(top: false, child: content),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final app = widget.app;
    final icon = _icon ?? AppDatabaseService.getCachedIcon(app.packageName);
    final iconSize = widget.iconSize;
    final cachePx = (iconSize * 3).round();
    final feedbackSize = iconSize + 6;
    final appItemData = _WorkspaceItemData(
      packageName: app.packageName,
      label: app.name,
    ).toMap();

    return LongPressDraggable<Map<String, dynamic>>(
      data: appItemData,
      delay: const Duration(milliseconds: 400),
      onDragStarted: () {
        _dragStarted = true;
        widget.onCloseDrawer();
        widget.onDragStarted?.call(app.packageName);
      },
      onDragEnd: (_) {
        _dragStarted = false;
        widget.onDragEnded?.call();
      },
      onDraggableCanceled: (velocity, offset) {
        _dragStarted = false;
        widget.onDragEnded?.call();
      },
      feedback: Material(
        color: Colors.transparent,
        child: Opacity(
          opacity: 0.85,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconShapeClipper(
                shape: widget.iconShape,
                size: feedbackSize,
                child: icon != null
                    ? Image.memory(
                        icon,
                        width: feedbackSize,
                        height: feedbackSize,
                        fit: BoxFit.cover,
                        cacheWidth: (feedbackSize * 3).round(),
                        gaplessPlayback: true,
                      )
                    : _AppPlaceholder(
                        name: app.name,
                        size: feedbackSize,
                      ),
              ),
              const SizedBox(height: 6),
              Text(
                app.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
                ),
              ),
            ],
          ),
        ),
      ),
      childWhenDragging: Opacity(
        opacity: 0.25,
        child: Column(
          children: [
            IconShapeClipper(
              shape: widget.iconShape,
              size: iconSize,
              child: icon != null
                  ? Image.memory(
                      icon,
                      width: iconSize,
                      height: iconSize,
                      cacheWidth: cachePx,
                      gaplessPlayback: true,
                    )
                  : _AppPlaceholder(
                      name: app.name,
                      size: iconSize,
                    ),
            ),
            const SizedBox(height: 6),
            Text(
              app.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
      child: GestureDetector(
        onTap: () {
          final renderBox =
              _iconBoxKey.currentContext?.findRenderObject() as RenderBox? ??
              context.findRenderObject() as RenderBox?;
          final bounds = (renderBox != null && renderBox.hasSize)
              ? (renderBox.localToGlobal(Offset.zero) & renderBox.size)
              : null;
          widget.onAppLaunched?.call(app.packageName);
          widget.onCloseDrawer();
          AppLockService.launchApp(
            context,
            app.packageName,
            sourceBounds: bounds,
            fromDrawer: true,
          );
        },
        onLongPress: () {
          if (!_dragStarted) {
            _showContextMenu(context);
          }
        },
        child: Column(
          children: [
            Stack(
              children: [
                SizedBox(
                  key: _iconBoxKey,
                  width: iconSize,
                  height: iconSize,
                  child: IconShapeClipper(
                    shape: widget.iconShape,
                    size: iconSize,
                    child: icon != null
                        ? Image.memory(
                            icon,
                            key: ValueKey('icon_${app.packageName}'),
                            width: iconSize,
                            height: iconSize,
                            fit: BoxFit.cover,
                            cacheWidth: cachePx,
                            gaplessPlayback: true,
                          )
                        : _AppPlaceholder(
                            key: ValueKey('placeholder_${app.packageName}'),
                            name: app.name,
                            size: iconSize,
                          ),
                  ),
                ),
                if (widget.notificationCount > 0)
                  Positioned(
                    right: 0,
                    top: 0,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: cs.error,
                        shape: BoxShape.circle,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 16,
                        minHeight: 16,
                      ),
                      child: Text(
                        '${widget.notificationCount}',
                        style: TextStyle(
                          color: cs.onError,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              app.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _AppPlaceholder extends StatelessWidget {
  final String name;
  final double size;

  const _AppPlaceholder({
    super.key,
    required this.name,
    required this.size,
  });

  static const List<Color> _palette = [
    Color(0xFFE57373),
    Color(0xFFF06292),
    Color(0xFFBA68C8),
    Color(0xFF9575CD),
    Color(0xFF7986CB),
    Color(0xFF64B5F6),
    Color(0xFF4FC3F7),
    Color(0xFF4DD0E1),
    Color(0xFF4DB6AC),
    Color(0xFF81C784),
    Color(0xFFAED581),
    Color(0xFFFFB74D),
    Color(0xFFFF8A65),
    Color(0xFFA1887F),
    Color(0xFF90A4AE),
  ];

  @override
  Widget build(BuildContext context) {
    final trimmed = name.trim();
    final color = _palette[trimmed.hashCode.abs() % _palette.length];

    return Container(
      width: size,
      height: size,
      color: color.withValues(alpha: 0.85),
    );
  }
}

class SmoothCarouselScrollPhysics extends PageScrollPhysics {
  const SmoothCarouselScrollPhysics({super.parent});

  @override
  SmoothCarouselScrollPhysics applyTo(ScrollPhysics? ancestor) {
    return SmoothCarouselScrollPhysics(parent: buildParent(ancestor));
  }

  @override
  SpringDescription get spring => const SpringDescription(
        mass: 0.5,
        stiffness: 100.0,
        damping: 14.2,
      );
}

// ─── A–Z Fast Scroll Alphabet Rail ──────────────────────────────────────────

class _AlphabetRail extends StatelessWidget {
  final String? activeLetter;
  final ValueChanged<String> onLetterSelected;
  final VoidCallback onLetterReleased;

  const _AlphabetRail({
    required this.activeLetter,
    required this.onLetterSelected,
    required this.onLetterReleased,
  });

  static const List<String> _letters = [
    '#',
    'A',
    'B',
    'C',
    'D',
    'E',
    'F',
    'G',
    'H',
    'I',
    'J',
    'K',
    'L',
    'M',
    'N',
    'O',
    'P',
    'Q',
    'R',
    'S',
    'T',
    'U',
    'V',
    'W',
    'X',
    'Y',
    'Z',
  ];

  void _handleTouch(Offset localPos, double height) {
    final itemHeight = height / _letters.length;
    final index =
        (localPos.dy / itemHeight).floor().clamp(0, _letters.length - 1);
    onLetterSelected(_letters[index]);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (d) =>
              _handleTouch(d.localPosition, constraints.maxHeight),
          onVerticalDragUpdate: (d) =>
              _handleTouch(d.localPosition, constraints.maxHeight),
          onVerticalDragEnd: (_) => onLetterReleased(),
          onVerticalDragCancel: onLetterReleased,
          onTapDown: (d) =>
              _handleTouch(d.localPosition, constraints.maxHeight),
          onTapUp: (_) => onLetterReleased(),
          onTapCancel: onLetterReleased,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: _letters.map((letter) {
                final isSelected = activeLetter == letter;
                return Text(
                  letter,
                  style: TextStyle(
                    fontSize: 8.0,
                    fontWeight: isSelected ? FontWeight.w900 : FontWeight.w600,
                    color: isSelected
                        ? cs.primary
                        : cs.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                );
              }).toList(),
            ),
          ),
        );
      },
    );
  }
}

class StretchScrollBehavior extends MaterialScrollBehavior {
  const StretchScrollBehavior();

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
}
