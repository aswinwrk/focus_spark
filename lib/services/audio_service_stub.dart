import 'package:flutter/foundation.dart';
import 'audio_service.dart';

AudioService getAudioService() => StubAudioService();

class StubAudioService implements AudioService {
  @override
  void playTone(double frequency, double durationSeconds, {double volume = 0.28}) {
    // Non-web platform mock implementation or standard print debug.
    debugPrint('StubAudioService: playTone($frequency, $durationSeconds, $volume)');
  }

  @override
  void startAmbientMusic() {}

  @override
  void stopAmbientMusic() {}

  @override
  void setAmbientVolume(double volume) {}

  @override
  void vibrate({int durationMs = 40}) {}
}
