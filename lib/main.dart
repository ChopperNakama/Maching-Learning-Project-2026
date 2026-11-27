import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'src/camera_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // La app analiza el cuadrado central del frame y dibuja las cajas encima
  // del preview; fijar el retrato mantiene esa correspondencia estable.
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const FruitVisionApp());
}

class FruitVisionApp extends StatelessWidget {
  const FruitVisionApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'FrutiScan',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2D843C),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFFBFDF9),
      ),
      home: const CameraScreen(),
    );
  }
}
