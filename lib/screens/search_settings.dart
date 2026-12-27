import 'package:flutter/material.dart';
import 'package:swavoti/widgets/oem_svg_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:swavoti/services/oem_style_service.dart';
import 'package:swavoti/widgets/search_widget.dart';
import 'package:swavoti/screens/browser_selection.dart';

class SearchSettingsScreen extends StatefulWidget {
  const SearchSettingsScreen({super.key});

  @override
  State<SearchSettingsScreen> createState() => _SearchSettingsScreenState();
}

class _SearchSettingsScreenState extends State<SearchSettingsScreen> {
  bool _showSearchWidget = true;
  String _colorVariant = 'surface_high';

  static const _colorOptions = <({String key, String label})>[
    (key: 'surface_high', label: 'Surface High'),
    (key: 'surface_highest', label: 'Surface Highest'),
    (key: 'primary_container', label: 'Primary'),
    (key: 'secondary_container', label: 'Secondary'),
    (key: 'tertiary_container', label: 'Tertiary'),
    (key: 'inverse_surface', label: 'Inverse'),
  ];

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    SearchWidget.syncFromPrefs(prefs);

    if (mounted) {
      setState(() {
        _showSearchWidget = SearchWidget.isVisible;
        _colorVariant = SearchWidget.colorVariant;
      });
    }
  }

  Future<void> _toggleSearchWidget(bool value) async {
    await SearchWidget.setVisible(value);
    if (mounted) {
      setState(() => _showSearchWidget = value);
    }
  }

  Future<void> _setColorVariant(String variant) async {
    await SearchWidget.setColorVariant(variant);
    if (mounted) {
      setState(() => _colorVariant = variant);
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
          title: 'Search Bar Settings',
          icon: OemSvgIconKind.search,
        ),
        backgroundColor: cs.surface,
        surfaceTintColor: Colors.transparent,
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          const OemSectionHeader(title: 'Preview'),
          OemSettingsCard(
            showDividers: false,
            padding: const EdgeInsets.all(16),
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(
                    (oem.cardBorderRadius - 6).clamp(10.0, 20.0),
                  ),
                ),
                child: PointerInterceptor(child: SearchWidget(onRemove: () {})),
              ),
            ],
          ),
          const OemSectionHeader(title: 'Search bar'),
          OemSettingsCard(
            children: [
              SwitchListTile(
                secondary: Icon(Icons.search_rounded, color: accent),
                title: const Text('Show Search Bar'),
                subtitle: const Text('Display search widget on home screen'),
                activeThumbColor: oem.isOneUi ? Colors.white : null,
                activeTrackColor: accent,
                value: _showSearchWidget,
                onChanged: _toggleSearchWidget,
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Color Variant',
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      oem.isStock
                          ? 'Material 3 dynamic color style'
                          : '${oem.effectiveStyle.displayName} surface style',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _colorOptions.map((opt) {
                        final swatchColor = SearchWidget.resolveBackgroundColor(
                          cs,
                          opt.key,
                        );
                        final selected = _colorVariant == opt.key;
                        return ChoiceChip(
                          selected: selected,
                          selectedColor: accent.withValues(alpha: 0.18),
                          onSelected: (_) => _setColorVariant(opt.key),
                          avatar: Container(
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: swatchColor,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: cs.outline.withValues(alpha: 0.5),
                                width: 1,
                              ),
                            ),
                          ),
                          label: Text(opt.label),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const OemSectionHeader(title: 'Browser'),
          OemSettingsCard(
            children: [
              ListTile(
                leading: Icon(Icons.language_rounded, color: accent),
                title: const Text('Default Browser'),
                subtitle: const Text('Choose app to open search results'),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                onTap: () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => const BrowserSelectionScreen(),
                    ),
                  );
                  _loadSettings();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// Simple wrapper to absorb taps in preview
class PointerInterceptor extends StatelessWidget {
  final Widget child;
  const PointerInterceptor({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return AbsorbPointer(absorbing: true, child: child);
  }
}
