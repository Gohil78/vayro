import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'calls/call_screen.dart';
import 'config.dart';
import 'data/secure_store.dart';
import 'data/update_checker.dart';
import 'data/vayro_app.dart';
import 'i18n/i18n.dart';
import 'push/notifier.dart';
import 'push/push_background.dart';
import 'ui/auth_screen.dart';
import 'ui/home_screen.dart';
import 'ui/profile_setup_screen.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(); // needs google-services.json in the build
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
  } catch (_) {
    // Built without Firebase: the app works, notifications only while it runs.
  }
  await Supabase.initialize(
    url: VayroConfig.supabaseUrl,
    publishableKey: VayroConfig.supabaseKey,
    authOptions: FlutterAuthClientOptions(
      localStorage: SecureSessionStorage(),
      // We refresh tokens ourselves (SessionSync), so the background push
      // isolate and the app share one refresh-token chain.
      autoRefreshToken: false,
      detectSessionInUri: false,
    ),
  );
  final app = VayroApp(Supabase.instance.client);
  await Notifier.init(onTap: (chat) => app.pendingOpen.value = chat);
  final launch = await Notifier.launchChat();
  if (launch != null) app.pendingOpen.value = launch;
  if (Firebase.apps.isNotEmpty) {
    // Foreground: realtime already shows messages live, and an incoming call
    // arrives on the call screen through the realtime inbox. Only ring from
    // the push when no call screen came up within a few seconds.
    FirebaseMessaging.onMessage.listen((m) {
      if (m.data['type'] != 'call') return;
      Future.delayed(const Duration(seconds: 4), () {
        if (app.calls.call == null && app.calls.ended == null) unawaited(handlePushData(m.data));
      });
    });
    // Tapping a notification that Android showed itself (the push's own
    // "notification" part) opens that chat too.
    void openFrom(RemoteMessage m) {
      final chat = m.data['chat'] as String?;
      if (chat != null && chat.isNotEmpty) app.pendingOpen.value = chat;
    }

    FirebaseMessaging.onMessageOpenedApp.listen(openFrom);
    try {
      final first = await FirebaseMessaging.instance.getInitialMessage();
      if (first != null) openFrom(first);
    } catch (_) {}
  }
  try {
    await initializeDateFormatting();
  } catch (_) {}
  await I18n.init();
  final theme = ValueNotifier<ThemeMode>(_themeFrom(await SecureStore.read('vayro.theme')));
  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: app),
      ChangeNotifierProvider.value(value: app.calls),
      ChangeNotifierProvider.value(value: app.status),
      ChangeNotifierProvider.value(value: theme),
      ChangeNotifierProvider.value(value: I18n.lang),
      ChangeNotifierProvider.value(value: UpdateChecker.instance),
    ],
    child: const VayroRoot(),
  ));
  unawaited(app.init());
  // Newer APK on GitHub? (at most every 6 h, silent when offline)
  unawaited(UpdateChecker.instance.check());
}

ThemeMode _themeFrom(String? v) => switch (v) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };

class VayroRoot extends StatelessWidget {
  const VayroRoot({super.key});

  @override
  Widget build(BuildContext context) {
    final mode = context.watch<ValueNotifier<ThemeMode>>().value;
    // A new language redraws every screen (the website reloads the page).
    final lang = context.watch<ValueNotifier<String>>().value;
    return MaterialApp(
      key: ValueKey(lang),
      title: VayroConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: vayroLight,
      darkTheme: vayroDark,
      themeMode: mode,
      // The call screen sits above every page, so a call can ring anywhere.
      builder: (context, child) => Stack(fit: StackFit.expand, children: [child ?? const SizedBox.shrink(), const Positioned.fill(child: CallOverlay())]),
      home: const _Gate(),
    );
  }
}

class _Gate extends StatelessWidget {
  const _Gate();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<VayroApp>();
    switch (app.stage) {
      case AppStage.loading:
        return const _Splash();
      case AppStage.signedOut:
        return const AuthScreen();
      case AppStage.needsProfile:
        return const ProfileSetupScreen();
      case AppStage.blocked:
        return _Blocked(reason: app.blockedReason);
      case AppStage.error:
        return _ErrorScreen(message: app.error ?? 'Something went wrong');
      case AppStage.ready:
        return const HomeScreen();
    }
  }
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.lock_rounded, size: 42),
            const SizedBox(height: 16),
            Text(t('Unlocking your chats…'), style: TextStyle(color: context.vc.muted)),
          ]),
        ),
      );
}

class _ErrorScreen extends StatelessWidget {
  const _ErrorScreen({required this.message});
  final String message;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(t('Could not connect'), style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(message, textAlign: TextAlign.center, style: TextStyle(color: context.vc.muted)),
              const SizedBox(height: 24),
              FilledButton(onPressed: () => context.read<VayroApp>().start(), child: Text(t('Retry'))),
            ]),
          ),
        ),
      );
}

class _Blocked extends StatelessWidget {
  const _Blocked({this.reason});
  final String? reason;
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.lock_rounded, size: 48, color: context.vc.danger),
              const SizedBox(height: 16),
              Text(t('This account is blocked'), style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 8),
              Text(t('Your {app} account has been blocked by the {app} team, so you can’t send or receive messages right now.', {'app': 'Vayro'}),
                  textAlign: TextAlign.center, style: TextStyle(color: context.vc.muted)),
              if (reason != null && reason!.isNotEmpty) ...[const SizedBox(height: 12), Text('${t('Reason:')} $reason', textAlign: TextAlign.center)],
              const SizedBox(height: 24),
              FilledButton(onPressed: () => context.read<VayroApp>().signOut(), child: Text(t('Sign out'))),
            ]),
          ),
        ),
      );
}
