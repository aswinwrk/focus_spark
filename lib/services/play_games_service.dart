import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:games_services/games_services.dart';

class LeaderboardOpenResult {
  final bool opened;
  final String? error;

  const LeaderboardOpenResult({required this.opened, this.error});
}

class PlayGamesPlayerInfo {
  final String playerId;
  final String? playerName;

  const PlayGamesPlayerInfo({required this.playerId, this.playerName});
}

/// Service for Google Play Games Services integration.
/// Handles authentication, score submission, and native leaderboard display.
class PlayGamesService {
  static const String _leaderboardId = 'CgkIoMGk--0UEAIQAA';
  static const MethodChannel _initChannel =
      MethodChannel('com.focusspark.focus_spark/play_games');
  static Completer<bool>? _authCompleter;
  static Future<LeaderboardOpenResult>? _activeLeaderboardFuture;
  static String? _lastAuthError;
  static bool _isInitializedInSession = false;
  static bool _hasConnectedInSession = false;

  @visibleForTesting
  static Future<LeaderboardOpenResult> Function({bool skipSignIn})?
      debugShowLeaderboardOverride;

  @visibleForTesting
  static void resetForTest() {
    _authCompleter = null;
    _activeLeaderboardFuture = null;
    _lastAuthError = null;
    _isInitializedInSession = false;
    _hasConnectedInSession = false;
    debugShowLeaderboardOverride = null;
  }

  static bool get hasConnectedInSession => _hasConnectedInSession;
  static String? get lastAuthError => _lastAuthError;

  /// Lazily initializes the Google Play Games SDK only when the player
  /// explicitly interacts with Play Games (e.g. tapping Leaderboard).
  static Future<void> ensureInitialized() async {
    if (_isInitializedInSession || kIsWeb) return;
    try {
      await _initChannel.invokeMethod<void>('initPlayGames');
      _isInitializedInSession = true;
    } on MissingPluginException {
      // Safe no-op in unit tests / unsupported platforms
    } catch (e) {
      debugPrint('PlayGames ensureInitialized error: $e');
    }
  }

  /// Fetches the Play Games player info. When [allowPrompt] is false, this is
  /// strictly skipped unless Play Games was already initialized in this session.
  static Future<PlayGamesPlayerInfo?> signInAndFetchPlayer({
    bool allowPrompt = true,
  }) async {
    try {
      if (debugShowLeaderboardOverride != null) {
        _hasConnectedInSession = true;
        return null;
      }
      if (!allowPrompt && !_isInitializedInSession) {
        return null;
      }
      await ensureInitialized();
      bool signedIn = _hasConnectedInSession ? await isSignedIn() : false;
      if (!signedIn) {
        if (!allowPrompt) return null;
        signedIn = await signIn();
        if (!signedIn) return null;
      }

      _hasConnectedInSession = true;
      final playerData = await GamesServices.player.first
          .timeout(const Duration(seconds: 4), onTimeout: () => null);
      if (playerData == null) return null;

      final rawId = playerData.playerID?.trim();
      final displayName = playerData.displayName.trim();
      // Fallback to deterministic gamertag ID only if Android privacy settings hide playerID
      final resolvedId = (rawId != null && rawId.isNotEmpty)
          ? rawId
          : (displayName.isNotEmpty ? 'name_$displayName' : null);

      if (resolvedId == null || resolvedId.isEmpty) return null;
      return PlayGamesPlayerInfo(
        playerId: resolvedId,
        playerName: displayName.isNotEmpty ? displayName : null,
      );
    } catch (e) {
      debugPrint('PlayGames signInAndFetchPlayer error: $e');
      return null;
    }
  }

  /// Check whether the player is genuinely signed in to Google Play Games natively.
  static Future<bool> isSignedIn() async {
    if (debugShowLeaderboardOverride != null) {
      return true;
    }
    try {
      return await GamesServices.isSignedIn
          .timeout(const Duration(seconds: 4), onTimeout: () => false);
    } catch (e) {
      debugPrint('PlayGames isSignedIn check error: $e');
      return false;
    }
  }

  /// Returns the unique Google Play Games Player ID for the authenticated user.
  static Future<String?> getPlayerId() async {
    try {
      final signedIn = await isSignedIn();
      if (!signedIn) return null;
      final id = await GamesServices.getPlayerID();
      return id?.isNotEmpty == true ? id : null;
    } catch (e) {
      debugPrint('PlayGames getPlayerId error: $e');
      return null;
    }
  }

  /// Returns the player display name from Google Play Games.
  static Future<String?> getPlayerName() async {
    try {
      final signedIn = await isSignedIn();
      if (!signedIn) return null;
      final name = await GamesServices.getPlayerName();
      return name?.isNotEmpty == true ? name : null;
    } catch (e) {
      debugPrint('PlayGames getPlayerName error: $e');
      return null;
    }
  }

  static String _formatError(Object e) {
    if (e is PlatformException) {
      return 'Code: ${e.code} | ${e.message ?? e.details ?? "Unknown error"}';
    }
    return e.toString();
  }

  /// Attempts to sign in to Google Play Games.
  static Future<bool> signIn() async {
    if (_authCompleter != null) {
      return _authCompleter!.future;
    }

    final completer = Completer<bool>();
    _authCompleter = completer;
    _lastAuthError = null;
    try {
      await ensureInitialized();
      final res = await GamesServices.signIn();
      debugPrint('PlayGames signIn response: $res');

      final signedIn = res == 'Success' || await isSignedIn();
      if (signedIn) {
        _hasConnectedInSession = true;
      } else {
        _lastAuthError = 'Sign-in finished (res: $res), but Play Games reports not authenticated (check SHA-1 & Testers in Play Console).';
      }
      completer.complete(signedIn);
      return signedIn;
    } catch (e) {
      _lastAuthError = _formatError(e);
      debugPrint('PlayGames signIn error: $_lastAuthError');
      completer.complete(false);
      return false;
    } finally {
      _authCompleter = null;
    }
  }

  /// Submits the player's best level score to the Play Games leaderboard silently.
  static Future<void> submitScore(int level) async {
    if (level <= 0 || debugShowLeaderboardOverride != null) return;
    try {
      final signedIn = await isSignedIn();
      if (!signedIn) return;

      await GamesServices.submitScore(
        score: Score(
          androidLeaderboardID: _leaderboardId,
          value: level,
        ),
      );
      debugPrint('PlayGames score submitted successfully: Level $level');
    } catch (e) {
      debugPrint('PlayGames submitScore error: ${_formatError(e)}');
    }
  }

  /// Opens the official native Google Play Games leaderboard sheet.
  /// Returns [LeaderboardOpenResult] with opened status and exact error if failed.
  static Future<LeaderboardOpenResult> showLeaderboard({bool skipSignIn = false}) async {
    if (_activeLeaderboardFuture != null) {
      return _activeLeaderboardFuture!;
    }
    final Future<LeaderboardOpenResult> pending =
        _performShowLeaderboard(skipSignIn: skipSignIn).whenComplete(() {
      _activeLeaderboardFuture = null;
    });
    _activeLeaderboardFuture = pending;
    return pending;
  }

  static Future<LeaderboardOpenResult> _performShowLeaderboard({
    bool skipSignIn = false,
  }) async {
    if (debugShowLeaderboardOverride != null) {
      return debugShowLeaderboardOverride!(skipSignIn: skipSignIn);
    }
    try {
      await ensureInitialized();
      var signedIn = _hasConnectedInSession || await isSignedIn();
      if (!signedIn) {
        if (skipSignIn) {
          return LeaderboardOpenResult(
            opened: false,
            error: _lastAuthError ?? 'Play Games sign-in was cancelled or failed.',
          );
        }
        signedIn = await signIn();
        if (!signedIn) {
          return LeaderboardOpenResult(
            opened: false,
            error: _lastAuthError ?? 'Play Games sign-in was cancelled or failed.',
          );
        }
      }

      try {
        await GamesServices.showLeaderboards(
          androidLeaderboardID: _leaderboardId,
        );
        return const LeaderboardOpenResult(opened: true);
      } catch (idError) {
        final firstError = _formatError(idError);
        debugPrint('PlayGames showLeaderboards with ID error: $firstError. Trying default view...');
        try {
          await GamesServices.showLeaderboards();
          return const LeaderboardOpenResult(opened: true);
        } catch (fallbackError) {
          return LeaderboardOpenResult(
            opened: false,
            error: 'ID error: $firstError\nFallback error: ${_formatError(fallbackError)}',
          );
        }
      }
    } catch (e) {
      return LeaderboardOpenResult(
        opened: false,
        error: _formatError(e),
      );
    }
  }
}
