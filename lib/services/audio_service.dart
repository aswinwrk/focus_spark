import 'audio_service_native.dart'
    if (dart.library.js_interop) 'audio_service_web.dart';

abstract class AudioService {
  static AudioService? _instance;

  static AudioService get instance {
    _instance ??= getAudioService();
    return _instance!;
  }

  /// Play a synthesizer chime tone with a specified frequency, duration (in seconds), and optional [volume] (0.0 to 1.0).
  void playTone(double frequency, double durationSeconds, {double volume = 0.28});

  /// Start ambient background music pad.
  void startAmbientMusic();

  /// Stop ambient background music pad.
  void stopAmbientMusic();

  /// Set ambient background music volume (0.0 to 1.0).
  void setAmbientVolume(double volume);

  /// Trigger native hardware device vibration.
  void vibrate({int durationMs = 40});
}
