import 'package:flutter/material.dart';

import 'src/main_window.dart';

void main() {
  runApp(const ArdestanApp());
}

/// Ardestan-IDE - Flutter port of the Java Swing patching IDE.
class ArdestanApp extends StatelessWidget {
  const ArdestanApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Ardestan-IDE',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF2046F0)),
        useMaterial3: true,
      ),
      home: const MainWindow(),
    );
  }
}
