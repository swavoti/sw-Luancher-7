import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swavoti/services/launcher_service.dart';
import 'package:swavoti/services/lightweight_mode.dart';
import 'package:swavoti/services/navigation_settings_service.dart';
import 'package:swavoti/services/oem_style_service.dart';
import 'package:swavoti/screens/navigations-style.demo.dart';
import 'package:swavoti/screens/search_settings.dart';
import 'package:swavoti/screens/app_lock_screen.dart';
import 'package:swavoti/widgets/oem_svg_icons.dart';

class _OemLeadingIcon extends StatelessWidget {
  final IconData icon;

  const _OemLeadingIcon(this.icon);

  @override
  Widget build(BuildContext context) {
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);
    final cs = Theme.of(context).colorScheme;

    if (oem.isStock) {
      return Icon(icon, color: cs.onSurfaceVariant);
    }

    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: accent.withValues(alpha: oem.isOneUi ? 0.14 : 0.12),
        borderRadius: BorderRadius.circular(oem.isOneUi ? 12 : 10),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: 20, color: accent),
    );
  }
}

class HomeSettings extends StatefulWidget {
  final VoidCallback? onSettingsChanged;

  const HomeSettings({super.key, this.onSettingsChanged});

  @override
  State<HomeSettings> createState() => _HomeSettingsState();
}

class _HomeSettingsState extends State<HomeSettings> {
  bool _isDefaultLauncher = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _checkDefaultLauncher();
  }

  Future<void> _checkDefaultLauncher() async {
    final isDefault = await LauncherService.isDefaultLauncher();
    if (mounted) {
      setState(() {
        _isDefaultLauncher = isDefault;
        _isLoading = false;
      });
    }
  }

  String _oemOverrideLabel(OemStyleService oem) {
    switch (oem.overrideKey) {
      case 'oneUi':
        return 'One UI';
      case 'hyperOs':
        return 'HyperOS';
      case 'stock':
        return 'Stock Android';
      default:
        return 'Auto (${oem.detectedStyle.displayName})';
    }
  }

  Future<void> _showOemStylePicker() async {
    final oem = OemStyleService.instance;
    final cs = Theme.of(context).colorScheme;
    final accent = oem.accentColor(context);

    final options = <({String key, String title, String subtitle, IconData icon})>[
      (
        key: 'auto',
        title: 'Auto',
        subtitle: 'Follow device OEM (${oem.detectedStyle.displayName})',
        icon: Icons.auto_awesome_rounded,
      ),
      (
        key: 'oneUi',
        title: 'One UI',
        subtitle: 'Samsung-inspired rounded cards & paged drawer',
        icon: Icons.view_carousel_rounded,
      ),
      (
        key: 'hyperOs',
        title: 'HyperOS',
        subtitle: 'Xiaomi-inspired crisp cards & categorized drawer',
        icon: Icons.dashboard_customize_rounded,
      ),
      (
        key: 'stock',
        title: 'Stock Android',
        subtitle: 'Material 3 & Wallpaper Dynamic Colors',
        icon: Icons.android_rounded,
      ),
    ];

    final selected = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      backgroundColor: cs.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(oem.menuBorderRadius),
        ),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: cs.outlineVariant,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    'OEM Style',
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                for (final opt in options)
                  ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    leading: Icon(
                      opt.icon,
                      color: oem.overrideKey == opt.key
                          ? accent
                          : cs.onSurfaceVariant,
                    ),
                    title: Text(
                      opt.title,
                      style: TextStyle(
                        fontWeight: oem.overrideKey == opt.key
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                    subtitle: Text(opt.subtitle),
                    trailing: oem.overrideKey == opt.key
                        ? Icon(Icons.check_rounded, color: accent)
                        : null,
                    onTap: () => Navigator.pop(ctx, opt.key),
                  ),
              ],
            ),
          ),
        );
      },
    );

    if (selected != null && selected != oem.overrideKey) {
      await oem.setOverride(selected);
      widget.onSettingsChanged?.call();
    }
  }

  void _handleBack() {
    if (Navigator.canPop(context)) {
      Navigator.pop(context);
    } else {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: OemStyleService.instance,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final oem = OemStyleService.instance;

        return PopScope(
          canPop: Navigator.canPop(context),
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              SystemNavigator.pop();
            }
          },
          child: Scaffold(
            backgroundColor: cs.surface,
            appBar: AppBar(
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: _handleBack,
              ),
              title: const OemHeaderTitle(
                title: 'Home Settings',
                icon: OemSvgIconKind.homeSettings,
              ),
              backgroundColor: Colors.transparent,
              elevation: 0,
            ),
            body: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.only(bottom: 32),
                    children: [
                      const OemSectionHeader(title: 'Customise'),
                      OemSettingsCard(
                        children: [
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.oemStyle,
                            title: 'OEM Style',
                            subtitle: _oemOverrideLabel(oem),
                            onTap: _showOemStylePicker,
                          ),
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.appearance,
                            title: 'Appearance',
                            subtitle:
                                'Dynamic theming, wallpapers, and icon styling',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => AppearanceSettingsSubscreen(
                                  onSettingsChanged: widget.onSettingsChanged,
                                ),
                              ),
                            ),
                          ),
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.wallpaper,
                            title: 'Wallpaper & style',
                            subtitle: 'Choose wallpaper and lock screen preview',
                            onTap: () =>
                                Navigator.of(context).pushNamed('/wallpaper'),
                          ),
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.editIcons,
                            title: 'Edit App Icons',
                            subtitle:
                                'Icon shape, icon pack, and themed icons',
                            onTap: () => LauncherService.openEditIconsActivity(),
                          ),
                        ],
                      ),
                      const OemSectionHeader(title: 'Home screen'),
                      OemSettingsCard(
                        children: [
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.homeScreen,
                            title: 'Home screen',
                            subtitle: 'Widget, layout, and grid settings',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => HomeScreenSettingsSubscreen(
                                  onSettingsChanged: widget.onSettingsChanged,
                                ),
                              ),
                            ),
                          ),
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.search,
                            title: 'Search Settings',
                            subtitle:
                                'Search bar appearance and browser choices',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => const SearchSettingsScreen(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const OemSectionHeader(title: 'App drawer'),
                      OemSettingsCard(
                        children: [
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.appDrawer,
                            title: 'App Drawer',
                            subtitle:
                                'Scroll style (Horizontal Swipe vs Vertical A–Z) & visuals',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => AppDrawerSettingsScreen(
                                  onSettingsChanged: widget.onSettingsChanged,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const OemSectionHeader(title: 'Gestures'),
                      OemSettingsCard(
                        children: [
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.gestures,
                            title: 'Navigation & Gestures',
                            subtitle:
                                'Close-app animations, NavContract & experimental blur',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) =>
                                    NavigationGesturesSettingsSubscreen(
                                      onSettingsChanged:
                                          widget.onSettingsChanged,
                                    ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const OemSectionHeader(title: 'Security'),
                      OemSettingsCard(
                        children: [
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.security,
                            title: 'Apps & privacy',
                            subtitle:
                                'App badges, hidden apps, and App Lock',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => AppsPrivacySettingsSubscreen(
                                  onSettingsChanged: widget.onSettingsChanged,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const OemSectionHeader(title: 'System'),
                      OemSettingsCard(
                        children: [
                          _buildCategoryTile(
                            svgIcon: OemSvgIconKind.performance,
                            title: 'Performance',
                            subtitle: 'Memory and loading preferences',
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => PerformanceSettingsSubscreen(
                                  onSettingsChanged: widget.onSettingsChanged,
                                ),
                              ),
                            ),
                          ),
                          if (!_isDefaultLauncher)
                            _buildCategoryTile(
                              svgIcon: OemSvgIconKind.defaultHome,
                              title: 'Set as Default Home App',
                              subtitle: 'Unlock the full launcher experience',
                              onTap: LauncherService.openDefaultLauncherSettings,
                            ),
                        ],
                      ),
                      const OemSectionHeader(title: 'About'),
                      const OemSettingsCard(
                        children: [
                          ListTile(
                            leading: OemSvgIcon(
                              kind: OemSvgIconKind.about,
                              size: 38,
                            ),
                            title: Text('Go Launcher 7'),
                            subtitle: Text(
                              'Version 1.0.0 · co.za.launcher3.swavoti',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Widget _buildCategoryTile({
    required OemSvgIconKind svgIcon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: OemSvgIcon(kind: svgIcon, size: 38),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
      onTap: onTap,
    );
  }
}

// ─── 1. Home Screen Subscreen (Reactive in Real Time) ─────────────────────────

class HomeScreenSettingsSubscreen extends StatefulWidget {
  final VoidCallback? onSettingsChanged;

  const HomeScreenSettingsSubscreen({super.key, this.onSettingsChanged});

  @override
  State<HomeScreenSettingsSubscreen> createState() =>
      _HomeScreenSettingsSubscreenState();
}

class _HomeScreenSettingsSubscreenState
    extends State<HomeScreenSettingsSubscreen> {
  bool _showTimeWeather = true;
  int _gridColumns = 4;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _showTimeWeather = prefs.getBool('show_time_weather') ?? true;
        _gridColumns = prefs.getInt('grid_columns') ?? 4;
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleTimeWeather(bool value) async {
    setState(() => _showTimeWeather = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('show_time_weather', value);
    final savedItems = prefs.getStringList('launcher_items') ?? [];
    if (value) {
      if (!savedItems.any((s) => s.contains('"type":"time_weather_widget"'))) {
        savedItems.add(
          '{"id":"time_weather_default","type":"time_weather_widget","packageName":"","className":null,"appWidgetId":null,"x":0,"y":0,"spanX":4,"spanY":2,"page":0,"label":"Time & Weather"}',
        );
        await prefs.setStringList('launcher_items', savedItems);
      }
    } else {
      savedItems.removeWhere((s) => s.contains('"type":"time_weather_widget"'));
      await prefs.setStringList('launcher_items', savedItems);
    }
    widget.onSettingsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        title: const OemHeaderTitle(
          title: 'Home screen',
          icon: OemSvgIconKind.homeScreen,
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                const OemSectionHeader(title: 'Widgets'),
                OemSettingsCard(
                  children: [
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(
                        Icons.access_time_outlined,
                      ),
                      title: const Text('Show Time & Weather'),
                      subtitle: const Text(
                        'Display double stacked clock & weather widget on home screen',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _showTimeWeather,
                      onChanged: _toggleTimeWeather,
                    ),
                  ],
                ),
                const OemSectionHeader(title: 'Layout'),
                OemSettingsCard(
                  children: [
                    ListTile(
                      leading: const _OemLeadingIcon(Icons.grid_on_outlined),
                      title: const Text('Workspace Grid Size'),
                      subtitle: Text('$_gridColumns Columns'),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => GridSizeScreen(
                              currentColumns: _gridColumns,
                            ),
                          ),
                        );
                        _load();
                        widget.onSettingsChanged?.call();
                      },
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

// ─── 2. App Drawer Settings Screen with Live Visual Mockup ───────────────────

class AppDrawerSettingsScreen extends StatefulWidget {
  final VoidCallback? onSettingsChanged;

  const AppDrawerSettingsScreen({super.key, this.onSettingsChanged});

  @override
  State<AppDrawerSettingsScreen> createState() =>
      _AppDrawerSettingsScreenState();
}

class _AppDrawerSettingsScreenState extends State<AppDrawerSettingsScreen> {
  String _scrollMode = 'horizontal'; // 'horizontal' or 'vertical'
  bool _frostedGlass = true;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _scrollMode = prefs.getString('drawer_scroll_mode') ?? 'horizontal';
        _frostedGlass = prefs.getBool('frosted_glass_enabled') ?? true;
        _isLoading = false;
      });
    }
  }

  Future<void> _selectMode(String mode) async {
    HapticFeedback.selectionClick();
    setState(() => _scrollMode = mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('drawer_scroll_mode', mode);
    widget.onSettingsChanged?.call();
  }

  Future<void> _toggleFrostedGlass(bool value) async {
    setState(() => _frostedGlass = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('frosted_glass_enabled', value);
    widget.onSettingsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: const OemHeaderTitle(
          title: 'App Drawer',
          icon: OemSvgIconKind.appDrawer,
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                const OemSectionHeader(title: 'Scroll layout style'),
                OemSettingsCard(
                  showDividers: false,
                  padding: const EdgeInsets.all(14),
                  children: [
                    Text(
                      'Tap to choose how apps are organized and scrolled in the app drawer.',
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: _buildStyleCard(
                            title: 'Horizontal Swipe',
                            subtitle: 'Swipe left & right (Carousel)',
                            isSelected: _scrollMode == 'horizontal',
                            onTap: () => _selectMode('horizontal'),
                            preview: _buildHorizontalMockup(cs, accent),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: _buildStyleCard(
                            title: 'Vertical Scroll',
                            subtitle: 'Scroll down A–Z index',
                            isSelected: _scrollMode == 'vertical',
                            onTap: () => _selectMode('vertical'),
                            preview: _buildVerticalMockup(cs, accent),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const OemSectionHeader(title: 'Appearance'),
                OemSettingsCard(
                  children: [
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(Icons.blur_on),
                      title: const Text('Blur Wallpaper Background'),
                      subtitle: const Text(
                        'App drawer blurs wallpaper when on; solid color when off',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _frostedGlass,
                      onChanged: _toggleFrostedGlass,
                    ),
                    ListTile(
                      leading: const _OemLeadingIcon(Icons.palette_outlined),
                      title: const Text('Edit App Icon Shapes'),
                      subtitle: const Text('Change shapes and icon pack'),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () {
                        LauncherService.openEditIconsActivity();
                      },
                    ),
                  ],
                ),
              ],
            ),
    );
  }

  Widget _buildStyleCard({
    required String title,
    required String subtitle,
    required bool isSelected,
    required VoidCallback onTap,
    required Widget preview,
  }) {
    final cs = Theme.of(context).colorScheme;
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: isSelected
              ? accent.withValues(alpha: 0.12)
              : cs.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(
            (oem.cardBorderRadius - 4).clamp(12.0, 20.0),
          ),
          border: Border.all(
            color: isSelected
                ? accent
                : cs.outlineVariant.withValues(alpha: 0.5),
            width: isSelected ? 2.2 : 1.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.18),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? accent : cs.onSurface,
                    ),
                  ),
                ),
                Icon(
                  isSelected
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                  color: isSelected ? accent : cs.onSurfaceVariant,
                  size: 20,
                ),
              ],
            ),
            const SizedBox(height: 10),
            preview,
            const SizedBox(height: 10),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHorizontalMockup(ColorScheme cs, Color accent) {
    return Container(
      height: 140,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          Container(
            height: 14,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              children: [
                const SizedBox(width: 6),
                Icon(Icons.search, size: 9, color: cs.onSurfaceVariant),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Row(
              children: [
                Icon(Icons.chevron_left_rounded, size: 14, color: accent),
                Expanded(
                  child: GridView.count(
                    crossAxisCount: 3,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    physics: const NeverScrollableScrollPhysics(),
                    children: List.generate(6, (i) {
                      return Center(
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: accent.withValues(alpha: 0.22),
                          ),
                          child: Icon(
                            Icons.apps,
                            size: 10,
                            color: accent,
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 14, color: accent),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 10,
                height: 4,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 3),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 3),
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: cs.onSurface.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildVerticalMockup(ColorScheme cs, Color accent) {
    return Container(
      height: 140,
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.6)),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        children: [
          Container(
            height: 14,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Row(
              children: [
                const SizedBox(width: 6),
                Icon(Icons.search, size: 9, color: cs.onSurfaceVariant),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'A',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: accent,
                        ),
                      ),
                      Row(
                        children: [
                          _miniCircleIcon(accent),
                          const SizedBox(width: 4),
                          _miniCircleIcon(accent),
                          const SizedBox(width: 4),
                          _miniCircleIcon(accent),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'B',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: accent,
                        ),
                      ),
                      Row(
                        children: [
                          _miniCircleIcon(accent),
                          const SizedBox(width: 4),
                          _miniCircleIcon(accent),
                          const SizedBox(width: 4),
                          _miniCircleIcon(accent),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 10,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      Text(
                        'A',
                        style: TextStyle(
                          fontSize: 6,
                          fontWeight: FontWeight.bold,
                          color: accent,
                        ),
                      ),
                      Text(
                        '•',
                        style: TextStyle(
                          fontSize: 6,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        'M',
                        style: TextStyle(
                          fontSize: 6,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        '•',
                        style: TextStyle(
                          fontSize: 6,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        'Z',
                        style: TextStyle(
                          fontSize: 6,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Icon(Icons.keyboard_arrow_down, size: 14, color: accent),
        ],
      ),
    );
  }

  Widget _miniCircleIcon(Color accent) {
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent.withValues(alpha: 0.22),
      ),
      child: Icon(Icons.apps, size: 8, color: accent),
    );
  }
}

// ─── 3. Apps & Privacy Subscreen (Reactive in Real Time) ──────────────────────

class AppsPrivacySettingsSubscreen extends StatefulWidget {
  final VoidCallback? onSettingsChanged;

  const AppsPrivacySettingsSubscreen({super.key, this.onSettingsChanged});

  @override
  State<AppsPrivacySettingsSubscreen> createState() =>
      _AppsPrivacySettingsSubscreenState();
}

class _AppsPrivacySettingsSubscreenState
    extends State<AppsPrivacySettingsSubscreen> {
  bool _notificationDots = false;
  bool _showHiddenApps = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _notificationDots =
            prefs.getBool('notification_dots_enabled') ?? false;
        _showHiddenApps = prefs.getBool('show_hidden_apps') ?? false;
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleNotificationDots(bool value) async {
    setState(() => _notificationDots = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('notification_dots_enabled', value);
    widget.onSettingsChanged?.call();

    if (value && mounted) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Grant Notification Access'),
          content: const Text(
            'To display notification dots on app icons, Go Launcher 7 requires Notification Access. '
            'Please locate Go Launcher 7 in the next screen and turn on the permission.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () {
                Navigator.pop(context);
                LauncherService.openNotificationSettings();
              },
              child: const Text('Grant'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> _toggleShowHiddenApps(bool value) async {
    setState(() => _showHiddenApps = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('show_hidden_apps', value);
    widget.onSettingsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        title: const OemHeaderTitle(
          title: 'Apps & privacy',
          icon: OemSvgIconKind.security,
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                const OemSectionHeader(title: 'Apps & badges'),
                OemSettingsCard(
                  children: [
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(
                        Icons.notifications_outlined,
                      ),
                      title: const Text('Notification Dots'),
                      subtitle: const Text(
                        'Show badge on app icons for unread notifications',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _notificationDots,
                      onChanged: _toggleNotificationDots,
                    ),
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(
                        Icons.visibility_outlined,
                      ),
                      title: const Text('Show Hidden Apps'),
                      subtitle: const Text(
                        'View apps you have hidden from the drawer',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _showHiddenApps,
                      onChanged: _toggleShowHiddenApps,
                    ),
                  ],
                ),
                const OemSectionHeader(title: 'Security'),
                OemSettingsCard(
                  children: [
                    ListTile(
                      leading: const _OemLeadingIcon(
                        Icons.lock_outline_rounded,
                      ),
                      title: const Text('App Lock'),
                      subtitle: const Text(
                        'Require your PIN before opening selected apps',
                      ),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const AppLockScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

// ─── 4. Appearance Subscreen (Reactive in Real Time) ──────────────────────────

class AppearanceSettingsSubscreen extends StatefulWidget {
  final VoidCallback? onSettingsChanged;

  const AppearanceSettingsSubscreen({super.key, this.onSettingsChanged});

  @override
  State<AppearanceSettingsSubscreen> createState() =>
      _AppearanceSettingsSubscreenState();
}

class _AppearanceSettingsSubscreenState
    extends State<AppearanceSettingsSubscreen> {
  bool _dynamicTheming = true;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _dynamicTheming = prefs.getBool('dynamic_theming_enabled') ?? true;
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleDynamicTheming(bool value) async {
    setState(() => _dynamicTheming = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dynamic_theming_enabled', value);
    widget.onSettingsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: OemStyleService.instance,
      builder: (context, _) {
        final oem = OemStyleService.instance;
        final accent = oem.accentColor(context);
        final allowDynamic = oem.allowDynamicColors;

        return Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          appBar: AppBar(
            title: const OemHeaderTitle(
              title: 'Appearance',
              icon: OemSvgIconKind.appearance,
            ),
            backgroundColor: Colors.transparent,
            elevation: 0,
          ),
          body: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.only(bottom: 32),
                  children: [
                    const OemSectionHeader(title: 'Theming'),
                    OemSettingsCard(
                      children: [
                        SwitchListTile(
                          secondary: const _OemLeadingIcon(
                            Icons.palette_outlined,
                          ),
                          title: const Text('Dynamic Theming (Material You)'),
                          subtitle: Text(
                            allowDynamic
                                ? 'Adapt launcher colors to wallpaper. Pure OLED black when off'
                                : 'Only available in Stock Android style (currently ${oem.effectiveStyle.displayName})',
                          ),
                          activeThumbColor: oem.isOneUi ? Colors.white : null,
                          activeTrackColor: accent,
                          value: allowDynamic ? _dynamicTheming : false,
                          onChanged: allowDynamic
                              ? _toggleDynamicTheming
                              : null,
                        ),
                      ],
                    ),
                    const OemSectionHeader(title: 'Customise'),
                    OemSettingsCard(
                      children: [
                        ListTile(
                          leading: const _OemLeadingIcon(
                            Icons.wallpaper_outlined,
                          ),
                          title: const Text('Wallpaper & style'),
                          subtitle: const Text(
                            'Change wallpaper and color palette',
                          ),
                          trailing: const Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
                          ),
                          onTap: () {
                            Navigator.of(context).pushNamed('/wallpaper');
                          },
                        ),
                        ListTile(
                          leading: const _OemLeadingIcon(Icons.apps_outlined),
                          title: const Text('Edit Icon Shape'),
                          subtitle: const Text('Change app icon shape style'),
                          trailing: const Icon(
                            Icons.arrow_forward_ios,
                            size: 16,
                          ),
                          onTap: () {
                            LauncherService.openEditIconsActivity();
                          },
                        ),
                      ],
                    ),
                  ],
                ),
        );
      },
    );
  }
}

// ─── 5. Performance Subscreen (Reactive in Real Time) ─────────────────────────

class PerformanceSettingsSubscreen extends StatefulWidget {
  final VoidCallback? onSettingsChanged;

  const PerformanceSettingsSubscreen({super.key, this.onSettingsChanged});

  @override
  State<PerformanceSettingsSubscreen> createState() =>
      _PerformanceSettingsSubscreenState();
}

class _PerformanceSettingsSubscreenState
    extends State<PerformanceSettingsSubscreen> {
  bool _lightweightMode = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _lightweightMode =
            prefs.getBool(LightweightMode.preferenceKey) ?? false;
        _isLoading = false;
      });
    }
  }

  Future<void> _toggleLightweightMode(bool value) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(value ? 'Turn on Lightweight mode?' : 'Turn it off?'),
        content: Text(
          value
              ? 'Reduces decoded-image and icon caches for lower memory usage.'
              : 'Restores regular cache limits and startup preloads.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(value ? 'Enable' : 'Turn off'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _lightweightMode = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(LightweightMode.preferenceKey, value);
    LightweightMode.apply(value);
    widget.onSettingsChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        title: const OemHeaderTitle(
          title: 'Performance',
          icon: OemSvgIconKind.performance,
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                const OemSectionHeader(title: 'Memory & caching'),
                OemSettingsCard(
                  children: [
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(Icons.memory_rounded),
                      title: const Text('Lightweight mode'),
                      subtitle: const Text(
                        'Reduce image caching and background loading for low-RAM devices',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _lightweightMode,
                      onChanged: _toggleLightweightMode,
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

// ─── Grid Size Screen ────────────────────────────────────────────────────────

class GridSizeScreen extends StatelessWidget {
  final int currentColumns;

  const GridSizeScreen({super.key, required this.currentColumns});

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);

    return Scaffold(
      backgroundColor: surface,
      appBar: AppBar(
        title: const Text('Workspace Grid Size'),
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const OemSectionHeader(title: 'Columns'),
          OemSettingsCard(
            children: [3, 4, 5, 6].map((cols) {
              final isSelected = cols == currentColumns;
              return ListTile(
                title: Text('$cols Columns'),
                trailing: isSelected
                    ? Icon(Icons.check_rounded, color: accent)
                    : null,
                onTap: () async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setInt('grid_columns', cols);
                  if (context.mounted) Navigator.pop(context);
                },
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class NavigationGesturesSettingsSubscreen extends StatefulWidget {
  final VoidCallback? onSettingsChanged;

  const NavigationGesturesSettingsSubscreen({super.key, this.onSettingsChanged});

  @override
  State<NavigationGesturesSettingsSubscreen> createState() =>
      _NavigationGesturesSettingsSubscreenState();
}

class _NavigationGesturesSettingsSubscreenState
    extends State<NavigationGesturesSettingsSubscreen> {
  final _nav = NavigationSettingsService.instance;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await _nav.load();
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _openDemo([CloseAppAnimationStyle? style]) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NavigationsStyleDemoScreen(
          initialStyle: style ?? _nav.effectiveSpec.style,
          initialBlurOverride: _nav.returnBlurEnabled,
        ),
      ),
    );
    if (mounted) {
      setState(() {});
      widget.onSettingsChanged?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final oem = OemStyleService.instance;
    final accent = oem.accentColor(context);

    return Scaffold(
      backgroundColor: cs.surface,
      appBar: AppBar(
        title: const OemHeaderTitle(
          title: 'Navigation & Gestures',
          icon: OemSvgIconKind.gestures,
        ),
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
        actions: [
          TextButton.icon(
            onPressed: () => _openDemo(),
            icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
            label: const Text('See demo'),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                const OemSectionHeader(title: 'Close-app animation'),
                OemSettingsCard(
                  children: [
                    ListTile(
                      leading: const _OemLeadingIcon(Icons.animation_rounded),
                      title: const Text('Close-app animation style'),
                      subtitle: Text(
                        'Current: ${_nav.effectiveSpec.title} • Tap to preview & choose',
                      ),
                      trailing: FilledButton.tonal(
                        onPressed: () => _openDemo(),
                        child: const Text('See demo'),
                      ),
                      onTap: () => _openDemo(),
                    ),
                  ],
                ),
                const OemSectionHeader(
                  title: 'Gesture & NavContract (off by default)',
                ),
                OemSettingsCard(
                  children: [
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(Icons.blur_on_rounded),
                      title: const Text('Icon coordination with blur'),
                      subtitle: const Text(
                        'Experimental: anchor return settle to last opened icon with Gaussian blur',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _nav.iconCoordinationBlurEnabled,
                      onChanged: (val) async {
                        await _nav.setIconCoordinationBlurEnabled(val);
                        if (mounted) setState(() {});
                        widget.onSettingsChanged?.call();
                      },
                    ),
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(Icons.gesture_rounded),
                      title: const Text('GestureNavContract reporting'),
                      subtitle: const Text(
                        'Experimental: reply to SystemUI gesture_nav_contract_v1 with icon bounds',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _nav.gestureNavContractEnabled,
                      onChanged: (val) async {
                        await _nav.setGestureNavContractEnabled(val);
                        if (mounted) setState(() {});
                        widget.onSettingsChanged?.call();
                      },
                    ),
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(Icons.deblur_rounded),
                      title: const Text('Return backdrop blur'),
                      subtitle: const Text(
                        'Apply a brief blur settle on any close-app animation style',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _nav.returnBlurEnabled,
                      onChanged: (val) async {
                        await _nav.setReturnBlurEnabled(val);
                        if (mounted) setState(() {});
                        widget.onSettingsChanged?.call();
                      },
                    ),
                    SwitchListTile(
                      secondary: const _OemLeadingIcon(Icons.memory_rounded),
                      title: const Text('Keep launcher warm while app is open'),
                      subtitle: const Text(
                        'Use short foreground service to prevent Android freezing home activity',
                      ),
                      activeThumbColor: oem.isOneUi ? Colors.white : null,
                      activeTrackColor: accent,
                      value: _nav.keepLauncherWarmEnabled,
                      onChanged: (val) async {
                        await _nav.setKeepLauncherWarmEnabled(val);
                        if (mounted) setState(() {});
                        widget.onSettingsChanged?.call();
                      },
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
