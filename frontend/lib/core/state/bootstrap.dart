import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants/app_state.dart';
import 'auth_state.dart';
import 'profile_store.dart';

/// Builds the app's [ProviderContainer] with the saved profile, login state
/// and language already restored, so the first frame is already correct.
Future<ProviderContainer> bootstrapContainer({ProfileStore? store}) async {
  final s = store ?? await PrefsProfileStore.open();
  final container = ProviderContainer(
    overrides: [profileStoreProvider.overrideWithValue(s)],
  );
  final profile = await s.loadProfile();
  final lang = await s.loadLang();
  container.read(authProfileProvider.notifier).restore(profile);
  if (lang != null) container.read(langProvider.notifier).restore(lang);
  return container;
}
