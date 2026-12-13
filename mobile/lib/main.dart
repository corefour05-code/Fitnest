import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Inter / Space Grotesk are fetched and cached by google_fonts. To ship them offline, add the .ttf files
  // under assets/google_fonts/ (see docs/mobile.md); google_fonts then uses the bundled copies.
  final prefs = await SharedPreferences.getInstance();
  runApp(ProviderScope(
    overrides: [sharedPrefsProvider.overrideWithValue(prefs)],
    child: const FitnestApp(),
  ));
}
