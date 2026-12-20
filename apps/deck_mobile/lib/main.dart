import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'src/agent_notifications.dart';
import 'src/app_state.dart';
import 'src/home_screen.dart';
import 'src/pairing_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DeckMobileApp());
}

class DeckMobileApp extends StatefulWidget {
  const DeckMobileApp({super.key});

  @override
  State<DeckMobileApp> createState() => _DeckMobileAppState();
}

class _DeckMobileAppState extends State<DeckMobileApp>
    with WidgetsBindingObserver {
  late final DeckMobileState state;
  late final AgentNotificationSink notifications;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    notifications = LocalAgentNotifications();
    state = DeckMobileState(notifications: notifications);
    state.setAppActive(
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
    );
    unawaited(_restore());
  }

  Future<void> _restore() async {
    await notifications.initialize();
    await state.restore();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycleState) {
    state.setAppActive(lifecycleState == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Helmdeck',
          themeMode: ThemeMode.system,
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          home: state.restoring
              ? const _LaunchScreen()
              : state.hasComputers
              ? HomeScreen(state: state)
              : PairingScreen(state: state),
        );
      },
    );
  }
}

ThemeData _theme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final accent = dark ? const Color(0xff30d158) : const Color(0xff248a3d);
  final surface = dark ? const Color(0xff000000) : const Color(0xfff2f2f7);
  final colors = ColorScheme.fromSeed(
    seedColor: accent,
    brightness: brightness,
    surface: surface,
  );
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: BorderSide(
      color: dark ? const Color(0xff38383a) : const Color(0xffc6c6c8),
      width: 0.5,
    ),
  );
  final base = ThemeData(
    brightness: brightness,
    colorScheme: colors,
    useMaterial3: true,
    platform: TargetPlatform.iOS,
  );
  return ThemeData(
    brightness: brightness,
    colorScheme: colors,
    useMaterial3: true,
    platform: TargetPlatform.iOS,
    scaffoldBackgroundColor: surface,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    cupertinoOverrideTheme: CupertinoThemeData(
      brightness: brightness,
      primaryColor: accent,
      scaffoldBackgroundColor: surface,
      barBackgroundColor: dark
          ? const Color(0xf21c1c1e)
          : const Color(0xf2f9f9f9),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      },
    ),
    textTheme: base.textTheme.copyWith(
      bodyLarge: base.textTheme.bodyLarge?.copyWith(fontSize: 17, height: 1.35),
      bodyMedium: base.textTheme.bodyMedium?.copyWith(
        fontSize: 15,
        height: 1.35,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
      labelLarge: base.textTheme.labelLarge?.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      ),
    ),
    appBarTheme: AppBarTheme(
      centerTitle: true,
      elevation: 0,
      scrolledUnderElevation: 0,
      toolbarHeight: 56,
      backgroundColor: surface,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      titleTextStyle: base.textTheme.titleMedium?.copyWith(
        color: colors.onSurface,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xff1c1c1e) : Colors.white,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: BorderSide(color: colors.primary, width: 1.5),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: dark ? const Color(0xff1c1c1e) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? const Color(0xff1c1c1e) : Colors.white,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
    ),
    dividerTheme: DividerThemeData(
      color: dark ? const Color(0x6638383a) : const Color(0x66c6c6c8),
      thickness: 0.5,
    ),
  );
}

class _LaunchScreen extends StatelessWidget {
  const _LaunchScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 68,
              height: 68,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(
                Icons.layers_rounded,
                size: 38,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 22),
            const SizedBox(
              width: 32,
              child: LinearProgressIndicator(
                borderRadius: BorderRadius.all(Radius.circular(8)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
