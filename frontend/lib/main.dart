import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/constants/app_state.dart';
import 'core/constants/app_strings.dart';
import 'core/router/app_router.dart';
import 'core/router/app_routes.dart';
import 'core/state/auth_state.dart';
import 'core/state/bootstrap.dart';
import 'core/state/location_state.dart';
import 'core/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // Restore the saved profile, login and language before the first frame.
  final container = await bootstrapContainer();
  if (container.read(authProfileProvider).isLoggedIn) {
    // A returning user skips splash and onboarding.
    appRouter.go(AppRoutes.home);
    unawaited(container.read(locationProvider.notifier).restoreIfGranted());
  }
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SongkrousApp(),
    ),
  );
}

class SongkrousApp extends ConsumerWidget {
  const SongkrousApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(langProvider);
    return MaterialApp.router(
      title: 'SONGKROUS',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      locale: Locale(lang == AppLang.km ? 'km' : 'en'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('km'), Locale('en')],
      routerConfig: appRouter,
    );
  }
}
