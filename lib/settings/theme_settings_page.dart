import 'package:flutter/material.dart';
import '../theme/theme.dart';
import '../theme/theme_controller.dart';

class ThemeSettingsPage extends StatelessWidget {
  const ThemeSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: appThemeController,
      builder: (context, _) {
        final dark = appThemeController.mode == ThemeMode.dark;
        return Scaffold(
          appBar: AppBar(title: const Text('Themes')),
          body: ListView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            children: [
              Text(
                'Choose your app appearance',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Both themes use soft, rounded clay-style surfaces.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withOpacity(0.68),
                ),
              ),
              const SizedBox(height: AppSpacing.xl),
              _themeTile(
                context,
                icon: Icons.light_mode_rounded,
                title: 'Light Theme',
                subtitle: 'Soft lavender surfaces',
                selected: !dark,
                onChanged: (value) {
                  if (value) appThemeController.setMode(ThemeMode.light);
                },
              ),
              const SizedBox(height: AppSpacing.md),
              _themeTile(
                context,
                icon: Icons.dark_mode_rounded,
                title: 'Dark Theme',
                subtitle: 'Pure black canvas with raised charcoal cards',
                selected: dark,
                onChanged: (value) {
                  if (value) appThemeController.setMode(ThemeMode.dark);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _themeTile(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required bool selected,
    required ValueChanged<bool> onChanged,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainerHighest,
      elevation: 2,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.xlRadius,
        side: BorderSide(
          color: selected
              ? theme.colorScheme.primary.withOpacity(0.65)
              : theme.colorScheme.outlineVariant,
          width: selected ? 1.4 : 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SwitchListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.xs,
        ),
        secondary: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: AppColors.accentSoft,
            borderRadius: AppRadius.mdRadius,
          ),
          child: Icon(icon, color: theme.colorScheme.primary),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Text(subtitle),
        value: selected,
        onChanged: onChanged,
      ),
    );
  }
}
