import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'services/audio_service.dart';
import 'services/ad_service.dart';
import 'services/growth_service.dart';
import 'game/game_state_enums.dart';
import 'models/game_theme.dart';
import 'models/particle.dart';
import 'models/leaderboard_entry.dart';
import 'utils/particle_manager.dart';
import 'ui/components/animated_gradient_bg.dart';
import 'ui/components/shake_widget.dart';
import 'ui/components/hint_tile_pulse.dart';
import 'ui/components/neon_glow_pulse.dart';
import 'ui/components/spotlight_onboarding_overlay.dart';
import 'ui/screens/company_splash_screen.dart';
import 'ui/screens/fullscreen_splash_screen.dart';
import 'ui/modals/leaderboard_modal.dart';
import 'ui/modals/level_roadmap_modal.dart';
import 'ui/modals/tutorial_modal.dart';
import 'ui/modals/edit_player_name_modal.dart';
import 'services/storage_service.dart';
import 'services/play_games_service.dart';
import 'game/game_controller.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Immersive Mobile Experience: Portrait orientation lock & Fullscreen sticky mode
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);
  await SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.immersiveSticky,
  );
  await AdService.instance.initialize();

  runApp(const FocusSparkApp());
}

class FocusSparkApp extends StatelessWidget {
  const FocusSparkApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Brain Reboot',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        useMaterial3: true,
        textTheme: GoogleFonts.exo2TextTheme(ThemeData.dark().textTheme),
      ),
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final clampedScaler = mq.textScaler.clamp(
          minScaleFactor: 0.90,
          maxScaleFactor: 1.10,
        );
        return MediaQuery(
          data: mq.copyWith(textScaler: clampedScaler),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const FocusSparkScreen(),
    );
  }
}

// ---------------------------------------------------------------------------
// Main Screen
// ---------------------------------------------------------------------------
class FocusSparkScreen extends StatefulWidget {
  const FocusSparkScreen({super.key});

  @override
  State<FocusSparkScreen> createState() => _FocusSparkScreenState();
}

class _FocusSparkScreenState extends State<FocusSparkScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  // ── Theme Presets ───────────────────────────────────────────────────────
  final List<GameTheme> _themes = gameThemes;

  int _selectedThemeIndex = 0;

  // ── Pure Consonant C-Major Pentatonic Scale Frequencies (C4–G5) ────────────
  static const List<double> _frequencies = [
    261.63, // C4 (Tile 0 - Top Left)
    293.66, // D4 (Tile 1 - Top Center)
    329.63, // E4 (Tile 2 - Top Right)
    392.00, // G4 (Tile 3 - Mid Left)
    440.00, // A4 (Tile 4 - Center Tile)
    523.25, // C5 (Tile 5 - Mid Right)
    587.33, // D5 (Tile 6 - Bottom Left)
    659.25, // E5 (Tile 7 - Bottom Center)
    783.99, // G5 (Tile 8 - Bottom Right)
  ];

  // ── Game State ──────────────────────────────────────────────────────────
  GameState _gameState = GameState.startScreen;
  final List<int> _sequence = [];
  final List<int> _playerInput = [];
  int _level = 1;
  int _currentStreak = 0;
  int _highScore = 0;

  // Session summary (shown briefly on reset)
  bool _showSessionSummary = false;
  int _sessionMaxLevel = 1;
  int _sessionMaxStreak = 0;

  // Track the current playback session ID to cancel outdated async loops
  int _playbackSessionId = 0;
  GameState? _stateBeforePause;
  GameState? _inSessionHomeResumeState;
  bool _isWaitingForTryAgain = false;
  bool _isConfirmingRestart = false;
  bool _isAdvancingLevel = false;

  // Level & Session Persistence
  bool _hasSavedSession = false;

  // Hall of Fame Leaderboard State
  List<LeaderboardEntry> _leaderboard = [];

  // Hint & Ad System State
  int _freeHintsRemainingInLevel = 1;
  bool _isAdActive = false;
  int? _hintedTile;
  bool _hasSeenHintTip = false;
  bool _showHintCoachTip = false;
  bool _isHintNudged = false;
  bool _hasSeenSpotlightOnboarding = false;
  bool _isSpotlightOnboardingActive = false;
  int _spotlightStepIndex = 0;

  final GlobalKey _gridSpotlightKey = GlobalKey();
  final GlobalKey _watchAgainSpotlightKey = GlobalKey();
  final GlobalKey _hintSpotlightKey = GlobalKey();

  int _freeReplaysRemainingInLevel = 1;

  // Tutorial display preferences
  bool _hasSeenTutorial = false;
  bool _showTutorialCard = true;

  bool _isMusicMuted = false;
  bool _isSfxMuted = false;
  bool _isHapticsMuted = false;
  String _playerName = 'You';

  // ── Tile Interaction State ───────────────────────────────────────────────
  int? _activePlaybackTile;
  int? _correctErrorTile;
  int? _activeTapTile;
  Timer? _tapFlashTimer;
  int? _rippleTileIndex;
  final List<bool> _hoverStates = List.filled(9, false);
  List<double> _tileEntryScales = List.filled(9, 1.0);

  // ── Grid sizing (tracked via LayoutBuilder) ──────────────────────────────
  double _gridWidth = 300.0;
  double _gridHeight = 300.0;

  // ── Input Timer ──────────────────────────────────────────────────────────
  Timer? _inputTimer;
  double _inputTimerPercentage = 1.0;
  double _totalInputTime = 8.0;
  double _elapsedInputTime = 0.0;
  double _lastInputElapsedTime = 0.0;

  // ── Particle & Ad Engine ──────────────────────────────────────────────────
  late ParticleManager _particleManager;
  late AnimationController _praiseController;
  late Animation<double> _praiseScaleAnimation;
  late Animation<double> _praiseOpacityAnimation;
  // Praise Text Overlay State
  String? _activePraiseText;
  Color _activePraiseColor = const Color(0xFFA78BFA);

  int _splashStage = 0;
  StorageService? _storageService;
  final math.Random _random = math.Random();
  BannerAd? _bannerAd;
  bool _isBannerAdLoaded = false;
  String _activeAdType = 'REWARDED VIDEO TEST AD';
  final ValueNotifier<double> _timerNotifier = ValueNotifier<double>(1.0);

  late AnimationController _tutorialHandController;
  bool _isVisualTutorialActive = false;
  bool _isTutorialWaitingForTap = false;
  bool _showReverseAnnouncementOverlay = false;
  Timer? _adFreeCountdownTimer;
  bool _isLoadingBreakAdPass = false;
  int _interstitialsShownThisSession = 0;
  bool _hasOfferedAdFreePopupThisSession = false;

  // Google Play Games multi-account sync coordination
  Future<bool>? _activeSyncFuture;
  bool _isOpeningLeaderboard = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _particleManager = ParticleManager(this);

    _praiseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );

    _praiseScaleAnimation = CurvedAnimation(
      parent: _praiseController,
      curve: const Interval(0.0, 0.6, curve: Curves.elasticOut),
    );

    _praiseOpacityAnimation = CurvedAnimation(
      parent: _praiseController,
      curve: const Interval(0.65, 1.0, curve: Curves.easeOut),
    );

    _tutorialHandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat(reverse: true);

    // Start local storage load immediately during splash so offline play starts
    // without blocking on Play Games sign-in popups.
    _initStorageAndAuth();
    _initAdMobBanner();

    AdService.instance.onAdOpened = () {
      if (!mounted) return;
      if (!_isAdActive) {
        setState(() => _isAdActive = true);
      }
      AudioService.instance.stopAmbientMusic();
      _cancelInputTimer();
    };

    AdService.instance.onAdClosed = () {
      if (!mounted) return;
      if (_isAdActive) {
        setState(() => _isAdActive = false);
      }
      if (!_isMusicMuted) {
        AudioService.instance.startAmbientMusic();
      }
      if (_gameState == GameState.playerInput) {
        _startInputTimer(resumeRemaining: true);
      }
    };
  }

  void _initAdMobBanner() async {
    if (AdService.instance.isInterstitialFreeActive()) return;
    _bannerAd?.dispose();
    _bannerAd = await AdService.instance.createBannerAd(
      onAdLoaded: (ad) {
        if (mounted && !AdService.instance.isInterstitialFreeActive()) {
          setState(() => _isBannerAdLoaded = true);
        } else {
          ad.dispose();
          if (identical(_bannerAd, ad)) {
            _bannerAd = null;
          }
        }
      },
      onAdFailedToLoad: (ad, error) {
        ad.dispose();
        if (identical(_bannerAd, ad)) {
          _bannerAd = null;
        }
        if (mounted) {
          setState(() => _isBannerAdLoaded = false);
          // Retry loading banner ad after 4 seconds
          Timer(const Duration(seconds: 4), () {
            if (mounted &&
                !_isBannerAdLoaded &&
                !AdService.instance.isInterstitialFreeActive()) {
              _initAdMobBanner();
            }
          });
        }
      },
    );
  }

  @override
  void dispose() {
    AdService.instance.onAdOpened = null;
    AdService.instance.onAdClosed = null;
    WidgetsBinding.instance.removeObserver(this);
    _praiseController.dispose();
    _tutorialHandController.dispose();
    _timerNotifier.dispose();
    _adFreeCountdownTimer?.cancel();
    _bannerAd?.dispose();
    _particleManager.disposeTicker();
    _particleManager.dispose();
    _cancelInputTimer();
    _cancelTapFlash();
    super.dispose();
  }

  int _nextRandomTile({int? avoidTile}) {
    if (avoidTile == null || avoidTile < 0 || avoidTile >= 9 || _level > 12) {
      return _random.nextInt(9);
    }
    int candidate = _random.nextInt(8);
    if (candidate >= avoidTile) candidate++;
    return candidate;
  }

  /// Ensures [_sequence.length] always matches [_level] so saved/resumed games
  /// never run with fewer or more tiles than the active level number.
  void _syncSequenceLengthToLevel() {
    if (_level < 1) _level = 1;
    while (_sequence.length < _level) {
      _sequence.add(_nextRandomTile(avoidTile: _sequence.isNotEmpty ? _sequence.last : null));
    }
    if (_sequence.length > _level) {
      _sequence.removeRange(_level, _sequence.length);
    }
  }

  /// Safely resolves the expected tile index at [stepIndex] honoring Reverse Mode.
  int? _expectedTileIndex(int stepIndex) {
    if (stepIndex < 0 || stepIndex >= _sequence.length) return null;
    final bool isReverse = _isReverseLevel(_level);
    return isReverse
        ? _sequence[_sequence.length - 1 - stepIndex]
        : _sequence[stepIndex];
  }

  /// Level number currently represented by the screen theme/status banner.
  /// During [GameState.successTransition], [_level] already holds the upcoming
  /// next level, while celebration visuals belong to the just-completed level.
  int get _activeDisplayLevel =>
      _gameState == GameState.successTransition ? math.max(1, _level - 1) : _level;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      AudioService.instance.stopAmbientMusic();
      _cancelInputTimer();
      if ((_gameState == GameState.playerInput || _gameState == GameState.playback) &&
          !_isSpotlightOnboardingActive) {
        _pauseActiveGameplay(saveProgress: true);
      } else if (_gameState == GameState.successTransition) {
        // Ensure already-completed progress is persisted cleanly if app backgrounds here
        _syncSequenceLengthToLevel();
        _saveGameProgress();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (!_isMusicMuted && _splashStage == 2) {
        AudioService.instance.startAmbientMusic();
      }
    }
  }

  // ── Persistence ─────────────────────────────────────────────────────────
  Future<void> _initStorageAndAuth() async {
    try {
      await _loadSettings();
    } catch (e) {
      debugPrint('Load settings error: $e');
    }
  }

  Future<void> _loadSettings() async {
    _storageService = await StorageService.init();
    await _loadSettingsFromStorage();
  }

  Future<bool> _syncPlayGamesUserAndSettings({bool interactive = false}) async {
    if (_activeSyncFuture != null) {
      final bool previousResult = await _activeSyncFuture!;
      if (previousResult || !interactive) return previousResult;
    }
    final Future<bool> syncFuture =
        _performPlayGamesUserSync(interactive: interactive).whenComplete(() {
      _activeSyncFuture = null;
    });
    _activeSyncFuture = syncFuture;
    return syncFuture;
  }

  Future<bool> _performPlayGamesUserSync({bool interactive = false}) async {
    try {
      final profile = await PlayGamesService.signInAndFetchPlayer(
        allowPrompt: interactive,
      );
      if (profile == null) return false;
      if (!mounted) return true;

      _storageService ??= await StorageService.init();
      final playerId = profile.playerId;
      final playerName = profile.playerName;

      if (_storageService != null && playerId.isNotEmpty) {
        final previousUserId = _storageService!.currentUserId;
        if (previousUserId != playerId) {
          final bool isExplicitAccountSwitch = previousUserId != null;
          final bool preserveActiveGameplay =
              !isExplicitAccountSwitch && _gameState != GameState.startScreen;

          if (isExplicitAccountSwitch && _gameState != GameState.startScreen) {
            _cancelInputTimer();
            _playbackSessionId++;
            setState(() {
              _gameState = GameState.startScreen;
              _isAdvancingLevel = false;
              _isTutorialWaitingForTap = false;
              _activePlaybackTile = null;
              _showReverseAnnouncementOverlay = false;
              _correctErrorTile = null;
              _cancelTapFlash();
              _activeTapTile = null;
              _hintedTile = null;
              _showHintCoachTip = false;
              _isHintNudged = false;
              _isSpotlightOnboardingActive = false;
              _spotlightStepIndex = 0;
              _tileEntryScales = List.filled(9, 1.0);
            });
            AudioService.instance.setAmbientVolume(0.35);
          }

          if (previousUserId == null) {
            await _storageService!.migrateGuestToUser(playerId);
          } else {
            _storageService!.setUserId(playerId);
          }
          if (playerName != null && playerName.isNotEmpty) {
            await _storageService!.setPlayerName(playerName);
          }
          await _loadSettingsFromStorage(
            preserveActiveGameplay: preserveActiveGameplay,
          );
        }

        final int bestToSubmit = math.max(_highScore, _storageService!.getHighScore());
        if (bestToSubmit > 0) {
          await PlayGamesService.submitScore(bestToSubmit);
        }
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Sync Play Games User error: $e');
      return false;
    }
  }

  Future<void> _loadSettingsFromStorage({bool preserveActiveGameplay = false}) async {
    if (_storageService == null || !mounted) return;
    final bool hasSavedGame = _storageService!.hasActiveGame();
    final int savedLevel = _storageService!.getCurrentLevel();
    final int savedStreak = _storageService!.getCurrentStreak();
    final String seqStr = _storageService!.getCurrentSequenceStr();

    List<int> loadedSequence = [];
    if (hasSavedGame && seqStr.isNotEmpty) {
      try {
        loadedSequence = seqStr
            .split(',')
            .where((e) => e.trim().isNotEmpty)
            .map((e) => int.parse(e.trim()))
            .where((idx) => idx >= 0 && idx < 9)
            .toList();
      } catch (_) {
        loadedSequence = [];
      }
    }

    bool needsRepairedSave = false;
    bool needsHighScoreSave = false;
    int scoreToSave = 0;

    setState(() {
      final int storedHighScore = _storageService!.getHighScore();
      _highScore = preserveActiveGameplay
          ? math.max(_highScore, storedHighScore)
          : storedHighScore;
      _isMusicMuted = _storageService!.isMusicMuted();
      _isSfxMuted = _storageService!.isSfxMuted();
      _isHapticsMuted = _storageService!.isHapticsMuted();
      _playerName = _storageService!.getPlayerName();
      _selectedThemeIndex = _storageService!.getThemeIndex();
      _hasSeenTutorial = _storageService!.hasSeenTutorial();
      _hasSeenHintTip = _storageService!.hasSeenHintTip();
      _hasSeenSpotlightOnboarding = _storageService!.hasSeenSpotlightOnboarding();
      _showTutorialCard = !_hasSeenTutorial;
      AdService.instance.setInterstitialFreeUntilMs(
        _storageService!.getInterstitialFreeUntilMs(),
      );
      _syncAdFreeTimer();

      if (!preserveActiveGameplay) {
        if (!_hasSeenTutorial) {
          _isVisualTutorialActive = true;
        }

        if (hasSavedGame && (loadedSequence.isNotEmpty || savedLevel > 1)) {
          _hasSavedSession = true;
          _level = savedLevel > 0 ? savedLevel : 1;
          _currentStreak = savedStreak;
          _freeHintsRemainingInLevel =
              _storageService!.getCurrentFreeHintsRemaining();
          _freeReplaysRemainingInLevel =
              _storageService!.getCurrentFreeReplaysRemaining();
          _sequence.clear();
          _sequence.addAll(loadedSequence);
          final int loadedLen = _sequence.length;
          _syncSequenceLengthToLevel();
          if (_sequence.length != loadedLen) {
            needsRepairedSave = true;
          }
        } else {
          _hasSavedSession = false;
          _level = 1;
          _currentStreak = 0;
          _freeHintsRemainingInLevel = 1;
          _freeReplaysRemainingInLevel = 1;
          _sequence.clear();
        }
      }

      final int clearedLevel = _level > 1 ? _level - 1 : 0;
      if (clearedLevel > _highScore) {
        _highScore = clearedLevel;
        needsHighScoreSave = true;
        scoreToSave = _highScore;
      }

      // Music will be started after splash screen completes (_splashStage == 2)
      // See FullScreenSplashScreen.onLoadingComplete callback

      // Load Hall of Fame Leaderboard
      final String leaderboardStr = _storageService!.getHallOfFameJson();
      List<LeaderboardEntry> loadedLeaderboard = [];
      if (leaderboardStr.isNotEmpty) {
        try {
          final List<dynamic> jsonList = jsonDecode(leaderboardStr) as List<dynamic>;
          loadedLeaderboard = jsonList
              .map((e) => LeaderboardEntry.fromJson(e as Map<String, dynamic>))
              .toList();
        } catch (_) {
          loadedLeaderboard = [];
        }
      }

      if (loadedLeaderboard.isEmpty) {
        // No fake entries - purely real player scores
        loadedLeaderboard = [];
      }
      _leaderboard = _deduplicateLeaderboardEntries(loadedLeaderboard);
    });

    if (needsRepairedSave) {
      await _storageService!.saveActiveGame(
        level: _level,
        streak: _currentStreak,
        sequence: _sequence,
        freeHintsRemaining: _freeHintsRemainingInLevel,
        freeReplaysRemaining: _freeReplaysRemainingInLevel,
      );
    }
    if (needsHighScoreSave) {
      await _storageService!.setHighScore(scoreToSave);
    }
  }

  Future<void> _saveGameProgress() async {
    if (!mounted) return;
    if (_gameState != GameState.startScreen || _sequence.isNotEmpty) {
      _syncSequenceLengthToLevel();
    }
    if (_storageService != null && _sequence.isNotEmpty) {
      await _storageService!.saveActiveGame(
        level: _level,
        streak: _currentStreak,
        sequence: _sequence,
        freeHintsRemaining: _freeHintsRemainingInLevel,
        freeReplaysRemaining: _freeReplaysRemainingInLevel,
      );
    }
    if (!_hasSavedSession && _sequence.isNotEmpty) {
      setState(() {
        _hasSavedSession = true;
      });
    }
  }

  Future<void> _updateHighScore(int score) async {
    setState(() => _highScore = score);
    if (_storageService != null) {
      await _storageService!.setHighScore(score);
    }
  }

  List<LeaderboardEntry> _deduplicateLeaderboardEntries(List<LeaderboardEntry> entries) {
    final Map<String, LeaderboardEntry> bestEntries = {};
    for (final entry in entries) {
      final existing = bestEntries[entry.playerName];
      if (existing == null || entry.level > existing.level) {
        bestEntries[entry.playerName] = entry;
      }
    }
    final sorted = bestEntries.values.toList()
      ..sort((a, b) => b.level.compareTo(a.level));
    return sorted;
  }

  Future<void> _recordLeaderboardScore(int level, int streak) async {
    final existingIndex = _leaderboard.indexWhere((e) => e.playerName == _playerName);
    if (existingIndex != -1) {
      if (level > _leaderboard[existingIndex].level) {
        _leaderboard[existingIndex] = LeaderboardEntry(
          playerName: _playerName,
          level: level,
          streak: streak,
          date: DateTime.now(),
        );
      }
    } else {
      _leaderboard.add(LeaderboardEntry(
        playerName: _playerName,
        level: level,
        streak: streak,
        date: DateTime.now(),
      ));
    }

    _leaderboard = _deduplicateLeaderboardEntries(_leaderboard);

    if (_leaderboard.length > 10) {
      _leaderboard = _leaderboard.sublist(0, 10);
    }

    final String jsonStr = jsonEncode(_leaderboard.map((e) => e.toJson()).toList());
    await _storageService?.setHallOfFameJson(jsonStr);
    // Submit to Google Play Games leaderboard only if Play Games is connected in this session
    if (PlayGamesService.hasConnectedInSession) {
      await PlayGamesService.submitScore(level);
    }
    if (mounted) setState(() {});
  }

  // ── Haptic Engine Helper ──────────────────────────────────────────────────
  void _triggerHaptic(HapticType type) {
    if (_isHapticsMuted) return;
    switch (type) {
      case HapticType.light:
        HapticFeedback.lightImpact();
        AudioService.instance.vibrate(durationMs: 55);
        break;
      case HapticType.medium:
        HapticFeedback.mediumImpact();
        AudioService.instance.vibrate(durationMs: 75);
        break;
      case HapticType.heavy:
        HapticFeedback.heavyImpact();
        AudioService.instance.vibrate(durationMs: 110);
        break;
      case HapticType.victory:
        HapticFeedback.heavyImpact();
        AudioService.instance.vibrate(durationMs: 120);
        Future.delayed(const Duration(milliseconds: 140), () {
          HapticFeedback.lightImpact();
          AudioService.instance.vibrate(durationMs: 60);
        });
        break;
      case HapticType.error:
        HapticFeedback.vibrate();
        AudioService.instance.vibrate(durationMs: 160);
        break;
      case HapticType.heartbeat:
        HapticFeedback.selectionClick();
        AudioService.instance.vibrate(durationMs: 40);
        break;
      case HapticType.selection:
        HapticFeedback.selectionClick();
        AudioService.instance.vibrate(durationMs: 40);
        break;
    }
  }

  void _playWrongMoveTune() {
    if (_isSfxMuted) return;
    AudioService.instance.playTone(155.56, 0.15);
    Future.delayed(const Duration(milliseconds: 110), () {
      AudioService.instance.playTone(130.81, 0.25);
    });
  }

  void _playReverseLevelWarningTone() {
    if (_isSfxMuted) return;
    AudioService.instance.playTone(130.81, 0.12);
    Future.delayed(const Duration(milliseconds: 100), () {
      AudioService.instance.playTone(261.63, 0.14);
      Future.delayed(const Duration(milliseconds: 120), () {
        AudioService.instance.playTone(523.25, 0.22);
      });
    });
  }

  // ── Praise Text Engine ───────────────────────────────────────────────────
  void _triggerPraiseText(String text, Color glowColor) {
    _praiseController.duration = const Duration(milliseconds: 1400);
    setState(() {
      _activePraiseText = text;
      _activePraiseColor = glowColor;
    });
    _praiseController.forward(from: 0.0);
  }

  bool _isReverseLevel(int level) => level >= 5 && level % 5 == 0;

  String _getPraiseForLevel(int completedLevel) {
    if (_isReverseLevel(completedLevel)) {
      final List<String> reversePraises = [
        'REVERSE MASTERMIND! 🔄⚡',
        'MIND FLIPPED! 🧠💥',
        'SYNAPSE INVERSION! ⚡🔄',
        'REVERSE SPARK! 💥🔄',
      ];
      return reversePraises[(completedLevel ~/ 5) % reversePraises.length];
    }
    final List<String> tier1 = ['NICE FOCUS! 🎯', 'SPARK! ⚡', 'SHARP! ⚔️', 'SMART MOVE! 💡'];
    final List<String> tier2 = ['SYNAPSE SURGE! ⚡', 'BRILLIANT! 🌟', 'HYPER FOCUS! 👁️', 'LASER MATRIX! 🔮'];
    final List<String> tier3 = ['SUPERCHARGED! 🔋', 'BRAIN POWER! 🧠', 'UNSTOPPABLE! 🚀', 'LIGHTNING MIND! ⚡'];
    final List<String> tier4 = ['MASTERMIND! 👑', 'MIND BENDER! 🔮', 'CYBER OVERLORD! 🌐', 'ULTIMATE SPARK! 💥'];

    if (completedLevel <= 4) {
      return tier1[_random.nextInt(tier1.length)];
    } else if (completedLevel <= 9) {
      return tier2[_random.nextInt(tier2.length)];
    } else if (completedLevel <= 14) {
      return tier3[_random.nextInt(tier3.length)];
    } else {
      return tier4[_random.nextInt(tier4.length)];
    }
  }

  String _getFailurePraiseText() {
    return 'TRY AGAIN! 🔄';
  }

  Future<void> _toggleMusic() async {
    setState(() {
      _isMusicMuted = !_isMusicMuted;
    });
    await _storageService?.setMusicMuted(_isMusicMuted);
    if (_isMusicMuted) {
      AudioService.instance.stopAmbientMusic();
    } else {
      AudioService.instance.startAmbientMusic();
    }
  }

  void _toggleSfx() async {
    setState(() {
      _isSfxMuted = !_isSfxMuted;
    });
    await _storageService?.setSfxMuted(_isSfxMuted);
  }

  void _toggleHaptics() async {
    setState(() {
      _isHapticsMuted = !_isHapticsMuted;
    });
    if (!_isHapticsMuted) {
      _triggerHaptic(HapticType.light);
    }
    await _storageService?.setHapticsMuted(_isHapticsMuted);
  }

  void _syncAdFreeTimer() {
    if (AdService.instance.isInterstitialFreeActive()) {
      _adFreeCountdownTimer ??=
          Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!AdService.instance.isInterstitialFreeActive()) {
          _adFreeCountdownTimer?.cancel();
          _adFreeCountdownTimer = null;
          _initAdMobBanner();
        }
        setState(() {});
      });
    } else {
      _adFreeCountdownTimer?.cancel();
      _adFreeCountdownTimer = null;
    }
  }

  String _formatRemainingDuration(Duration d) {
    final int totalSeconds = d.inSeconds.clamp(0, 99 * 60 + 59);
    final String mins = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final String secs = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _watchAdForBreakAdFreePass({VoidCallback? onComplete}) async {
    bool completed = false;
    void completeOnce() {
      if (completed) return;
      completed = true;
      onComplete?.call();
    }

    if (_isLoadingBreakAdPass || AdService.instance.isInterstitialFreeActive()) {
      completeOnce();
      return;
    }
    setState(() => _isLoadingBreakAdPass = true);
    bool earned = false;
    try {
      final bool shown = await AdService.instance.showRewardedAdOrLoad(
        onUserEarnedReward: (_) async {
          earned = true;
          final int untilMs =
              AdService.instance.activateInterstitialFreePass();
          await _storageService?.setInterstitialFreeUntilMs(untilMs);
          if (!mounted) return;
          _bannerAd?.dispose();
          _bannerAd = null;
          setState(() {
            _isBannerAdLoaded = false;
          });
          _syncAdFreeTimer();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('20 MIN AD-FREE! No popup ads or bottom ads.'),
              behavior: SnackBarBehavior.floating,
              backgroundColor: Color(0xFF10B981),
              duration: Duration(seconds: 2),
            ),
          );
        },
        onDismissed: completeOnce,
        onDismissedWithoutReward: _showRewardedAdSkippedSnackBar,
      );
      if (!shown) {
        if (!earned && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Video ad unavailable right now. Please try again.'),
              behavior: SnackBarBehavior.floating,
              duration: Duration(seconds: 2),
            ),
          );
        }
        completeOnce();
      }
    } catch (_) {
      completeOnce();
    } finally {
      if (mounted) {
        setState(() => _isLoadingBreakAdPass = false);
      }
    }
  }

  Future<void> _selectTheme(int index) async {
    setState(() => _selectedThemeIndex = index);
    await _storageService?.setThemeIndex(index);
  }

  // ── Particle helpers ─────────────────────────────────────────────────────
  void _spawnTileSparks(int index, Color color) {
    final col = (index % 3).toDouble();
    final row = (index ~/ 3).toDouble();
    final tileW = _gridWidth / 3;
    final tileH = _gridHeight / 3;
    _particleManager.spawnSparks(
      tileW * col + tileW / 2,
      tileH * row + tileH / 2,
      color,
      14,
    );
  }

  void _spawnSuccessSparks(Color color) {
    _particleManager.spawnSparks(_gridWidth / 2, _gridHeight / 2, color, 60);
    _particleManager.spawnConfettiBurst(_gridWidth / 2, _gridHeight / 2, 45);
  }

  Future<void> _triggerGridRippleWave() async {
    for (int i = 0; i < 9; i++) {
      if (!mounted) return;
      setState(() => _rippleTileIndex = i);
      await Future.delayed(const Duration(milliseconds: 40));
    }
    if (mounted) {
      setState(() => _rippleTileIndex = null);
    }
  }

  void _startVisualTutorial() {
    if (!mounted) return;
    setState(() {
      _isVisualTutorialActive = true;
      _isTutorialWaitingForTap = true;
      _hasSeenTutorial = true;
      _showTutorialCard = false;
    });
    _storageService?.setSeenTutorial(true);
    _startSession();
  }

  void _startTutorialPlayback() {
    if (!_isTutorialWaitingForTap) return;
    HapticFeedback.selectionClick();
    setState(() {
      _isTutorialWaitingForTap = false;
      _gameState = GameState.playback;
    });
    _runPlayback();
  }

  void _skipTutorial() {
    HapticFeedback.selectionClick();
    setState(() {
      _isVisualTutorialActive = false;
      _isTutorialWaitingForTap = false;
      _hasSeenTutorial = true;
    });
    _storageService?.setSeenTutorial(true);
    if (_gameState == GameState.playback && _sequence.isNotEmpty) {
      _runPlayback();
    } else if (_gameState == GameState.playerInput) {
      _startInputTimer();
    }
  }

  // ── Session Control ──────────────────────────────────────────────────────
  void _confirmAndRestartSession(GameTheme theme) async {
    if (_level <= 1 && _currentStreak == 0 && !_hasSavedSession) {
      _startSession();
      return;
    }

    HapticFeedback.selectionClick();
    final previousState = _gameState;

    // Immediately stop sequence playback and cancel input timers
    _cancelInputTimer();
    _playbackSessionId++; // Invalidate active sequence playback loops

    setState(() {
      if (previousState != GameState.startScreen) {
        _gameState = GameState.paused;
      }
      _activePlaybackTile = null;
      _showReverseAnnouncementOverlay = false;
      _isConfirmingRestart = true;
    });

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (ctx) {
        return Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 380),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
            decoration: BoxDecoration(
              color: theme.panelBg,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: const Color(0xFFEF4444).withValues(alpha: 0.6),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFEF4444).withValues(alpha: 0.20),
                  blurRadius: 28,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Glowing Warning Icon Badge
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFFEF4444).withValues(alpha: 0.15),
                    border: Border.all(color: const Color(0xFFEF4444), width: 1.8),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.35),
                        blurRadius: 16,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.restart_alt_rounded,
                    size: 32,
                    color: Color(0xFFEF4444),
                  ),
                ),
                const SizedBox(height: 16),

                // Dialog Header
                Text(
                  'RESTART SESSION?',
                  style: GoogleFonts.exo2(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.5,
                    color: Colors.white,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),

                // Subtitle Explanation
                Text(
                  'Are you sure you want to restart?\nYour active progress at LEVEL $_level will be reset back to Level 1.',
                  style: GoogleFonts.exo2(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: theme.textPrimary.withValues(alpha: 0.75),
                    height: 1.4,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),

                // Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(false),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.textPrimary,
                          side: BorderSide(color: theme.panelBorder),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'KEEP PLAYING',
                          style: GoogleFonts.exo2(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFEF4444),
                          foregroundColor: Colors.white,
                          elevation: 4,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'RESTART',
                          style: GoogleFonts.exo2(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted) return;

    setState(() {
      _isConfirmingRestart = false;
    });

    if (confirmed == true) {
      _inSessionHomeResumeState = null;
      _isWaitingForTryAgain = false;
      _startSession();
    } else {
      // User cancelled restart dialog - resume previous game state
      if (previousState == GameState.playback) {
        final bool resumeTryAgainGate =
            _isWaitingForTryAgain && !_isTutorialWaitingForTap;
        setState(() {
          _gameState = GameState.playback;
          _tileEntryScales = List.filled(9, 1.0);
          _syncSequenceLengthToLevel();
        });
        if (!_isTutorialWaitingForTap && !resumeTryAgainGate) {
          _runPlayback();
        }
      } else if (previousState == GameState.playerInput) {
        setState(() {
          _gameState = GameState.playerInput;
          _tileEntryScales = List.filled(9, 1.0);
        });
        _startInputTimer(resumeRemaining: true);
      } else if (previousState == GameState.successTransition) {
        setState(() {
          _gameState = GameState.successTransition;
          _tileEntryScales = List.filled(9, 1.0);
          _syncSequenceLengthToLevel();
        });
        _advanceToNextLevelPlayback(math.max(1, _level - 1));
      } else if (previousState == GameState.errorTransition) {
        setState(() {
          _correctErrorTile = null;
          _gameState = GameState.playback;
          _playerInput.clear();
          _tileEntryScales = List.filled(9, 1.0);
          _syncSequenceLengthToLevel();
          if (_isVisualTutorialActive && _level <= 2) {
            _isTutorialWaitingForTap = true;
            _isWaitingForTryAgain = false;
          } else {
            _isWaitingForTryAgain = true;
          }
        });
      } else {
        setState(() {
          _gameState = previousState;
        });
      }
    }
  }

  void _startSession() async {
    void launchGame() {
      if (!mounted) return;
      _cancelInputTimer();
      _particleManager.clear();
      _playbackSessionId++;
      final currentSession = _playbackSessionId;
      HapticFeedback.mediumImpact();

      setState(() {
        if (!_hasSeenTutorial) {
          _hasSeenTutorial = true;
          _showTutorialCard = false;
          _storageService?.setSeenTutorial(true);
        }
        _gameState = GameState.playback;
        _stateBeforePause = null;
        _inSessionHomeResumeState = null;
        _isWaitingForTryAgain = false;
        _isAdvancingLevel = false;
        _isTutorialWaitingForTap = false;
        _activePlaybackTile = null;
        _correctErrorTile = null;
        _cancelTapFlash();
        _activeTapTile = null;
        _sequence.clear();
        _playerInput.clear();
        _level = 1;
        _sequence.add(_random.nextInt(9));
        _currentStreak = 0;
        _sessionMaxLevel = 1;
        _sessionMaxStreak = 0;
        _showSessionSummary = false;
        _freeHintsRemainingInLevel = 1;
        _freeReplaysRemainingInLevel = 1;
        _hintedTile = null;
        _showHintCoachTip = false;
        _isHintNudged = false;
        _isSpotlightOnboardingActive = false;
        _spotlightStepIndex = 0;
        _interstitialsShownThisSession = 0;
        _hasOfferedAdFreePopupThisSession = false;
        _tileEntryScales = List.filled(9, 0.0);
      });

      // Reduce music volume during gameplay for maximum focus and concentration
      AudioService.instance.setAmbientVolume(0.09);

      // Persist valid initial Level 1 + 1-tile sequence immediately
      _saveGameProgress();

      // Staggered tile entry animation then either show Spotlight Onboarding or start playback
      Future.microtask(() async {
        for (int i = 0; i < 9; i++) {
          await Future.delayed(const Duration(milliseconds: 60));
          if (!mounted || _gameState != GameState.playback || _playbackSessionId != currentSession) return;
          setState(() => _tileEntryScales[i] = 1.0);
        }

        if (!mounted || _gameState != GameState.playback || _playbackSessionId != currentSession) return;
        if (!_hasSeenSpotlightOnboarding) {
          setState(() {
            _isSpotlightOnboardingActive = true;
            _spotlightStepIndex = 0;
          });
        } else if (_isVisualTutorialActive && _level <= 2) {
          setState(() {
            _isTutorialWaitingForTap = true;
          });
        } else {
          _runPlayback();
        }
      });
    }

    // Never show an unexpected interstitial immediately when tapping New Session / Restart.
    launchGame();
  }

  void _continueSession() async {
    _cancelInputTimer();
    _particleManager.clear();
    _playbackSessionId++;
    final currentSession = _playbackSessionId;
    HapticFeedback.mediumImpact();

    if (_inSessionHomeResumeState == GameState.playerInput) {
      _inSessionHomeResumeState = null;
      setState(() {
        if (!_hasSeenTutorial) {
          _hasSeenTutorial = true;
          _showTutorialCard = false;
          _storageService?.setSeenTutorial(true);
        }
        _syncSequenceLengthToLevel();
        _gameState = GameState.paused;
        _stateBeforePause = GameState.playerInput;
        _isAdvancingLevel = false;
        _isTutorialWaitingForTap = false;
        _isWaitingForTryAgain = false;
        _activePlaybackTile = null;
        _showReverseAnnouncementOverlay = false;
        _correctErrorTile = null;
        _cancelTapFlash();
        _activeTapTile = null;
        _showSessionSummary = false;
        _showHintCoachTip = false;
        _isHintNudged = false;
        _tileEntryScales = List.filled(9, 1.0);
      });
      AudioService.instance.setAmbientVolume(0.18);
      return;
    }

    _inSessionHomeResumeState = null;
    bool needsRepairedSave = false;

    setState(() {
      if (!_hasSeenTutorial) {
        _hasSeenTutorial = true;
        _showTutorialCard = false;
        _storageService?.setSeenTutorial(true);
      }
      _gameState = GameState.playback;
      _stateBeforePause = null;
      _isAdvancingLevel = false;
      _isTutorialWaitingForTap = false;
      _isWaitingForTryAgain = false;
      _activePlaybackTile = null;
      _showReverseAnnouncementOverlay = false;
      _correctErrorTile = null;
      _cancelTapFlash();
      _activeTapTile = null;
      _playerInput.clear();
      _showSessionSummary = false;
      _hintedTile = null;
      _showHintCoachTip = false;
      _isHintNudged = false;
      _tileEntryScales = List.filled(9, 0.0);

      if (_level < 1) _level = 1;
      final int prevLen = _sequence.length;
      _syncSequenceLengthToLevel();
      needsRepairedSave = (_sequence.length != prevLen);
    });

    // Reduce music volume during gameplay for maximum focus and concentration
    AudioService.instance.setAmbientVolume(0.09);

    if (needsRepairedSave) {
      await _saveGameProgress();
    }

    // Staggered tile entry animation
    for (int i = 0; i < 9; i++) {
      await Future.delayed(const Duration(milliseconds: 60));
      if (!mounted || _gameState != GameState.playback || _playbackSessionId != currentSession) return;
      setState(() => _tileEntryScales[i] = 1.0);
    }

    if (!mounted || _gameState != GameState.playback || _playbackSessionId != currentSession) return;
    if (_isVisualTutorialActive && _level <= 2) {
      setState(() {
        _isTutorialWaitingForTap = true;
      });
    } else {
      _runPlayback();
    }
  }

  // ── Playback Engine ──────────────────────────────────────────────────────
  Future<void> _runPlayback({bool skipReverseAnnouncement = false}) async {
    if (_gameState != GameState.playback) return;
    _syncSequenceLengthToLevel();
    final currentSession = _playbackSessionId;

    final bool isTutorialMode = _isVisualTutorialActive && _level <= 2;

    final bool isReverseMode = _isReverseLevel(_level);
    final bool showReverseBanner = isReverseMode && !skipReverseAnnouncement;
    if (mounted) {
      setState(() {
        _isSpotlightOnboardingActive = false;
        _spotlightStepIndex = 0;
        _showHintCoachTip = false;
        _isHintNudged = false;
        if (showReverseBanner) {
          _showReverseAnnouncementOverlay = true;
        }
      });
    }
    if (showReverseBanner) {
      _playReverseLevelWarningTone();
      _triggerHaptic(HapticType.heavy);
    }

    // Balanced adaptive speed: gentler ramp (780ms -> 480ms) + extra breathing room on Reverse Mode
    final int baseSpeedMs = (780 - (_level * 18)).clamp(480, 780) + (isReverseMode ? 120 : 0);
    final int speedMs = isTutorialMode ? 1600 : baseSpeedMs;
    final int activeMs = isTutorialMode ? 1000 : (speedMs * 0.72).round();
    final int gapMs = isTutorialMode ? 600 : (speedMs - activeMs);

    // Pre-playback pause (500ms for tutorial, 2.2s for Reverse Mode announcement, 300ms standard)
    final int prePauseMs = isTutorialMode ? 500 : (showReverseBanner ? 2200 : 300);
    await Future.delayed(Duration(milliseconds: prePauseMs));
    if (_showReverseAnnouncementOverlay && mounted) {
      setState(() => _showReverseAnnouncementOverlay = false);
    }
    if (_gameState != GameState.playback || _playbackSessionId != currentSession) return;

    for (int i = 0; i < _sequence.length; i++) {
      if (_gameState != GameState.playback || _playbackSessionId != currentSession) return;
      final tileIndex = _sequence[i];
      if (tileIndex < 0 || tileIndex >= 9) continue;

      setState(() => _activePlaybackTile = tileIndex);

      final theme = _themes[_selectedThemeIndex];
      _spawnTileSparks(tileIndex, theme.tileActiveGlow.withValues(alpha: 0.35));

      if (!_isSfxMuted) {
        AudioService.instance.playTone(_frequencies[tileIndex], activeMs / 1000.0);
      }

      await Future.delayed(Duration(milliseconds: activeMs));
      if (_gameState != GameState.playback || _playbackSessionId != currentSession) return;

      setState(() => _activePlaybackTile = null);
      await Future.delayed(Duration(milliseconds: gapMs));
    }

    if (_gameState == GameState.playback && _playbackSessionId == currentSession) {
      if (isTutorialMode) {
        // Brief 600ms transition so user cleanly sees playback end before input
        await Future.delayed(const Duration(milliseconds: 600));
        if (_gameState != GameState.playback || _playbackSessionId != currentSession) return;
      }
      setState(() {
        _gameState = GameState.playerInput;
        _playerInput.clear();
      });
      _startInputTimer();
    }
  }

  // ── Input Timer ──────────────────────────────────────────────────────────
  void _startInputTimer({bool resumeRemaining = false}) {
    _cancelInputTimer();
    if (_isVisualTutorialActive && _level <= 2) {
      _inputTimerPercentage = 1.0;
      _timerNotifier.value = 1.0;
      return;
    }
    if (!resumeRemaining || _totalInputTime <= 0) {
      _totalInputTime = 8.0 + (_sequence.length * 1.5) + (_isReverseLevel(_level) ? 3.0 : 0.0);
      _elapsedInputTime = 0.0;
      _lastInputElapsedTime = 0.0;
      _inputTimerPercentage = 1.0;
      _timerNotifier.value = 1.0;
    } else {
      final double pct =
          (1.0 - (_elapsedInputTime / _totalInputTime)).clamp(0.0, 1.0);
      _inputTimerPercentage = pct;
      _timerNotifier.value = pct;
      if (_elapsedInputTime >= _totalInputTime) {
        _handleTimeout();
        return;
      }
    }

    _inputTimer = Timer.periodic(const Duration(milliseconds: 50), (timer) {
      if (_gameState != GameState.playerInput) {
        _cancelInputTimer();
        return;
      }
      _elapsedInputTime += 0.05;
      final pct = (1.0 - (_elapsedInputTime / _totalInputTime)).clamp(0.0, 1.0);
      _inputTimerPercentage = pct;
      _timerNotifier.value = pct;

      if (_elapsedInputTime >= _totalInputTime) {
        _cancelInputTimer();
        _handleTimeout();
      } else {
        // Nudge players toward Replay / Hint (or their +AD upgrades) if they hesitate > 4.5s or time drops below 45%
        final bool idleOrLowTime =
            (_elapsedInputTime - _lastInputElapsedTime >= 4.5) || pct <= 0.45;
        if (idleOrLowTime &&
            !_isVisualTutorialActive &&
            _hintedTile == null &&
            !_isHintNudged) {
          setState(() {
            _isHintNudged = true;
            if (!_hasSeenHintTip && _freeHintsRemainingInLevel > 0) {
              _showHintCoachTip = true;
            }
          });
        }
        // Heartbeat haptic pulse during critical time (< 20%)
        if (pct <= 0.20 && (timer.tick % 10 == 0)) {
          _triggerHaptic(HapticType.heartbeat);
        }
      }
    });
  }

  void _cancelInputTimer() {
    _inputTimer?.cancel();
    _inputTimer = null;
  }

  void _handleTimeout() {
    if (_gameState != GameState.playerInput) return;
    _triggerHaptic(HapticType.error);
    final int errorSession = _playbackSessionId;
    final int? expectedTile = _expectedTileIndex(_playerInput.length);
    setState(() {
      _gameState = GameState.errorTransition;
      _currentStreak = 0;
      _correctErrorTile = expectedTile;
      _hintedTile = null;
      _showHintCoachTip = false;
      _isHintNudged = false;
    });
    _saveGameProgress();
    _playWrongMoveTune();

    final failMsg = _getFailurePraiseText();
    _triggerPraiseText(failMsg, const Color(0xFFEF4444));

    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted &&
          _gameState == GameState.errorTransition &&
          _playbackSessionId == errorSession) {
        setState(() {
          _correctErrorTile = null;
          _gameState = GameState.playback;
          _playerInput.clear();
          _syncSequenceLengthToLevel();
          if (_isVisualTutorialActive && _level <= 2) {
            _isTutorialWaitingForTap = true;
            _isWaitingForTryAgain = false;
          } else {
            _isWaitingForTryAgain = true;
          }
        });
      }
    });
  }

  // ── Pause / Resume ───────────────────────────────────────────────────────
  void _pauseActiveGameplay({bool saveProgress = false}) {
    if (_gameState != GameState.playback &&
        _gameState != GameState.playerInput) {
      return;
    }
    final GameState priorState = _gameState;
    _cancelInputTimer();
    _cancelTapFlash();
    _playbackSessionId++;
    setState(() {
      _stateBeforePause = priorState;
      _gameState = GameState.paused;
      _activePlaybackTile = null;
      _activeTapTile = null;
      _isSpotlightOnboardingActive = false;
      _spotlightStepIndex = 0;
      _showHintCoachTip = false;
      _isHintNudged = false;
      _showReverseAnnouncementOverlay = false;
      _tileEntryScales = List.filled(9, 1.0);
      _syncSequenceLengthToLevel();
    });
    AudioService.instance.setAmbientVolume(0.18);
    if (saveProgress) {
      _saveGameProgress();
    }
  }

  void _togglePause() {
    if (_gameState == GameState.playback || _gameState == GameState.playerInput) {
      _pauseActiveGameplay();
      HapticFeedback.selectionClick();
    } else if (_gameState == GameState.paused) {
      final GameState resumeTarget =
          (_stateBeforePause == GameState.playerInput)
              ? GameState.playerInput
              : GameState.playback;
      _stateBeforePause = null;
      setState(() {
        _gameState = resumeTarget;
        _syncSequenceLengthToLevel();
      });
      AudioService.instance.setAmbientVolume(0.09);
      HapticFeedback.selectionClick();
      if (resumeTarget == GameState.playerInput) {
        _startInputTimer(resumeRemaining: true);
      } else if (!_isTutorialWaitingForTap && !_isWaitingForTryAgain) {
        _runPlayback();
      }
    }
  }

  // ── Hint & Direct Rewarded Ad System ────────────────────────────────────
  void _triggerHint() {
    if (_gameState != GameState.playerInput || _playerInput.length >= _sequence.length) return;

    final nextTile = _expectedTileIndex(_playerInput.length);
    if (nextTile == null) return;
    final theme = _themes[_selectedThemeIndex];

    _spawnTileSparks(nextTile, theme.tileActiveGlow);

    setState(() {
      _hintedTile = nextTile;
    });

    HapticFeedback.mediumImpact();
  }

  void _onHintPressed(GameTheme theme) {
    if (_gameState != GameState.playerInput || _isAdActive) return;

    _lastInputElapsedTime = _elapsedInputTime;
    if (!_hasSeenHintTip) {
      _hasSeenHintTip = true;
      _storageService?.setSeenHintTip(true);
    }

    if (_freeHintsRemainingInLevel > 0) {
      setState(() {
        _freeHintsRemainingInLevel--;
        _showHintCoachTip = false;
        _isHintNudged = false;
      });
      _saveGameProgress();
      _triggerHint();
    } else {
      setState(() {
        _showHintCoachTip = false;
        _isHintNudged = false;
      });
      _playDirectRewardedAd(
        theme,
        offlineRewardLabel: 'extra hints',
        onRewardEarned: () {
          _stateBeforePause = null;
          if (_gameState != GameState.playerInput) {
            setState(() {
              _gameState = GameState.playerInput;
            });
          }
          _startInputTimer();
          _triggerHint();
        },
      );
    }
  }

  void _showTestInterstitialOverlay({VoidCallback? onDismissed}) {
    onDismissed?.call();
  }

  void _showRewardedAdSkippedSnackBar() {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Watch the full video to claim your reward.'),
        behavior: SnackBarBehavior.floating,
        backgroundColor: Color(0xFFD97706),
        duration: Duration(seconds: 2),
      ),
    );
  }

  void _setAdActive(bool active) {
    if (_isAdActive == active) return;
    if (mounted) {
      setState(() => _isAdActive = active);
    } else {
      _isAdActive = active;
    }
  }

  void _playDirectRewardedAd(
    GameTheme theme, {
    required VoidCallback onRewardEarned,
    String offlineRewardLabel = 'extra hints',
  }) async {
    if (_isAdActive) return;
    _setAdActive(true);
    _cancelInputTimer();
    HapticFeedback.mediumImpact();
    final int requestSessionId = _playbackSessionId;
    final GameState initialGameState = _gameState;

    bool shown = false;
    try {
      shown = await AdService.instance.showRewardedAdOrLoad(
        onUserEarnedReward: (reward) {
          if (mounted) {
            onRewardEarned();
          }
        },
        onDismissed: () {
          _setAdActive(false);
          if (mounted && _gameState == GameState.playerInput && _inputTimer == null) {
            _startInputTimer(resumeRemaining: true);
          }
        },
        onDismissedWithoutReward: _showRewardedAdSkippedSnackBar,
      );
    } catch (_) {
      shown = false;
    } finally {
      if (!shown) {
        _setAdActive(false);
      }
    }

    if (shown) return;

    // Ad is not available (e.g. device is offline). Only show the offline prompt
    // if the player is still in the same state (active input or paused round).
    if (!mounted ||
        _playbackSessionId != requestSessionId ||
        _gameState != initialGameState ||
        (_gameState != GameState.playerInput && _gameState != GameState.paused)) {
      return;
    }

    _showAdNotAvailableDialog(theme, offlineRewardLabel: offlineRewardLabel);
  }

  void _showAdNotAvailableDialog(
    GameTheme theme, {
    String offlineRewardLabel = 'extra hints',
  }) async {
    HapticFeedback.lightImpact();
    _cancelInputTimer();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: theme.panelBg.withValues(alpha: 0.96),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: const Color(0xFFF59E0B).withValues(alpha: 0.5),
            width: 1.5,
          ),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.wifi_off_rounded,
                color: Color(0xFFF59E0B),
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'AD NOT AVAILABLE',
                style: GoogleFonts.exo2(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1.5,
                  color: theme.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'Please connect to the internet to watch an ad and unlock $offlineRewardLabel.',
          style: TextStyle(
            color: theme.textPrimary.withValues(alpha: 0.85),
            fontSize: 13,
            height: 1.45,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              backgroundColor: const Color(0xFFF59E0B).withValues(alpha: 0.15),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: BorderSide(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                ),
              ),
            ),
            child: const Text(
              'OK',
              style: TextStyle(
                color: Color(0xFFF59E0B),
                fontWeight: FontWeight.bold,
                fontSize: 12,
                letterSpacing: 1.0,
              ),
            ),
          ),
        ],
      ),
    );

    if (mounted && _gameState == GameState.playerInput) {
      _startInputTimer(resumeRemaining: true);
    }
  }

  Widget _buildDirectAdOverlay(GameTheme theme) => const SizedBox.shrink();

  // ── Go Home ──────────────────────────────────────────────────────────────
  void _goHome() async {
    _cancelInputTimer();
    _particleManager.clear();
    _playbackSessionId++; // Cancel any active async playback loops
    _syncSequenceLengthToLevel();

    GameState? homeResumeState;
    if (_gameState == GameState.paused) {
      homeResumeState = _stateBeforePause;
    } else if (_gameState == GameState.playerInput ||
        _gameState == GameState.playback) {
      homeResumeState = _gameState;
    }

    setState(() {
      _inSessionHomeResumeState = homeResumeState;
      _gameState = GameState.startScreen;
      _stateBeforePause = null;
      _isAdvancingLevel = false;
      _isTutorialWaitingForTap = false;
      _isWaitingForTryAgain = false;
      _activePlaybackTile = null;
      _showReverseAnnouncementOverlay = false;
      _correctErrorTile = null;
      _isSpotlightOnboardingActive = false;
      _spotlightStepIndex = 0;
      _cancelTapFlash();
      _activeTapTile = null;
      _showHintCoachTip = false;
      _isHintNudged = false;
      _tileEntryScales = List.filled(9, 1.0);
      if (homeResumeState != GameState.playerInput) {
        _hintedTile = null;
        _inputTimerPercentage = 1.0;
      }
      if (_sequence.isNotEmpty) {
        _hasSavedSession = true;
      }
    });
    AudioService.instance.setAmbientVolume(0.35);
    HapticFeedback.selectionClick();

    if (_sequence.isNotEmpty) {
      await _saveGameProgress();
    }
  }

  // ── Reset Session ────────────────────────────────────────────────────────
  void _resetSession() {
    _cancelInputTimer();
    _particleManager.clear();
    _playbackSessionId++; // Cancel any active async playback loops

    // Capture session summary before reset
    final lvl = _level;
    final streak = _currentStreak;
    final wasMeaningful = lvl > 1 || streak > 0;

    setState(() {
      _gameState = GameState.startScreen;
      _stateBeforePause = null;
      _isAdvancingLevel = false;
      _isTutorialWaitingForTap = false;
      _sequence.clear();
      _playerInput.clear();
      _level = 1;
      _currentStreak = 0;
      _freeReplaysRemainingInLevel = 1;
      _activePlaybackTile = null;
      _showReverseAnnouncementOverlay = false;
      _correctErrorTile = null;
      _isSpotlightOnboardingActive = false;
      _spotlightStepIndex = 0;
      _cancelTapFlash();
      _activeTapTile = null;
      _hintedTile = null;
      _showHintCoachTip = false;
      _isHintNudged = false;
      _tileEntryScales = List.filled(9, 1.0);
      _inputTimerPercentage = 1.0;
      if (wasMeaningful) {
        _sessionMaxLevel = lvl;
        _sessionMaxStreak = streak;
        _showSessionSummary = true;
      }
    });
    AudioService.instance.setAmbientVolume(0.35);
    HapticFeedback.mediumImpact();

    if (wasMeaningful) {
      // Auto-dismiss summary after 3 seconds
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) setState(() => _showSessionSummary = false);
      });
    }
  }

  void _cancelTapFlash() {
    _tapFlashTimer?.cancel();
    _tapFlashTimer = null;
  }

  void _triggerConfirmedTapFlash(int index, GameTheme theme) {
    _cancelTapFlash();
    setState(() => _activeTapTile = index);
    _spawnTileSparks(index, theme.tileActiveGlow);
    if (!_isSfxMuted) {
      AudioService.instance.playTone(_frequencies[index], 0.22);
    }
    _tapFlashTimer = Timer(const Duration(milliseconds: 140), () {
      if (mounted && _activeTapTile == index) {
        setState(() => _activeTapTile = null);
      }
    });
  }

  void _startWatchAgainPlayback() {
    _cancelInputTimer();
    _cancelTapFlash();
    _playbackSessionId++;
    _stateBeforePause = null;
    _inSessionHomeResumeState = null;
    setState(() {
      _gameState = GameState.playback;
      _isWaitingForTryAgain = false;
      _activePlaybackTile = null;
      _activeTapTile = null;
      _hintedTile = null;
      _showHintCoachTip = false;
      _isHintNudged = false;
      _playerInput.clear();
      _syncSequenceLengthToLevel();
    });
    HapticFeedback.selectionClick();
    _runPlayback(skipReverseAnnouncement: true);
  }

  void _startTryAgainPlayback() {
    if (_gameState != GameState.playback || !_isWaitingForTryAgain) return;
    setState(() {
      _isWaitingForTryAgain = false;
    });
    HapticFeedback.selectionClick();
    _runPlayback();
  }

  void _onWatchAgainPressed(GameTheme theme, {bool allowFromPause = false}) {
    if (_isAdActive) return;
    final bool canReplayNow = _gameState == GameState.playerInput ||
        (allowFromPause &&
            _gameState == GameState.paused &&
            _stateBeforePause == GameState.playerInput);
    if (!canReplayNow) return;

    if (_freeReplaysRemainingInLevel > 0) {
      setState(() {
        _freeReplaysRemainingInLevel--;
      });
      _saveGameProgress();
      _startWatchAgainPlayback();
    } else {
      _playDirectRewardedAd(
        theme,
        offlineRewardLabel: 'another replay',
        onRewardEarned: _startWatchAgainPlayback,
      );
    }
  }

  // ── Tile Click ───────────────────────────────────────────────────────────
  void _handleTileClick(int clickedIndex) {
    if (_isTutorialWaitingForTap) {
      _startTutorialPlayback();
      return;
    }
    if (_gameState != GameState.playerInput) return;

    final int? expectedIndex = _expectedTileIndex(_playerInput.length);
    if (expectedIndex == null) {
      _syncSequenceLengthToLevel();
      return;
    }

    _triggerHaptic(HapticType.light);

    if (_hintedTile != null) {
      setState(() {
        _hintedTile = null;
      });
    }

    final theme = _themes[_selectedThemeIndex];

    if (clickedIndex == expectedIndex) {
      _lastInputElapsedTime = _elapsedInputTime;
      _triggerConfirmedTapFlash(clickedIndex, theme);
      setState(() {
        _showHintCoachTip = false;
        _isHintNudged = false;
        _playerInput.add(clickedIndex);
      });

      if (_playerInput.length == _sequence.length) {
        // SUCCESS
        _cancelInputTimer();
        final completedLevel = _level;
        final int successSession = _playbackSessionId;
        bool shouldPersistHighScore = false;
        bool shouldPersistSeenTutorial = false;

        setState(() {
          _gameState = GameState.successTransition;
          _currentStreak++;
          // Atomically advance level AND sequence together so saved/reloaded state
          // can never hold an incremented level with a shorter sequence.
          _level++;
          _sequence.add(_nextRandomTile(
            avoidTile: _sequence.isNotEmpty ? _sequence.last : null,
          ));
          _syncSequenceLengthToLevel();
          _freeHintsRemainingInLevel = 1;
          _freeReplaysRemainingInLevel = 1;
          _inSessionHomeResumeState = null;
          _isWaitingForTryAgain = false;
          if (completedLevel > _sessionMaxLevel) _sessionMaxLevel = completedLevel;
          if (_currentStreak > _sessionMaxStreak) _sessionMaxStreak = _currentStreak;
          if (completedLevel > _highScore) {
            _highScore = completedLevel;
            shouldPersistHighScore = true;
          }

          if (_isVisualTutorialActive && _level > 2) {
            _isVisualTutorialActive = false;
            _hasSeenTutorial = true;
            shouldPersistSeenTutorial = true;
          }
        });
        if (shouldPersistHighScore) {
          _storageService?.setHighScore(_highScore);
        }
        if (shouldPersistSeenTutorial) {
          _storageService?.setSeenTutorial(true);
        }
        _saveGameProgress();
        _recordLeaderboardScore(completedLevel, _currentStreak);

        _triggerHaptic(HapticType.victory);
        _spawnSuccessSparks(theme.accentColor);
        _triggerGridRippleWave();

        // Trigger Focus Praise Text Popup!
        final praiseMsg = _getPraiseForLevel(completedLevel);
        _triggerPraiseText(praiseMsg, theme.accentColor);

        if (!_isSfxMuted) {
          // Crisp, uplifting 3-note victory chime slightly louder than tile taps (0.40–0.44 vs 0.28)
          Future.delayed(const Duration(milliseconds: 60), () {
            if (!mounted || _isSfxMuted) return;
            AudioService.instance.playTone(523.25, 0.16, volume: 0.40);
            Future.delayed(const Duration(milliseconds: 90), () {
              if (!mounted || _isSfxMuted) return;
              AudioService.instance.playTone(659.25, 0.18, volume: 0.42);
              Future.delayed(const Duration(milliseconds: 100), () {
                if (!mounted || _isSfxMuted) return;
                AudioService.instance.playTone(783.99, 0.30, volume: 0.44);
              });
            });
          });
        }

        Future.delayed(const Duration(milliseconds: 850), () {
          if (mounted &&
              _gameState == GameState.successTransition &&
              _playbackSessionId == successSession) {
            _showLevelCompletedModal(context, theme, completedLevel);
          }
        });
      }
    } else {
      // FAILURE (zero-punishment rule: highlight expected tile & replay sequence)
      _cancelInputTimer();
      _cancelTapFlash();
      final int errorSession = _playbackSessionId;
      setState(() {
        _gameState = GameState.errorTransition;
        _currentStreak = 0;
        _activeTapTile = null;
        _isSpotlightOnboardingActive = false;
        _spotlightStepIndex = 0;
        _showHintCoachTip = false;
        _isHintNudged = false;
        _correctErrorTile = expectedIndex;
      });
      _saveGameProgress();
      _triggerHaptic(HapticType.error);
      _playWrongMoveTune();

      final failMsg = _getFailurePraiseText();
      _triggerPraiseText(failMsg, const Color(0xFFEF4444));

      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted &&
            _gameState == GameState.errorTransition &&
            _playbackSessionId == errorSession) {
          setState(() {
            _correctErrorTile = null;
            _gameState = GameState.playback;
            _playerInput.clear();
            _syncSequenceLengthToLevel();
            if (_isVisualTutorialActive && _level <= 2) {
              _isTutorialWaitingForTap = true;
              _isWaitingForTryAgain = false;
            } else {
              _isWaitingForTryAgain = true;
            }
          });
        }
      });
    }
  }

  // ── Status Text ──────────────────────────────────────────────────────────
  String _getStatusText() {
    final bool isReverse = _isReverseLevel(_activeDisplayLevel);
    switch (_gameState) {
      case GameState.startScreen:
        return 'Clear your mind. Tap Start to begin.';
      case GameState.playback:
        if (_isWaitingForTryAgain) {
          return 'Missed a step! Tap below when ready to replay.';
        }
        return isReverse
            ? '🔄 Watch pattern... Tap in REVERSE order!'
            : 'Watch the spark pattern carefully...';
      case GameState.playerInput:
        return isReverse
            ? '🔄 Tap the pattern in REVERSE order!'
            : 'Now replicate the pattern from memory.';
      case GameState.paused:
        return 'Breathe in, breathe out. Session paused.';
      case GameState.successTransition:
        return isReverse ? '✦ Reverse Inversion Mastered! Advancing...' : '✦ Excellent focus! Advancing...';
      case GameState.errorTransition:
        return 'Focus shifted. Try again!';
    }
  }

  // ── Grid Tile Builder ─────────────────────────────────────────────────────
  Widget _buildGridTile(int index, GameTheme theme) {
    final bool isHovered = _hoverStates[index];
    final bool isPlaybackFlash =
        _gameState == GameState.playback && _activePlaybackTile == index;
    final bool isTapFlash = _activeTapTile == index;
    final bool isHinted = _hintedTile == index;
    final bool isRippleFlash = _rippleTileIndex == index;
    final bool isErrorFlash =
        _gameState == GameState.errorTransition && _correctErrorTile == index;
    final bool isSuccess = _gameState == GameState.successTransition;
    final bool isFlashing = isPlaybackFlash || isTapFlash || isHinted || isRippleFlash;
    final bool inputLock = _gameState != GameState.playerInput;

    double scale = _tileEntryScales[index];
    if (isTapFlash) {
      scale *= 0.94;
    } else if (isFlashing) {
      scale *= 1.05;
    }

    double translateY = 0.0;
    if (isTapFlash) {
      translateY = 2.0;
    } else if (isHovered && !inputLock) {
      translateY = -4.0;
    }

    final bool isReverse = _isReverseLevel(_level);
    final Color activeGlowColor = isReverse ? const Color(0xFFC084FC) : theme.tileActiveGlow;

    Color tileColor = theme.tileDefault;
    if (isSuccess) {
      tileColor = theme.successColor.withValues(alpha: 0.18);
    } else if (isFlashing) {
      tileColor = activeGlowColor.withValues(alpha: 0.85);
    } else if (isErrorFlash) {
      tileColor = const Color(0xFFEF4444).withValues(alpha: 0.75);
    } else if (isHovered && !inputLock) {
      tileColor = theme.tileDefault.withValues(alpha: 0.20);
    }

    BoxShadow? glowShadow;
    if (isSuccess) {
      glowShadow = BoxShadow(
        color: theme.successColor.withValues(alpha: 0.4),
        blurRadius: 16,
        spreadRadius: 1,
      );
    } else if (isFlashing) {
      glowShadow = BoxShadow(
        color: activeGlowColor.withValues(alpha: 0.85),
        blurRadius: 22,
        spreadRadius: 3,
      );
    } else if (isErrorFlash) {
      glowShadow = BoxShadow(
        color: const Color(0xFFEF4444).withValues(alpha: 0.80),
        blurRadius: 22,
        spreadRadius: 3,
      );
    }

    // Highlight the most recently correctly-entered tile briefly
    final bool playerHitHighlight = _gameState == GameState.playerInput &&
        _playerInput.isNotEmpty &&
        _playerInput.last == index;

    // Spotlight Focus Dimming during Level 1 & 2 Visual Tutorial
    final bool isTutorialActive = _isVisualTutorialActive && _level <= 2;
    int? activeTutorialTargetTile;
    if (isTutorialActive) {
      if (_gameState == GameState.playback) {
        activeTutorialTargetTile = _activePlaybackTile;
      } else if (_gameState == GameState.playerInput && _playerInput.length < _sequence.length) {
        activeTutorialTargetTile = _sequence[_playerInput.length];
      }
    }

    final double tileOpacity = (isTutorialActive && activeTutorialTargetTile != null && index != activeTutorialTargetTile)
        ? 0.28
        : 1.0;

    return AnimatedOpacity(
      duration: const Duration(milliseconds: 250),
      opacity: tileOpacity,
      child: HintTilePulse(
        isHinted: isHinted,
        pulseColor: theme.tileActiveGlow,
        child: MouseRegion(
        cursor: inputLock ? SystemMouseCursors.basic : SystemMouseCursors.click,
        onEnter: (event) {
          if (!inputLock && event.kind == PointerDeviceKind.mouse) {
            setState(() => _hoverStates[index] = true);
          }
        },
        onExit: (_) => setState(() => _hoverStates[index] = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!inputLock) {
              _handleTileClick(index);
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            curve: Curves.easeOutCubic,
            transform: Matrix4.identity()
              ..translate(0.0, translateY)
              ..scale(scale),
            decoration: BoxDecoration(
              color: tileColor,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isErrorFlash
                    ? const Color(0xFFEF4444)
                    : isSuccess
                        ? theme.successColor.withValues(alpha: 0.5)
                        : isFlashing
                            ? theme.tileActiveGlow
                            : playerHitHighlight
                                ? theme.accentColor.withValues(alpha: 0.6)
                                : theme.panelBorder.withValues(alpha: 0.45),
                width: isFlashing || isErrorFlash || isSuccess ? 2.0 : 1.0,
              ),
              boxShadow: glowShadow != null
                  ? [glowShadow]
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.2),
                        blurRadius: 6,
                        offset: const Offset(0, 4),
                      )
                    ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5),
                child: Center(
                  child: AnimatedOpacity(
                    opacity: isFlashing || isErrorFlash || isSuccess ? 0.0 : (inputLock ? 0.0 : 0.15),
                    duration: const Duration(milliseconds: 200),
                    child: Text(
                      '${index + 1}',
                      style: TextStyle(
                        color: theme.textPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.w300,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

  // ── Input Timer Bar ──────────────────────────────────────────────────────
  Widget _buildInputTimerBar(GameTheme theme) {
    if (_isVisualTutorialActive && _level <= 2) {
      return const SizedBox(height: 0, width: double.infinity);
    }
    return ValueListenableBuilder<double>(
      valueListenable: _timerNotifier,
      builder: (context, pctVal, _) {
        final remainingSecs = math.max(0.0, _totalInputTime - _elapsedInputTime);
        final pct = pctVal.clamp(0.0, 1.0);

    final Color barColor;
    final Color glowColor;
    final String statusText;
    final IconData statusIcon;

    if (pct > 0.40) {
      barColor = theme.accentColor;
      glowColor = theme.tileActiveGlow;
      statusText = 'TIME REMAINING';
      statusIcon = Icons.timer_outlined;
    } else if (pct > 0.20) {
      barColor = const Color(0xFFF59E0B);
      glowColor = const Color(0xFFFBBF24);
      statusText = 'HURRY UP!';
      statusIcon = Icons.bolt_rounded;
    } else {
      barColor = const Color(0xFFEF4444);
      glowColor = const Color(0xFFF87171);
      statusText = 'CRITICAL TIME!';
      statusIcon = Icons.warning_amber_rounded;
    }

    return AnimatedOpacity(
      opacity: _gameState == GameState.playerInput ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 250),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8.0),
        child: Column(
          children: [
            // Header Row: Status Tag & Digital Seconds Counter
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(statusIcon, size: 12, color: barColor),
                    const SizedBox(width: 4),
                    Text(
                      statusText,
                      style: GoogleFonts.exo2(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: barColor,
                      ),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: barColor.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    '${remainingSecs.toStringAsFixed(1)}s',
                    style: GoogleFonts.exo2(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.0,
                      color: barColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),

            // Neon Capsule Energy Track
            LayoutBuilder(
              builder: (context, constraints) {
                final trackWidth = constraints.maxWidth;
                final barWidth = trackWidth * pct;

                return Container(
                  height: 10,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(
                      color: barColor.withValues(alpha: 0.35),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: barColor.withValues(alpha: 0.15),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Active Progress Fill
                      Container(
                        width: barWidth,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          gradient: LinearGradient(
                            colors: [
                              barColor.withValues(alpha: 0.6),
                              barColor,
                              glowColor,
                            ],
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: barColor.withValues(alpha: 0.45),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                      ),

                      // Leading-Edge Energy Spark Orb
                      if (pct > 0.02)
                        Positioned(
                          left: math.max(0, barWidth - 8),
                          top: -2,
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white,
                              boxShadow: [
                                BoxShadow(
                                  color: barColor,
                                  blurRadius: 10,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  },
);
  }

  Widget _buildHintCoachTip(GameTheme theme, Color hintColor) {
    return GestureDetector(
      onTap: () {
        if (!_hasSeenHintTip) {
          _hasSeenHintTip = true;
          _storageService?.setSeenHintTip(true);
        }
        setState(() => _showHintCoachTip = false);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: hintColor.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: hintColor.withValues(alpha: 0.6),
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lightbulb_rounded, size: 13, color: hintColor),
              const SizedBox(width: 5),
              Text(
                'Stuck? Tap HINT (FREE) below to reveal!',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: hintColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── HUD Item ─────────────────────────────────────────────────────────────
  Widget _buildHUDItem(String title, String value, GameTheme theme, {Color? valueColor, double fontSize = 18.0}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            title,
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              letterSpacing: 1.1,
              color: theme.textPrimary.withValues(alpha: 0.5),
            ),
          ),
        ),
        const SizedBox(height: 3),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          transitionBuilder: (child, animation) => ScaleTransition(
            scale: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutBack,
            ),
            child: child,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              key: ValueKey<String>(value),
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: FontWeight.bold,
                color: valueColor ?? theme.textPrimary,
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Theme Dot ─────────────────────────────────────────────────────────────
  Widget _buildThemeDot(int index, GameTheme currentTheme) {
    final isSelected = _selectedThemeIndex == index;
    final themePreset = _themes[index];

    return GestureDetector(
      onTap: () {
        _selectTheme(index);
        HapticFeedback.selectionClick();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        margin: const EdgeInsets.symmetric(horizontal: 3),
        width: isSelected ? 24 : 18,
        height: isSelected ? 24 : 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            colors: [themePreset.bgGradient[1], themePreset.accentColor],
          ),
          border: Border.all(
            color: isSelected ? currentTheme.textPrimary : Colors.transparent,
            width: 2.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: themePreset.accentColor.withValues(alpha: 0.6),
                    blurRadius: 10,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
      ),
    );
  }

  // ── Sequence Progress Dots ───────────────────────────────────────────────
  Widget _buildProgressDots(GameTheme theme) {
    if (_gameState != GameState.playerInput || _sequence.isEmpty) {
      return const SizedBox(height: 16);
    }
    return SizedBox(
      height: 16,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: List.generate(_sequence.length, (i) {
          final bool filled = i < _playerInput.length;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: filled ? 8 : 6,
            height: filled ? 8 : 6,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: filled
                  ? theme.accentColor
                  : theme.textPrimary.withValues(alpha: 0.2),
              boxShadow: filled
                  ? [BoxShadow(color: theme.accentColor.withValues(alpha: 0.5), blurRadius: 6)]
                  : null,
            ),
          );
        }),
      ),
    );
  }

  // ── Session Summary Card ─────────────────────────────────────────────────
  Widget _buildSessionSummary(GameTheme theme) {
    return AnimatedOpacity(
      opacity: _showSessionSummary ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 400),
      child: IgnorePointer(
        ignoring: !_showSessionSummary,
        child: Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(
            color: theme.panelBg.withValues(alpha: 0.9),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: theme.accentColor.withValues(alpha: 0.35)),
            boxShadow: [
              BoxShadow(color: theme.accentColor.withValues(alpha: 0.1), blurRadius: 20),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Column(
                children: [
                  Text('SESSION',
                      style: TextStyle(
                          fontSize: 9,
                          letterSpacing: 1.6,
                          color: theme.textPrimary.withValues(alpha: 0.4))),
                  const SizedBox(height: 2),
                  Text('SUMMARY',
                      style: TextStyle(
                          fontSize: 9,
                          letterSpacing: 1.6,
                          color: theme.textPrimary.withValues(alpha: 0.4))),
                ],
              ),
              _buildHUDItem('LEVEL REACHED', _sessionMaxLevel.toString(), theme,
                  valueColor: theme.accentColor),
              _buildHUDItem('BEST STREAK', _sessionMaxStreak.toString(), theme),
            ],
          ),
        ),
      ),
    );
  }

  // ── Praise Text Overlay ──────────────────────────────────────────────────
  Widget _buildPraiseTextOverlay(GameTheme theme) {
    if (_activePraiseText == null) return const SizedBox.shrink();

    return AnimatedBuilder(
      animation: _praiseController,
      builder: (context, child) {
        if (_praiseController.isDismissed || _praiseController.value >= 0.98) {
          return const SizedBox.shrink();
        }

        final opacity = (1.0 - _praiseOpacityAnimation.value).clamp(0.0, 1.0);
        final scale = _praiseScaleAnimation.value.clamp(0.0, 1.4);
        final translateY = -40.0 * _praiseController.value;

        return Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Transform.translate(
                  offset: Offset(0, translateY),
                  child: Transform.scale(
                    scale: scale,
                    child: Opacity(
                      opacity: opacity,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          _activePraiseText!,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.exo2(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.8,
                            color: Colors.white,
                            shadows: [
                              Shadow(
                                color: _activePraiseColor,
                                blurRadius: 28,
                              ),
                              Shadow(
                                color: _activePraiseColor.withValues(alpha: 0.8),
                                blurRadius: 16,
                              ),
                              const Shadow(
                                color: Colors.black,
                                blurRadius: 10,
                                offset: Offset(0, 4),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Interactive Animated Visual Tutorial Overlay ─────────────────────────
  Widget _buildInteractiveTutorialOverlay(GameTheme theme) {
    if (!_isVisualTutorialActive || _level > 2 || _gameState == GameState.startScreen || _gameState == GameState.paused || _isTutorialWaitingForTap) {
      return const SizedBox.shrink();
    }

    int? targetTileIndex;
    Color stepGlowColor = theme.accentColor;

    if (_gameState == GameState.playback) {
      targetTileIndex = _activePlaybackTile;
      stepGlowColor = theme.tileActiveGlow;
    } else if (_gameState == GameState.playerInput) {
      if (_playerInput.length < _sequence.length) {
        targetTileIndex = _sequence[_playerInput.length];
        stepGlowColor = const Color(0xFFFFD700);
      }
    }

    final double spacing = 12.0;
    final double tileSize = (_gridWidth - (spacing * 2)) / 3.0;

    double? targetX;
    double? targetY;
    if (targetTileIndex != null) {
      final int row = targetTileIndex ~/ 3;
      final int col = targetTileIndex % 3;
      targetX = (col * (tileSize + spacing)) + (tileSize / 2.0);
      targetY = (row * (tileSize + spacing)) + (tileSize / 2.0);
    }

    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _tutorialHandController,
          builder: (context, child) {
            final bounceOffset = _tutorialHandController.value * 12.0;
            return Stack(
              children: [
                // Glowing Target Pulsing Halo Ring & Hand Pointer Icon (when target tile is active)
                if (targetX != null && targetY != null) ...[
                  Positioned(
                    left: targetX - 32,
                    top: targetY - 32,
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: stepGlowColor, width: 2.5),
                        boxShadow: [
                          BoxShadow(
                            color: stepGlowColor.withValues(alpha: 0.6),
                            blurRadius: 18 + (_tutorialHandController.value * 10),
                            spreadRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: targetX - 20,
                    top: targetY + 10 + bounceOffset,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.touch_app_rounded,
                          size: 40,
                          color: stepGlowColor,
                          shadows: [
                            Shadow(
                              color: stepGlowColor,
                              blurRadius: 14,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  // ── Dedicated Bottom Tutorial Guidance Card ──────────────────────────────
  Widget _buildBottomTutorialCard(GameTheme theme) {
    String badgeText = '';
    String titleText = '';
    String descText = '';
    IconData headerIcon = Icons.school_rounded;
    Color accentColor = theme.accentColor;

    if (_isTutorialWaitingForTap) {
      if (_level == 1) {
        badgeText = 'TUTORIAL • LEVEL 1';
        titleText = 'STEP 1: WATCH CLOSELY';
        descText = 'A tile will flash on the grid. Memorize which tile lights up!';
        headerIcon = Icons.visibility_rounded;
        accentColor = theme.tileActiveGlow;
      } else {
        badgeText = 'TUTORIAL • LEVEL 2';
        titleText = 'GROWING SEQUENCE';
        descText = 'Now 2 tiles will flash in sequence. Watch the exact order!';
        headerIcon = Icons.psychology_rounded;
        accentColor = const Color(0xFF38BDF8);
      }
    } else if (_gameState == GameState.playback) {
      badgeText = 'PLAYBACK ACTIVE';
      titleText = 'OBSERVE THE SPARK';
      descText = _level == 1
          ? 'Keep your eyes on the flashing tile!'
          : 'Memorize the order of both tiles!';
      headerIcon = Icons.remove_red_eye_rounded;
      accentColor = theme.tileActiveGlow;
    } else if (_gameState == GameState.playerInput) {
      final currentStep = _playerInput.length + 1;
      final totalSteps = _sequence.length;
      badgeText = 'YOUR TURN';
      titleText = totalSteps > 1
          ? 'TAP TILE $currentStep OF $totalSteps'
          : 'TAP THE MATCHING TILE';
      descText = totalSteps > 1
          ? 'Tap each tile in the exact order you observed.'
          : 'Tap the highlighted tile indicated by the pointer.';
      headerIcon = Icons.touch_app_rounded;
      accentColor = const Color(0xFFFFD700);
    } else {
      badgeText = 'TUTORIAL';
      titleText = 'GET READY';
      descText = 'Follow the steps to master Brain Reboot!';
      headerIcon = Icons.school_rounded;
      accentColor = theme.accentColor;
    }

    return Container(
      constraints: const BoxConstraints(maxWidth: 380),
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      decoration: BoxDecoration(
        color: theme.panelBg.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accentColor.withValues(alpha: 0.55),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: accentColor.withValues(alpha: 0.18),
            blurRadius: 20,
            spreadRadius: 1,
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header Row with Badge & Icon
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: accentColor.withValues(alpha: 0.15),
                  border: Border.all(color: accentColor, width: 1.2),
                ),
                child: Icon(headerIcon, size: 14, color: accentColor),
              ),
              const SizedBox(width: 8),
              Text(
                badgeText,
                style: GoogleFonts.exo2(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                  color: accentColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),

          // Main Step Title
          Text(
            titleText,
            style: GoogleFonts.exo2(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              color: Colors.white,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),

          // Description Text
          Text(
            descText,
            style: GoogleFonts.exo2(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: theme.textPrimary.withValues(alpha: 0.85),
              height: 1.3,
            ),
            textAlign: TextAlign.center,
          ),

          // Interactive Action Button (when waiting for tap)
          if (_isTutorialWaitingForTap) ...[
            const SizedBox(height: 9),
            AnimatedBuilder(
              animation: _tutorialHandController,
              builder: (context, child) {
                final double smoothPulse =
                    Curves.easeInOut.transform(_tutorialHandController.value);
                return Transform.scale(
                  scale: 1.0 + (smoothPulse * 0.025),
                  child: NeonGlowPulse(
                    glowKey: const ValueKey('tutorial_watch_sequence_glow'),
                    glowColor: accentColor,
                    borderRadius: 14,
                    width: double.infinity,
                    animation: _tutorialHandController,
                    builder: (context, _) => ElevatedButton(
                      onPressed: _startTutorialPlayback,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentColor,
                        foregroundColor: Colors.black87,
                        elevation: 6 + (smoothPulse * 4),
                        shadowColor: accentColor.withValues(alpha: 0.8),
                        side: BorderSide(
                          color: Colors.white.withValues(
                            alpha: 0.35 + (smoothPulse * 0.55),
                          ),
                          width: 1.5,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.play_arrow_rounded, size: 18),
                            const SizedBox(width: 6),
                            Text(
                              'TAP TO WATCH SEQUENCE ⚡',
                              style: GoogleFonts.exo2(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1.0,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Transform.translate(
                              offset: Offset(0, -1.5 + (smoothPulse * 3.0)),
                              child: const Icon(
                                Icons.touch_app_rounded,
                                size: 17,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: _skipTutorial,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'SKIP TUTORIAL',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.0,
                  color: theme.textPrimary.withValues(alpha: 0.45),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Pause Overlay ────────────────────────────────────────────────────────
  Widget _buildPauseOverlay(GameTheme theme) {
    if (_isConfirmingRestart) {
      return const SizedBox.shrink();
    }
    if (_showReverseAnnouncementOverlay && _gameState == GameState.playback) {
      return _buildReverseModeAnnouncementOverlay(theme);
    }

    if (_gameState != GameState.paused) {
      return const SizedBox.shrink();
    }

    return Positioned.fill(
      child: GestureDetector(
        onTap: _togglePause,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: theme.accentColor.withValues(alpha: 0.40),
                      width: 1.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: theme.accentColor.withValues(alpha: 0.20),
                        blurRadius: 24,
                        spreadRadius: 2,
                      ),
                    ],
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Center(
                    child: LayoutBuilder(
                      builder: (context, constraints) => FittedBox(
                        fit: BoxFit.scaleDown,
                        child: SizedBox(
                          width: math.max(235.0, constraints.maxWidth),
                          child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Glowing Pulsing Pause Icon Badge
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: theme.accentColor.withValues(alpha: 0.15),
                              border: Border.all(color: theme.accentColor, width: 1.8),
                              boxShadow: [
                                BoxShadow(
                                  color: theme.accentColor.withValues(alpha: 0.35),
                                  blurRadius: 16,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                            child: Icon(
                              Icons.pause_rounded,
                              size: 30,
                              color: theme.accentColor,
                            ),
                          ),
                          const SizedBox(height: 10),

                          // Header with Orbitron & Gradient Mask
                          ShaderMask(
                            shaderCallback: (bounds) => LinearGradient(
                              colors: [
                                Colors.white,
                                theme.accentColor,
                              ],
                            ).createShader(bounds),
                            child: Text(
                              'SESSION PAUSED',
                              style: GoogleFonts.exo2(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 2.0,
                                color: Colors.white,
                              ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Take a deep breath • Tap to resume',
                            style: GoogleFonts.exo2(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w500,
                              color: theme.textPrimary.withValues(alpha: 0.65),
                            ),
                            textAlign: TextAlign.center,
                          ),

                          const SizedBox(height: 12),

                          // Session Stats HUD Snapshot
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.35),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: theme.panelBorder.withValues(alpha: 0.4),
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceAround,
                                children: [
                                  _buildHUDItem('LEVEL', 'LVL $_level', theme,
                                      valueColor: theme.accentColor, fontSize: 11.0),
                                  const SizedBox(width: 8),
                                  Container(height: 18, width: 1, color: theme.panelBorder.withValues(alpha: 0.3)),
                                  const SizedBox(width: 8),
                                  _buildHUDItem('STREAK', '$_currentStreak 🔥', theme, fontSize: 11.0),
                                  const SizedBox(width: 8),
                                  Container(height: 18, width: 1, color: theme.panelBorder.withValues(alpha: 0.3)),
                                  const SizedBox(width: 8),
                                  _buildHUDItem('BEST', 'LVL $_highScore', theme, fontSize: 11.0),
                                  if (_stateBeforePause == GameState.playerInput) ...[
                                    const SizedBox(width: 8),
                                    Container(height: 18, width: 1, color: theme.panelBorder.withValues(alpha: 0.3)),
                                    const SizedBox(width: 8),
                                    _buildHUDItem(
                                      'PROGRESS',
                                      '${_playerInput.length}/${_sequence.length}',
                                      theme,
                                      valueColor: const Color(0xFF38BDF8),
                                      fontSize: 11.0,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),

                          const SizedBox(height: 12),

                          // Primary Action Button: RESUME SESSION
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: _togglePause,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: theme.accentColor,
                                foregroundColor: Colors.black87,
                                elevation: 6,
                                shadowColor: theme.accentColor.withValues(alpha: 0.4),
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              icon: const Icon(Icons.play_arrow_rounded, size: 18),
                              label: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'RESUME SESSION',
                                  style: GoogleFonts.exo2(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                              ),
                            ),
                          ),

                          if (_stateBeforePause == GameState.playerInput) ...[
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: _buildPauseReplayButton(theme),
                            ),
                          ],

                          if (_level >= 11 ||
                              AdService.instance.isInterstitialFreeActive()) ...[
                            const SizedBox(height: 8),
                            Center(
                              child: _buildBreakAdFreeButton(theme),
                            ),
                          ],
                        ],
                      ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
    );
  }

  Widget _buildBreakAdFreeButton(GameTheme theme) {
    final Duration remaining =
        AdService.instance.remainingInterstitialFreeDuration();
    final bool isActive = remaining > Duration.zero;
    const Color activeColor = Color(0xFF10B981);
    const Color idleColor = Color(0xFFF59E0B);
    final Color accent = isActive ? activeColor : idleColor;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey(
          isActive ? 'break_ad_free_active_badge' : 'watch_break_ad_free_btn',
        ),
        onTap: (isActive || _isLoadingBreakAdPass)
            ? null
            : () => _watchAdForBreakAdFreePass(),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: isActive ? 0.16 : 0.14),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: accent.withValues(alpha: isActive ? 0.55 : 0.55),
              width: 1.2,
            ),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isActive)
                  Icon(
                    Icons.verified_user_rounded,
                    size: 16,
                    color: accent,
                  )
                else
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: accent.withValues(alpha: 0.65),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.block_rounded,
                          size: 11,
                          color: accent,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          'AD',
                          style: GoogleFonts.exo2(
                            fontSize: 9,
                            fontWeight: FontWeight.w900,
                            color: accent,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(width: 8),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isActive
                          ? 'AD-FREE • ${_formatRemainingDuration(remaining)}'
                          : (_isLoadingBreakAdPass
                              ? 'LOADING VIDEO AD...'
                              : '20 MIN AD-FREE'),
                      style: GoogleFonts.exo2(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: accent,
                      ),
                    ),
                    Text(
                      isActive
                          ? 'No popup ads or bottom ads'
                          : 'Watch 1 video • No Ads',
                      style: GoogleFonts.exo2(
                        fontSize: 8.5,
                        fontWeight: FontWeight.w600,
                        color: theme.textPrimary.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
                if (!isActive) ...[
                  const SizedBox(width: 8),
                  Icon(
                    Icons.play_circle_filled_rounded,
                    size: 17,
                    color: accent,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPauseReplayButton(GameTheme theme) {
    final bool hasFreeReplay = _freeReplaysRemainingInLevel > 0;
    final Color accent =
        hasFreeReplay ? const Color(0xFF38BDF8) : const Color(0xFFF59E0B);
    return AnimatedBuilder(
      animation: _tutorialHandController,
      builder: (context, child) {
        final double pulseVal = _isAdActive ? 0.0 : _tutorialHandController.value;
        return Container(
          decoration: _isAdActive
              ? null
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.16 + pulseVal * 0.16),
                      blurRadius: 8 + pulseVal * 4,
                      spreadRadius: 0.5,
                    ),
                  ],
                ),
          child: child,
        );
      },
      child: ElevatedButton.icon(
        key: const ValueKey('pause_replay_pattern_btn'),
        onPressed: _isAdActive
            ? null
            : () => _onWatchAgainPressed(theme, allowFromPause: true),
        style: ElevatedButton.styleFrom(
          backgroundColor: accent.withValues(alpha: 0.20),
          foregroundColor: theme.textPrimary,
          disabledBackgroundColor: theme.tileDefault.withValues(alpha: 0.4),
          disabledForegroundColor: theme.textPrimary.withValues(alpha: 0.3),
          side: BorderSide(color: accent.withValues(alpha: 0.65), width: 1.2),
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: Icon(
          hasFreeReplay ? Icons.replay_rounded : Icons.ondemand_video_rounded,
          size: 16,
          color: accent,
        ),
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            hasFreeReplay ? 'REPLAY PATTERN' : 'REPLAY (+AD)',
            style: GoogleFonts.exo2(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.0,
              color: accent,
            ),
          ),
        ),
      ),
    );
  }

  /// Shared glowing control button for HINT and REPLAY actions.
  Widget _buildHelpActionButton({
    Key? buttonKey,
    required VoidCallback? onPressed,
    required bool isActiveForGlow,
    required bool shouldBoostGlow,
    required bool isFree,
    required Color accentColor,
    required IconData icon,
    required String label,
    required GameTheme theme,
  }) {
    return AnimatedBuilder(
      animation: _tutorialHandController,
      builder: (context, child) {
        final double pulseVal =
            isActiveForGlow ? _tutorialHandController.value : 0.0;
        final double scale = shouldBoostGlow
            ? 1.0 + (pulseVal * 0.055)
            : (isActiveForGlow ? 1.0 + (pulseVal * 0.02) : 1.0);
        final double glowAlpha = shouldBoostGlow
            ? (0.42 + pulseVal * 0.40)
            : (isFree ? (0.14 + pulseVal * 0.14) : (0.16 + pulseVal * 0.16));
        return Transform.scale(
          scale: scale,
          child: Container(
            decoration: isActiveForGlow
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: accentColor.withValues(alpha: glowAlpha),
                        blurRadius: shouldBoostGlow
                            ? (14 + pulseVal * 8)
                            : (7 + pulseVal * 3),
                        spreadRadius: shouldBoostGlow ? 1.2 : 0.3,
                      ),
                    ],
                  )
                : null,
            child: child,
          ),
        );
      },
      child: ElevatedButton.icon(
        key: buttonKey,
        onPressed: onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: accentColor.withValues(alpha: isFree ? 0.22 : 0.20),
          foregroundColor: theme.textPrimary,
          disabledBackgroundColor: theme.tileDefault.withValues(alpha: 0.4),
          disabledForegroundColor: theme.textPrimary.withValues(alpha: 0.3),
          side: BorderSide(
            color: accentColor.withValues(
              alpha: isActiveForGlow
                  ? (shouldBoostGlow ? 0.95 : 0.72)
                  : 0.45,
            ),
            width: (isActiveForGlow && shouldBoostGlow) ? 1.7 : 1.1,
          ),
          elevation: 0,
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        icon: Icon(icon, size: 15, color: accentColor),
        label: Text(
          label,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 10.5,
            letterSpacing: 0.6,
            color: accentColor,
          ),
        ),
      ),
    );
  }

  Widget _buildTryAgainControlsRow(GameTheme theme) {
    final Color accentColor = theme.tileActiveGlow;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedBuilder(
              animation: _tutorialHandController,
              builder: (context, child) {
                final double t = _tutorialHandController.value;
                final double smoothPulse = 0.5 - 0.5 * math.cos(t * math.pi);
                return Transform.scale(
                  scale: 1.0 + (smoothPulse * 0.04),
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      boxShadow: [
                        BoxShadow(
                          color: accentColor.withValues(
                              alpha: 0.32 + (smoothPulse * 0.48)),
                          blurRadius: 14 + (smoothPulse * 10),
                          spreadRadius: 1 + (smoothPulse * 2.5),
                        ),
                      ],
                    ),
                    child: ElevatedButton.icon(
                      onPressed: _startTryAgainPlayback,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accentColor,
                        foregroundColor: Colors.black87,
                        elevation: 6,
                        shadowColor: accentColor.withValues(alpha: 0.7),
                        side: BorderSide(
                          color: Colors.white
                              .withValues(alpha: 0.35 + (smoothPulse * 0.5)),
                          width: 1.4,
                        ),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 13, vertical: 9),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 17),
                      label: Text(
                        'TAP TO TRY AGAIN ⚡',
                        style: GoogleFonts.exo2(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.9,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _confirmAndRestartSession(theme),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'RESTART',
                style: TextStyle(
                  color: theme.textPrimary.withValues(alpha: 0.55),
                  fontWeight: FontWeight.w600,
                  fontSize: 11,
                  letterSpacing: 0.9,
                ),
              ),
            ),
            const SizedBox(width: 4),
            ElevatedButton.icon(
              onPressed: _togglePause,
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.accentColor.withValues(alpha: 0.22),
                foregroundColor: theme.textPrimary,
                side: BorderSide(color: theme.accentColor.withValues(alpha: 0.45)),
                elevation: 0,
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.pause_rounded, size: 16),
              label: const Text(
                'PAUSE',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 10.5,
                  letterSpacing: 0.7,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReverseRoundBanner(GameTheme theme) {
    if (!_isReverseLevel(_activeDisplayLevel) || _gameState == GameState.startScreen || _gameState == GameState.paused) {
      return const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFF8B5CF6).withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFC084FC).withValues(alpha: 0.7), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF8B5CF6).withValues(alpha: 0.45),
            blurRadius: 14,
            spreadRadius: 1,
          ),
        ],
      ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('🔄', style: TextStyle(fontSize: 15)),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Reverse Round!',
                    style: GoogleFonts.exo2(
                      fontSize: 10.5,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  Text(
                    'Tap the pattern backwards — last tile first!',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.exo2(
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                      color: Colors.white.withValues(alpha: 0.90),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
    );
  }

  Widget _buildReverseModeAnnouncementOverlay(GameTheme theme) {
    if (!_showReverseAnnouncementOverlay || _gameState != GameState.playback) {
      return const SizedBox.shrink();
    }

    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 250),
          opacity: _showReverseAnnouncementOverlay ? 1.0 : 0.0,
          child: Container(
            color: Colors.black.withValues(alpha: 0.50),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF8B5CF6).withValues(alpha: 0.95),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFC084FC), width: 2.0),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFC084FC).withValues(alpha: 0.80),
                        blurRadius: 28,
                        spreadRadius: 3,
                      ),
                    ],
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withValues(alpha: 0.20),
                          ),
                          child: const Text('🔄', style: TextStyle(fontSize: 28)),
                        ),
                        const SizedBox(height: 10),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'REVERSE MODE!',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.exo2(
                              fontSize: 19,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 2.0,
                              color: Colors.white,
                              shadows: const [
                                Shadow(color: Colors.black45, blurRadius: 12),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Tap the pattern in reverse order — last tile first!',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.exo2(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: Colors.white.withValues(alpha: 0.95),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Splash Screen Decorative Panel ───────────────────────────────────────
  Widget _buildSplashContent(GameTheme theme) {
    return Column(
      children: [
        const SizedBox(height: 12),
        // Orbital Pulsing Hero Logo
        _OrbitalHeroLogo(
          accentColor: theme.accentColor,
          onTap: () => _showLevelRoadmapModal(context, theme),
        ),
        const SizedBox(height: 18),
      ],
    );
  }

  Widget _buildInstruction(String bullet, String text, GameTheme theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Text(bullet,
              style: TextStyle(
                  color: theme.accentColor.withValues(alpha: 0.7), fontSize: 10)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                  fontSize: 12,
                  color: theme.textPrimary.withValues(alpha: 0.6),
                  height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  // ── Main Build ────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final isStart = _gameState == GameState.startScreen;
    final isGameActive = !isStart;
    final isReverseActive = isGameActive && _isReverseLevel(_activeDisplayLevel);
    final theme = isReverseActive ? reverseTheme : _themes[_selectedThemeIndex];
    // Use high-contrast Neon Cyan for the Hint button in Reverse Mode so it glows clearly against purple-magenta
    final Color freeHintColor =
        isReverseActive ? const Color(0xFF22D3EE) : theme.accentColor;
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final horizontalPadding = screenWidth < 360 ? 10.0 : 16.0;
    final isCompactHeight = screenHeight < 760;

    if (_splashStage == 0) {
      return CompanySplashScreen(
        theme: theme,
        onComplete: () {
          if (mounted) {
            setState(() {
              _splashStage = 1;
            });
          }
        },
      );
    }

    if (_splashStage == 1) {
      return FullScreenSplashScreen(
        theme: theme,
        onLoadingComplete: () {
          if (mounted) {
            setState(() {
              _splashStage = 2;
            });
            if (!_isMusicMuted) {
              AudioService.instance.startAmbientMusic();
            }
          }
        },
      );
    }

    return PopScope(
      canPop: !isGameActive,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (isGameActive) {
          if (_isSpotlightOnboardingActive) {
            _completeSpotlightOnboarding();
            return;
          }
          if (_gameState == GameState.paused) {
            _confirmAndRestartSession(theme);
          } else if (_gameState == GameState.playback || _gameState == GameState.playerInput) {
            _togglePause();
          } else if (_gameState == GameState.successTransition) {
            _advanceToNextLevelPlayback(_level - 1);
          }
        }
      },
      child: Scaffold(
      body: AnimatedGradientBackground(
        colors: theme.bgGradient,
        child: SafeArea(
          child: Stack(
            children: [
              Column(
            children: [
              // ── Full-Width Edge-to-Edge Header Bar ──────────────────────────────
              Padding(
                padding: EdgeInsets.only(
                  left: horizontalPadding,
                  right: horizontalPadding,
                  top: isCompactHeight ? 8.0 : 14.0,
                  bottom: isCompactHeight ? 6.0 : 10.0,
                ),
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Return to Home (Active Gameplay Only)
                        if (isGameActive) ...[
                          _buildIconToggle(
                            icon: Icons.home_outlined,
                            isActive: false,
                            onTap: _goHome,
                            theme: theme,
                            tooltip: 'Return to Home',
                          ),
                          const SizedBox(width: 4),
                        ],

                        // 1. Illuminated Leaderboard / Hall of Fame Icon (Available in Both Home & Gameplay!)
                        _buildLeaderboardIconButton(theme),
                        const SizedBox(width: 4),

                        // 2a. Ambient Music Toggle Button
                        _buildIconToggle(
                          icon: _isMusicMuted
                              ? Icons.music_off_rounded
                              : Icons.music_note_rounded,
                          isActive: !_isMusicMuted,
                          onTap: _toggleMusic,
                          theme: theme,
                          tooltip: _isMusicMuted ? 'Enable Music' : 'Mute Music',
                        ),
                        const SizedBox(width: 4),

                        // 2b. Sound Effects (SFX) Toggle Button
                        _buildIconToggle(
                          icon: _isSfxMuted
                              ? Icons.volume_off_outlined
                              : Icons.volume_up_outlined,
                          isActive: !_isSfxMuted,
                          onTap: _toggleSfx,
                          theme: theme,
                          tooltip: _isSfxMuted ? 'Enable SFX' : 'Mute SFX',
                        ),
                        const SizedBox(width: 4),

                        // 2c. Haptic Feedback Toggle Button
                        _buildIconToggle(
                          icon: _isHapticsMuted
                              ? Icons.vibration_outlined
                              : Icons.vibration_rounded,
                          isActive: !_isHapticsMuted,
                          onTap: _toggleHaptics,
                          theme: theme,
                          tooltip: _isHapticsMuted ? 'Enable Haptics' : 'Mute Haptics',
                        ),

                        // 3. How to Play Icon (Home Screen Only)
                        if (isStart) ...[
                          const SizedBox(width: 4),
                          _buildIconToggle(
                            icon: Icons.help_outline_rounded,
                            isActive: false,
                            onTap: () => _showTutorialModal(context, theme),
                            theme: theme,
                            tooltip: 'How to Play',
                          ),
                        ],

                        // 5. Theme Dots (hidden in Reverse Mode since Reverse Mode uses its fixed purple theme)
                        if (!isReverseActive) ...[
                          const SizedBox(width: 4),
                          Row(
                            key: const ValueKey('theme_dots_row'),
                            mainAxisSize: MainAxisSize.min,
                            children: List.generate(
                              _themes.length,
                              (i) => _buildThemeDot(i, theme),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),

              // ── Centered Main Content Area ─────────────────────────────────────
              Expanded(
                child: LayoutBuilder(
                  builder: (context, viewportConstraints) {
                    final double availWidth = viewportConstraints.maxWidth;
                    final double availHeight = viewportConstraints.maxHeight;
                    final double cardPadH = screenWidth < 360 ? 14.0 : 18.0;
                    final double cardPadV = isCompactHeight ? 14.0 : 18.0;
                    final double maxPanelWidth =
                        math.min(420.0, availWidth - horizontalPadding * 2);
                    final double maxGridFromWidth =
                        math.max(160.0, maxPanelWidth - cardPadH * 2);

                    final bool isReverseBannerVisible =
                        isGameActive && _isReverseLevel(_activeDisplayLevel);
                    final bool isTimerVisible =
                        !isStart && !(_isVisualTutorialActive && _level <= 2 && !_isSpotlightOnboardingActive);
                    final bool isTutorialCardVisible =
                        isGameActive && _isVisualTutorialActive && _level <= 2 && !_isSpotlightOnboardingActive;

                    // Reserve vertical space for HUD, optional reverse banner, timer, status, gaps, and bottom controls
                    // so the 3x3 grid scales cleanly and everything fits in one screen without scrolling.
                    final double reservedHeight = (cardPadV * 2) +
                        52.0 + // HUD
                        (isReverseBannerVisible ? 54.0 : 0.0) +
                        (isTimerVisible ? 42.0 : 0.0) +
                        (isTutorialCardVisible ? 186.0 : 96.0) + // progress + tutorial card (button + skip) or status/tip + bottom controls
                        (isTutorialCardVisible ? 12.0 : (isCompactHeight ? 12.0 : 20.0)) +
                        16.0; // scrollview vertical padding
                    final double maxGridFromHeight =
                        math.max(150.0, availHeight - reservedHeight);
                    final double gridSize =
                        math.min(maxGridFromWidth, maxGridFromHeight);
                    final double controlsGap = (isGameActive && _isVisualTutorialActive && _level <= 2)
                        ? 10.0
                        : (isCompactHeight ? 12.0 : 22.0);

                    return Center(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.symmetric(
                          horizontal: horizontalPadding,
                          vertical: 6.0,
                        ),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // ── Session Summary (appears on splash after a session) ─
                              if (isStart) _buildSessionSummary(theme),

                    // ── Glassmorphic Main Panel ───────────────────────────
                    Container(
                      decoration: BoxDecoration(
                        color: theme.panelBg,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: _gameState == GameState.successTransition
                              ? theme.successColor.withValues(alpha: 0.55)
                              : theme.panelBorder,
                          width: 1.5,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.35),
                            blurRadius: 32,
                            offset: const Offset(0, 12),
                          ),
                          if (_gameState == GameState.successTransition)
                            BoxShadow(
                              color: theme.successColor.withValues(alpha: 0.12),
                              blurRadius: 24,
                              spreadRadius: 4,
                            ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: cardPadH,
                            vertical: cardPadV,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // ── HUD ─────────────────────────────────────
                              AnimatedCrossFade(
                                duration: const Duration(milliseconds: 280),
                                crossFadeState: isStart
                                    ? CrossFadeState.showFirst
                                    : CrossFadeState.showSecond,
                                firstChild: const SizedBox(height: 0, width: double.infinity),
                                secondChild: Padding(
                                  padding: EdgeInsets.only(bottom: isCompactHeight ? 10.0 : 14.0),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                                    children: [
                                      _buildHUDItem('LEVEL', _level.toString(), theme),
                                      _buildHUDItem('STREAK', _currentStreak.toString(), theme,
                                          valueColor: _currentStreak > 0
                                              ? theme.accentColor
                                              : null),
                                      _buildHUDItem(
                                          'BEST',
                                          _highScore.toString(),
                                          theme),
                                    ],
                                  ),
                                ),
                              ),

                              // ── Reverse Challenge Round Banner ─────────────
                              if (!isStart) _buildReverseRoundBanner(theme),

                              // ── Input Timer Bar ──────────────────────────
                              _buildInputTimerBar(theme),

                              // ── Grid (or splash content) ─────────────────
                              if (isStart)
                                _buildSplashContent(theme)
                              else
                                SizedBox(
                                  key: _gridSpotlightKey,
                                  width: gridSize,
                                  height: gridSize,
                                  child: Stack(
                                    children: [
                                      ShakeWidget(
                                        shake: _gameState == GameState.errorTransition,
                                        child: LayoutBuilder(
                                          builder: (context, constraints) {
                                            _gridWidth = constraints.maxWidth;
                                            _gridHeight = constraints.maxWidth;
                                            return GridView.count(
                                              shrinkWrap: true,
                                              physics:
                                                  const NeverScrollableScrollPhysics(),
                                              crossAxisCount: 3,
                                              mainAxisSpacing: gridSize < 230 ? 8 : 12,
                                              crossAxisSpacing: gridSize < 230 ? 8 : 12,
                                              children: List.generate(
                                                9,
                                                (index) => _buildGridTile(index, theme),
                                              ),
                                            );
                                          },
                                        ),
                                      ),
                                      // Particle canvas overlay
                                      Positioned.fill(
                                        child: IgnorePointer(
                                          child: ListenableBuilder(
                                            listenable: _particleManager,
                                            builder: (context, _) => CustomPaint(
                                              painter: ParticlePainter(
                                                  particles:
                                                      _particleManager.particles),
                                            ),
                                          ),
                                        ),
                                      ),
                                        // Praise Text Overlay
                                        _buildPraiseTextOverlay(theme),
                                        // Pause overlay
                                       _buildPauseOverlay(theme),
                                       // Direct Rewarded Ad overlay
                                       _buildDirectAdOverlay(theme),
                                        // Interactive Visual Tutorial Overlay
                                        _buildInteractiveTutorialOverlay(theme),
                                     ],
                                   ),
                                ),

                              if (isGameActive) ...[
                                SizedBox(height: isCompactHeight ? 8.0 : 12.0),
                                // Progress dots
                                _buildProgressDots(theme),
                                if (!_isVisualTutorialActive || _level > 2 || _isSpotlightOnboardingActive) ...[
                                  SizedBox(height: isCompactHeight ? 6.0 : 10.0),
                                  // Status text (or Smart Hint Coach Tip on hesitation/retry)
                                  if (_showHintCoachTip &&
                                      _gameState == GameState.playerInput &&
                                      _freeHintsRemainingInLevel > 0)
                                    _buildHintCoachTip(theme, freeHintColor)
                                  else
                                    Text(
                                      _getStatusText(),
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        color: theme.textPrimary.withValues(alpha: 0.65),
                                        height: 1.3,
                                      ),
                                    ),
                                ],
                              ] else ...[
                                const SizedBox(height: 8),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(height: controlsGap),

                    // ── Controls Row / Tutorial Guidance ───────────────────────
                    if (isGameActive && _isVisualTutorialActive && _level <= 2 && !_isSpotlightOnboardingActive) ...[
                      _buildBottomTutorialCard(theme),
                    ] else if (isGameActive && _isWaitingForTryAgain && _gameState == GameState.playback && !_isSpotlightOnboardingActive) ...[
                      _buildTryAgainControlsRow(theme),
                    ] else ...[
                      // ── Controls Row ────────────────────────────────────────
                      Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (isGameActive) ...[
                                Builder(
                                  builder: (context) {
                                    final bool isInputActive =
                                        _gameState == GameState.playerInput &&
                                            !_isAdActive;
                                    final int remainingTiles = math.max(
                                        0, _sequence.length - _playerInput.length);
                                    final bool hasFreeHint =
                                        _freeHintsRemainingInLevel > 0;
                                    final bool hasFreeReplay =
                                        _freeReplaysRemainingInLevel > 0;
                                    final Color hintAccent = hasFreeHint
                                        ? freeHintColor
                                        : const Color(0xFFF59E0B);
                                    final Color replayAccent = hasFreeReplay
                                        ? const Color(0xFF38BDF8)
                                        : const Color(0xFFF59E0B);
                                    final bool boostHint = isInputActive &&
                                        _isHintNudged &&
                                        (remainingTiles <= 1 || !hasFreeReplay);
                                    final bool boostReplay = isInputActive &&
                                        _isHintNudged &&
                                        remainingTiles > 1;
                                    return Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _buildHelpActionButton(
                                          buttonKey: _hintSpotlightKey,
                                          onPressed: !isInputActive
                                              ? null
                                              : () => _onHintPressed(theme),
                                          isActiveForGlow: isInputActive,
                                          shouldBoostGlow: boostHint,
                                          isFree: hasFreeHint,
                                          accentColor: hintAccent,
                                          icon: hasFreeHint
                                              ? Icons.lightbulb_outline_rounded
                                              : Icons.ondemand_video_rounded,
                                          label: hasFreeHint
                                              ? 'HINT (FREE)'
                                              : 'HINT (+AD)',
                                          theme: theme,
                                        ),
                                        const SizedBox(width: 8),
                                        _buildHelpActionButton(
                                          buttonKey: _watchAgainSpotlightKey,
                                          onPressed: !isInputActive
                                              ? null
                                              : () =>
                                                  _onWatchAgainPressed(theme),
                                          isActiveForGlow: isInputActive,
                                          shouldBoostGlow: boostReplay,
                                          isFree: hasFreeReplay,
                                          accentColor: replayAccent,
                                          icon: hasFreeReplay
                                              ? Icons.replay_rounded
                                              : Icons.ondemand_video_rounded,
                                          label: hasFreeReplay
                                              ? 'REPLAY PATTERN'
                                              : 'REPLAY (+AD)',
                                          theme: theme,
                                        ),
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(width: 8),
                                TextButton(
                                  onPressed: (_gameState == GameState.successTransition ||
                                          _gameState == GameState.errorTransition)
                                      ? null
                                      : () => _confirmAndRestartSession(theme),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 8),
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  child: Text(
                                    'RESTART',
                                    style: TextStyle(
                                      color: theme.textPrimary.withValues(alpha: 0.55),
                                      fontWeight: FontWeight.w600,
                                      fontSize: 11,
                                      letterSpacing: 0.9,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                ElevatedButton.icon(
                                  onPressed: (_gameState == GameState.successTransition ||
                                          _gameState == GameState.errorTransition)
                                      ? null
                                      : _togglePause,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor:
                                        theme.accentColor.withValues(alpha: 0.22),
                                    foregroundColor: theme.textPrimary,
                                    disabledBackgroundColor:
                                        theme.tileDefault.withValues(alpha: 0.4),
                                    disabledForegroundColor:
                                        theme.textPrimary.withValues(alpha: 0.3),
                                    side: BorderSide(
                                        color: theme.accentColor.withValues(alpha: 0.45)),
                                    elevation: 0,
                                    minimumSize: Size.zero,
                                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 8),
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(12)),
                                  ),
                                  icon: Icon(
                                    _gameState == GameState.paused
                                        ? Icons.play_arrow_rounded
                                        : Icons.pause_rounded,
                                    size: 16,
                                  ),
                                  label: Text(
                                    _gameState == GameState.paused ? 'RESUME' : 'PAUSE',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 10.5,
                                        letterSpacing: 0.7),
                                  ),
                                ),
                              ] else ...[
                                if (_hasSavedSession) ...[
                                  TextButton(
                                    onPressed: () => _confirmAndRestartSession(theme),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 8),
                                      minimumSize: Size.zero,
                                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                    ),
                                    child: Text(
                                      'NEW SESSION',
                                      style: TextStyle(
                                        color: theme.textPrimary.withValues(alpha: 0.55),
                                        fontWeight: FontWeight.w600,
                                        fontSize: 11,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  ElevatedButton.icon(
                                    onPressed: _continueSession,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: theme.accentColor,
                                      foregroundColor: Colors.black87,
                                      elevation: 6,
                                      shadowColor: theme.accentColor.withValues(alpha: 0.45),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 16, vertical: 12),
                                      shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(16)),
                                    ),
                                    icon: const Icon(Icons.play_arrow_rounded, size: 18),
                                    label: Text(
                                      'CONTINUE (LVL $_level)',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                        letterSpacing: 1.1,
                                      ),
                                    ),
                                  ),
                                ] else ...[
                                  ElevatedButton(
                                    onPressed: _startSession,
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: theme.accentColor,
                                      foregroundColor: Colors.black87,
                                      elevation: 6,
                                      shadowColor: theme.accentColor.withValues(alpha: 0.45),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 24, vertical: 14),
                                      shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(16)),
                                    ),
                                    child: const Text(
                                      'NEW SESSION',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        letterSpacing: 1.3,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 6),
                  ],
                ),
              ),
            ),
            );
                  },
                ),
              ),
        _buildBannerAdSpace(theme),
      ],
    ),
              if (_isSpotlightOnboardingActive && _gameState != GameState.paused)
                _buildSpotlightOnboardingOverlay(theme, freeHintColor),
            ],
          ),
        ),
      ),
    ),
    );
  }

  void _advanceSpotlightStep() {
    if (_spotlightStepIndex < 2) {
      setState(() => _spotlightStepIndex++);
    } else {
      _completeSpotlightOnboarding();
    }
  }

  void _completeSpotlightOnboarding() {
    if (!_isSpotlightOnboardingActive) return;
    _hasSeenSpotlightOnboarding = true;
    _storageService?.setSeenSpotlightOnboarding(true);
    setState(() {
      _isSpotlightOnboardingActive = false;
      _spotlightStepIndex = 0;
      _isTutorialWaitingForTap = false;
    });
    if (_gameState == GameState.playback) {
      _runPlayback();
    }
  }

  Widget _buildSpotlightOnboardingOverlay(
      GameTheme theme, Color freeHintColor) {
    final steps = [
      SpotlightStep(
        targetKey: _gridSpotlightKey,
        badge: 'STEP 1 OF 3 • PATTERN MEMORY',
        title: 'Watch & Repeat the Matrix',
        description:
            'Tiles will glow in a pattern. Memorize the order, then tap the exact same tiles!',
        icon: Icons.grid_view_rounded,
        accentColor: theme.tileActiveGlow,
        borderRadius: 18.0,
        highlightPadding: const EdgeInsets.all(6.0),
      ),
      SpotlightStep(
        targetKey: _watchAgainSpotlightKey,
        badge: 'STEP 2 OF 3 • REPLAY PATTERN',
        title: 'Forgot the Pattern?',
        description:
            'Tap REPLAY PATTERN once every level to replay the sequence safely without losing your streak!',
        icon: Icons.replay_rounded,
        accentColor: const Color(0xFF38BDF8),
        borderRadius: 14.0,
        highlightPadding: const EdgeInsets.symmetric(horizontal: 2.0, vertical: 3.0),
      ),
      SpotlightStep(
        targetKey: _hintSpotlightKey,
        badge: 'STEP 3 OF 3 • FREE HELPER',
        title: 'Free Hint Every Level',
        description:
            'Forgot the next tile? Tap HINT (FREE) anytime to light up the right move!',
        icon: Icons.lightbulb_rounded,
        accentColor: freeHintColor,
        borderRadius: 14.0,
        highlightPadding: const EdgeInsets.symmetric(horizontal: 2.0, vertical: 3.0),
      ),
    ];

    return SpotlightOnboardingOverlay(
      steps: steps,
      currentStepIndex: _spotlightStepIndex,
      theme: theme,
      onNext: _advanceSpotlightStep,
      onSkip: _completeSpotlightOnboarding,
    );
  }

  Widget _buildBannerAdSpace(GameTheme theme) {
    if (AdService.instance.isInterstitialFreeActive() ||
        !_isBannerAdLoaded ||
        _bannerAd == null) {
      return const SizedBox.shrink();
    }
    return Container(
      width: double.infinity,
      height: _bannerAd!.size.height.toDouble(),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        border: Border(
          top: BorderSide(
            color: theme.panelBorder.withValues(alpha: 0.25),
            width: 1.0,
          ),
        ),
      ),
      child: SizedBox(
        width: _bannerAd!.size.width.toDouble(),
        height: _bannerAd!.size.height.toDouble(),
        child: AdWidget(ad: _bannerAd!),
      ),
    );
  }

  void _showAdFreeOfferDialog(
    GameTheme theme, {
    required VoidCallback onContinue,
  }) {
    if (!mounted) {
      onContinue();
      return;
    }

    const Color offerAccent = Color(0xFFF59E0B);
    bool handled = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.82),
      builder: (dialogCtx) {
        return PopScope(
          canPop: true,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop && !handled) {
              handled = true;
              onContinue();
            }
          },
          child: Dialog(
            key: const ValueKey('ad_free_offer_dialog'),
            backgroundColor: Colors.transparent,
            insetPadding:
                const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 360),
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 18),
              decoration: BoxDecoration(
                color: theme.panelBg.withValues(alpha: 0.97),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: offerAccent.withValues(alpha: 0.65),
                  width: 1.6,
                ),
                boxShadow: [
                  BoxShadow(
                    color: offerAccent.withValues(alpha: 0.28),
                    blurRadius: 28,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: offerAccent.withValues(alpha: 0.16),
                      border: Border.all(
                        color: offerAccent.withValues(alpha: 0.8),
                        width: 1.8,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: offerAccent.withValues(alpha: 0.35),
                          blurRadius: 16,
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.block_rounded,
                          size: 26,
                          color: offerAccent,
                        ),
                        Text(
                          'NO ADS',
                          style: GoogleFonts.exo2(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                            color: offerAccent,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'TIRED OF ADS?',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.exo2(
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.4,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Watch 1 short video for 20 MIN AD-FREE.\nNo popup ads or bottom ads!',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.exo2(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.4,
                      color: theme.textPrimary.withValues(alpha: 0.86),
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      key: const ValueKey('ad_free_offer_watch_btn'),
                      onPressed: () {
                        handled = true;
                        Navigator.of(dialogCtx).pop();
                        _watchAdForBreakAdFreePass(onComplete: onContinue);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: offerAccent,
                        foregroundColor: Colors.black,
                        elevation: 6,
                        shadowColor: offerAccent.withValues(alpha: 0.55),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 20),
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'WATCH 1 AD • 20 MIN FREE',
                          style: GoogleFonts.exo2(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.9,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    key: const ValueKey('ad_free_offer_dismiss_btn'),
                    onPressed: () {
                      handled = true;
                      Navigator.of(dialogCtx).pop();
                      onContinue();
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'NO THANKS',
                      style: GoogleFonts.exo2(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: theme.textPrimary.withValues(alpha: 0.58),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  // ── Level Progression Helper ─────────────────────────────────────────────
  void _advanceToNextLevelPlayback(int completedLevel, {bool allowAd = true}) async {
    if (!mounted || _gameState != GameState.successTransition || _isAdvancingLevel) return;
    _isAdvancingLevel = true;
    _playbackSessionId++;
    final GameTheme theme = _isReverseLevel(_activeDisplayLevel)
        ? reverseTheme
        : _themes[_selectedThemeIndex];

    void startNextLevelSequence() {
      _isAdvancingLevel = false;
      if (!mounted || _gameState != GameState.successTransition) return;
      setState(() {
        _gameState = GameState.playback;
        _syncSequenceLengthToLevel();
        if (_isVisualTutorialActive && _level <= 2) {
          _isTutorialWaitingForTap = true;
        }
      });
      AudioService.instance.setAmbientVolume(0.09);
      _saveGameProgress();
      if (!_isTutorialWaitingForTap) {
        _runPlayback();
      }
    }

    if (allowAd &&
        AdService.instance.shouldDisplayInterstitialOnLevelComplete(
          completedLevel,
        )) {
      final int shownBefore = AdService.instance.interstitialsShownCount;
      void onInterstitialClosed() {
        if (AdService.instance.interstitialsShownCount > shownBefore) {
          _interstitialsShownThisSession++;
        }
        final bool shouldOffer = !_hasOfferedAdFreePopupThisSession &&
            _interstitialsShownThisSession >= 2 &&
            !AdService.instance.isInterstitialFreeActive() &&
            AdService.instance.isRewardedAdReady &&
            mounted &&
            _gameState == GameState.successTransition;
        if (shouldOffer) {
          _hasOfferedAdFreePopupThisSession = true;
          _showAdFreeOfferDialog(theme, onContinue: startNextLevelSequence);
        } else {
          startNextLevelSequence();
        }
      }

      try {
        if (kIsWeb) {
          _showTestInterstitialOverlay(onDismissed: startNextLevelSequence);
        } else {
          final shown = await AdService.instance.showInterstitialAdOrLoad(
            onDismissed: onInterstitialClosed,
          );
          if (!shown) {
            startNextLevelSequence();
          }
        }
      } catch (_) {
        startNextLevelSequence();
      }
    } else {
      startNextLevelSequence();
    }
  }

  // ── Level Completed Victory Modal ───────────────────────────────────────
  void _showLevelCompletedModal(BuildContext context, GameTheme theme, int completedLevel) {
    HapticFeedback.mediumImpact();
    Future.delayed(const Duration(milliseconds: 80), () => HapticFeedback.mediumImpact());
    AudioService.instance.setAmbientVolume(0.18);

    String? milestoneRank;
    if (completedLevel == 5) {
      milestoneRank = 'SPARK INITIATE';
    } else if (completedLevel == 10) {
      milestoneRank = 'MATRIX ADEPT';
    } else if (completedLevel == 15) {
      milestoneRank = 'FOCUS SCHOLAR';
    } else if (completedLevel == 20) {
      milestoneRank = 'SPARK MASTER';
    } else if (completedLevel == 25) {
      milestoneRank = 'MATRIX GRANDMASTER';
    } else if (completedLevel == 30) {
      milestoneRank = 'MINDFUL LEGEND';
    }

    bool nextActionHandled = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      barrierColor: Colors.black.withValues(alpha: 0.8),
      builder: (dialogCtx) {
        return PopScope(
          canPop: true,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop && !nextActionHandled) {
              nextActionHandled = true;
              _advanceToNextLevelPlayback(completedLevel);
            }
          },
          child: Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
            child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
            decoration: BoxDecoration(
              color: theme.panelBg,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: theme.accentColor.withValues(alpha: 0.6), width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: theme.accentColor.withValues(alpha: 0.25),
                  blurRadius: 30,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: SingleChildScrollView(
              child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Glowing Trophy Icon Badge
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: theme.accentColor.withValues(alpha: 0.15),
                    border: Border.all(color: theme.accentColor, width: 2.0),
                    boxShadow: [
                      BoxShadow(
                        color: theme.accentColor.withValues(alpha: 0.35),
                        blurRadius: 18,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.emoji_events_rounded,
                    size: 34,
                    color: theme.accentColor,
                  ),
                ),
                const SizedBox(height: 12),

                // Victory Header
                ShaderMask(
                  shaderCallback: (bounds) => LinearGradient(
                    colors: [
                      Colors.white,
                      theme.accentColor,
                      theme.tileActiveGlow,
                    ],
                  ).createShader(bounds),
                  child: Text(
                    'LEVEL $completedLevel COMPLETED!',
                    style: GoogleFonts.exo2(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.6,
                      color: Colors.white,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 8),

                // 3-Star Performance Rating System
                Builder(
                  builder: (context) {
                    final int starsEarned = _inputTimerPercentage >= 0.65 ? 3 : (_inputTimerPercentage >= 0.30 ? 2 : 1);
                    final String starRatingText = starsEarned == 3
                        ? 'PERFECT SPARK! ⚡'
                        : (starsEarned == 2 ? 'GREAT FOCUS! 🎯' : 'LEVEL CLEARED! 🏁');
                    final Color starColor = starsEarned == 3
                        ? const Color(0xFFF59E0B)
                        : (starsEarned == 2 ? const Color(0xFF10B981) : const Color(0xFF06B6D4));

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List.generate(3, (index) {
                            final isEarned = index < starsEarned;
                            return Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 4.0),
                              child: Icon(
                                isEarned ? Icons.star_rounded : Icons.star_border_rounded,
                                size: index == 1 ? 34 : 26,
                                color: isEarned ? starColor : Colors.white24,
                              ),
                            );
                          }),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          starRatingText,
                          style: GoogleFonts.exo2(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            color: starColor,
                          ),
                        ),
                      ],
                    );
                  },
                ),
                if (milestoneRank != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: theme.accentColor.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: theme.accentColor.withValues(alpha: 0.5)),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.stars_rounded, size: 14, color: Colors.amber),
                          const SizedBox(width: 6),
                          Text(
                            'RANK UNLOCKED: $milestoneRank',
                            style: GoogleFonts.exo2(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                              color: theme.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 14),

                // Performance Summary HUD Grid
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.panelBorder.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildHUDItem('NEXT LEVEL', 'LVL $_level', theme,
                            valueColor: theme.accentColor, fontSize: 14.0),
                      ),
                      Container(
                        height: 24,
                        width: 1,
                        color: theme.panelBorder.withValues(alpha: 0.3),
                      ),
                      Expanded(
                        child: _buildHUDItem('STREAK', '$_currentStreak 🔥', theme,
                            fontSize: 14.0),
                      ),
                      Container(
                        height: 24,
                        width: 1,
                        color: theme.panelBorder.withValues(alpha: 0.3),
                      ),
                      Expanded(
                        child: _buildHUDItem(
                            'BEST SCORE',
                            'LVL $_highScore',
                            theme,
                            fontSize: 14.0),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Primary Action Button: CONTINUE TO NEXT LEVEL
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      if (!nextActionHandled) {
                        nextActionHandled = true;
                        Navigator.of(dialogCtx).pop();
                        _advanceToNextLevelPlayback(completedLevel);
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.accentColor,
                      foregroundColor: Colors.black87,
                      elevation: 8,
                      shadowColor: theme.accentColor.withValues(alpha: 0.5),
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    icon: const Icon(Icons.play_arrow_rounded, size: 22),
                    label: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'CONTINUE TO LEVEL $_level',
                        style: GoogleFonts.exo2(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 8),

                // Secondary Action Row: ROADMAP + CHALLENGE FRIEND
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          if (!nextActionHandled) {
                            nextActionHandled = true;
                            Navigator.of(dialogCtx).pop();
                            _showLevelRoadmapModal(
                              context,
                              theme,
                              onDismiss: () {
                                _advanceToNextLevelPlayback(completedLevel, allowAd: false);
                              },
                            );
                          }
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.textPrimary,
                          side: BorderSide(color: theme.panelBorder),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: Icon(
                          Icons.map_outlined,
                          size: 16,
                          color: theme.textPrimary.withValues(alpha: 0.75),
                        ),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'ROADMAP',
                            style: GoogleFonts.exo2(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.0,
                              color: theme.textPrimary.withValues(alpha: 0.85),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('victory_challenge_share_btn'),
                        onPressed: () {
                          GrowthService.instance.shareChallenge(
                            dialogCtx,
                            level: completedLevel,
                            streak: _currentStreak,
                            bestLevel: _highScore,
                          );
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: theme.accentColor,
                          backgroundColor:
                              theme.accentColor.withValues(alpha: 0.10),
                          side: BorderSide(
                            color: theme.accentColor.withValues(alpha: 0.6),
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: Icon(
                          Icons.share_rounded,
                          size: 15,
                          color: theme.accentColor,
                        ),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'CHALLENGE',
                            style: GoogleFonts.exo2(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: theme.accentColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 8),

                // Tertiary Action Button: RETURN TO MAIN MENU
                TextButton.icon(
                  onPressed: () {
                    if (!nextActionHandled) {
                      nextActionHandled = true;
                      Navigator.of(dialogCtx).pop();
                      _goHome();
                    }
                  },
                  icon: Icon(
                    Icons.home_outlined,
                    size: 16,
                    color: theme.textPrimary.withValues(alpha: 0.75),
                  ),
                  label: Text(
                    'MAIN MENU',
                    style: GoogleFonts.exo2(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.0,
                      color: theme.textPrimary.withValues(alpha: 0.75),
                    ),
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      );
    },
  ).then((_) {
    if (!nextActionHandled && mounted && _gameState == GameState.successTransition) {
      nextActionHandled = true;
      _advanceToNextLevelPlayback(completedLevel);
    }
  });

  GrowthService.instance.requestReviewIfEligible(
    completedLevel: completedLevel,
    storage: _storageService,
  );
}

  // ── Modular Modal Dialog Delegates ───────────────────────────────────────
  void _showTutorialModal(BuildContext context, GameTheme theme) {
    HapticFeedback.selectionClick();
    TutorialModal.show(
      context,
      theme: theme,
    );
  }

  void _showLevelRoadmapModal(BuildContext context, GameTheme theme, {VoidCallback? onDismiss}) {
    HapticFeedback.selectionClick();
    LevelRoadmapModal.show(
      context,
      theme: theme,
      currentLevel: _level,
      highScoreLevel: _highScore,
    ).then((_) {
      if (mounted) {
        onDismiss?.call();
      }
    });
  }

  void _showEditPlayerNameModal(BuildContext context, GameTheme theme, {bool returnToLeaderboard = true}) {
    HapticFeedback.selectionClick();
    EditPlayerNameModal.show(
      context,
      theme: theme,
      currentName: _playerName,
      onSave: (newName) async {
        final oldName = _playerName;
        if (!mounted) return;
        setState(() {
          _playerName = newName;
          for (int i = 0; i < _leaderboard.length; i++) {
            if (_leaderboard[i].playerName == oldName || _leaderboard[i].playerName == 'You') {
              _leaderboard[i] = LeaderboardEntry(
                playerName: newName,
                level: _leaderboard[i].level,
                streak: _leaderboard[i].streak,
                date: _leaderboard[i].date,
              );
            }
          }
        });
        if (_storageService != null) {
          await _storageService!.setPlayerName(newName);
          final String jsonStr = jsonEncode(_leaderboard.map((e) => e.toJson()).toList());
          await _storageService!.setHallOfFameJson(jsonStr);
        }
        if (returnToLeaderboard && mounted) {
          _showLeaderboardModal(context, theme);
        }
      },
    );
  }

  Future<void> _showLeaderboardModal(BuildContext context, GameTheme theme) async {
    if (_isOpeningLeaderboard) return;
    setState(() => _isOpeningLeaderboard = true);
    bool shouldRetry = false;
    try {
      HapticFeedback.selectionClick();
      // Connect to Google Play Games only when the player taps Leaderboard
      final bool synced = await _syncPlayGamesUserAndSettings(interactive: true);
      final bool signedIn = synced ||
          (PlayGamesService.hasConnectedInSession &&
              await PlayGamesService.isSignedIn());
      if (!mounted) return;

      if (signedIn && !synced && _highScore > 0) {
        await PlayGamesService.submitScore(_highScore);
      }

      final LeaderboardOpenResult result = signedIn
          ? await PlayGamesService.showLeaderboard(skipSignIn: true)
          : LeaderboardOpenResult(
              opened: false,
              error: PlayGamesService.lastAuthError ??
                  'Could not sign in to Google Play Games. Check your internet connection and try again.',
            );
      if (!result.opened && mounted) {
        final bool? dialogRetry = await showDialog<bool>(
          context: this.context,
          builder: (ctx) => AlertDialog(
            backgroundColor: theme.panelBg.withValues(alpha: 0.95),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(color: theme.accentColor.withValues(alpha: 0.5)),
            ),
            title: Text(
              'PLAY GAMES UNAVAILABLE',
              style: GoogleFonts.exo2(
                color: theme.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Could not open Google Play Games Leaderboard.',
                  style: TextStyle(
                    color: theme.textPrimary.withValues(alpha: 0.8),
                    fontSize: 13,
                  ),
                ),
                if (result.error != null && result.error!.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: SelectableText(
                      result.error!,
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () {
                  Navigator.of(ctx).pop(false);
                  if (mounted) {
                    LeaderboardModal.show(
                      this.context,
                      theme: theme,
                      leaderboard: _leaderboard,
                      activePlayerName: _playerName,
                      onEditGamerTag: () {
                        _showEditPlayerNameModal(this.context, theme);
                      },
                    );
                  }
                },
                child: Text(
                  'Offline Scores',
                  style: TextStyle(color: theme.textPrimary.withValues(alpha: 0.7)),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text('Retry', style: TextStyle(color: theme.accentColor)),
              ),
            ],
          ),
        );
        shouldRetry = (dialogRetry == true);
      }
    } finally {
      if (mounted) {
        setState(() => _isOpeningLeaderboard = false);
      } else {
        _isOpeningLeaderboard = false;
      }
    }
    if (shouldRetry && mounted) {
      await _showLeaderboardModal(this.context, theme);
    }
  }

  Widget _buildLeaderboardIconButton(GameTheme theme) {
    return Tooltip(
      message: 'Hall of Fame Leaderboard',
      child: Opacity(
        opacity: _isOpeningLeaderboard ? 0.55 : 1.0,
        child: GestureDetector(
          onTap: () {
            if (_isOpeningLeaderboard ||
                _gameState == GameState.successTransition ||
                _gameState == GameState.errorTransition) {
              return;
            }
            HapticFeedback.selectionClick();
            // Pause game safely if viewing leaderboard during active gameplay
            if ((_gameState == GameState.playerInput || _gameState == GameState.playback) &&
                !_isSpotlightOnboardingActive) {
              _pauseActiveGameplay();
            }
            _showLeaderboardModal(context, theme);
          },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: const Color(0xFFF59E0B).withValues(alpha: 0.65),
              width: 1.3,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.35),
                blurRadius: 10,
                spreadRadius: 1,
              ),
            ],
          ),
          child: const Icon(
            Icons.emoji_events_rounded,
            color: Color(0xFFFFC107),
            size: 20,
            shadows: [
              Shadow(
                color: Color(0xFFF59E0B),
                blurRadius: 10,
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Widget _buildIconToggle({
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
    required GameTheme theme,
    required String tooltip,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: isActive
                ? theme.accentColor.withValues(alpha: 0.15)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isActive
                  ? theme.accentColor.withValues(alpha: 0.4)
                  : theme.textPrimary.withValues(alpha: 0.12),
            ),
          ),
          child: Icon(
            icon,
            color: isActive
                ? theme.accentColor
                : theme.textPrimary.withValues(alpha: 0.55),
            size: 20,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Hint tile pulse animation widget
// ---------------------------------------------------------------------------
class _HintTilePulse extends StatefulWidget {
  final Widget child;
  final bool isHinted;
  final Color pulseColor;

  const _HintTilePulse({
    required this.child,
    required this.isHinted,
    required this.pulseColor,
  });

  @override
  State<_HintTilePulse> createState() => _HintTilePulseState();
}

class _HintTilePulseState extends State<_HintTilePulse>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scaleAnim;
  late Animation<double> _glowAnim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      duration: const Duration(milliseconds: 550),
      vsync: this,
    );
    _scaleAnim = Tween<double>(begin: 1.0, end: 1.15).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
    _glowAnim = Tween<double>(begin: 0.1, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );

    if (widget.isHinted) {
      _ctrl.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _HintTilePulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isHinted && !oldWidget.isHinted) {
      _ctrl.repeat(reverse: true);
    } else if (!widget.isHinted && oldWidget.isHinted) {
      _ctrl.stop();
      _ctrl.reset();
    }
  }

  void _startPulse() {
    _ctrl.forward(from: 0.0).then((_) {
      if (mounted) {
        _ctrl.reverse();
      }
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isHinted && _ctrl.isDismissed) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        return Transform.scale(
          scale: widget.isHinted ? _scaleAnim.value : 1.0,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: widget.isHinted
                  ? [
                      BoxShadow(
                        color: widget.pulseColor.withValues(alpha: 0.85 * _glowAnim.value),
                        blurRadius: 26 * _glowAnim.value,
                        spreadRadius: 4 * _glowAnim.value,
                      ),
                    ]
                  : null,
            ),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

// ---------------------------------------------------------------------------
// Smooth breathing scale node widget for Personal Best Peak level
// ---------------------------------------------------------------------------
class _PulsingBestPeakNode extends StatefulWidget {
  final Widget child;
  const _PulsingBestPeakNode({required this.child});

  @override
  State<_PulsingBestPeakNode> createState() => _PulsingBestPeakNodeState();
}

class _PulsingBestPeakNodeState extends State<_PulsingBestPeakNode>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      duration: const Duration(milliseconds: 1600),
      vsync: this,
    )..repeat(reverse: true);
    _scaleAnim = Tween<double>(begin: 0.92, end: 1.08).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, child) {
        return Transform.scale(
          scale: _scaleAnim.value,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

// ---------------------------------------------------------------------------
// Curved Connecting Line Painter for Level Roadmap
// ---------------------------------------------------------------------------
class _RoadmapSegmentPainter extends CustomPainter {
  final double startAlignX;
  final double endAlignX;
  final Color lineColor;

  _RoadmapSegmentPainter({
    required this.startAlignX,
    required this.endAlignX,
    required this.lineColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final startX = (size.width / 2) + (startAlignX * (size.width / 2));
    final endX = (size.width / 2) + (endAlignX * (size.width / 2));

    final paint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    final path = Path();
    path.moveTo(startX, 35);
    path.cubicTo(startX, 52, endX, 53, endX, 70);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _RoadmapSegmentPainter oldDelegate) {
    return oldDelegate.startAlignX != startAlignX ||
        oldDelegate.endAlignX != endAlignX ||
        oldDelegate.lineColor != lineColor;
  }
}

// ---------------------------------------------------------------------------
// Orbital pulsing hero logo widget
// ---------------------------------------------------------------------------
class _OrbitalHeroLogo extends StatefulWidget {
  final Color accentColor;
  final VoidCallback? onTap;
  const _OrbitalHeroLogo({required this.accentColor, this.onTap});

  @override
  State<_OrbitalHeroLogo> createState() => _OrbitalHeroLogoState();
}

class _OrbitalHeroLogoState extends State<_OrbitalHeroLogo>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _rotationAnim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      duration: const Duration(milliseconds: 3200),
      vsync: this,
    )..repeat();
    _rotationAnim = Tween<double>(begin: 0.0, end: 2 * math.pi).animate(_ctrl);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final scale = _ctrl.value <= 0.5
            ? (0.88 + (_ctrl.value * 2 * 0.22))
            : (1.10 - ((_ctrl.value - 0.5) * 2 * 0.22));

        return GestureDetector(
          onTap: () {
            if (widget.onTap != null) {
              HapticFeedback.selectionClick();
              widget.onTap!();
            }
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 105,
                height: 105,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    // Outer Ambient Glow Aura
                    Container(
                      width: 95 * scale,
                      height: 95 * scale,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.accentColor.withValues(alpha: 0.15),
                        boxShadow: [
                          BoxShadow(
                            color: widget.accentColor.withValues(alpha: 0.35 * scale),
                            blurRadius: 32 * scale,
                            spreadRadius: 4,
                          ),
                        ],
                      ),
                    ),
                    // Outer Orbit Ring
                    Transform.rotate(
                      angle: _rotationAnim.value,
                      child: Container(
                        width: 82,
                        height: 82,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: widget.accentColor.withValues(alpha: 0.35),
                            width: 1.5,
                          ),
                        ),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: widget.accentColor,
                              boxShadow: [
                                BoxShadow(
                                  color: widget.accentColor,
                                  blurRadius: 8,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    // Inner Core Container
                    Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            widget.accentColor.withValues(alpha: 0.65),
                            widget.accentColor.withValues(alpha: 0.12),
                          ],
                        ),
                        border: Border.all(
                          color: widget.accentColor.withValues(alpha: 0.75),
                          width: 1.8,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Center(
                        child: Icon(
                          Icons.bolt_rounded,
                          color: widget.accentColor,
                          size: 34,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                  color: widget.accentColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: widget.accentColor.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.map_outlined, size: 11, color: widget.accentColor),
                    const SizedBox(width: 4),
                    Text(
                      'TAP FOR LEVEL MAP',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.4,
                        color: widget.accentColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Pulsing glow animation widget (for splash logo)
// ---------------------------------------------------------------------------
class _PulsingGlow extends StatefulWidget {
  final Widget child;
  final Color color;
  const _PulsingGlow({required this.child, required this.color});

  @override
  State<_PulsingGlow> createState() => _PulsingGlowState();
}

class _PulsingGlowState extends State<_PulsingGlow>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      duration: const Duration(milliseconds: 1800),
      vsync: this,
    )..repeat(reverse: true);
    _anim = Tween<double>(begin: 0.5, end: 1.0).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, child) {
        return Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.35 * _anim.value),
                blurRadius: 30 * _anim.value,
                spreadRadius: 6 * _anim.value,
              ),
            ],
          ),
          child: widget.child,
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Animated Gradient Background
// ---------------------------------------------------------------------------
class AnimatedGradientBackground extends StatefulWidget {
  final List<Color> colors;
  final Widget child;

  const AnimatedGradientBackground({
    super.key,
    required this.colors,
    required this.child,
  });

  @override
  State<AnimatedGradientBackground> createState() =>
      _AnimatedGradientBackgroundState();
}

class _AnimatedGradientBackgroundState extends State<AnimatedGradientBackground>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(seconds: 22),
      vsync: this,
    )..repeat(reverse: true);
    _animation = Tween<double>(begin: 0.0, end: 1.0).animate(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        final val = _animation.value;
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment(-1.0 + val * 0.4, -1.0 + (1 - val) * 0.4),
              end: Alignment(1.0 - val * 0.4, 1.0 - (1 - val) * 0.4),
              colors: widget.colors,
            ),
          ),
          child: widget.child,
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Shake Widget
// ---------------------------------------------------------------------------
class ShakeWidget extends StatefulWidget {
  final Widget child;
  final bool shake;

  const ShakeWidget({super.key, required this.child, required this.shake});

  @override
  State<ShakeWidget> createState() => _ShakeWidgetState();
}

class _ShakeWidgetState extends State<ShakeWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 550),
      vsync: this,
    );
  }

  @override
  void didUpdateWidget(covariant ShakeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.shake && !oldWidget.shake) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final val = _controller.value;
        final dx = (val > 0.0 && val < 1.0)
            ? 11.0 * math.sin(val * 4 * math.pi)
            : 0.0;
        return Transform.translate(offset: Offset(dx, 0), child: widget.child);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Particle System
// ---------------------------------------------------------------------------
class SparkParticle {
  double x, y, vx, vy, size, alpha, lifetime;
  final Color color;
  final double maxLifetime;
  final bool isConfetti;
  double rotation;
  double rotationSpeed;
  double width;

  SparkParticle({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.size,
    required this.color,
    required this.maxLifetime,
    this.isConfetti = false,
    this.rotation = 0.0,
    this.rotationSpeed = 0.0,
    this.width = 0.0,
  })  : alpha = 1.0,
        lifetime = 0.0;

  void update(double dt) {
    x += vx * dt;
    y += vy * dt;
    if (isConfetti) {
      vy += 120.0 * dt;
      vx *= 0.98;
      rotation += rotationSpeed * dt;
    } else {
      vy += 90.0 * dt;
    }
    lifetime += dt;
    alpha = (1.0 - (lifetime / maxLifetime)).clamp(0.0, 1.0);
  }

  bool get isDead => lifetime >= maxLifetime;
}

class ParticleManager extends ChangeNotifier {
  final List<SparkParticle> particles = [];
  late Ticker _ticker;
  Duration _lastElapsed = Duration.zero;

  ParticleManager(TickerProvider vsync) {
    _ticker = vsync.createTicker(_onTick)..start();
  }

  void spawnSparks(double cx, double cy, Color color, int count) {
    final rng = math.Random();
    for (int i = 0; i < count; i++) {
      final angle = rng.nextDouble() * 2 * math.pi;
      final speed = 75.0 + rng.nextDouble() * 145.0;
      particles.add(SparkParticle(
        x: cx,
        y: cy,
        vx: math.cos(angle) * speed,
        vy: math.sin(angle) * speed - 35.0,
        size: 2.0 + rng.nextDouble() * 4.5,
        color: color,
        maxLifetime: 0.38 + rng.nextDouble() * 0.52,
      ));
    }
    notifyListeners();
  }

  void spawnConfettiBurst(double cx, double cy, int count) {
    final rng = math.Random();
    final List<Color> confettiColors = const [
      Color(0xFFEC4899), // Neon Pink
      Color(0xFF06B6D4), // Cyan
      Color(0xFFF59E0B), // Gold
      Color(0xFF8B5CF6), // Purple
      Color(0xFF10B981), // Emerald
      Color(0xFFF97316), // Orange
      Color(0xFFEF4444), // Crimson
    ];

    for (int i = 0; i < count; i++) {
      final angle = rng.nextDouble() * 2 * math.pi;
      final speed = 130.0 + rng.nextDouble() * 250.0;
      final color = confettiColors[rng.nextInt(confettiColors.length)];

      particles.add(SparkParticle(
        x: cx,
        y: cy,
        vx: math.cos(angle) * speed,
        vy: math.sin(angle) * speed - 160.0,
        size: 4.5 + rng.nextDouble() * 4.5,
        color: color,
        maxLifetime: 1.1 + rng.nextDouble() * 0.8,
        isConfetti: true,
        rotation: rng.nextDouble() * 2 * math.pi,
        rotationSpeed: (rng.nextDouble() - 0.5) * 12.0,
        width: 9.0 + rng.nextDouble() * 9.0,
      ));
    }
    notifyListeners();
  }

  void _onTick(Duration elapsed) {
    if (particles.isEmpty) {
      _lastElapsed = elapsed;
      return;
    }
    double dt =
        (elapsed.inMicroseconds - _lastElapsed.inMicroseconds) / 1_000_000.0;
    _lastElapsed = elapsed;
    if (dt <= 0 || dt > 0.1) dt = 0.016;

    for (int i = particles.length - 1; i >= 0; i--) {
      particles[i].update(dt);
      if (particles[i].isDead) particles.removeAt(i);
    }
    notifyListeners();
  }

  void clear() {
    particles.clear();
    notifyListeners();
  }

  void disposeTicker() => _ticker.dispose();
}

class ParticlePainter extends CustomPainter {
  final List<SparkParticle> particles;
  ParticlePainter({required this.particles});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..style = PaintingStyle.fill;
    for (final p in particles) {
      paint.color = p.color.withValues(alpha: p.alpha);
      if (p.isConfetti) {
        canvas.save();
        canvas.translate(p.x, p.y);
        canvas.rotate(p.rotation);
        canvas.drawRect(
          Rect.fromCenter(
            center: Offset.zero,
            width: p.width,
            height: p.size,
          ),
          paint,
        );
        canvas.restore();
      } else {
        canvas.drawCircle(Offset(p.x, p.y), p.size, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant ParticlePainter oldDelegate) => true;
}



