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
  });
}
