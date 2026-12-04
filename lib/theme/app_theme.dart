import 'package:flutter/material.dart';
import 'app_colors.dart';
import 'app_text_styles.dart';
import 'app_dimens.dart';
import 'app_theme_extension.dart';

class AppTheme {
  AppTheme._();

  static ThemeData get dark => _build(isDark: true);
  static ThemeData get light => _build(isDark: false);

  static ThemeData _build({required bool isDark}) {
    final background = isDark ? AppColors.background : AppColors.backgroundLight;
    final surface = isDark ? AppColors.surface : AppColors.surfaceLight;
    final elevatedSurface = isDark
        ? AppColors.surfaceElevated
        : AppColors.surfaceElevatedLight;
    final highlightedSurface = isDark
        ? AppColors.surfaceHighlight
        : AppColors.surfaceHighlightLight;
    final primaryText = isDark
        ? AppColors.textPrimary
        : AppColors.textPrimaryLight;
    final secondaryText = isDark
        ? AppColors.textSecondary
        : AppColors.textSecondaryLight;
    final tertiaryText = isDark
        ? AppColors.textTertiary
        : AppColors.textTertiaryLight;
    final border = isDark ? AppColors.border : AppColors.borderLight;
    final primary = isDark ? AppColors.accent : AppColors.accentMuted;
    final onPrimary = isDark ? AppColors.textOnAccent : Colors.white;

    final colorScheme = isDark
        ? ColorScheme.dark(
            primary: AppColors.accent,
            onPrimary: AppColors.textOnAccent,
            secondary: AppColors.accent,
            onSecondary: AppColors.textOnAccent,
            surface: surface,
            onSurface: primaryText,
            error: AppColors.error,
            onError: Colors.white,
            outline: border,
            outlineVariant: AppColors.divider,
            surfaceContainerLowest: background,
            surfaceContainerLow: surface,
            surfaceContainer: surface,
            surfaceContainerHigh: elevatedSurface,
            surfaceContainerHighest: highlightedSurface,
          )
        : ColorScheme.light(
            primary: AppColors.accentMuted,
            onPrimary: Colors.white,
            secondary: AppColors.accentMuted,
            onSecondary: Colors.white,
            surface: surface,
            onSurface: primaryText,
            error: AppColors.error,
            onError: Colors.white,
            outline: border,
            outlineVariant: AppColors.dividerLight,
            surfaceContainerLowest: background,
            surfaceContainerLow: surface,
            surfaceContainer: surface,
            surfaceContainerHigh: elevatedSurface,
            surfaceContainerHighest: highlightedSurface,
          );

    final bodyTextTheme = _textTheme(primaryText, secondaryText);
    final clayShape = RoundedRectangleBorder(
      borderRadius: AppRadius.xlRadius,
      side: BorderSide(color: border, width: 0.8),
    );

    return ThemeData(
      useMaterial3: true,
      brightness: isDark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: background,
      colorScheme: colorScheme,
      splashColor: primary.withOpacity(0.09),
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      dividerColor: isDark ? AppColors.divider : AppColors.dividerLight,
      fontFamily: AppTextStyles.bodyMedium.fontFamily,
      textTheme: bodyTextTheme,

      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: primaryText,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleTextStyle: AppTextStyles.h2.copyWith(color: primaryText),
        iconTheme: IconThemeData(color: primaryText, size: AppIconSize.lg),
      ),

      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: surface,
        selectedItemColor: primary,
        unselectedItemColor: tertiaryText,
        showUnselectedLabels: true,
        type: BottomNavigationBarType.fixed,
        elevation: 8,
        selectedLabelStyle: AppTextStyles.captionBold,
        unselectedLabelStyle: AppTextStyles.caption,
      ),

      navigationBarTheme: NavigationBarThemeData(
        height: 74,
        backgroundColor: surface,
        indicatorColor: AppColors.accentSoft,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return AppTextStyles.caption.copyWith(
            color: selected ? primary : tertiaryText,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? primary : tertiaryText,
            size: AppIconSize.lg,
          );
        }),
      ),

      cardTheme: CardThemeData(
        color: surface,
        elevation: 5,
        shadowColor: AppColors.shadow,
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: clayShape,
      ),

      dialogTheme: DialogThemeData(
        backgroundColor: elevatedSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 14,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.xlRadius,
          side: BorderSide(color: border, width: 0.8),
        ),
        titleTextStyle: AppTextStyles.h3.copyWith(color: primaryText),
        contentTextStyle: AppTextStyles.bodyRegular.copyWith(color: secondaryText),
      ),

      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: elevatedSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 14,
        showDragHandle: true,
        dragHandleColor: tertiaryText.withOpacity(0.55),
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
          side: BorderSide(color: border, width: 0.8),
        ),
      ),

      snackBarTheme: SnackBarThemeData(
        backgroundColor: highlightedSurface,
        contentTextStyle: AppTextStyles.bodyMedium.copyWith(color: primaryText),
        behavior: SnackBarBehavior.floating,
        elevation: 8,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.lgRadius,
          side: BorderSide(color: border, width: 0.8),
        ),
        actionTextColor: primary,
      ),

      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevatedSurface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg,
          vertical: AppSpacing.md + 2,
        ),
        hintStyle: AppTextStyles.bodyRegular.copyWith(color: tertiaryText),
        labelStyle: AppTextStyles.bodyRegular.copyWith(color: secondaryText),
        floatingLabelStyle: AppTextStyles.labelMedium.copyWith(color: primary),
        errorStyle: AppTextStyles.caption.copyWith(color: AppColors.error),
        prefixIconColor: tertiaryText,
        suffixIconColor: tertiaryText,
        border: OutlineInputBorder(
          borderRadius: AppRadius.lgRadius,
          borderSide: BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: AppRadius.lgRadius,
          borderSide: BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppRadius.lgRadius,
          borderSide: BorderSide(color: primary, width: 1.6),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: AppRadius.lgRadius,
          borderSide: const BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: AppRadius.lgRadius,
          borderSide: const BorderSide(color: AppColors.error, width: 1.6),
        ),
      ),

      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          disabledBackgroundColor: primary.withOpacity(0.28),
          disabledForegroundColor: tertiaryText,
          elevation: 6,
          shadowColor: AppColors.shadow,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md + 2,
          ),
          textStyle: AppTextStyles.labelLarge,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.lgRadius),
        ),
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primary,
          foregroundColor: onPrimary,
          disabledBackgroundColor: primary.withOpacity(0.28),
          disabledForegroundColor: tertiaryText,
          elevation: 5,
          shadowColor: AppColors.shadow,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md + 2,
          ),
          textStyle: AppTextStyles.labelLarge,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.lgRadius),
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primaryText,
          side: BorderSide(color: border, width: 1.1),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md + 2,
          ),
          textStyle: AppTextStyles.labelLarge,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.lgRadius),
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primary,
          textStyle: AppTextStyles.labelLarge,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
        ),
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: primary,
        foregroundColor: onPrimary,
        elevation: 8,
        highlightElevation: 11,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.lgRadius),
      ),

      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: primaryText,
          shape: RoundedRectangleBorder(borderRadius: AppRadius.mdRadius),
        ),
      ),

      listTileTheme: ListTileThemeData(
        iconColor: secondaryText,
        textColor: primaryText,
        selectedColor: primary,
        selectedTileColor: AppColors.accentSoft,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.lgRadius),
        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
      ),

      popupMenuTheme: PopupMenuThemeData(
        color: elevatedSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 10,
        textStyle: AppTextStyles.bodyMedium.copyWith(color: primaryText),
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.lgRadius,
          side: BorderSide(color: border, width: 0.8),
        ),
      ),

      drawerTheme: DrawerThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 12,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.horizontal(
            right: Radius.circular(AppRadius.xl),
          ),
        ),
      ),

      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: highlightedSurface,
          borderRadius: AppRadius.mdRadius,
          border: Border.all(color: border, width: 0.8),
        ),
        textStyle: AppTextStyles.caption.copyWith(color: primaryText),
      ),

      chipTheme: ChipThemeData(
        backgroundColor: elevatedSurface,
        selectedColor: AppColors.accentSoft,
        labelStyle: AppTextStyles.labelMedium.copyWith(color: primaryText),
        secondaryLabelStyle: AppTextStyles.labelMedium.copyWith(color: primary),
        side: BorderSide(color: border, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: AppRadius.pillRadius),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: primary,
        linearTrackColor: highlightedSurface,
        circularTrackColor: highlightedSurface,
      ),

      sliderTheme: SliderThemeData(
        activeTrackColor: primary,
        inactiveTrackColor: highlightedSurface,
        thumbColor: primary,
        overlayColor: primary.withOpacity(0.15),
        trackHeight: 5,
      ),

      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? onPrimary
              : tertiaryText,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? primary
              : highlightedSurface,
        ),
        trackOutlineColor: WidgetStatePropertyAll(border),
      ),

      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? primary
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(onPrimary),
        side: BorderSide(color: border, width: 1.2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),

      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? primary
              : tertiaryText,
        ),
      ),

      tabBarTheme: TabBarThemeData(
        labelColor: primary,
        unselectedLabelColor: tertiaryText,
        indicatorColor: primary,
        dividerColor: Colors.transparent,
        labelStyle: AppTextStyles.labelMedium,
        unselectedLabelStyle: AppTextStyles.labelMedium.copyWith(
          fontWeight: FontWeight.w400,
        ),
      ),

      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: surface,
        indicatorColor: AppColors.accentSoft,
        selectedIconTheme: IconThemeData(color: primary),
        unselectedIconTheme: IconThemeData(color: tertiaryText),
        selectedLabelTextStyle: AppTextStyles.captionBold.copyWith(color: primary),
        unselectedLabelTextStyle: AppTextStyles.caption.copyWith(color: tertiaryText),
      ),

      dividerTheme: DividerThemeData(
        color: isDark ? AppColors.divider : AppColors.dividerLight,
        thickness: 1,
        space: 1,
      ),

      textSelectionTheme: TextSelectionThemeData(
        cursorColor: primary,
        selectionColor: primary.withOpacity(0.24),
        selectionHandleColor: primary,
      ),

      extensions: [isDark ? AppThemeExtension.dark : AppThemeExtension.light],
    );
  }

  static TextTheme _textTheme(Color primary, Color secondary) {
    return TextTheme(
      displayLarge: AppTextStyles.displayLarge.copyWith(color: primary),
      displayMedium: AppTextStyles.displayMedium.copyWith(color: primary),
      headlineLarge: AppTextStyles.h1.copyWith(color: primary),
      headlineMedium: AppTextStyles.h2.copyWith(color: primary),
      headlineSmall: AppTextStyles.h3.copyWith(color: primary),
      bodyLarge: AppTextStyles.bodyLarge.copyWith(color: primary),
      bodyMedium: AppTextStyles.bodyMedium.copyWith(color: primary),
      bodySmall: AppTextStyles.bodyRegular.copyWith(color: secondary),
      labelLarge: AppTextStyles.labelLarge.copyWith(color: primary),
      labelMedium: AppTextStyles.labelMedium.copyWith(color: secondary),
      labelSmall: AppTextStyles.caption.copyWith(color: secondary),
    );
  }
}
