import 'package:shared_preferences/shared_preferences.dart';

/// Persistent user settings.
class Settings {
  static const _voiceKey = 'sesli_okuma';
  static const _introKey = 'tanitim_goruldu';

  /// The service runs in a separate isolate, so values are reloaded from disk on every read.
  Future<bool> voiceEnabled() async {
    final p = await SharedPreferences.getInstance();
    await p.reload();
    return p.getBool(_voiceKey) ?? false;
  }

  Future<void> setVoiceEnabled(bool v) async =>
      (await SharedPreferences.getInstance()).setBool(_voiceKey, v);

  Future<bool> introSeen() async =>
      (await SharedPreferences.getInstance()).getBool(_introKey) ?? false;

  Future<void> setIntroSeen() async =>
      (await SharedPreferences.getInstance()).setBool(_introKey, true);
}

extension TrackingSetting on Settings {
  /// If the user stopped tracking on purpose, it must not start by itself when the app opens.
  Future<bool> trackingWanted() async =>
      (await SharedPreferences.getInstance()).getBool('takip_acik') ?? true;

  Future<void> setTrackingWanted(bool v) async =>
      (await SharedPreferences.getInstance()).setBool('takip_acik', v);
}
