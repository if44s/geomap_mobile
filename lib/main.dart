import 'package:flutter/material.dart';

import 'core/theme/app_theme.dart';
import 'data/services/supabase_client_service.dart';
import 'data/sync/app_state.dart';
import 'screens/auth/login_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SupabaseClientService.instance.initializeIfConfigured();
  runApp(const GeoMapApp());
}

class GeoMapApp extends StatefulWidget {
  const GeoMapApp({super.key});

  @override
  State<GeoMapApp> createState() => _GeoMapAppState();
}

class _GeoMapAppState extends State<GeoMapApp> {
  final AppState _appState = AppState();
  late final Future<void> _settingsLoad;

  @override
  void initState() {
    super.initState();
    _settingsLoad = _appState.loadLocalSettings();
  }

  @override
  void dispose() {
    _appState.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: _settingsLoad,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return MaterialApp(
            theme: AppTheme.buildLightTheme(),
            darkTheme: AppTheme.buildDarkTheme(),
            home: Scaffold(
              body: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Setelan lokal gagal dimuat: ${snapshot.error}',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return MaterialApp(
            theme: AppTheme.buildLightTheme(),
            darkTheme: AppTheme.buildDarkTheme(),
            home: const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            ),
          );
        }

        return AppScope(
          notifier: _appState,
          child: ListenableBuilder(
            listenable: _appState,
            builder: (context, _) => MaterialApp(
              title: 'GeoMap Mobile',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.buildLightTheme(),
              darkTheme: AppTheme.buildDarkTheme(),
              themeMode: _appState.themeMode,
              home: const LoginScreen(),
            ),
          ),
        );
      },
    );
  }
}
