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

      // Wait for 4-tile playback (540ms entry + 300ms prep + 4 * 550ms = ~3.04s)
      await tester.pump(const Duration(milliseconds: 2800));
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
      await tester.pump(const Duration(milliseconds: 2800));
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
  });
}
