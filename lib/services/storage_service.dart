import 'package:shared_preferences/shared_preferences.dart';

class StorageService {
  static const String keyHighScore = 'brain_reboot_high_score';
  static const String keyZenMode = 'brain_reboot_zen_mode';
  static const String keyMusicMuted = 'brain_reboot_is_music_muted';
  static const String keySfxMuted = 'brain_reboot_is_sfx_muted';
  static const String keyHapticsMuted = 'brain_reboot_is_haptics_muted';
  static const String keyPlayerName = 'brain_reboot_player_name';
  static const String keyThemeIndex = 'brain_reboot_theme_index';
  static const String keySeenTutorial = 'brain_reboot_has_seen_tutorial';
  static const String keySeenHintTip = 'brain_reboot_has_seen_hint_tip';
  static const String keySeenSpotlightOnboarding =
      'brain_reboot_has_seen_spotlight_onboarding';
  static const String keyHallOfFame = 'brain_reboot_hall_of_fame';
  static const String keyHasActiveGame = 'brain_reboot_has_active_game';
  static const String keyCurrentLevel = 'brain_reboot_current_level';
  static const String keyCurrentStreak = 'brain_reboot_current_streak';
  static const String keyCurrentSequence = 'brain_reboot_current_sequence';
  static const String keyCurrentFreeHints = 'brain_reboot_current_free_hints';
  static const String keyCurrentFreeReplays =
      'brain_reboot_current_free_replays';
  static const String keyLastUserId = 'brain_reboot_last_play_games_user_id';
  static const String keyInterstitialFreeUntilMs =
      'brain_reboot_interstitial_free_until_ms';
  static const String keyLastReviewPromptMs =
      'brain_reboot_last_review_prompt_ms';

  // Legacy Fallback Keys
  static const String legacyHighScore = 'focus_spark_high_score';
  static const String legacyPlayerName = 'focus_spark_player_name';
  static const String legacyHallOfFame = 'focus_spark_hall_of_fame';

  final SharedPreferences _prefs;
  String? _currentUserId;

  StorageService(this._prefs) {
    final cachedId = _prefs.getString(keyLastUserId)?.trim();
    if (cachedId != null && cachedId.isNotEmpty) {
      _currentUserId = cachedId;
    }
  }

  static Future<StorageService> init() async {
    final prefs = await SharedPreferences.getInstance();
    return StorageService(prefs);
  }

  /// Sets the active Google Play Games player ID so scores & progress are cleanly separated per account.
  void setUserId(String? userId) {
    final normalized = (userId != null && userId.trim().isNotEmpty) ? userId.trim() : null;
    _currentUserId = normalized;
    if (normalized != null) {
      _prefs.setString(keyLastUserId, normalized);
    } else {
      _prefs.remove(keyLastUserId);
    }
  }

  String? get currentUserId => _currentUserId;

  String _userKey(String baseKey) {
    if (_currentUserId == null || _currentUserId!.isEmpty) {
      return baseKey;
    }
    return '${_currentUserId}_$baseKey';
  }

  int getHighScore() {
    return _prefs.getInt(_userKey(keyHighScore)) ??
        (_currentUserId == null ? (_prefs.getInt(legacyHighScore) ?? 0) : 0);
  }

  Future<bool> setHighScore(int score) {
    return _prefs.setInt(_userKey(keyHighScore), score);
  }

  bool getZenMode() {
    return _prefs.getBool(keyZenMode) ?? false;
  }

  Future<bool> setZenMode(bool value) {
    return _prefs.setBool(keyZenMode, value);
  }

  bool isMusicMuted() {
    return _prefs.getBool(keyMusicMuted) ?? false;
  }

  Future<bool> setMusicMuted(bool value) {
    return _prefs.setBool(keyMusicMuted, value);
  }

  bool isSfxMuted() {
    return _prefs.getBool(keySfxMuted) ?? false;
  }

  Future<bool> setSfxMuted(bool value) {
    return _prefs.setBool(keySfxMuted, value);
  }

  bool isHapticsMuted() {
    return _prefs.getBool(keyHapticsMuted) ?? false;
  }

  Future<bool> setHapticsMuted(bool value) {
    return _prefs.setBool(keyHapticsMuted, value);
  }

  String getPlayerName() {
    return _prefs.getString(_userKey(keyPlayerName)) ??
        (_currentUserId == null
            ? (_prefs.getString(keyPlayerName) ??
                _prefs.getString(legacyPlayerName))
            : null) ??
        'You';
  }

  Future<bool> setPlayerName(String name) {
    return _prefs.setString(_userKey(keyPlayerName), name);
  }

  int getThemeIndex() {
    return _prefs.getInt(keyThemeIndex) ?? 0;
  }

  Future<bool> setThemeIndex(int index) {
    return _prefs.setInt(keyThemeIndex, index);
  }

  int getInterstitialFreeUntilMs() {
    return _prefs.getInt(keyInterstitialFreeUntilMs) ?? 0;
  }

  Future<bool> setInterstitialFreeUntilMs(int epochMs) {
    return _prefs.setInt(keyInterstitialFreeUntilMs, epochMs);
  }

  int getLastReviewPromptMs() {
    return _prefs.getInt(keyLastReviewPromptMs) ?? 0;
  }

  Future<bool> setLastReviewPromptMs(int epochMs) {
    return _prefs.setInt(keyLastReviewPromptMs, epochMs);
  }

  bool hasSeenTutorial() {
    return _prefs.getBool(_userKey(keySeenTutorial)) ??
        (_currentUserId == null
            ? (_prefs.getBool(keySeenTutorial) ?? false)
            : false);
  }

  Future<bool> setSeenTutorial(bool value) {
    return _prefs.setBool(_userKey(keySeenTutorial), value);
  }

  bool hasSeenHintTip() {
    return _prefs.getBool(_userKey(keySeenHintTip)) ??
        (_currentUserId == null
            ? (_prefs.getBool(keySeenHintTip) ?? false)
            : false);
  }

  Future<bool> setSeenHintTip(bool value) {
    return _prefs.setBool(_userKey(keySeenHintTip), value);
  }

  bool hasSeenSpotlightOnboarding() {
    return _prefs.getBool(_userKey(keySeenSpotlightOnboarding)) ??
        (_currentUserId == null
            ? (_prefs.getBool(keySeenSpotlightOnboarding) ?? false)
            : false);
  }

  Future<bool> setSeenSpotlightOnboarding(bool value) {
    return _prefs.setBool(_userKey(keySeenSpotlightOnboarding), value);
  }

  String getHallOfFameJson() {
    return _prefs.getString(_userKey(keyHallOfFame)) ??
        (_currentUserId == null
            ? (_prefs.getString(keyHallOfFame) ??
                _prefs.getString(legacyHallOfFame))
            : null) ??
        '';
  }

  /// Merges offline guest progress/high score into [userId] when transitioning
  /// from an unauthenticated guest session (`_currentUserId == null`) to a
  /// signed-in Play Games account, then clears the unprefixed guest keys so
  /// a different account signing in later does not inherit them.
  Future<void> migrateGuestToUser(String userId) async {
    final normalized = userId.trim();
    if (normalized.isEmpty) return;

    // Only migrate when currently in guest mode (no prior signed-in account)
    if (_currentUserId != null) {
      setUserId(normalized);
      return;
    }

    final int guestHighScore = _prefs.getInt(keyHighScore) ??
        (_prefs.getInt(legacyHighScore) ?? 0);
    final bool guestHasActive = _prefs.getBool(keyHasActiveGame) ?? false;
    final int guestLevel = _prefs.getInt(keyCurrentLevel) ?? 1;
    final int guestStreak = _prefs.getInt(keyCurrentStreak) ?? 0;
    final String guestSeq = _prefs.getString(keyCurrentSequence) ?? '';
    final int? guestFreeHints = _prefs.getInt(keyCurrentFreeHints);
    final int? guestFreeReplays = _prefs.getInt(keyCurrentFreeReplays);
    final bool guestSeenTut = _prefs.getBool(keySeenTutorial) ?? false;
    final bool guestSeenHintTip = _prefs.getBool(keySeenHintTip) ?? false;
    final bool guestSeenSpotlight =
        _prefs.getBool(keySeenSpotlightOnboarding) ?? false;
    final String guestHall = _prefs.getString(keyHallOfFame) ??
        (_prefs.getString(legacyHallOfFame) ?? '');

    setUserId(normalized);

    final List<Future<dynamic>> writes = [];
    final int acctHighScore = _prefs.getInt(_userKey(keyHighScore)) ?? 0;
    if (guestHighScore > acctHighScore) {
      writes.add(_prefs.setInt(_userKey(keyHighScore), guestHighScore));
    }

    final bool acctHasActive = _prefs.getBool(_userKey(keyHasActiveGame)) ?? false;
    final int acctLevel = _prefs.getInt(_userKey(keyCurrentLevel)) ?? 1;
    if (guestHasActive && (!acctHasActive || guestLevel > acctLevel)) {
      final int safeLevel = guestLevel < 1 ? 1 : guestLevel;
      writes.add(_prefs.setBool(_userKey(keyHasActiveGame), true));
      writes.add(_prefs.setInt(_userKey(keyCurrentLevel), safeLevel));
      writes.add(_prefs.setInt(_userKey(keyCurrentStreak), guestStreak));
      writes.add(_prefs.setString(_userKey(keyCurrentSequence), guestSeq));
      if (guestFreeHints != null) {
        writes.add(_prefs.setInt(
          _userKey(keyCurrentFreeHints),
          guestFreeHints.clamp(0, 1),
        ));
      }
      if (guestFreeReplays != null) {
        writes.add(_prefs.setInt(
          _userKey(keyCurrentFreeReplays),
          guestFreeReplays.clamp(0, 1),
        ));
      }
    }

    final bool acctSeenTut = _prefs.getBool(_userKey(keySeenTutorial)) ?? false;
    if (guestSeenTut && !acctSeenTut) {
      writes.add(_prefs.setBool(_userKey(keySeenTutorial), true));
    }

    final bool acctSeenHintTip = _prefs.getBool(_userKey(keySeenHintTip)) ?? false;
    if (guestSeenHintTip && !acctSeenHintTip) {
      writes.add(_prefs.setBool(_userKey(keySeenHintTip), true));
    }

    final bool acctSeenSpotlight =
        _prefs.getBool(_userKey(keySeenSpotlightOnboarding)) ?? false;
    if (guestSeenSpotlight && !acctSeenSpotlight) {
      writes.add(_prefs.setBool(_userKey(keySeenSpotlightOnboarding), true));
    }

    final String acctHall = _prefs.getString(_userKey(keyHallOfFame)) ?? '';
    if (guestHall.isNotEmpty && acctHall.isEmpty) {
      writes.add(_prefs.setString(_userKey(keyHallOfFame), guestHall));
    }

    // Remove unprefixed guest keys after migration so future accounts stay isolated
    for (final k in const [
      keyHighScore,
      keyHasActiveGame,
      keyCurrentLevel,
      keyCurrentStreak,
      keyCurrentSequence,
      keyCurrentFreeHints,
      keyCurrentFreeReplays,
      keySeenTutorial,
      keySeenHintTip,
      keySeenSpotlightOnboarding,
      keyHallOfFame,
      keyPlayerName,
    ]) {
      writes.add(_prefs.remove(k));
    }

    if (writes.isNotEmpty) {
      await Future.wait(writes);
    }
  }

  Future<bool> setHallOfFameJson(String jsonStr) {
    return _prefs.setString(_userKey(keyHallOfFame), jsonStr);
  }

  bool hasActiveGame() {
    return _prefs.getBool(_userKey(keyHasActiveGame)) ?? false;
  }

  int getCurrentLevel() {
    return _prefs.getInt(_userKey(keyCurrentLevel)) ?? 1;
  }

  int getCurrentStreak() {
    return _prefs.getInt(_userKey(keyCurrentStreak)) ?? 0;
  }

  String getCurrentSequenceStr() {
    return _prefs.getString(_userKey(keyCurrentSequence)) ?? '';
  }

  int getCurrentFreeHintsRemaining() {
    return (_prefs.getInt(_userKey(keyCurrentFreeHints)) ?? 1).clamp(0, 1);
  }

  int getCurrentFreeReplaysRemaining() {
    return (_prefs.getInt(_userKey(keyCurrentFreeReplays)) ?? 1).clamp(0, 1);
  }

  Future<void> saveActiveGame({
    required int level,
    required int streak,
    required List<int> sequence,
    int? freeHintsRemaining,
    int? freeReplaysRemaining,
  }) async {
    final safeLevel = level < 1 ? 1 : level;
    final List<Future<dynamic>> writes = [
      _prefs.setBool(_userKey(keyHasActiveGame), true),
      _prefs.setInt(_userKey(keyCurrentLevel), safeLevel),
      _prefs.setInt(_userKey(keyCurrentStreak), streak),
      _prefs.setString(_userKey(keyCurrentSequence), sequence.join(',')),
    ];
    if (freeHintsRemaining != null) {
      writes.add(_prefs.setInt(
        _userKey(keyCurrentFreeHints),
        freeHintsRemaining.clamp(0, 1),
      ));
    }
    if (freeReplaysRemaining != null) {
      writes.add(_prefs.setInt(
        _userKey(keyCurrentFreeReplays),
        freeReplaysRemaining.clamp(0, 1),
      ));
    }
    await Future.wait(writes);
  }

  Future<void> clearActiveGame() async {
    await Future.wait([
      _prefs.setBool(_userKey(keyHasActiveGame), false),
      _prefs.remove(_userKey(keyCurrentSequence)),
      _prefs.remove(_userKey(keyCurrentFreeHints)),
      _prefs.remove(_userKey(keyCurrentFreeReplays)),
    ]);
  }
}
