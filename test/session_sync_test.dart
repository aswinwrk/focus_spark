import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focus_spark/main.dart';
import 'package:focus_spark/services/ad_service.dart';
import 'package:focus_spark/services/growth_service.dart';
import 'package:focus_spark/services/play_games_service.dart';
import 'package:focus_spark/services/storage_service.dart';
import 'package:focus_spark/ui/components/spotlight_onboarding_overlay.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StorageService Multi-Account Isolation', () {
    test('Switching between two player IDs preserves independent levels and sequences', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();

      // Player 1 plays up to Level 5
      storage.setUserId('player_email_1');
      await storage.saveActiveGame(
        level: 5,
        streak: 4,
        sequence: [0, 2, 4, 6, 8],
      );
      await storage.setHighScore(5);

      // Switch to Player 2, plays up to Level 3
      storage.setUserId('player_email_2');
      expect(storage.hasActiveGame(), false);
      expect(storage.getCurrentLevel(), 1);
      await storage.saveActiveGame(
        level: 3,
        streak: 2,
        sequence: [1, 3, 5],
      );
      await storage.setHighScore(3);

      // Switch back to Player 1 -> still Level 5
      storage.setUserId('player_email_1');
      expect(storage.hasActiveGame(), true);
      expect(storage.getCurrentLevel(), 5);
      expect(storage.getCurrentSequenceStr(), '0,2,4,6,8');
      expect(storage.getHighScore(), 5);

      // Switch back to Player 2 -> still Level 3 (never resets to Level 1)
      storage.setUserId('player_email_2');
      expect(storage.hasActiveGame(), true);
      expect(storage.getCurrentLevel(), 3);
      expect(storage.getCurrentSequenceStr(), '1,3,5');
      expect(storage.getHighScore(), 3);
    });

    test('Migrating offline guest progress to Play Games account preserves higher scores and keeps other accounts isolated', () async {
      SharedPreferences.setMockInitialValues({});
      final storage = await StorageService.init();

      // Player plays offline as Guest up to Level 8 (High Score 7)
      await storage.saveActiveGame(
        level: 8,
        streak: 7,
        sequence: [0, 1, 2, 3, 4, 5, 6, 7],
      );
      await storage.setHighScore(7);
      await storage.setSeenTutorial(true);

      // Player taps Leaderboard & connects Play Games Account 1
      await storage.migrateGuestToUser('play_account_1');
      expect(storage.currentUserId, 'play_account_1');
      expect(storage.getHighScore(), 7);
      expect(storage.hasActiveGame(), true);
      expect(storage.getCurrentLevel(), 8);
      expect(storage.getCurrentSequenceStr(), '0,1,2,3,4,5,6,7');
      expect(storage.hasSeenTutorial(), true);

      // Switching to Account 2 on the same device must NOT inherit Account 1's migrated guest data
      storage.setUserId('play_account_2');
      expect(storage.getHighScore(), 0);
      expect(storage.hasActiveGame(), false);
      expect(storage.getCurrentLevel(), 1);
      expect(storage.hasSeenTutorial(), false);
    });

    test('Migrating offline guest progress keeps existing higher account high score', () async {
      SharedPreferences.setMockInitialValues({
        'play_account_1_${StorageService.keyHighScore}': 15,
        'play_account_1_${StorageService.keyHasActiveGame}': true,
        'play_account_1_${StorageService.keyCurrentLevel}': 16,
        'play_account_1_${StorageService.keyCurrentSequence}':
            '0,1,2,3,4,5,6,7,8,0,1,2,3,4,5,6',
      });
      final storage = await StorageService.init();

      // Offline guest reaches Level 4 (High Score 3)
      await storage.saveActiveGame(level: 4, streak: 3, sequence: [1, 2, 3, 4]);
      await storage.setHighScore(3);

      // Signing into Account 1 preserves its higher Level 16 / High Score 15
      await storage.migrateGuestToUser('play_account_1');
      expect(storage.getHighScore(), 15);
      expect(storage.getCurrentLevel(), 16);
    });
  });

  group('Level vs Sequence Synchronization Regression', () {
    testWidgets('Repairs mismatched saved sequence shorter than saved level on launch',
        (WidgetTester tester) async {
      // Simulate corrupted pre-fix save: Level 4 saved with only 3 tiles
      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 4,
        StorageService.keyCurrentStreak: 3,
        StorageService.keyCurrentSequence: '0,1,2',
        StorageService.keyHighScore: 4,
        StorageService.keySeenTutorial: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      // Home screen should show CONTINUE (LVL 4)
      expect(find.text('CONTINUE (LVL 4)'), findsOneWidget);

      // Verify storage was auto-repaired to 4 tiles matching Level 4
      final prefs = await SharedPreferences.getInstance();
      final repairedSeq = prefs
          .getString(StorageService.keyCurrentSequence)!
          .split(',')
          .where((e) => e.isNotEmpty)
          .toList();
      expect(repairedSeq.length, 4);

      // Verify tapping CONTINUE (LVL 4) runs playback for all 4 tiles and reaches input phase
      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.text('4'), findsWidgets);

      // Wait for 4-tile playback (540ms entry + 300ms prep + 4 * 708ms = ~3.67s)
      await tester.pump(const Duration(milliseconds: 3500));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      // Return home cleanly so input timer is cancelled before test teardown
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 100));
    });

    testWidgets('Completing a level updates BEST SCORE to completed level instead of next level',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 4,
        StorageService.keyCurrentStreak: 3,
        StorageService.keyCurrentSequence: '0,1,2,3',
        StorageService.keyHighScore: 3,
        StorageService.keySeenTutorial: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('CONTINUE (LVL 4)'), findsOneWidget);
      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));

      // Before completing Level 4, gameplay HUD BEST should be 3 (not 4)
      expect(find.text('BEST'), findsWidgets);
      expect(find.text('3'), findsWidgets);

      // Wait for 4-tile playback to complete and enter input phase
      await tester.pump(const Duration(milliseconds: 3500));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      // Tap tiles 1, 2, 3, 4 (indices 0, 1, 2, 3) inside the 3x3 GridView
      for (final label in ['1', '2', '3', '4']) {
        final tileFinder = find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        );
        await tester.tap(tileFinder);
        await tester.pump(const Duration(milliseconds: 150));
      }

      // Advance past the 850ms celebration delay to show Level Complete modal
      await tester.pump(const Duration(milliseconds: 1000));

      final dialogFinder = find.byType(Dialog);
      expect(dialogFinder, findsOneWidget);
      expect(find.descendant(of: dialogFinder, matching: find.text('LEVEL 4 COMPLETED!')), findsOneWidget);
      expect(find.descendant(of: dialogFinder, matching: find.text('NEXT LEVEL')), findsOneWidget);
      expect(find.descendant(of: dialogFinder, matching: find.text('LVL 5')), findsOneWidget);
      expect(find.descendant(of: dialogFinder, matching: find.text('BEST SCORE')), findsOneWidget);
      expect(find.descendant(of: dialogFinder, matching: find.text('LVL 4')), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(StorageService.keyHighScore), 4);

      // Dismiss Level Complete modal via MAIN MENU so no Level 5 playback timers remain pending
      await tester.tap(find.descendant(of: dialogFinder, matching: find.text('MAIN MENU')));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('Compact 360x720 phone with large font scale fits Splash and Reverse Round without scrolling or overflow',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2160);
      tester.view.devicePixelRatio = 3.0; // 360 x 720 logical dp
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 5,
        StorageService.keyCurrentStreak: 4,
        StorageService.keyCurrentSequence: '0,1,2,3,4',
        StorageService.keyHighScore: 4,
        StorageService.keySeenTutorial: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));

      // Stage 2 Splash tagline should render cleanly centered without overflow
      expect(find.text('CLEAR BRAIN FOG & ELEVATE FOCUS'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('CONTINUE (LVL 5)'), findsOneWidget);
      await tester.tap(find.text('CONTINUE (LVL 5)'));
      await tester.pump(const Duration(milliseconds: 700));

      // Advance past Reverse Mode announcement (2200ms) + 5-tile playback (5*810 = 4050ms)
      await tester.pump(const Duration(milliseconds: 6600));

      // Verify top HUD, Reverse Banner, and bottom Controls are ALL visible within 360x720 screen
      expect(find.text('Reverse Round!'), findsOneWidget);
      expect(find.text('HINT (FREE)'), findsOneWidget);
      expect(find.text('RESTART'), findsOneWidget);
      expect(find.text('PAUSE'), findsOneWidget);

      final double screenHeight = 720.0;
      final levelBox = tester.getRect(find.text('LEVEL').first);
      final hintBox = tester.getRect(find.text('HINT (FREE)'));
      final pauseBox = tester.getRect(find.text('PAUSE'));
      final restartBox = tester.getRect(find.text('RESTART'));

      expect(levelBox.top >= 0, true);
      expect(pauseBox.bottom <= screenHeight, true);
      // Verify HINT (FREE), RESTART, and PAUSE sit on the same horizontal row
      expect((hintBox.center.dy - pauseBox.center.dy).abs() < 8.0, true);
      expect((restartBox.center.dy - pauseBox.center.dy).abs() < 8.0, true);

      // Pause the game and verify RESUME also stays on the same row and LEVEL remains visible
      await tester.tap(find.text('PAUSE'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('SESSION PAUSED'), findsOneWidget);
      expect(find.text('RESUME'), findsOneWidget);

      final resumeBox = tester.getRect(find.text('RESUME'));
      final hintPausedBox = tester.getRect(find.text('HINT (FREE)'));
      expect((hintPausedBox.center.dy - resumeBox.center.dy).abs() < 8.0, true);

      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('Touching or dragging over tiles does not trigger click animation; real tap does',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 2,
        StorageService.keyCurrentStreak: 1,
        StorageService.keyCurrentSequence: '0,1',
        StorageService.keyHighScore: 1,
        StorageService.keySeenTutorial: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 2)'));
      await tester.pump(const Duration(milliseconds: 700));
      // Wait for 2-tile playback (300ms + 2 * 744ms)
      await tester.pump(const Duration(milliseconds: 2200));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      final tile1Text = find.descendant(
        of: find.byType(GridView),
        matching: find.text('1'),
      );
      final tile1ContainerFinder = find.ancestor(
        of: tile1Text,
        matching: find.byType(AnimatedContainer),
      ).first;

      double currentTileBlurRadius() {
        final box = tester.widget<AnimatedContainer>(tile1ContainerFinder).decoration! as BoxDecoration;
        return box.boxShadow!.first.blurRadius;
      }

      // 1. Touch down and hold without releasing -> no tap animation or glow
      final tile1Center = tester.getCenter(tile1Text);
      final pointer = await tester.startGesture(tile1Center);
      await tester.pump(const Duration(milliseconds: 60));
      expect(currentTileBlurRadius(), 6.0);

      // 2. Drag across tiles and release -> tap cancelled, no animation, no input registered
      await pointer.moveBy(const Offset(140, 0));
      await tester.pump(const Duration(milliseconds: 60));
      expect(currentTileBlurRadius(), 6.0);
      await pointer.up();
      await tester.pump(const Duration(milliseconds: 60));
      expect(currentTileBlurRadius(), 6.0);
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      // 3. Confirmed tap on tile 1 -> triggers flash animation (blurRadius 22.0) then settles back to 6.0
      await tester.tap(tile1Text);
      await tester.pump();
      expect(currentTileBlurRadius(), 22.0);
      await tester.pump(const Duration(milliseconds: 160));
      expect(currentTileBlurRadius(), 6.0);

      // Clean up pending timers by going home
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('REPLAY PATTERN replays pattern without losing streak and wrong tap waits for TAP TO TRY AGAIN',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 5,
        StorageService.keyCurrentStreak: 4,
        StorageService.keyCurrentSequence: '0,1,2,3,4',
        StorageService.keyHighScore: 4,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenHintTip: false,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 5)'));
      await tester.pump(const Duration(milliseconds: 700));
      // Wait past Reverse announcement (2200ms) + 5 tiles (5 * 810ms)
      await tester.pump(const Duration(milliseconds: 6600));
      expect(find.text('🔄 Tap the pattern in REVERSE order!'), findsOneWidget);

      // Verify Lives HUD is gone and REPLAY PATTERN is visible alongside Neon Cyan HINT (FREE)
      expect(find.text('LIVES'), findsNothing);
      expect(find.text('REPLAY PATTERN'), findsOneWidget);
      final reverseHintText = tester.widget<Text>(find.text('HINT (FREE)'));
      expect(reverseHintText.style?.color, const Color(0xFF22D3EE));

      Finder tileFinder(String label) => find.descendant(
            of: find.byType(GridView),
            matching: find.text(label),
          );

      // Tap 1st expected reverse tile ('5', index 4)
      await tester.tap(tileFinder('5'));
      await tester.pump(const Duration(milliseconds: 160));

      // Tap REPLAY PATTERN: preserves streak 4, skips 2.2s Reverse banner, replays sequence cleanly
      await tester.tap(find.text('REPLAY PATTERN'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('🔄 Watch pattern... Tap in REVERSE order!'), findsOneWidget);
      expect(find.text('4'), findsWidgets); // Streak preserved

      // Wait for 5-tile replay (300ms + 5 * 810ms = ~4350ms)
      await tester.pump(const Duration(milliseconds: 4500));
      expect(find.text('🔄 Tap the pattern in REVERSE order!'), findsOneWidget);

      // Free replay is now spent: button switches to REPLAY (+AD) for rewarded ad replays
      expect(find.text('REPLAY (+AD)'), findsOneWidget);
      expect(find.text('REPLAY PATTERN'), findsNothing);

      // Tap HINT (FREE) cleanly reveals tile & switches to HINT (+AD)
      await tester.tap(find.text('HINT (FREE)'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('HINT (+AD)'), findsOneWidget);

      // Wrong tile tap shows TRY AGAIN! then waits at TAP TO TRY AGAIN gate until player taps
      await tester.tap(tileFinder('1')); // wrong (expected is '5', index 4)
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('TRY AGAIN! 🔄'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1300));
      expect(find.text('TAP TO TRY AGAIN ⚡'), findsOneWidget);
      expect(find.text('Missed a step! Tap below when ready to replay.'), findsOneWidget);

      await tester.tap(find.text('TAP TO TRY AGAIN ⚡'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('TAP TO TRY AGAIN ⚡'), findsNothing);
      expect(find.text('🔄 Watch pattern... Tap in REVERSE order!'), findsOneWidget);

      // Go home cleanly and flush the 2200ms pre-playback delay
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2500));
    });

    testWidgets('Spotlight onboarding highlights Grid, Watch Again, and Free Hint on first New Session and replays from How to Play',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2160);
      tester.view.devicePixelRatio = 3.0; // Compact 360 x 720 phone
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      SharedPreferences.setMockInitialValues({
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('NEW SESSION'), findsOneWidget);
      await tester.tap(find.text('NEW SESSION'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();

      // Step 1: Pattern Memory (Grid)
      expect(find.text('STEP 1 OF 3 • PATTERN MEMORY'), findsOneWidget);
      expect(find.text('Watch & Repeat the Matrix'), findsOneWidget);
      expect(find.text('SKIP'), findsOneWidget);
      expect(find.text('NEXT'), findsOneWidget);

      final spotlightSkipGlow = find.byKey(const ValueKey('spotlight_skip_glow'));
      final spotlightNextGlow = find.byKey(const ValueKey('spotlight_next_glow'));
      expect(spotlightSkipGlow, findsNothing);
      expect(spotlightNextGlow, findsOneWidget);
      expect(
        find.descendant(
          of: spotlightNextGlow,
          matching: find.byIcon(Icons.touch_app_rounded),
        ),
        findsNothing,
      );
      final double nextBlur0 = (tester
              .widget<Container>(spotlightNextGlow)
              .decoration! as BoxDecoration)
          .boxShadow!
          .first
          .blurRadius;
      await tester.pump(const Duration(milliseconds: 450));
      final double nextBlurMid = (tester
              .widget<Container>(spotlightNextGlow)
              .decoration! as BoxDecoration)
          .boxShadow!
          .first
          .blurRadius;
      expect(nextBlurMid, isNot(equals(nextBlur0)));

      await tester.tap(find.text('NEXT'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      // Step 2: Replay Pattern button — verify cutout tightly highlights ONLY REPLAY PATTERN
      expect(find.text('STEP 2 OF 3 • REPLAY PATTERN'), findsOneWidget);
      expect(find.text('Forgot the Pattern?'), findsOneWidget);
      expect(find.text('REPLAY PATTERN'), findsOneWidget);

      final step2Cutout = (tester
              .widget<CustomPaint>(find.byKey(const ValueKey('spotlight_cutout_paint')))
              .painter! as SpotlightCutoutPainter)
          .targetRect!;
      final watchBtnRect = tester.getRect(
        find.ancestor(
          of: find.text('REPLAY PATTERN'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ).first,
      );
      final hintBtnRect = tester.getRect(
        find.ancestor(
          of: find.text('HINT (FREE)'),
          matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
        ).first,
      );
      final restartBtnRect = tester.getRect(find.text('RESTART'));
      expect(step2Cutout.overlaps(watchBtnRect), true);
      expect(step2Cutout.overlaps(hintBtnRect), false);
      expect(step2Cutout.overlaps(restartBtnRect), false);

      await tester.tap(find.text('NEXT'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();

      // Step 3: Free Helper (Hint button) — verify cutout tightly highlights ONLY HINT (FREE)
      expect(find.text('STEP 3 OF 3 • FREE HELPER'), findsOneWidget);
      expect(find.text('Free Hint Every Level'), findsOneWidget);
      expect(find.text('HINT (FREE)'), findsOneWidget);
      expect(find.text('START PLAYING!'), findsOneWidget);
      expect(find.byKey(const ValueKey('spotlight_next_glow')), findsOneWidget);

      final step3Cutout = (tester
              .widget<CustomPaint>(find.byKey(const ValueKey('spotlight_cutout_paint')))
              .painter! as SpotlightCutoutPainter)
          .targetRect!;
      expect(step3Cutout.overlaps(hintBtnRect), true);
      expect(step3Cutout.overlaps(watchBtnRect), false);

      await tester.tap(find.text('START PLAYING!'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('STEP 3 OF 3 • FREE HELPER'), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(StorageService.keySeenSpotlightOnboarding), true);

      // Level 1 tutorial playback runs after spotlight completes
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 200));

      // Open How to Play and verify SPOTLIGHT TOUR button is removed
      await tester.tap(find.byIcon(Icons.help_outline_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('SPOTLIGHT TOUR'), findsNothing);
      expect(find.byKey(const ValueKey('tutorial_modal_spotlight_glow')), findsNothing);
      expect(find.byKey(const ValueKey('tutorial_modal_gotit_glow')), findsOneWidget);
      expect(find.text('GOT IT!'), findsOneWidget);

      await tester.tap(find.text('GOT IT!'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('HOW TO PLAY'), findsNothing);
    });

    testWidgets('Minimizing during Spotlight Onboarding does not freeze RESUME SESSION behind overlay',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('NEW SESSION'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      expect(find.text('STEP 1 OF 3 • PATTERN MEMORY'), findsOneWidget);

      // Simulate user minimizing to another app and returning during Spotlight Onboarding
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 200));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 200));

      // Pause overlay must NOT trap underneath Spotlight; Spotlight Step 1 stays interactive
      expect(find.text('SESSION PAUSED'), findsNothing);
      expect(find.text('STEP 1 OF 3 • PATTERN MEMORY'), findsOneWidget);

      await tester.tap(find.text('NEXT'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(find.text('STEP 2 OF 3 • REPLAY PATTERN'), findsOneWidget);

      await tester.tap(find.text('SKIP'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('STEP 2 OF 3 • REPLAY PATTERN'), findsNothing);

      // Now during active gameplay, minimizing pauses cleanly and RESUME SESSION works
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(milliseconds: 350));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('SESSION PAUSED'), findsOneWidget);

      await tester.tap(find.text('RESUME SESSION'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('SESSION PAUSED'), findsNothing);

      // Clean up pending timers by going home
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });

    testWidgets('Level 2 tutorial TAP TO WATCH SEQUENCE button pulses with neon glow and starts playback',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 2,
        StorageService.keyCurrentStreak: 1,
        StorageService.keyCurrentSequence: '0,1',
        StorageService.keyHighScore: 1,
        StorageService.keySeenTutorial: false,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 2)'));
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.text('GROWING SEQUENCE'), findsOneWidget);
      expect(find.text('TAP TO WATCH SEQUENCE ⚡'), findsOneWidget);

      final glowFinder = find.byKey(const ValueKey('tutorial_watch_sequence_glow'));
      final skipGlowFinder = find.byKey(const ValueKey('tutorial_skip_glow'));
      expect(glowFinder, findsOneWidget);
      expect(skipGlowFinder, findsNothing);
      expect(find.text('SKIP TUTORIAL'), findsOneWidget);
      expect(
        find.descendant(
          of: glowFinder,
          matching: find.byIcon(Icons.touch_app_rounded),
        ),
        findsOneWidget,
      );

      double glowBlur() {
        final box = tester.widget<Container>(glowFinder).decoration! as BoxDecoration;
        return box.boxShadow!.first.blurRadius;
      }

      final blurStart = glowBlur();
      await tester.pump(const Duration(milliseconds: 450));
      final blurMid = glowBlur();
      expect(blurMid, isNot(equals(blurStart)));

      await tester.tap(find.text('TAP TO WATCH SEQUENCE ⚡'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('TAP TO WATCH SEQUENCE ⚡'), findsNothing);
      expect(find.text('OBSERVE THE SPARK'), findsOneWidget);

      // Clean up pending timers by going home
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });

    testWidgets('Top HUD HAPTICS toggle vibrates only when turned ON while SFX and MUSIC do not vibrate and Pause panel stays clean',
        (WidgetTester tester) async {
      const audioChannel = MethodChannel('com.focusspark.focus_spark/audio');
      final List<String> audioMethods = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(audioChannel, (MethodCall call) async {
        audioMethods.add(call.method);
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(audioChannel, null);
      });

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 3,
        StorageService.keyCurrentStreak: 2,
        StorageService.keyCurrentSequence: '0,1,2',
        StorageService.keyHighScore: 2,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: false,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: false,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 3)'));
      await tester.pump(const Duration(milliseconds: 700));
      // Wait past 3-tile playback
      await tester.pump(const Duration(milliseconds: 3000));

      await tester.tap(find.text('PAUSE'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('SESSION PAUSED'), findsOneWidget);
      // Duplicate audio toggles removed from Pause panel; Replay button shown instead
      expect(find.text('MUSIC'), findsNothing);
      expect(find.text('SFX'), findsNothing);
      expect(find.text('HAPTICS'), findsNothing);
      expect(find.byKey(const ValueKey('pause_replay_pattern_btn')), findsOneWidget);
      // Hidden below Level 11 since no break ads appear on Levels 1-10
      expect(find.byKey(const ValueKey('watch_break_ad_free_btn')), findsNothing);

      audioMethods.clear();

      // Tapping Top HUD SFX or MUSIC does not trigger vibration
      await tester.tap(find.byTooltip('Mute SFX'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(audioMethods.where((m) => m == 'vibrate'), isEmpty);

      await tester.tap(find.byTooltip('Enable Music'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(audioMethods.where((m) => m == 'vibrate'), isEmpty);

      // Tapping Top HUD HAPTICS OFF does not vibrate
      await tester.tap(find.byTooltip('Mute Haptics'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(audioMethods.where((m) => m == 'vibrate'), isEmpty);

      // Tapping Top HUD HAPTICS ON vibrates once to confirm haptics enabled
      await tester.tap(find.byTooltip('Enable Haptics'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(audioMethods.where((m) => m == 'vibrate').length, 1);

      // Clean up pending timers by going home
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });

    testWidgets('20m Break Ad-Free button activates after rewarded ad, persists countdown, and pauses interstitials',
        (WidgetTester tester) async {
      AdService.instance.resetInterstitialTrackingForTest();
      addTearDown(AdService.instance.resetInterstitialTrackingForTest);

      int adRequests = 0;
      AdService.instance.debugShowRewardedAdOverride = ({
        required Function(RewardItem reward) onUserEarnedReward,
        VoidCallback? onDismissed,
      }) async {
        adRequests++;
        await onUserEarnedReward(RewardItem(1, 'break_ad_free'));
        onDismissed?.call();
        return true;
      };

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 12,
        StorageService.keyCurrentStreak: 11,
        StorageService.keyCurrentSequence: '0,1,2,3,4,5,6,7',
        StorageService.keyHighScore: 11,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      // Home screen and active gameplay do NOT show 20 MIN AD-FREE button
      expect(find.byKey(const ValueKey('watch_break_ad_free_btn')), findsNothing);

      // Continue to Level 12 and open Pause panel
      await tester.tap(find.text('CONTINUE (LVL 12)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 6800));
      expect(find.byKey(const ValueKey('watch_break_ad_free_btn')), findsNothing);

      await tester.tap(find.text('PAUSE'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('SESSION PAUSED'), findsOneWidget);
      expect(find.byKey(const ValueKey('watch_break_ad_free_btn')), findsOneWidget);
      expect(find.text('20 MIN AD-FREE'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('watch_break_ad_free_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(adRequests, 1);
      expect(find.byKey(const ValueKey('break_ad_free_active_badge')), findsOneWidget);
      expect(find.textContaining('AD-FREE •'), findsOneWidget);
      expect(find.text('No popup ads or bottom ads'), findsOneWidget);
      expect(find.text('20 MIN AD-FREE! No popup ads or bottom ads.'), findsOneWidget);
      expect(AdService.instance.shouldDisplayInterstitialOnLevelComplete(12), false);

      final prefs = await SharedPreferences.getInstance();
      expect(
        (prefs.getInt(StorageService.keyInterstitialFreeUntilMs) ?? 0) >
            DateTime.now().millisecondsSinceEpoch,
        true,
      );

      // Tapping active badge does not re-trigger another ad
      await tester.tap(find.byKey(const ValueKey('break_ad_free_active_badge')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(adRequests, 1);

      // Let SnackBar finish entrance, 2s display, and exit animation cleanly
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 2200));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('20 MIN AD-FREE! No popup ads or bottom ads.'), findsNothing);

      // Clean up pending timers by going home
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });

    testWidgets('Spotify-style TIRED OF ADS popup appears after 2nd interstitial and activates 20 MIN AD-FREE',
        (WidgetTester tester) async {
      AdService.instance.resetInterstitialTrackingForTest();
      addTearDown(AdService.instance.resetInterstitialTrackingForTest);

      int interstitialCount = 0;
      int rewardedCount = 0;

      AdService.instance.debugShowInterstitialAdOverride = ({
        VoidCallback? onDismissed,
      }) async {
        interstitialCount++;
        AdService.instance.recordInterstitialShown();
        onDismissed?.call();
        return true;
      };

      AdService.instance.debugShowRewardedAdOverride = ({
        required Function(RewardItem reward) onUserEarnedReward,
        VoidCallback? onDismissed,
      }) async {
        rewardedCount++;
        await onUserEarnedReward(RewardItem(1, 'ad_free_20m'));
        onDismissed?.call();
        return true;
      };

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 12,
        StorageService.keyCurrentStreak: 11,
        StorageService.keyCurrentSequence: '0,1,2,3,4,5,6,7,0,1,2,3',
        StorageService.keyHighScore: 11,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      Future<String> detectHintedTileLabel() async {
        for (int idx = 1; idx <= 9; idx++) {
          final label = '$idx';
          final tileText = find.descendant(
            of: find.byType(GridView),
            matching: find.text(label),
          );
          final container = tester.widget<AnimatedContainer>(
            find.ancestor(
              of: tileText,
              matching: find.byType(AnimatedContainer),
            ).first,
          );
          final box = container.decoration! as BoxDecoration;
          if ((box.boxShadow?.first.blurRadius ?? 0) >= 20.0) {
            return label;
          }
        }
        throw StateError('No hinted tile glowing');
      }

      final List<String> knownLabels = [
        '1', '2', '3', '4', '5', '6', '7', '8', '1', '2', '3', '4',
      ];

      // Complete Level 12 -> 1st interstitial shows & closes, NO popup yet
      await tester.tap(find.text('CONTINUE (LVL 12)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 8000));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      for (final label in knownLabels) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('LEVEL 12 COMPLETED!'), findsOneWidget);

      await tester.tap(find.text('CONTINUE TO LEVEL 13'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(interstitialCount, 1);
      expect(find.byKey(const ValueKey('ad_free_offer_dialog')), findsNothing);

      // Complete Level 13 (uses HINT (FREE) to reveal 13th tile, no interstitial on Lvl 13)
      await tester.pump(const Duration(milliseconds: 8000));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);
      for (final label in knownLabels) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.tap(find.text('HINT (FREE)'));
      await tester.pump(const Duration(milliseconds: 50));
      final thirteenthLabel = await detectHintedTileLabel();
      knownLabels.add(thirteenthLabel);
      await tester.tap(find.descendant(
        of: find.byType(GridView),
        matching: find.text(thirteenthLabel),
      ));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('LEVEL 13 COMPLETED!'), findsOneWidget);

      await tester.tap(find.text('CONTINUE TO LEVEL 14'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(interstitialCount, 1);
      expect(find.byKey(const ValueKey('ad_free_offer_dialog')), findsNothing);

      // Complete Level 14 (uses HINT (FREE) to reveal 14th tile)
      await tester.pump(const Duration(milliseconds: 8500));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);
      for (final label in knownLabels) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.tap(find.text('HINT (FREE)'));
      await tester.pump(const Duration(milliseconds: 50));
      final fourteenthLabel = await detectHintedTileLabel();
      await tester.tap(find.descendant(
        of: find.byType(GridView),
        matching: find.text(fourteenthLabel),
      ));
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('LEVEL 14 COMPLETED!'), findsOneWidget);

      // Simulate >=60s elapsed since 1st interstitial so 2nd interstitial triggers
      AdService.instance.recordInterstitialShown(
        DateTime.now().subtract(const Duration(seconds: 61)),
        false,
      );

      await tester.tap(find.text('CONTINUE TO LEVEL 15'));
      await tester.pump(const Duration(milliseconds: 100));

      // After 2nd interstitial closes, Spotify-style TIRED OF ADS? popup appears before Level 15 playback
      expect(interstitialCount, 2);
      expect(find.byKey(const ValueKey('ad_free_offer_dialog')), findsOneWidget);
      expect(find.text('TIRED OF ADS?'), findsOneWidget);
      expect(
        find.text('Watch 1 short video for 20 MIN AD-FREE.\nNo popup ads or bottom ads!'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('ad_free_offer_watch_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(rewardedCount, 1);
      expect(find.byKey(const ValueKey('ad_free_offer_dialog')), findsNothing);
      expect(AdService.instance.isInterstitialFreeActive(), true);
      expect(AdService.instance.shouldDisplayInterstitialOnLevelComplete(16), false);

      // Level 15 Reverse Mode starts cleanly after ad finishes
      await tester.pump(const Duration(milliseconds: 2400));
      expect(find.textContaining('Reverse'), findsWidgets);

      // Drain SnackBar and clean up timers
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });

    testWidgets('Victory modal CHALLENGE button shares score with Play Store link and milestone Level 5 triggers In-App Review',
        (WidgetTester tester) async {
      GrowthService.instance.resetForTest();
      addTearDown(GrowthService.instance.resetForTest);

      final List<String> sharedMessages = <String>[];
      int reviewRequests = 0;

      GrowthService.instance.debugShareOverride = (String message) async {
        sharedMessages.add(message);
        return true;
      };
      GrowthService.instance.debugRequestReviewOverride = () async {
        reviewRequests++;
        return true;
      };

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 5,
        StorageService.keyCurrentStreak: 4,
        StorageService.keyCurrentSequence: '0,1,2,3,4',
        StorageService.keyHighScore: 4,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 5)'));
      await tester.pump(const Duration(milliseconds: 700));
      // Advance past Reverse Mode announcement + 5-tile playback
      await tester.pump(const Duration(milliseconds: 6800));
      expect(find.text('🔄 Tap the pattern in REVERSE order!'), findsOneWidget);

      // Tap reversed sequence: tiles 5, 4, 3, 2, 1
      for (final label in ['5', '4', '3', '2', '1']) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }

      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('LEVEL 5 COMPLETED!'), findsOneWidget);

      // Milestone Level 5 requests In-App Review once and persists cooldown
      expect(reviewRequests, 1);
      final prefs = await SharedPreferences.getInstance();
      expect((prefs.getInt(StorageService.keyLastReviewPromptMs) ?? 0) > 0, true);

      // Tapping CHALLENGE shares score & Play Store URL without closing Victory dialog
      expect(find.byKey(const ValueKey('victory_challenge_share_btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('victory_challenge_share_btn')));
      await tester.pump(const Duration(milliseconds: 100));

      expect(sharedMessages.length, 1);
      expect(sharedMessages.single, contains('Level 5'));
      expect(sharedMessages.single, contains('Best: LVL 5'));
      expect(sharedMessages.single, contains(GrowthService.playStoreUrl));
      expect(find.text('LEVEL 5 COMPLETED!'), findsOneWidget);

      await tester.tap(find.text('MAIN MENU'));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets('Pausing during playerInput and tapping RESUME SESSION resumes input progress without replaying pattern',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 4,
        StorageService.keyCurrentStreak: 3,
        StorageService.keyCurrentSequence: '0,1,2,3',
        StorageService.keyHighScore: 3,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      // First verify pausing MID-PLAYBACK resumes playback cleanly
      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Watch the spark pattern carefully...'), findsOneWidget);

      await tester.tap(find.text('PAUSE'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('SESSION PAUSED'), findsOneWidget);

      await tester.tap(find.text('RESUME SESSION'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('SESSION PAUSED'), findsNothing);
      expect(find.text('Watch the spark pattern carefully...'), findsOneWidget);

      // Finish 4-tile playback and enter input phase
      await tester.pump(const Duration(milliseconds: 3500));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      // Tap first 2 tiles ('1', '2') and consume 2 seconds of input time
      for (final label in ['1', '2']) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 2000));
      // Verify timer has elapsed below 12.5s (total for Lvl 4 = 14.0s)
      expect(find.text('14.0s'), findsNothing);

      // Pause during playerInput and then tap RESUME SESSION
      await tester.tap(find.text('PAUSE'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('SESSION PAUSED'), findsOneWidget);

      await tester.tap(find.text('RESUME SESSION'));
      await tester.pump(const Duration(milliseconds: 100));

      // Must resume directly into playerInput WITHOUT replaying pattern or resetting timer to 14.0s
      expect(find.text('SESSION PAUSED'), findsNothing);
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);
      expect(find.text('Watch the spark pattern carefully...'), findsNothing);
      expect(find.text('14.0s'), findsNothing);

      // Tapping ONLY remaining tiles ('3', '4') completes Level 4 immediately
      for (final label in ['3', '4']) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('LEVEL 4 COMPLETED!'), findsOneWidget);

      await tester.tap(find.text('MAIN MENU'));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets(
        'Dismissing REPLAY (+AD) early and tapping RESUME SESSION does not replay pattern',
        (WidgetTester tester) async {
      AdService.instance.resetInterstitialTrackingForTest();
      addTearDown(AdService.instance.resetInterstitialTrackingForTest);

      int adRequests = 0;
      bool grantReward = false;
      AdService.instance.debugShowRewardedAdOverride = ({
        required Function(RewardItem reward) onUserEarnedReward,
        VoidCallback? onDismissed,
      }) async {
        adRequests++;
        // Simulate native AdActivity opening over the Flutter activity
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        if (grantReward) {
          await onUserEarnedReward(RewardItem(1, 'watch_again'));
        }
        // Simulate returning to app after closing/backing out of the ad
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        onDismissed?.call();
        return true;
      };

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 4,
        StorageService.keyCurrentStreak: 3,
        StorageService.keyCurrentSequence: '0,1,2,3',
        StorageService.keyHighScore: 3,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 4200));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      // 1st Replay Pattern uses the free replay in level
      await tester.tap(find.text('REPLAY PATTERN'));
      await tester.pump(const Duration(milliseconds: 4200));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);
      expect(find.text('REPLAY (+AD)'), findsOneWidget);

      // 2nd Replay opens rewarded ad, user backs out early without reward
      grantReward = false;
      await tester.tap(find.text('REPLAY (+AD)'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(adRequests, 1);
      expect(find.text('SESSION PAUSED'), findsOneWidget);
      expect(find.text('Watch the full video to claim your reward.'), findsOneWidget);

      // Tapping RESUME SESSION must resume playerInput without replaying pattern
      await tester.tap(find.text('RESUME SESSION'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('SESSION PAUSED'), findsNothing);
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);
      expect(find.text('Watch the spark pattern carefully...'), findsNothing);
      expect(find.text('REPLAY (+AD)'), findsOneWidget);

      // Let the reminder SnackBar finish cleanly before watching the full ad
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 2200));
      await tester.pump(const Duration(milliseconds: 400));

      // Watching full ad WITH reward does replay the pattern
      grantReward = true;
      await tester.tap(find.text('REPLAY (+AD)'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(adRequests, 2);
      expect(find.text('Watch the full video to claim your reward.'), findsNothing);
      expect(find.text('Watch the spark pattern carefully...'), findsOneWidget);

      // Finish playback and return home cleanly
      await tester.pump(const Duration(milliseconds: 4200));
      await tester.tap(find.text('PAUSE'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });

    testWidgets(
        'Double-tapping REPLAY (+AD) while ad load is pending triggers only one ad request',
        (WidgetTester tester) async {
      AdService.instance.resetInterstitialTrackingForTest();
      addTearDown(AdService.instance.resetInterstitialTrackingForTest);

      int adRequests = 0;
      final Completer<bool> loadCompleter = Completer<bool>();
      VoidCallback? capturedDismiss;

      AdService.instance.debugShowRewardedAdOverride = ({
        required Function(RewardItem reward) onUserEarnedReward,
        VoidCallback? onDismissed,
      }) async {
        adRequests++;
        capturedDismiss = onDismissed;
        return loadCompleter.future;
      };

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 4,
        StorageService.keyCurrentStreak: 3,
        StorageService.keyCurrentSequence: '0,1,2,3',
        StorageService.keyHighScore: 3,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 4200));

      // Consume free replay first
      await tester.tap(find.text('REPLAY PATTERN'));
      await tester.pump(const Duration(milliseconds: 4200));
      expect(find.text('REPLAY (+AD)'), findsOneWidget);

      // First tap starts pending ad load
      await tester.tap(find.text('REPLAY (+AD)'));
      await tester.pump();
      expect(adRequests, 1);

      // Second tap while ad is still pending must be ignored by _isAdActive guard
      await tester.tap(find.text('REPLAY (+AD)'), warnIfMissed: false);
      await tester.pump();
      expect(adRequests, 1);

      // Release ad load as failed/offline and dismiss AD NOT AVAILABLE dialog
      loadCompleter.complete(false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('AD NOT AVAILABLE'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pump(const Duration(milliseconds: 200));
      capturedDismiss?.call();

      // Now guard is released and button is usable again
      AdService.instance.debugShowRewardedAdOverride = ({
        required Function(RewardItem reward) onUserEarnedReward,
        VoidCallback? onDismissed,
      }) async {
        adRequests++;
        await onUserEarnedReward(RewardItem(1, 'watch_again'));
        onDismissed?.call();
        return true;
      };
      await tester.tap(find.text('REPLAY (+AD)'));
      await tester.pump();
      expect(adRequests, 2);

      await tester.pump(const Duration(milliseconds: 4200));
      await tester.tap(find.text('PAUSE'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });

    testWidgets(
        'Going HOME mid-round and tapping CONTINUE opens SESSION PAUSED with progress and single free REPLAY PATTERN before REPLAY (+AD)',
        (WidgetTester tester) async {
      AdService.instance.resetInterstitialTrackingForTest();
      addTearDown(AdService.instance.resetInterstitialTrackingForTest);

      int adRequests = 0;
      AdService.instance.debugShowRewardedAdOverride = ({
        required Function(RewardItem reward) onUserEarnedReward,
        VoidCallback? onDismissed,
      }) async {
        adRequests++;
        await onUserEarnedReward(RewardItem(1, 'replay_pattern'));
        onDismissed?.call();
        return true;
      };

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 4,
        StorageService.keyCurrentStreak: 3,
        StorageService.keyCurrentSequence: '0,1,2,3',
        StorageService.keyHighScore: 3,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 4200));

      // Enter 3 of 4 tiles before going Home
      for (final label in ['1', '2', '3']) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }

      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('CONTINUE (LVL 4)'), findsOneWidget);

      // Returning via CONTINUE opens SESSION PAUSED showing 3/4 progress and REPLAY PATTERN
      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('SESSION PAUSED'), findsOneWidget);
      expect(find.text('PROGRESS'), findsOneWidget);
      expect(find.text('3/4'), findsOneWidget);
      expect(find.byKey(const ValueKey('pause_replay_pattern_btn')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pause_replay_pattern_btn')),
          matching: find.text('REPLAY PATTERN'),
        ),
        findsOneWidget,
      );

      // Tapping REPLAY PATTERN from Pause uses the 1 free replay and restarts input from 0/4
      await tester.tap(find.byKey(const ValueKey('pause_replay_pattern_btn')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Watch the spark pattern carefully...'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 4200));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);

      // Enter 2 tiles, go Home again, and return via CONTINUE
      for (final label in ['1', '2']) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.text('SESSION PAUSED'), findsOneWidget);
      expect(find.text('2/4'), findsOneWidget);
      // 2nd time around: free replay is already spent so Pause panel shows REPLAY (+AD)
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('pause_replay_pattern_btn')),
          matching: find.text('REPLAY (+AD)'),
        ),
        findsOneWidget,
      );

      // Tapping RESUME SESSION resumes at 2/4 without replaying pattern or needing ad
      await tester.tap(find.text('RESUME SESSION'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Now replicate the pattern from memory.'), findsOneWidget);
      expect(adRequests, 0);

      for (final label in ['3', '4']) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('LEVEL 4 COMPLETED!'), findsOneWidget);

      await tester.tap(find.text('MAIN MENU'));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets(
        'Closing and reopening app on same level preserves spent REPLAY PATTERN and HINT (FREE) until next level',
        (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 4,
        StorageService.keyCurrentStreak: 3,
        StorageService.keyCurrentSequence: '0,1,2,3',
        StorageService.keyHighScore: 3,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      // 1st app launch: consume both REPLAY PATTERN and HINT (FREE) on Level 4
      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 4200));

      await tester.tap(find.text('REPLAY PATTERN'));
      await tester.pump(const Duration(milliseconds: 4200));
      expect(find.text('REPLAY (+AD)'), findsOneWidget);

      await tester.tap(find.text('HINT (FREE)'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('HINT (+AD)'), findsOneWidget);

      // Simulate full app close & cold reopen keeping the same SharedPreferences
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.text('CONTINUE (LVL 4)'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump(const Duration(milliseconds: 4200));

      // On reopen of same Level 4, spent free replay & free hint remain in (+AD) mode
      expect(find.text('REPLAY PATTERN'), findsNothing);
      expect(find.text('REPLAY (+AD)'), findsOneWidget);
      expect(find.text('HINT (FREE)'), findsNothing);
      expect(find.text('HINT (+AD)'), findsOneWidget);

      // Completing Level 4 resets free replay & free hint for Level 5
      for (final label in ['1', '2', '3', '4']) {
        await tester.tap(find.descendant(
          of: find.byType(GridView),
          matching: find.text(label),
        ));
        await tester.pump(const Duration(milliseconds: 120));
      }
      await tester.pump(const Duration(milliseconds: 900));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('LEVEL 4 COMPLETED!'), findsOneWidget);

      final storage = await StorageService.init();
      expect(storage.getCurrentLevel(), 5);
      expect(storage.getCurrentFreeHintsRemaining(), 1);
      expect(storage.getCurrentFreeReplaysRemaining(), 1);

      await tester.tap(find.text('MAIN MENU'));
      await tester.pump(const Duration(milliseconds: 200));
    });

    testWidgets(
        'Theme dots are hidden in Reverse Mode and rapid Leaderboard taps open leaderboard only once',
        (WidgetTester tester) async {
      PlayGamesService.resetForTest();
      addTearDown(PlayGamesService.resetForTest);

      int leaderboardOpenCalls = 0;
      Completer<LeaderboardOpenResult> pendingOpen =
          Completer<LeaderboardOpenResult>();
      PlayGamesService.debugShowLeaderboardOverride = ({bool skipSignIn = false}) {
        leaderboardOpenCalls++;
        return pendingOpen.future;
      };

      SharedPreferences.setMockInitialValues({
        StorageService.keyHasActiveGame: true,
        StorageService.keyCurrentLevel: 5,
        StorageService.keyCurrentStreak: 4,
        StorageService.keyCurrentSequence: '0,1,2,3,4',
        StorageService.keyHighScore: 4,
        StorageService.keySeenTutorial: true,
        StorageService.keySeenSpotlightOnboarding: true,
        StorageService.keySfxMuted: true,
        StorageService.keyMusicMuted: true,
        StorageService.keyHapticsMuted: true,
      });

      await tester.pumpWidget(const FocusSparkApp());
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.pump(const Duration(milliseconds: 3300));
      await tester.pump(const Duration(milliseconds: 100));

      // Home screen shows the 3 theme dots
      expect(find.byKey(const ValueKey('theme_dots_row')), findsOneWidget);

      // Tapping Leaderboard 3 times while slow open is pending calls showLeaderboard ONLY once
      final leaderboardBtn = find.byTooltip('Hall of Fame Leaderboard');
      await tester.tap(leaderboardBtn);
      await tester.pump();
      await tester.tap(leaderboardBtn);
      await tester.pump();
      await tester.tap(leaderboardBtn);
      await tester.pump();
      expect(leaderboardOpenCalls, 1);

      // Once finished, Leaderboard can be opened cleanly again
      pendingOpen.complete(const LeaderboardOpenResult(opened: true));
      await tester.pump();
      pendingOpen = Completer<LeaderboardOpenResult>();
      await tester.tap(leaderboardBtn);
      await tester.pump();
      expect(leaderboardOpenCalls, 2);
      pendingOpen.complete(const LeaderboardOpenResult(opened: true));
      await tester.pump();

      // Enter Reverse Mode (Level 5): 3 theme dots must be hidden
      await tester.tap(find.text('CONTINUE (LVL 5)'));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byKey(const ValueKey('theme_dots_row')), findsNothing);

      // Clean up pending timers on home transition
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2500));
      expect(find.byKey(const ValueKey('theme_dots_row')), findsOneWidget);
    });
  });
}
