import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'features/shops/home_screen.dart';

/// The app: the phone's light or dark theme, and the home screen.
class LocalShopApp extends StatelessWidget {
  const LocalShopApp({super.key, this.themeMode = ThemeMode.system});

  /// Follows the phone's setting; tests set it to check both themes.
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Local Shop',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: themeMode,
      home: const HomeScreen(),
    );
  }
}
