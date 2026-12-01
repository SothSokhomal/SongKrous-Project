import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_strings.dart';
import 'auth_state.dart';

/// Where the profile, login state and language survive an app restart.
///
/// Implementations must never throw into the UI: a failed read yields an
/// empty profile, a failed write is dropped (the app keeps working in memory).
abstract class ProfileStore {
  Future<AuthProfile> loadProfile();
  Future<AppLang?> loadLang();

  Future<void> saveProfile(AuthProfile profile);
  Future<void> saveLang(AppLang lang);

  /// Log out: forget phone, channel, login flag and picture. The language is a
  /// device preference and stays.
  Future<void> clearProfile();
}

/// Keeps nothing on disk. The default, so tests and previews are hermetic.
class MemoryProfileStore implements ProfileStore {
  AuthProfile _profile = const AuthProfile();
  AppLang? _lang;

  @override
  Future<AuthProfile> loadProfile() async => _profile;
  @override
  Future<AppLang?> loadLang() async => _lang;
  @override
  Future<void> saveProfile(AuthProfile profile) async => _profile = profile;
  @override
  Future<void> saveLang(AppLang lang) async => _lang = lang;
  @override
  Future<void> clearProfile() async => _profile = const AuthProfile();
}

/// Disk-backed store.
///
/// Small values live in [SharedPreferences]; the cropped profile photo (a PNG
/// of several hundred KB) is a file in the app's private support directory,
/// never in the photo gallery. Both are sandboxed to this app. When the
/// backend issues tokens they belong in the platform keychain instead.
class PrefsProfileStore implements ProfileStore {
  PrefsProfileStore(this._prefs, this._photoDir);

  /// Opens the real storage, or falls back to memory if the platform cannot.
  static Future<ProfileStore> open() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return PrefsProfileStore(prefs, getApplicationSupportDirectory);
    } catch (_) {
      return MemoryProfileStore();
    }
  }

  final SharedPreferences _prefs;
  final Future<Directory> Function() _photoDir;

  static const _kLoggedIn = 'profile.loggedIn';
  static const _kPhone = 'profile.phone';
  static const _kChannel = 'profile.channel';
  static const _kPreset = 'profile.avatarPreset';
  static const _kHasPhoto = 'profile.hasPhoto';
  static const _kLang = 'app.lang';
  static const photoFileName = 'profile_photo.png';

  // Saves run one after another so a quick second change cannot be overtaken.
  Future<void> _chain = Future.value();
  Uint8List? _lastWrittenPhoto;

  Future<void> _enqueue(Future<void> Function() job) {
    final next = _chain.then((_) async {
      try {
        await job();
      } catch (_) {
        // Storage failure must not break the app.
      }
    });
    _chain = next;
    return next;
  }

  Future<File> _photoFile() async =>
      File('${(await _photoDir()).path}/$photoFileName');

  @override
  Future<AuthProfile> loadProfile() async {
    try {
      final loggedIn =
          (_prefs.getBool(_kLoggedIn) ?? false) &&
          (_prefs.getString(_kPhone) ?? '').isNotEmpty;
      final channelName = _prefs.getString(_kChannel);
      final channel = OtpChannel.values.firstWhere(
        (c) => c.name == channelName,
        orElse: () => OtpChannel.sms,
      );

      ProfileAvatar? avatar;
      final preset = _prefs.getInt(_kPreset);
      if (preset != null) {
        avatar = PresetAvatar(preset);
      } else if (_prefs.getBool(_kHasPhoto) ?? false) {
        final file = await _photoFile();
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            _lastWrittenPhoto = bytes;
            avatar = PhotoAvatar(bytes);
          }
        }
      }
      return AuthProfile(
        phone: loggedIn ? _prefs.getString(_kPhone)! : '',
        channel: channel,
        isLoggedIn: loggedIn,
        avatar: avatar,
      );
    } catch (_) {
      return const AuthProfile();
    }
  }

  @override
  Future<AppLang?> loadLang() async {
    try {
      final name = _prefs.getString(_kLang);
      for (final l in AppLang.values) {
        if (l.name == name) return l;
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> saveLang(AppLang lang) =>
      _enqueue(() => _prefs.setString(_kLang, lang.name));

  @override
  Future<void> saveProfile(AuthProfile p) => _enqueue(() async {
    await _prefs.setBool(_kLoggedIn, p.isLoggedIn);
    // A phone number typed during onboarding is not a profile until the code
    // is accepted.
    if (p.isLoggedIn && p.phone.isNotEmpty) {
      await _prefs.setString(_kPhone, p.phone);
    } else {
      await _prefs.remove(_kPhone);
    }
    await _prefs.setString(_kChannel, p.channel.name);

    switch (p.avatar) {
      case PresetAvatar(:final index):
        await _prefs.setInt(_kPreset, index);
        await _prefs.remove(_kHasPhoto);
        await _deletePhoto();
      case PhotoAvatar(:final bytes):
        if (!identical(bytes, _lastWrittenPhoto)) {
          final file = await _photoFile();
          await file.parent.create(recursive: true);
          // Write then rename, so a crash never leaves half a picture.
          final tmp = File('${file.path}.tmp');
          await tmp.writeAsBytes(bytes, flush: true);
          await tmp.rename(file.path);
          _lastWrittenPhoto = bytes;
        }
        await _prefs.setBool(_kHasPhoto, true);
        await _prefs.remove(_kPreset);
      case null:
        await _prefs.remove(_kPreset);
        await _prefs.remove(_kHasPhoto);
        await _deletePhoto();
    }
  });

  @override
  Future<void> clearProfile() => _enqueue(() async {
    for (final k in [_kLoggedIn, _kPhone, _kChannel, _kPreset, _kHasPhoto]) {
      await _prefs.remove(k);
    }
    await _deletePhoto();
  });

  Future<void> _deletePhoto() async {
    _lastWrittenPhoto = null;
    final file = await _photoFile();
    if (await file.exists()) await file.delete();
  }
}

/// Runs a storage write in the background; a failure is swallowed so a full or
/// unavailable disk can never crash or freeze the UI.
void persistQuietly(Future<void> Function() write) {
  unawaited(() async {
    try {
      await write();
    } catch (_) {}
  }());
}

/// Overridden with [PrefsProfileStore] by `bootstrapContainer`.
final profileStoreProvider = Provider<ProfileStore>(
  (ref) => MemoryProfileStore(),
);
