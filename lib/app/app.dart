import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/theme/theme.dart';
import 'router.dart';

/// Root BurnDrop widget configuring `MaterialApp.router` and the dark
/// stereo-cabinet theme (`docs/ARCHITECTURE.md` §2).
class BurnDropApp extends ConsumerWidget {
  const BurnDropApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);

    return MaterialApp.router(
      title: 'BurnDrop',
      debugShowCheckedModeBanner: false,
      theme: BurnTheme.dark(),
      darkTheme: BurnTheme.dark(),
      themeMode: ThemeMode.dark,
      routerConfig: router,
    );
  }
}
