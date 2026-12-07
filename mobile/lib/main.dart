import 'package:material_ui/material_ui.dart';

import 'core/theme.dart';
import 'home_page.dart';

void main() => runApp(const ToNoRangoApp());

class ToNoRangoApp extends StatelessWidget {
  const ToNoRangoApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'To-No-Rango',
    debugShowCheckedModeBanner: false,
    theme: appTheme(),
    // Android draws behind its navigation bar; keep the last line and button of every screen above it.
    builder: (context, child) => ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(top: false, child: child!),
    ),
    home: const HomePage(),
  );
}
