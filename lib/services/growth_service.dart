import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:share_plus/share_plus.dart';

import 'storage_service.dart';

/// Handles viral Challenge/Score sharing and Google Play In-App Review prompts
/// with defensive error handling so unsupported platforms or offline runs never crash.
class GrowthService {
  static final GrowthService instance = GrowthService._internal();
  GrowthService._internal();

  static const String playStoreUrl =
      'https://play.google.com/store/apps/details?id=com.focusspark.focus_spark';
  static const Duration reviewCooldown = Duration(days: 30);

  @visibleForTesting
  Future<bool> Function(String message)? debugShareOverride;

  @visibleForTesting
  Future<bool> Function()? debugRequestReviewOverride;

  @visibleForTesting
  void resetForTest() {
    debugShareOverride = null;
    debugRequestReviewOverride = null;
  }

  static String buildChallengeMessage({
    required int level,
    required int streak,
    required int bestLevel,
  }) {
    if (level > 0) {
      final int displayBest = bestLevel > level ? bestLevel : level;
      return 'I just cleared Level $level (Streak: $streak, Best: LVL $displayBest) in Brain Reboot! 🧠⚡\n'
          'Can you beat my memory score?\n'
          'Play now: $playStoreUrl';
    }
    return 'Train your focus and memory with Brain Reboot! 🧠⚡\n'
        'Play now: $playStoreUrl';
  }

  Future<bool> shareChallenge(
    BuildContext? context, {
    required int level,
    required int streak,
    required int bestLevel,
  }) async {
    final String message = buildChallengeMessage(
      level: level,
      streak: streak,
      bestLevel: bestLevel,
    );

    if (debugShareOverride != null) {
      try {
        return await debugShareOverride!(message);
      } catch (e) {
        debugPrint('GrowthService debug share error: $e');
        return false;
      }
    }

    Rect? origin;
    if (context != null) {
      try {
        final RenderObject? renderObj = context.findRenderObject();
        if (renderObj is RenderBox &&
            renderObj.hasSize &&
            renderObj.size != Size.zero) {
          origin = renderObj.localToGlobal(Offset.zero) & renderObj.size;
        }
      } catch (_) {
        origin = null;
      }
    }

    try {
      await SharePlus.instance.share(
        ShareParams(
          text: message,
          subject: 'Brain Reboot Challenge!',
          sharePositionOrigin: origin,
        ),
      );
      return true;
    } catch (e) {
      debugPrint('GrowthService share error: $e');
      return false;
    }
  }

  /// Milestone wins (5, 10, 15, 25, 35...) never coincide with Level 12+
  /// even-numbered interstitial break ads (12, 14, 16, 20...).
  static bool isReviewMilestoneLevel(int completedLevel) {
    return completedLevel == 5 ||
        completedLevel == 10 ||
        (completedLevel >= 15 && completedLevel % 10 == 5);
  }

  bool shouldRequestReview({
    required int completedLevel,
    required int lastPromptMs,
    DateTime? now,
  }) {
    if (!isReviewMilestoneLevel(completedLevel)) {
      return false;
    }
    if (lastPromptMs <= 0) {
      return true;
    }
    final int currentMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return (currentMs - lastPromptMs) >= reviewCooldown.inMilliseconds;
  }

  Future<bool> requestReviewIfEligible({
    required int completedLevel,
    required StorageService? storage,
    DateTime? now,
  }) async {
    final DateTime currentTime = now ?? DateTime.now();
    final int lastPromptMs = storage?.getLastReviewPromptMs() ?? 0;

    if (!shouldRequestReview(
      completedLevel: completedLevel,
      lastPromptMs: lastPromptMs,
      now: currentTime,
    )) {
      return false;
    }

    if (debugRequestReviewOverride != null) {
      try {
        final bool prompted = await debugRequestReviewOverride!();
        if (prompted) {
          await storage?.setLastReviewPromptMs(currentTime.millisecondsSinceEpoch);
        }
        return prompted;
      } catch (e) {
        debugPrint('GrowthService debug review error: $e');
        return false;
      }
    }

    if (kIsWeb) return false;

    try {
      final InAppReview review = InAppReview.instance;
      if (await review.isAvailable()) {
        await storage?.setLastReviewPromptMs(currentTime.millisecondsSinceEpoch);
        await review.requestReview();
        return true;
      }
    } catch (e) {
      debugPrint('GrowthService In-App Review skipped safely: $e');
    }
    return false;
  }
}
