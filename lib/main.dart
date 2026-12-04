import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'app/theme.dart';
import 'providers/compress_state.dart';
import 'providers/convert_state.dart';
import 'providers/settings_state.dart';
import 'pages/home_page.dart';
import 'pages/history_page.dart';
import 'pages/settings_page.dart';
import 'widgets/app_bottom_nav.dart';
import 'widgets/signature_splash.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DiminiApp());
}

class DiminiApp extends StatelessWidget {
  const DiminiApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: themeMode,
      builder: (_, mode, _) => ListenableBuilder(
        listenable: settings,
        builder: (_, _) => MaterialApp(
          title: 'Dimini',
          debugShowCheckedModeBanner: false,
          themeMode: mode,
          theme: buildDiminiTheme(Brightness.light, fontScale: settings.fontScale),
          darkTheme: buildDiminiTheme(Brightness.dark, fontScale: settings.fontScale),
          builder: (context, child) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
            ));
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(settings.fontScale),
              ),
              child: child!,
            );
          },
          home: const MainShell(),
        ),
      ),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;
  bool _splashDone = false;
  bool _contentVisible = false;

  @override
  void initState() {
    super.initState();
    compressState.init();
    convertState.init();
    compressState.listenSharedFiles();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Scaffold(
          bottomNavigationBar: AnimatedOpacity(
            duration: const Duration(milliseconds: 500),
            opacity: _contentVisible ? 1 : 0,
            child: AppBottomNav(index: _index, onTap: (i) => setState(() => _index = i)),
          ),
          body: IndexedStack(
            index: _index,
            children: [
              HomePage(contentVisible: _contentVisible),
              const HistoryPage(),
              const SettingsPage(),
            ],
          ),
        ),
        if (!_splashDone)
          SignatureSplash(
            onShrinkStarted: () => setState(() => _contentVisible = true),
            onFinished: () => setState(() => _splashDone = true),
          ),
      ],
    );
  }
}
