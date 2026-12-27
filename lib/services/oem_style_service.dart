import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swavoti/services/launcher_service.dart';

/// Supported OEM visual styles.
enum OemStyle {
  oneUi,
  hyperOs,
  stock;

  bool get isOneUi => this == OemStyle.oneUi;
  bool get isHyperOs => this == OemStyle.hyperOs;
  bool get isStock => this == OemStyle.stock;

  String get displayName {
    switch (this) {
      case OemStyle.oneUi:
        return 'One UI';
      case OemStyle.hyperOs:
        return 'HyperOS';
      case OemStyle.stock:
        return 'Stock Android';
    }
  }
}

/// Manages OEM detection, manual style override, dynamic color gating,
/// and shared OEM-adaptive UI tokens/widgets.
class OemStyleService extends ChangeNotifier {
  OemStyleService._();

  static final OemStyleService instance = OemStyleService._();

  static const String overridePrefKey = 'oem_style_override';
  static const List<String> overrideOptions = <String>[
    'auto',
    'oneUi',
    'hyperOs',
    'stock',
  ];

  String _manufacturer = '';
  OemStyle _detectedStyle = OemStyle.stock;
  String _overrideKey = 'auto';
  OemStyle _effectiveStyle = OemStyle.stock;
  bool _loaded = false;

  String get manufacturer => _manufacturer;
  OemStyle get detectedStyle => _detectedStyle;
  String get overrideKey => _overrideKey;
  OemStyle get effectiveStyle => _effectiveStyle;
  bool get isLoaded => _loaded;

  bool get isOneUi => _effectiveStyle == OemStyle.oneUi;
  bool get isHyperOs => _effectiveStyle == OemStyle.hyperOs;
  bool get isStock => _effectiveStyle == OemStyle.stock;

  /// Dynamic Material You colors are ONLY enabled on Stock Android.
  /// Disabled on Samsung (One UI), Xiaomi (HyperOS), and non-stock overrides.
  bool get allowDynamicColors => _effectiveStyle == OemStyle.stock;

  /// Loads persisted override and detects the device manufacturer.
  Future<void> load({SharedPreferences? prefs}) async {
    final sp = prefs ?? await SharedPreferences.getInstance();
    final savedOverride = sp.getString(overridePrefKey) ?? 'auto';
    _overrideKey = overrideOptions.contains(savedOverride)
        ? savedOverride
        : 'auto';

    if (_manufacturer.isEmpty) {
      _manufacturer = await LauncherService.getDeviceManufacturer();
      _detectedStyle = detectStyleForManufacturer(_manufacturer);
    }

    _effectiveStyle = _resolveEffectiveStyle(_overrideKey, _detectedStyle);
    _loaded = true;
    notifyListeners();
  }

  /// Persists a manual style override ('auto', 'oneUi', 'hyperOs', 'stock').
  Future<void> setOverride(String mode) async {
    final normalized = overrideOptions.contains(mode) ? mode : 'auto';
    final sp = await SharedPreferences.getInstance();
    await sp.setString(overridePrefKey, normalized);
    _overrideKey = normalized;
    _effectiveStyle = _resolveEffectiveStyle(_overrideKey, _detectedStyle);
    notifyListeners();
  }

  /// Maps a lowercase device manufacturer/brand string to an [OemStyle].
  static OemStyle detectStyleForManufacturer(String manufacturer) {
    final m = manufacturer.trim().toLowerCase();
    if (m.contains('samsung')) {
      return OemStyle.oneUi;
    }
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return OemStyle.hyperOs;
    }
    if (m.contains('google') ||
        m.contains('motorola') ||
        m.contains('sony') ||
        m.contains('nothing') ||
        m.contains('asus') ||
        m.contains('hmd') ||
        m.contains('nokia')) {
      return OemStyle.stock;
    }
    return OemStyle.stock;
  }

  static OemStyle _resolveEffectiveStyle(
    String overrideKey,
    OemStyle detected,
  ) {
    switch (overrideKey) {
      case 'oneUi':
        return OemStyle.oneUi;
      case 'hyperOs':
        return OemStyle.hyperOs;
      case 'stock':
        return OemStyle.stock;
      case 'auto':
      default:
        return detected;
    }
  }

  // ---------------------------------------------------------------------------
  // OEM-matched ColorSchemes
  // ---------------------------------------------------------------------------

  ColorScheme lightColorScheme() {
    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return ColorScheme.fromSeed(
          seedColor: const Color(0xFF0381FE),
          brightness: Brightness.light,
        ).copyWith(
          primary: const Color(0xFF0381FE),
          onPrimary: Colors.white,
          surface: const Color(0xFFF6F7F9),
          onSurface: const Color(0xFF1C1E21),
          onSurfaceVariant: const Color(0xFF5E636B),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF2F4F7),
          surfaceContainer: const Color(0xFFE9ECF0),
          surfaceContainerHigh: const Color(0xFFE1E5EA),
          surfaceContainerHighest: const Color(0xFFD5DAE0),
          outlineVariant: const Color(0xFFE2E5EA),
        );
      case OemStyle.hyperOs:
        return ColorScheme.fromSeed(
          seedColor: const Color(0xFF0D84FF),
          brightness: Brightness.light,
        ).copyWith(
          primary: const Color(0xFF0D84FF),
          onPrimary: Colors.white,
          surface: const Color(0xFFF5F7FA),
          onSurface: const Color(0xFF1A1D24),
          onSurfaceVariant: const Color(0xFF5C6473),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF0F3F8),
          surfaceContainer: const Color(0xFFE7ECF4),
          surfaceContainerHigh: const Color(0xFFDDE4EE),
          surfaceContainerHighest: const Color(0xFFD1D9E6),
          outlineVariant: const Color(0xFFE0E5EE),
        );
      case OemStyle.stock:
        return ColorScheme.fromSeed(
          seedColor: const Color(0xFF1A73E8),
          brightness: Brightness.light,
        ).copyWith(
          surface: const Color(0xFFF8F9FA),
          onSurface: const Color(0xFF1F1F1F),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF1F3F4),
          surfaceContainer: const Color(0xFFE8EAED),
          surfaceContainerHigh: const Color(0xFFDADCE0),
          surfaceContainerHighest: const Color(0xFFBDC1C6),
          primary: const Color(0xFF1A73E8),
          onPrimary: Colors.white,
        );
    }
  }

  ColorScheme darkColorScheme() {
    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return ColorScheme.fromSeed(
          seedColor: const Color(0xFF3E91FF),
          brightness: Brightness.dark,
        ).copyWith(
          primary: const Color(0xFF3E91FF),
          onPrimary: Colors.white,
          surface: const Color(0xFF000000),
          surfaceDim: const Color(0xFF000000),
          surfaceBright: const Color(0xFF1E1F22),
          surfaceContainerLowest: const Color(0xFF000000),
          surfaceContainerLow: const Color(0xFF121316),
          surfaceContainer: const Color(0xFF1C1D21),
          surfaceContainerHigh: const Color(0xFF25262B),
          surfaceContainerHighest: const Color(0xFF303238),
          onSurface: const Color(0xFFFAFAFA),
          onSurfaceVariant: const Color(0xFFB0B3B8),
          outline: const Color(0xFF3E4047),
          outlineVariant: const Color(0xFF2C2D33),
        );
      case OemStyle.hyperOs:
        return ColorScheme.fromSeed(
          seedColor: const Color(0xFF479BFF),
          brightness: Brightness.dark,
        ).copyWith(
          primary: const Color(0xFF479BFF),
          onPrimary: Colors.white,
          surface: const Color(0xFF0B0D12),
          surfaceDim: const Color(0xFF0B0D12),
          surfaceBright: const Color(0xFF1A1E29),
          surfaceContainerLowest: const Color(0xFF080A0E),
          surfaceContainerLow: const Color(0xFF12151E),
          surfaceContainer: const Color(0xFF181C27),
          surfaceContainerHigh: const Color(0xFF212634),
          surfaceContainerHighest: const Color(0xFF2B3142),
          onSurface: const Color(0xFFF4F6FA),
          onSurfaceVariant: const Color(0xFFA7B0C0),
          outline: const Color(0xFF384054),
          outlineVariant: const Color(0xFF262C3B),
        );
      case OemStyle.stock:
        return ColorScheme.fromSeed(
          seedColor: Colors.white,
          brightness: Brightness.dark,
        ).copyWith(
          surface: Colors.black,
          surfaceDim: Colors.black,
          surfaceBright: const Color(0xFF121212),
          surfaceContainerLowest: Colors.black,
          surfaceContainerLow: const Color(0xFF0A0A0A),
          surfaceContainer: const Color(0xFF121212),
          surfaceContainerHigh: const Color(0xFF1A1A1A),
          surfaceContainerHighest: const Color(0xFF242424),
          onSurface: Colors.white,
          onSurfaceVariant: const Color(0xFFC4C7C5),
          primary: Colors.white,
          onPrimary: Colors.black,
          outline: const Color(0xFF3C4043),
          outlineVariant: const Color(0xFF282A2D),
        );
    }
  }

  // ---------------------------------------------------------------------------
  // Shared UI Design Tokens
  // ---------------------------------------------------------------------------

  double get cardBorderRadius {
    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return 24.0;
      case OemStyle.hyperOs:
        return 20.0;
      case OemStyle.stock:
        return 16.0;
    }
  }

  double get menuBorderRadius {
    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return 24.0;
      case OemStyle.hyperOs:
        return 20.0;
      case OemStyle.stock:
        return 28.0;
    }
  }

  Color cardColor(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return isDark ? const Color(0xFF1C1D21) : const Color(0xFFFFFFFF);
      case OemStyle.hyperOs:
        return isDark ? const Color(0xFF181C27) : const Color(0xFFFFFFFF);
      case OemStyle.stock:
        return isDark
            ? theme.colorScheme.surfaceContainerHigh
            : theme.colorScheme.surfaceContainerLowest;
    }
  }

  Color dividerColor(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.06);
      case OemStyle.hyperOs:
        return isDark
            ? Colors.white.withValues(alpha: 0.07)
            : const Color(0xFF1A1D24).withValues(alpha: 0.06);
      case OemStyle.stock:
        return Theme.of(context).colorScheme.outlineVariant.withValues(
          alpha: isDark ? 0.45 : 0.6,
        );
    }
  }

  Color accentColor(BuildContext context) {
    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF3E91FF)
            : const Color(0xFF0381FE);
      case OemStyle.hyperOs:
        return Theme.of(context).brightness == Brightness.dark
            ? const Color(0xFF479BFF)
            : const Color(0xFF0D84FF);
      case OemStyle.stock:
        return Theme.of(context).colorScheme.primary;
    }
  }

  /// OEM-adaptive decoration for floating context menus (home screen & drawer).
  BoxDecoration contextMenuDecoration(
    BuildContext context, {
    bool forceDark = false,
  }) {
    final isDark = forceDark || Theme.of(context).brightness == Brightness.dark;
    final radius = BorderRadius.circular(menuBorderRadius);

    switch (_effectiveStyle) {
      case OemStyle.oneUi:
        return BoxDecoration(
          color: isDark
              ? const Color(0xEE1E2025)
              : const Color(0xF5FFFFFF),
          borderRadius: radius,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.06),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.14),
              blurRadius: 24,
              offset: const Offset(0, 10),
            ),
          ],
        );
      case OemStyle.hyperOs:
        return BoxDecoration(
          color: isDark
              ? const Color(0xEB171B26)
              : const Color(0xF2F8FAFC),
          borderRadius: radius,
          border: Border.all(
            color: isDark
                ? Colors.white.withValues(alpha: 0.12)
                : const Color(0xFF0D84FF).withValues(alpha: 0.10),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.42 : 0.12),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        );
      case OemStyle.stock:
        final cs = Theme.of(context).colorScheme;
        return BoxDecoration(
          color: isDark
              ? cs.surfaceContainerHigh.withValues(alpha: 0.96)
              : cs.surfaceContainerLowest.withValues(alpha: 0.98),
          borderRadius: radius,
          border: Border.all(
            color: cs.outlineVariant.withValues(alpha: 0.35),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.38 : 0.12),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        );
    }
  }
}

/// Inline section header placed directly above an [OemSettingsCard].
class OemSectionHeader extends StatelessWidget {
  final String title;
  final EdgeInsetsGeometry? padding;
  final Widget? trailing;

  const OemSectionHeader({
    super.key,
    required this.title,
    this.padding,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final oem = OemStyleService.instance;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final Color titleColor;
    final double fontSize;
    final FontWeight fontWeight;
    final double letterSpacing;

    switch (oem.effectiveStyle) {
      case OemStyle.oneUi:
        titleColor = isDark
            ? const Color(0xFF9EA4B0)
            : const Color(0xFF5E636B);
        fontSize = 13.0;
        fontWeight = FontWeight.w600;
        letterSpacing = 0.2;
      case OemStyle.hyperOs:
        titleColor = isDark
            ? const Color(0xFF8C97AB)
            : const Color(0xFF5C6473);
        fontSize = 12.5;
        fontWeight = FontWeight.w600;
        letterSpacing = 0.4;
      case OemStyle.stock:
        titleColor = theme.colorScheme.primary;
        fontSize = 13.0;
        fontWeight = FontWeight.w600;
        letterSpacing = 0.3;
    }

    return Padding(
      padding:
          padding ?? const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                color: titleColor,
                fontSize: fontSize,
                fontWeight: fontWeight,
                letterSpacing: letterSpacing,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Rounded card container grouping related settings rows with optional
/// subtle dividers between items.
class OemSettingsCard extends StatelessWidget {
  final List<Widget> children;
  final EdgeInsetsGeometry? margin;
  final EdgeInsetsGeometry? padding;
  final bool showDividers;

  const OemSettingsCard({
    super.key,
    required this.children,
    this.margin,
    this.padding,
    this.showDividers = true,
  });

  @override
  Widget build(BuildContext context) {
    final oem = OemStyleService.instance;
    final radius = oem.cardBorderRadius;
    final bgColor = oem.cardColor(context);
    final divColor = oem.dividerColor(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final List<Widget> content = [];
    for (int i = 0; i < children.length; i++) {
      content.add(children[i]);
      if (showDividers && i < children.length - 1) {
        content.add(
          Divider(
            height: 1,
            thickness: 0.75,
            indent: 16,
            endIndent: 16,
            color: divColor,
          ),
        );
      }
    }

    return Container(
      margin: margin ?? const EdgeInsets.symmetric(horizontal: 14),
      padding: padding ?? const EdgeInsets.symmetric(vertical: 4),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(radius),
        border: oem.isHyperOs
            ? Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.black.withValues(alpha: 0.04),
              )
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: content,
      ),
    );
  }
}
