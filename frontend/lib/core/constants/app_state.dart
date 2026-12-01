import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/profile_store.dart';
import 'app_strings.dart';

/// Current UI language (EN / KH).
class LangNotifier extends Notifier<AppLang> {
  @override
  AppLang build() => AppLang.km;

  /// Loads the saved language at start-up. Does not write it back.
  void restore(AppLang lang) => state = lang;

  void set(AppLang lang) {
    state = lang;
    persistQuietly(() => ref.read(profileStoreProvider).saveLang(lang));
  }

  void toggle() => set(state == AppLang.km ? AppLang.en : AppLang.km);
}

final langProvider = NotifierProvider<LangNotifier, AppLang>(LangNotifier.new);

/// Translate helper: `ref.tr('sos')`.
extension TrRef on WidgetRef {
  String tr(String key) => AppStrings.of(key, watch(langProvider));

  /// Numbers in the current language's numerals (Khmer digits in KH mode).
  String num(String s) => AppStrings.digits(s, watch(langProvider));
}
