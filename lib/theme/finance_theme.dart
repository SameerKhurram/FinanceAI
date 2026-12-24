import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

class FinanceTheme {
  static const primary = Color(0xFF00BFA5);
  static const secondary = Color(0xFF2196F3);
  static const text = Color(0xFF1E293B);
  static const scrim = Color(0x52000000);
  static const brandGradient = LinearGradient(
    colors: [primary, secondary],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  // Darken the same brand colors behind white text for contrast.
  static final readablePrimary = Color.alphaBlend(scrim, primary);
  static final actionGradient = LinearGradient(
    colors: [
      Color.alphaBlend(scrim, primary),
      Color.alphaBlend(scrim, secondary),
    ],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static ThemeData build(BuildContext context) => ThemeData(
    colorScheme: ColorScheme.fromSeed(seedColor: primary),
    textTheme: GoogleFonts.interTextTheme(Theme.of(context).textTheme),
    useMaterial3: true,
    scaffoldBackgroundColor: Colors.white,
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: readablePrimary,
        foregroundColor: Colors.white,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: readablePrimary,
        foregroundColor: Colors.white,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: readablePrimary,
        side: BorderSide(color: readablePrimary),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: readablePrimary),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      focusColor: primary.withValues(alpha: 0.08),
      activeIndicatorBorder: BorderSide(color: readablePrimary, width: 2),
      outlineBorder: BorderSide(color: primary.withValues(alpha: 0.55)),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: readablePrimary,
      indicatorColor: readablePrimary,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              !states.contains(WidgetState.disabled) &&
                  states.contains(WidgetState.selected)
              ? readablePrimary
              : null,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              !states.contains(WidgetState.disabled) &&
                  states.contains(WidgetState.selected)
              ? primary.withValues(alpha: 0.12)
              : null,
        ),
      ),
    ),
  );
}

/// Used on pages with a title. Home keeps its existing header.
class FinanceGradientAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  const FinanceGradientAppBar({
    super.key,
    this.title,
    this.leading,
    this.actions,
    this.centerTitle,
    this.automaticallyImplyLeading = true,
  });

  final Widget? title;
  final Widget? leading;
  final List<Widget>? actions;
  final bool? centerTitle;
  final bool automaticallyImplyLeading;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) => AppBar(
    title: title,
    leading: leading,
    actions: actions,
    centerTitle: centerTitle,
    automaticallyImplyLeading: automaticallyImplyLeading,
    backgroundColor: FinanceTheme.readablePrimary,
    foregroundColor: Colors.white,
    iconTheme: const IconThemeData(color: Colors.white),
    actionsIconTheme: const IconThemeData(color: Colors.white),
    elevation: 0,
    scrolledUnderElevation: 0,
    systemOverlayStyle: SystemUiOverlayStyle.light,
    flexibleSpace: const DecoratedBox(
      decoration: BoxDecoration(gradient: FinanceTheme.brandGradient),
      child: ColoredBox(color: FinanceTheme.scrim),
    ),
  );
}
