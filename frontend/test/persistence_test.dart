import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:songkrous/core/constants/app_state.dart';
import 'package:songkrous/core/constants/app_strings.dart';
import 'package:songkrous/core/state/auth_state.dart';
import 'package:songkrous/core/state/bootstrap.dart';
import 'package:songkrous/core/state/profile_store.dart';

Uint8List _png(int n) =>
    Uint8List.fromList(List.generate(64, (i) => (i + n) % 256));

/// A store over a real prefs instance and a real temp directory.
Future<(PrefsProfileStore, Directory)> _open([
  Map<String, Object> initial = const {},
  Directory? dir,
]) async {
  SharedPreferences.setMockInitialValues(initial);
  final prefs = await SharedPreferences.getInstance();
  final d = dir ?? await Directory.systemTemp.createTemp('songkrous_profile');
  if (dir == null) addTearDown(() => d.delete(recursive: true));
  return (PrefsProfileStore(prefs, () async => d), d);
}

void main() {
  group('PrefsProfileStore', () {
    test('an empty store loads a guest profile and no language', () async {
      final (s, _) = await _open();
      final p = await s.loadProfile();
      expect(p.isLoggedIn, isFalse);
      expect(p.phone, '');
      expect(p.avatar, isNull);
      expect(await s.loadLang(), isNull);
    });

    test('login, phone, channel and preset avatar survive a restart', () async {
      final (s, d) = await _open();
      await s.saveProfile(
        const AuthProfile(
          phone: '12855706',
          channel: OtpChannel.whatsapp,
          isLoggedIn: true,
          avatar: PresetAvatar(3),
        ),
      );
      // "Restart": a new store over the same prefs and directory.
      final prefs = await SharedPreferences.getInstance();
      final p = await PrefsProfileStore(prefs, () async => d).loadProfile();
      expect(p.isLoggedIn, isTrue);
      expect(p.phone, '12855706');
      expect(p.channel, OtpChannel.whatsapp);
      expect(p.avatar, const PresetAvatar(3));
    });

    test('a photo avatar is written to a file and read back', () async {
      final (s, d) = await _open();
      final bytes = _png(7);
      await s.saveProfile(
        AuthProfile(phone: '1', isLoggedIn: true, avatar: PhotoAvatar(bytes)),
      );
      expect(
        File('${d.path}/${PrefsProfileStore.photoFileName}').existsSync(),
        isTrue,
      );

      final prefs = await SharedPreferences.getInstance();
      final p = await PrefsProfileStore(prefs, () async => d).loadProfile();
      expect((p.avatar as PhotoAvatar).bytes, bytes);
    });

    test('switching photo to preset deletes the photo file', () async {
      final (s, d) = await _open();
      await s.saveProfile(
        AuthProfile(phone: '1', isLoggedIn: true, avatar: PhotoAvatar(_png(1))),
      );
      await s.saveProfile(
        const AuthProfile(
          phone: '1',
          isLoggedIn: true,
          avatar: PresetAvatar(0),
        ),
      );
      expect(
        File('${d.path}/${PrefsProfileStore.photoFileName}').existsSync(),
        isFalse,
      );
      expect((await s.loadProfile()).avatar, const PresetAvatar(0));
    });

    test('a phone typed before the code is accepted is not saved', () async {
      final (s, _) = await _open();
      await s.saveProfile(const AuthProfile(phone: '12855706'));
      final p = await s.loadProfile();
      expect(p.phone, '');
      expect(p.isLoggedIn, isFalse);
    });

    test('clearProfile wipes everything but keeps the language', () async {
      final (s, d) = await _open();
      await s.saveLang(AppLang.en);
      await s.saveProfile(
        AuthProfile(
          phone: '12855706',
          isLoggedIn: true,
          channel: OtpChannel.whatsapp,
          avatar: PhotoAvatar(_png(2)),
        ),
      );
      await s.clearProfile();

      final p = await s.loadProfile();
      expect(p.isLoggedIn, isFalse);
      expect(p.phone, '');
      expect(p.avatar, isNull);
      expect(p.channel, OtpChannel.sms);
      expect(
        File('${d.path}/${PrefsProfileStore.photoFileName}').existsSync(),
        isFalse,
      );
      expect(await s.loadLang(), AppLang.en);
    });

    test('corrupt or inconsistent storage degrades to a guest', () async {
      // Says logged in but has no phone; unknown channel; photo flag, no file.
      final (s, _) = await _open({
        'profile.loggedIn': true,
        'profile.channel': 'carrier-pigeon',
        'profile.hasPhoto': true,
        'app.lang': 'fr',
      });
      final p = await s.loadProfile();
      expect(p.isLoggedIn, isFalse);
      expect(p.channel, OtpChannel.sms);
      expect(p.avatar, isNull);
      expect(await s.loadLang(), isNull);
    });

    test('quick successive saves land in order', () async {
      final (s, _) = await _open();
      for (var i = 0; i < 5; i++) {
        s.saveProfile(
          AuthProfile(phone: '1', isLoggedIn: true, avatar: PresetAvatar(i)),
        );
      }
      await s.saveProfile(
        const AuthProfile(
          phone: '1',
          isLoggedIn: true,
          avatar: PresetAvatar(9),
        ),
      );
      expect((await s.loadProfile()).avatar, const PresetAvatar(9));
    });
  });

  group('notifiers + bootstrap', () {
    test('changes are saved and bootstrapContainer restores them', () async {
      final (store, _) = await _open();
      final c1 = await bootstrapContainer(store: store);
      addTearDown(c1.dispose);

      c1.read(langProvider.notifier).set(AppLang.en);
      final auth = c1.read(authProfileProvider.notifier);
      auth.setPhone('12 855 706');
      auth.setChannel(OtpChannel.whatsapp);
      auth.markLoggedIn();
      auth.setAvatar(const PresetAvatar(2));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final c2 = await bootstrapContainer(store: store); // next launch
      addTearDown(c2.dispose);
      final p = c2.read(authProfileProvider);
      expect(p.isLoggedIn, isTrue);
      expect(p.phone, '12855706');
      expect(p.channel, OtpChannel.whatsapp);
      expect(p.avatar, const PresetAvatar(2));
      expect(c2.read(langProvider), AppLang.en);
    });

    test('toggle saves the language', () async {
      final (store, _) = await _open();
      final c = await bootstrapContainer(store: store);
      addTearDown(c.dispose);
      final before = c.read(langProvider);
      c.read(langProvider.notifier).toggle();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await store.loadLang(), isNot(before));
    });

    test('log out clears memory and storage', () async {
      final (store, d) = await _open();
      final c = await bootstrapContainer(store: store);
      addTearDown(c.dispose);
      final auth = c.read(authProfileProvider.notifier);
      auth.setPhone('12855706');
      auth.markLoggedIn();
      auth.setAvatar(PhotoAvatar(_png(5)));
      await Future<void>.delayed(const Duration(milliseconds: 50));

      auth.logOut();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(c.read(authProfileProvider).isLoggedIn, isFalse);
      final next = await bootstrapContainer(store: store);
      addTearDown(next.dispose);
      expect(next.read(authProfileProvider).isLoggedIn, isFalse);
      expect(next.read(authProfileProvider).phone, '');
      expect(next.read(authProfileProvider).avatar, isNull);
      expect(
        File('${d.path}/${PrefsProfileStore.photoFileName}').existsSync(),
        isFalse,
      );
    });

    test('a store that throws never breaks the notifiers', () async {
      final c = ProviderContainer(
        overrides: [profileStoreProvider.overrideWithValue(_Broken())],
      );
      addTearDown(c.dispose);
      c.read(authProfileProvider.notifier).markLoggedIn();
      c.read(authProfileProvider.notifier).logOut();
      c.read(langProvider.notifier).toggle();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.read(authProfileProvider).isLoggedIn, isFalse);
    });

    test('restore does not write back', () async {
      final spy = _Spy();
      final c = ProviderContainer(
        overrides: [profileStoreProvider.overrideWithValue(spy)],
      );
      addTearDown(c.dispose);
      c
          .read(authProfileProvider.notifier)
          .restore(const AuthProfile(phone: '1', isLoggedIn: true));
      c.read(langProvider.notifier).restore(AppLang.en);
      expect(spy.writes, 0);
    });
  });
}

class _Broken extends MemoryProfileStore {
  @override
  Future<void> saveProfile(AuthProfile profile) async =>
      throw StateError('disk full');
  @override
  Future<void> saveLang(AppLang lang) async => throw StateError('disk full');
  @override
  Future<void> clearProfile() async => throw StateError('disk full');
}

class _Spy extends MemoryProfileStore {
  int writes = 0;
  @override
  Future<void> saveProfile(AuthProfile profile) async => writes++;
  @override
  Future<void> saveLang(AppLang lang) async => writes++;
}
