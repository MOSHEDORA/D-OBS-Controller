import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'screens/home_screen.dart';
import 'theme/obs_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: ObsColors.bgDockHeader,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: ObsColors.bgDockHeader,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const DObsControllerApp());
}

class DObsControllerApp extends StatelessWidget {
  const DObsControllerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'D-OBS Controller',
      debugShowCheckedModeBanner: false,
      theme: buildObsTheme(),
      home: const HomeScreen(),
    );
  }
}
