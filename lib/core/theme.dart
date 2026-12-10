import 'package:material_ui/material_ui.dart';

/// The app's colours and type, in one place. The Figma screens (FIL-146) will
/// replace the seed colour with the design's own.
abstract final class AppTheme {
  static const Color seed = Color(0xFF0B8A76);

  static final ThemeData light = _theme(Brightness.light);
  static final ThemeData dark = _theme(Brightness.dark);

  static ThemeData _theme(Brightness brightness) {
    return ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: brightness,
      ),
      visualDensity: VisualDensity.standard,
    );
  }
}
