import 'dart:async';

import 'package:flutter/material.dart';

import 'src/agent_notifications.dart';
import 'src/app_state.dart';
import 'src/deck_theme.dart';
import 'src/home_screen.dart';
import 'src/keyboard.dart';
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
          theme: deckTheme(Brightness.light),
          darkTheme: deckTheme(Brightness.dark),
          builder: hideKeyboardOnTapOutside,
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
