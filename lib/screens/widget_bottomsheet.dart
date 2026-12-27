import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:installed_apps/app_info.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:swavoti/services/app_database_service.dart';
import 'package:swavoti/widgets/widget_host.dart';

class WidgetBottomSheet extends StatefulWidget {
  final Function(Map<String, dynamic>) onWidgetSelected;
  final Map<String, AppInfo> appCache;

  const WidgetBottomSheet({
    super.key,
    required this.onWidgetSelected,
    this.appCache = const {},
  });

  @override
  State<WidgetBottomSheet> createState() => _WidgetBottomSheetState();
}

class _AppIdentity {
  final String name;
  final Uint8List? icon;
  const _AppIdentity(this.name, this.icon);
}

class _WidgetBottomSheetState extends State<WidgetBottomSheet> {
  final Map<String, List<Map<String, dynamic>>> _groupedWidgets = {};
  final Map<String, _AppIdentity> _appIdentity = {};
  final Set<String> _expandedPackages = {};
  final Set<String> _requestedAppIcons = {};
  final Set<String> _loadingPreviewPackages = {};
  bool _loadingDone = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      final next = _searchController.text.trim().toLowerCase();
      if (next != _searchQuery) {
        setState(() => _searchQuery = next);
        if (next.isNotEmpty) {
          for (final pkg in _filtered.keys) {
            _ensurePackagePreviewsLoaded(pkg);
          }
        }
      }
    });

    final preloaded = WidgetHostController.instance.cachedCatalog;
    if (preloaded != null) {
      _populateCatalog(preloaded);
      _loadingDone = true;
    } else {
      _loadCatalog();
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _populateCatalog(List<Map<String, dynamic>> all) {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final w in all) {
      final pkg = w['providerPackage'] as String? ?? 'Unknown';
      grouped.putIfAbsent(pkg, () => []).add(w);

      if (!_appIdentity.containsKey(pkg)) {
        final cachedApp = widget.appCache[pkg];
        final nativeAppName = w['appName'] as String?;
        final resolvedName =
            (cachedApp?.name.isNotEmpty == true ? cachedApp!.name : null) ??
            (nativeAppName != null && nativeAppName.isNotEmpty
                ? nativeAppName
                : pkg.split('.').last.replaceAll('_', ' '));
        final cachedIcon =
            AppDatabaseService.getCachedIcon(pkg) ?? cachedApp?.icon;
        _appIdentity[pkg] = _AppIdentity(resolvedName, cachedIcon);
      }
    }

    final sortedKeys = grouped.keys.toList()
      ..sort((a, b) {
        final nameA = (_appIdentity[a]?.name ?? a).toLowerCase();
        final nameB = (_appIdentity[b]?.name ?? b).toLowerCase();
        return nameA.compareTo(nameB);
      });

    _groupedWidgets
      ..clear()
      ..addEntries(sortedKeys.map((k) => MapEntry(k, grouped[k]!)));
  }

  Future<void> _loadCatalog() async {
    final all = await WidgetHostController.instance.preloadCatalog();
    if (!mounted) return;
    setState(() {
      _populateCatalog(all);
      _loadingDone = true;
    });
    if (_groupedWidgets.values.any((list) =>
        list.any((w) => (w['appName'] as String?)?.isNotEmpty != true))) {
      unawaited(_hydrateMissingAppLabels());
    }
  }

  Future<void> _hydrateMissingAppLabels() async {
    try {
      final apps = await InstalledApps.getInstalledApps(
        excludeSystemApps: false,
        withIcon: false,
      );
      final appsByPackage = {for (final app in apps) app.packageName: app};
      if (!mounted) return;
      setState(() {
        for (final packageName in _groupedWidgets.keys) {
          final app = appsByPackage[packageName];
          if (app == null) continue;
          final existing = _appIdentity[packageName];
          _appIdentity[packageName] = _AppIdentity(
            app.name,
            existing?.icon,
          );
        }
      });
    } catch (e) {
      debugPrint('WidgetBottomSheet: failed to load app labels: $e');
    }
  }

  void _requestAppIcon(String packageName) {
    if (!_requestedAppIcons.add(packageName)) return;
    unawaited(_loadAppIcon(packageName));
  }

  Future<void> _loadAppIcon(String packageName) async {
    try {
      final icon = await AppDatabaseService.loadIcon(packageName);
      if (!mounted || icon == null) return;
      final identity = _appIdentity[packageName];
      setState(() {
        _appIdentity[packageName] = _AppIdentity(
          identity?.name ?? packageName.split('.').last,
          icon,
        );
      });
    } catch (e) {
      debugPrint('WidgetBottomSheet: failed to load app icon: $e');
    }
  }

  void _ensurePackagePreviewsLoaded(String packageName) {
    if (WidgetHostController.instance.hasLoadedPackagePreviews(packageName)) {
      return;
    }
    if (!_loadingPreviewPackages.add(packageName)) return;
    unawaited(() async {
      try {
        await WidgetHostController.instance.loadPreviewsForPackage(packageName);
      } finally {
        _loadingPreviewPackages.remove(packageName);
        if (mounted) {
          setState(() {});
        }
      }
    }());
  }

  Map<String, List<Map<String, dynamic>>> get _filtered {
    if (_searchQuery.isEmpty) return _groupedWidgets;
    final result = <String, List<Map<String, dynamic>>>{};
    for (final entry in _groupedWidgets.entries) {
      final matchingWidgets = entry.value.where((w) {
        final label = (w['label'] as String? ?? '').toLowerCase();
        final pkg = entry.key.toLowerCase();
        final appName = (_appIdentity[entry.key]?.name ?? '').toLowerCase();
        return label.contains(_searchQuery) ||
            pkg.contains(_searchQuery) ||
            appName.contains(_searchQuery);
      }).toList();
      if (matchingWidgets.isNotEmpty) {
        result[entry.key] = matchingWidgets;
      }
    }
    return result;
  }

  void _togglePackage(String pkg) {
    final willExpand = !_expandedPackages.contains(pkg);
    setState(() {
      if (willExpand) {
        _expandedPackages.add(pkg);
      } else {
        _expandedPackages.remove(pkg);
      }
    });
    if (willExpand) {
      _ensurePackagePreviewsLoaded(pkg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final filtered = _filtered;
    final packageKeys = filtered.keys.toList();

    final searchBarFill = isDark
        ? Colors.white.withValues(alpha: 0.18)
        : cs.surfaceContainerHighest.withValues(alpha: 0.88);
    final searchBarBorder = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : cs.outlineVariant.withValues(alpha: 0.3);
    final sheetBackground =
        isDark ? const Color(0xFF1E1E20) : cs.surfaceContainerLow;

    return Column(
      children: [
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            height: 50,
            decoration: BoxDecoration(
              color: searchBarFill,
              borderRadius: BorderRadius.circular(25),
              border: Border.all(color: searchBarBorder, width: 0.8),
            ),
            child: TextField(
              controller: _searchController,
              textInputAction: TextInputAction.search,
              style: TextStyle(
                fontSize: 17,
                color: isDark ? Colors.white : cs.onSurface,
              ),
              decoration: InputDecoration(
                hintText: 'Search',
                hintStyle: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w400,
                  color: isDark
                      ? Colors.white.withValues(alpha: 0.72)
                      : cs.onSurfaceVariant,
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.close_rounded,
                          size: 20,
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.8)
                              : cs.onSurfaceVariant,
                        ),
                        onPressed: () => _searchController.clear(),
                      )
                    : Icon(
                        Icons.search_rounded,
                        size: 22,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.72)
                            : cs.onSurfaceVariant,
                      ),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 13,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            child: Container(
              width: double.infinity,
              color: sheetBackground,
              child: !_loadingDone
                  ? const SizedBox.shrink()
                  : packageKeys.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.search_off_rounded,
                            size: 44,
                            color: cs.onSurfaceVariant.withValues(alpha: 0.45),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No widgets found',
                            style: TextStyle(
                              color: cs.onSurfaceVariant,
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      physics: const ClampingScrollPhysics(),
                      scrollCacheExtent: const ScrollCacheExtent.pixels(480),
                      padding: const EdgeInsets.only(top: 8, bottom: 32),
                      itemCount: packageKeys.length,
                      itemBuilder: (context, index) {
                        final pkg = packageKeys[index];
                        final widgetsForApp = filtered[pkg]!;
                        if (_appIdentity[pkg]?.icon == null) {
                          _requestAppIcon(pkg);
                        }
                        final expanded =
                            _searchQuery.isNotEmpty ||
                            _expandedPackages.contains(pkg);
                        final isLast = index == packageKeys.length - 1;

                        return Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _AppWidgetHeader(
                              identity: _appIdentity[pkg],
                              packageName: pkg,
                              count: widgetsForApp.length,
                              onTap: _searchQuery.isNotEmpty
                                  ? null
                                  : () => _togglePackage(pkg),
                            ),
                            if (expanded)
                              _ExpandedWidgetsCard(
                                packageName: pkg,
                                widgets: widgetsForApp,
                                onWidgetSelected: widget.onWidgetSelected,
                              )
                            else if (!isLast)
                              Divider(
                                height: 1,
                                thickness: 0.7,
                                indent: 74,
                                endIndent: 20,
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.12)
                                    : cs.outlineVariant.withValues(alpha: 0.35),
                              ),
                          ],
                        );
                      },
                    ),
            ),
          ),
        ),
      ],
    );
  }
}

class _AppWidgetHeader extends StatelessWidget {
  final _AppIdentity? identity;
  final String packageName;
  final int count;
  final VoidCallback? onTap;

  const _AppWidgetHeader({
    required this.identity,
    required this.packageName,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name =
        identity?.name ?? packageName.split('.').last.replaceAll('_', ' ');
    final icon = identity?.icon;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          children: [
            if (icon != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Image.memory(
                  icon,
                  width: 38,
                  height: 38,
                  fit: BoxFit.cover,
                  cacheWidth: 96,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                ),
              )
            else
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.widgets_rounded,
                  color: cs.onPrimaryContainer,
                  size: 20,
                ),
              ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                name,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w400,
                  color: cs.onSurface,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: cs.onSurfaceVariant.withValues(alpha: 0.78),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExpandedWidgetsCard extends StatelessWidget {
  final String packageName;
  final List<Map<String, dynamic>> widgets;
  final Function(Map<String, dynamic>) onWidgetSelected;

  const _ExpandedWidgetsCard({
    required this.packageName,
    required this.widgets,
    required this.onWidgetSelected,
  });

  List<List<Map<String, dynamic>>> _buildRows() {
    final rows = <List<Map<String, dynamic>>>[];
    final pendingSmall = <Map<String, dynamic>>[];

    for (final w in widgets) {
      final (spanX, _) = WidgetHostController.defaultSpanForWidgetData(
        w,
        columns: 4,
        rows: 5,
      );
      if (spanX <= 2) {
        pendingSmall.add(w);
        if (pendingSmall.length == 2) {
          rows.add(List<Map<String, dynamic>>.from(pendingSmall));
          pendingSmall.clear();
        }
      } else {
        if (pendingSmall.isNotEmpty) {
          rows.add(List<Map<String, dynamic>>.from(pendingSmall));
          pendingSmall.clear();
        }
        rows.add([w]);
      }
    }
    if (pendingSmall.isNotEmpty) {
      rows.add(pendingSmall);
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final cardColor =
        isDark ? const Color(0xFF3A3A3D) : cs.surfaceContainerHigh;

    final distinctLabels = widgets
        .map((w) => (w['label'] as String? ?? 'Widget').trim())
        .toSet();
    final sharedTitle =
        distinctLabels.length == 1 ? distinctLabels.first : null;
    final rows = _buildRows();

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(28),
        ),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (sharedTitle != null) ...[
              Text(
                sharedTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurface,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 18),
            ],
            for (var r = 0; r < rows.length; r++) ...[
              if (r > 0) const SizedBox(height: 22),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  for (final w in rows[r])
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: _OneUiWidgetPreviewTile(
                          widgetData: w,
                          showIndividualLabel: sharedTitle == null,
                          onWidgetSelected: onWidgetSelected,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _OneUiWidgetPreviewTile extends StatelessWidget {
  final Map<String, dynamic> widgetData;
  final bool showIndividualLabel;
  final Function(Map<String, dynamic>) onWidgetSelected;

  const _OneUiWidgetPreviewTile({
    required this.widgetData,
    required this.showIndividualLabel,
    required this.onWidgetSelected,
  });

  Size _previewBoxSize(int spanX, int spanY, double maxWidth) {
    final unit = ((maxWidth - 48) / 4).clamp(52.0, 74.0);
    final rawW = (unit * spanX).clamp(76.0, maxWidth - 44);
    final rawH = (unit * spanY * 0.88).clamp(58.0, 168.0);
    return Size(rawW, rawH);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    final pkg = widgetData['providerPackage'] as String? ?? '';
    final cls = widgetData['providerClass'] as String? ?? '';
    final label = widgetData['label'] as String? ?? 'Widget';
    final previewBytes =
        WidgetHostController.instance.getCachedPreview(pkg, cls) ??
        widgetData['preview'] as Uint8List?;
    final (defaultSpanX, defaultSpanY) =
        WidgetHostController.defaultSpanForWidgetData(
          widgetData,
          columns: 4,
          rows: 5,
        );

    final screenWidth = MediaQuery.of(context).size.width;
    final boxSize = _previewBoxSize(defaultSpanX, defaultSpanY, screenWidth);

    final dragData = {
      'type': 'widget_preview',
      'providerPackage': pkg,
      'providerClass': cls,
      'label': label,
      'spanX': defaultSpanX,
      'spanY': defaultSpanY,
      'defaultSpanX': defaultSpanX,
      'defaultSpanY': defaultSpanY,
    };

    final previewBox = Container(
      width: boxSize.width,
      height: boxSize.height,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF141416) : cs.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: previewBytes != null
          ? Image.memory(
              previewBytes,
              fit: BoxFit.contain,
              width: boxSize.width,
              height: boxSize.height,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
            )
          : Padding(
              padding: const EdgeInsets.all(10),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12.5,
                  color: cs.onSurfaceVariant.withValues(alpha: 0.75),
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
    );

    final tileContent = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showIndividualLabel) ...[
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: cs.onSurface,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
        ],
        InkWell(
          onTap: () => onWidgetSelected(widgetData),
          borderRadius: BorderRadius.circular(22),
          child: previewBox,
        ),
        const SizedBox(height: 8),
        Text(
          '${defaultSpanX}x$defaultSpanY',
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w400,
            color: cs.onSurfaceVariant.withValues(alpha: 0.85),
          ),
        ),
      ],
    );

    return LongPressDraggable<Map<String, dynamic>>(
      data: dragData,
      delay: const Duration(milliseconds: 150),
      rootOverlay: true,
      onDragStarted: () => Navigator.pop(context),
      feedback: Material(
        color: Colors.transparent,
        child: Opacity(
          opacity: 0.88,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: previewBox,
          ),
        ),
      ),
      childWhenDragging: Opacity(opacity: 0.3, child: tileContent),
      child: tileContent,
    );
  }
}
