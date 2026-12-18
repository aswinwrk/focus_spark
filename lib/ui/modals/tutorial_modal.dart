import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/game_theme.dart';
import '../components/neon_glow_pulse.dart';

class TutorialModal extends StatelessWidget {
  final GameTheme theme;
  final VoidCallback? onStartSpotlightTour;

  const TutorialModal({
    super.key,
    required this.theme,
    this.onStartSpotlightTour,
  });

  static void show(
    BuildContext context, {
    required GameTheme theme,
    VoidCallback? onStartSpotlightTour,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => TutorialModal(
        theme: theme,
        onStartSpotlightTour: onStartSpotlightTour,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 440),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.panelBg.withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: theme.accentColor.withValues(alpha: 0.6),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: theme.accentColor.withValues(alpha: 0.25),
              blurRadius: 30,
              spreadRadius: 2,
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(Icons.help_outline_rounded,
                        color: theme.accentColor, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      'HOW TO PLAY',
                      style: GoogleFonts.exo2(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 2.0,
                        color: theme.textPrimary,
                      ),
                    ),
                  ],
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: Icon(Icons.close_rounded,
                      color: theme.textPrimary.withValues(alpha: 0.6)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildInstructionItem(
                      '1',
                      'Observe the Flashing Pattern',
                      'Watch the matrix tiles light up and listen to their pentatonic sound sequence carefully.',
                      theme,
                    ),
                    _buildInstructionItem(
                      '2',
                      'Repeat the Exact Sequence',
                      'Tap the tiles in the exact order shown before the timer bar runs out.',
                      theme,
                    ),
                    _buildInstructionItem(
                      '3',
                      'Milestone Reverse Rounds 🔄',
                      'From Level 5 onwards, surprise Reverse Rounds flip the rule: tap the pattern in reverse order!',
                      theme,
                    ),
                    _buildInstructionItem(
                      '4',
                      'Watch Again & Free Hints 🔁💡',
                      'Forgot the pattern? Tap WATCH AGAIN once per level to replay it safely, or use HINT (FREE) to light up the next tile!',
                      theme,
                    ),
                    _buildInstructionItem(
                      '5',
                      'Earn 3 Stars & Level Up',
                      'Complete levels quickly for 3 Stars ⭐⭐⭐ and track your best peak run on the Leaderboard.',
                      theme,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                if (onStartSpotlightTour != null) ...[
                  Expanded(
                    child: NeonGlowPulse(
                      glowKey: const ValueKey('tutorial_modal_spotlight_glow'),
                      glowColor: theme.accentColor,
                      borderRadius: 12,
                      width: double.infinity,
                      subtle: true,
                      builder: (context, smoothPulse) => OutlinedButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          onStartSpotlightTour!();
                        },
                        icon: Icon(
                          Icons.auto_awesome_rounded,
                          size: 14,
                          color: theme.accentColor,
                        ),
                        label: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'SPOTLIGHT TOUR',
                            style: GoogleFonts.exo2(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.8,
                              color: theme.accentColor,
                            ),
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: theme.panelBg.withValues(alpha: 0.9),
                          side: BorderSide(
                            color: theme.accentColor.withValues(
                              alpha: 0.55 + (smoothPulse * 0.40),
                            ),
                            width: 1.3,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: NeonGlowPulse(
                    glowKey: const ValueKey('tutorial_modal_gotit_glow'),
                    glowColor: theme.accentColor,
                    borderRadius: 12,
                    width: double.infinity,
                    builder: (context, smoothPulse) => ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: theme.accentColor,
                        foregroundColor: Colors.black,
                        elevation: 4 + (smoothPulse * 4),
                        shadowColor: theme.accentColor.withValues(alpha: 0.8),
                        side: BorderSide(
                          color: Colors.white.withValues(
                            alpha: 0.35 + (smoothPulse * 0.55),
                          ),
                          width: 1.4,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text(
                        'GOT IT!',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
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
  }

  Widget _buildInstructionItem(
      String step, String title, String description, GameTheme theme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: theme.accentColor.withValues(alpha: 0.2),
              shape: BoxShape.circle,
              border: Border.all(
                  color: theme.accentColor.withValues(alpha: 0.5), width: 1),
            ),
            child: Center(
              child: Text(
                step,
                style: TextStyle(
                  color: theme.accentColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: theme.textPrimary,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: TextStyle(
                    color: theme.textPrimary.withValues(alpha: 0.65),
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
