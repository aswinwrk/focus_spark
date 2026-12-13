import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:focus_spark/main.dart';
import 'package:focus_spark/services/storage_service.dart';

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

    testWidgets('Second-Chance Heart lets player retry wrong move without losing streak and shows Hint coach tip',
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

      // Verify Reverse Mode Hint button glows immediately with high-contrast Neon Cyan
      final reverseHintText = tester.widget<Text>(find.text('HINT (FREE)'));
      expect(reverseHintText.style?.color, const Color(0xFF22D3EE));
      final reverseHintGlow = tester.widget<Container>(
        find.ancestor(of: find.text('HINT (FREE)'), matching: find.byType(Container)).first,
      );
      expect((reverseHintGlow.decoration as BoxDecoration?)?.boxShadow, isNotEmpty);

      // Level 5 Reverse starts with 2 filled Heart icons in LIVES HUD
      expect(find.text('LIVES'), findsOneWidget);
      expect(find.byIcon(Icons.favorite_rounded), findsNWidgets(2));
      expect(find.byIcon(Icons.favorite_border_rounded), findsNothing);

      Finder tileFinder(String label) => find.descendant(
            of: find.byType(GridView),
            matching: find.text(label),
          );

      // Tap 1st expected reverse tile ('5', index 4)
      await tester.tap(tileFinder('5'));
      await tester.pump(const Duration(milliseconds: 160));

      // Tap WRONG 2nd tile ('1', index 0 — expected is '4', index 3)
      await tester.tap(tileFinder('1'));
      await tester.pump(const Duration(milliseconds: 420));

      // Shield Heart absorbs the mistake:
      // 1 filled heart + 1 empty heart, streak stays 4, Hint Coach Tip appears, NO full error replay
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
      expect(find.text('4'), findsWidgets); // Streak remains 4
      expect(find.text('🔄 REPLAYING PATTERN...'), findsNothing);
      expect(find.text('Stuck? Tap HINT (FREE) below to reveal!'), findsOneWidget);
      expect(find.text('1 ❤️ LEFT, TRY AGAIN'), findsOneWidget);

      // While retry popup is active, tapping any tile is locked/ignored (2nd heart preserved)
      await tester.tap(tileFinder('1'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);

      // Verify retry banner stays readable past 1.6s (1900ms total duration)
      await tester.pump(const Duration(milliseconds: 1100));
      expect(find.text('1 ❤️ LEFT, TRY AGAIN'), findsOneWidget);

      // Player taps HINT (FREE): Coach Tip hides, Hint tip marks seen, button updates to HINT (+AD)
      await tester.tap(find.text('HINT (FREE)'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Stuck? Tap HINT (FREE) below to reveal!'), findsNothing);
      expect(find.text('HINT (+AD)'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(StorageService.keySeenHintTip), true);

      // Wait for 1800ms retry pause to finish, then tap right tile ('4', index 3) -> succeeds!
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(tileFinder('4'));
      await tester.pump(const Duration(milliseconds: 160));

      // Miss to exhaust the 2nd heart, wait past 1800ms retry pause, then miss again for full replay
      await tester.tap(tileFinder('1')); // consumes 2nd heart (0 left)
      await tester.pump(const Duration(milliseconds: 420));
      expect(find.byIcon(Icons.favorite_rounded), findsNothing);
      expect(find.byIcon(Icons.favorite_border_rounded), findsNWidgets(2));
      expect(find.text('0 ❤️ LEFT, CAREFUL'), findsOneWidget);
      expect(find.text('🔄 REPLAYING PATTERN...'), findsNothing);

      // Tapping while 0-heart popup is shown is also blocked
      await tester.tap(tileFinder('1'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('🔄 REPLAYING PATTERN...'), findsNothing);

      // Once 1800ms pause ends, tapping wrong tile triggers full error transition
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.tap(tileFinder('1'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('🔄 REPLAYING PATTERN...'), findsOneWidget);

      // Go home cleanly and flush the 1200ms error replay delay
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 1300));
    });

    testWidgets('Spotlight onboarding highlights Grid, Lives, and Free Hint on first New Session and replays from How to Play',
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

      await tester.tap(find.text('NEXT'));
      await tester.pump(const Duration(milliseconds: 100));

      // Step 2: Second-Chance Hearts (Lives HUD)
      expect(find.text('STEP 2 OF 3 • SECOND-CHANCE HEARTS'), findsOneWidget);
      expect(find.text('Your Mistake Shield (❤️)'), findsOneWidget);

      await tester.tap(find.text('NEXT'));
      await tester.pump(const Duration(milliseconds: 100));

      // Step 3: Free Helper (Hint button)
      expect(find.text('STEP 3 OF 3 • FREE HELPER'), findsOneWidget);
      expect(find.text('Free Hint Every Level'), findsOneWidget);
      expect(find.text('HINT (FREE)'), findsOneWidget);
      expect(find.text('START PLAYING!'), findsOneWidget);

      await tester.tap(find.text('START PLAYING!'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('STEP 3 OF 3 • FREE HELPER'), findsNothing);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(StorageService.keySeenSpotlightOnboarding), true);

      // Level 1 tutorial playback runs after spotlight completes
      await tester.pump(const Duration(milliseconds: 2800));
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 200));

      // Open How to Play and replay Spotlight Tour cleanly
      await tester.tap(find.byIcon(Icons.help_outline_rounded));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('SPOTLIGHT TOUR'), findsOneWidget);

      await tester.tap(find.text('SPOTLIGHT TOUR'));
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
      expect(find.text('STEP 1 OF 3 • PATTERN MEMORY'), findsOneWidget);

      // Skip closes spotlight and begins playback
      await tester.tap(find.text('SKIP'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('STEP 1 OF 3 • PATTERN MEMORY'), findsNothing);

      // Clean up pending timers by going home
      await tester.tap(find.byIcon(Icons.home_outlined));
      await tester.pump(const Duration(milliseconds: 2800));
    });
  });
}
