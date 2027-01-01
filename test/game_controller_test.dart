import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:focus_spark/game/game_controller.dart';
import 'package:focus_spark/game/game_state_enums.dart';
import 'package:focus_spark/services/ad_service.dart';
import 'package:focus_spark/services/growth_service.dart';
import 'package:focus_spark/services/storage_service.dart';

void main() {
  group('GameController Unit Tests', () {
    late GameController controller;

    setUp(() {
      controller = GameController();
    });

    test('Initial state default values', () {
      expect(controller.gameState, GameState.startScreen);
      expect(controller.level, 1);
      expect(controller.currentStreak, 0);
      expect(controller.highScore, 0);
    });

    test('Start new game sets level 1 and playback state', () {
      controller.startNewGame();
      expect(controller.level, 1);
      expect(controller.gameState, GameState.playback);
      expect(controller.sequence.length, 2);
    });

    test('Reverse level calculation identifies milestone rounds (5, 10, 15)', () {
      expect(controller.isReverseLevel(1), false);
      expect(controller.isReverseLevel(4), false);
      expect(controller.isReverseLevel(5), true);
      expect(controller.isReverseLevel(10), true);
      expect(controller.isReverseLevel(12), false);
      expect(controller.isReverseLevel(15), true);
    });

    test('Normal mode input validation (forward order)', () {
      controller.resumeGame(1, 0, [3, 7]);
      controller.setGameState(GameState.playerInput);

      final correctFirstTap = controller.handleTileTap(3);
      expect(correctFirstTap, true);
      expect(controller.playerInputIndex, 1);
      expect(controller.gameState, GameState.playerInput);

      final correctSecondTap = controller.handleTileTap(7);
      expect(correctSecondTap, true);
      expect(controller.gameState, GameState.successTransition);
      expect(controller.currentStreak, 1);
    });

    test('Reverse mode input validation (reverse order)', () {
      controller.resumeGame(5, 0, [2, 8, 4]); // Reverse level
      controller.setGameState(GameState.playerInput);

      // In reverse mode, expected first tap is last element (4)
      final correctFirstTap = controller.handleTileTap(4);
      expect(correctFirstTap, true);
      expect(controller.playerInputIndex, 1);

      // Expected second tap is middle element (8)
      final correctSecondTap = controller.handleTileTap(8);
      expect(correctSecondTap, true);
      expect(controller.playerInputIndex, 2);

      // Expected final tap is first element (2)
      final correctThirdTap = controller.handleTileTap(2);
      expect(correctThirdTap, true);
      expect(controller.gameState, GameState.successTransition);
    });

    test('Wrong tile tap triggers error transition and resets streak', () {
      controller.resumeGame(1, 4, [1, 5]);
      controller.setGameState(GameState.playerInput);

      final result = controller.handleTileTap(9); // Wrong tile
      expect(result, false);
      expect(controller.currentStreak, 0);
      expect(controller.gameState, GameState.errorTransition);
    });

    test('Star rating calculation evaluates time remaining percentage', () {
      expect(controller.calculateStars(0.80), 3);
      expect(controller.calculateStars(0.50), 2);
      expect(controller.calculateStars(0.10), 1);
    });

    test('Interstitial schedule has 0 ads for Lvl 1-10 and every 2 levels for Lvl 11+', () {
      // Levels 1 to 10: ZERO ads
      for (int i = 1; i <= 10; i++) {
        expect(AdService.shouldShowInterstitialOnLevelComplete(i), false);
      }

      // Levels 11+: every 2 completed levels (12, 14, 16, 18...)
      expect(AdService.shouldShowInterstitialOnLevelComplete(11), false);
      expect(AdService.shouldShowInterstitialOnLevelComplete(12), true);
      expect(AdService.shouldShowInterstitialOnLevelComplete(13), false);
      expect(AdService.shouldShowInterstitialOnLevelComplete(14), true);
      expect(AdService.shouldShowInterstitialOnLevelComplete(15), false);
      expect(AdService.shouldShowInterstitialOnLevelComplete(16), true);
      expect(AdService.shouldShowInterstitialOnLevelComplete(17), false);
      expect(AdService.shouldShowInterstitialOnLevelComplete(18), true);
    });

    test('Interstitial enforces 60s minimum cooldown and 20m rewarded break-ad-free pass', () {
      final adService = AdService.instance;
      adService.resetInterstitialTrackingForTest();
      addTearDown(adService.resetInterstitialTrackingForTest);

      final t0 = DateTime(2026, 12, 21, 14, 0, 0);
      expect(adService.shouldDisplayInterstitialOnLevelComplete(12, now: t0), true);

      // 60-second minimum cooldown between interstitials
      adService.recordInterstitialShown(t0);
      expect(
        adService.shouldDisplayInterstitialOnLevelComplete(
          14,
          now: t0.add(const Duration(seconds: 59)),
        ),
        false,
      );
      expect(
        adService.shouldDisplayInterstitialOnLevelComplete(
          14,
          now: t0.add(const Duration(seconds: 60)),
        ),
        true,
      );

      // 20-minute rewarded break-ad-free pass suppresses interstitials until expiry
      final t1 = t0.add(const Duration(minutes: 2));
      adService.activateInterstitialFreePass(t1);
      expect(
        adService.shouldDisplayInterstitialOnLevelComplete(
          16,
          now: t1.add(const Duration(minutes: 19, seconds: 59)),
        ),
        false,
      );
      expect(
        adService.shouldDisplayInterstitialOnLevelComplete(
          16,
          now: t1.add(const Duration(minutes: 20)),
        ),
        true,
      );

      // Shown counter increments only when incrementCount is true
      expect(adService.interstitialsShownCount, 1);
      adService.recordInterstitialShown(t1, false);
      expect(adService.interstitialsShownCount, 1);
      adService.recordInterstitialShown(t1);
      expect(adService.interstitialsShownCount, 2);

      // Rewarded readiness reflects test override / loaded state
      expect(adService.isRewardedAdReady, false);
      adService.debugShowRewardedAdOverride = ({
        required onUserEarnedReward,
        onDismissed,
      }) async =>
          true;
      expect(adService.isRewardedAdReady, true);
    });

    test('GrowthService formats challenge text safely and enforces 30-day milestone review cooldown', () async {
      final growth = GrowthService.instance;
      growth.resetForTest();
      addTearDown(growth.resetForTest);

      final msg = GrowthService.buildChallengeMessage(
        level: 12,
        streak: 11,
        bestLevel: 14,
      );
      expect(msg, contains('Level 12'));
      expect(msg, contains('Streak: 11'));
      expect(msg, contains('Best: LVL 14'));
      expect(msg, contains(GrowthService.playStoreUrl));

      // Milestones avoid even-numbered Level 12+ interstitial rounds
      expect(GrowthService.isReviewMilestoneLevel(4), false);
      expect(GrowthService.isReviewMilestoneLevel(5), true);
      expect(GrowthService.isReviewMilestoneLevel(10), true);
      expect(GrowthService.isReviewMilestoneLevel(12), false);
      expect(GrowthService.isReviewMilestoneLevel(15), true);
      expect(GrowthService.isReviewMilestoneLevel(20), false);
      expect(GrowthService.isReviewMilestoneLevel(25), true);

      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();

      int reviewCalls = 0;
      growth.debugRequestReviewOverride = () async {
        reviewCalls++;
        return true;
      };

      final t0 = DateTime(2026, 12, 30, 18, 0);
      expect(
        await growth.requestReviewIfEligible(
          completedLevel: 4,
          storage: storage,
          now: t0,
        ),
        false,
      );
      expect(reviewCalls, 0);

      // Level 5 triggers review and saves cooldown timestamp
      expect(
        await growth.requestReviewIfEligible(
          completedLevel: 5,
          storage: storage,
          now: t0,
        ),
        true,
      );
      expect(reviewCalls, 1);
      expect(storage.getLastReviewPromptMs(), t0.millisecondsSinceEpoch);

      // Blocked for 30 days, allowed at day 30
      expect(
        await growth.requestReviewIfEligible(
          completedLevel: 10,
          storage: storage,
          now: t0.add(const Duration(days: 29)),
        ),
        false,
      );
      expect(reviewCalls, 1);
      expect(
        await growth.requestReviewIfEligible(
          completedLevel: 10,
          storage: storage,
          now: t0.add(const Duration(days: 30)),
        ),
        true,
      );
      expect(reviewCalls, 2);

      // Defensive exception safety
      growth.debugRequestReviewOverride = () async => throw Exception('platform fail');
      expect(
        await growth.requestReviewIfEligible(
          completedLevel: 15,
          storage: storage,
          now: t0.add(const Duration(days: 65)),
        ),
        false,
      );
      growth.debugShareOverride = (_) async => throw Exception('share fail');
      expect(
        await growth.shareChallenge(null, level: 5, streak: 5, bestLevel: 5),
        false,
      );
    });
  });
}
