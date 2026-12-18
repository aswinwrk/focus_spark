import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/game_theme.dart';
import 'neon_glow_pulse.dart';

class SpotlightStep {
  final GlobalKey targetKey;
  final String badge;
  final String title;
  final String description;
  final IconData icon;
  final Color accentColor;
  final double borderRadius;
  final EdgeInsets highlightPadding;

  const SpotlightStep({
    required this.targetKey,
    required this.badge,
    required this.title,
    required this.description,
    required this.icon,
    required this.accentColor,
    this.borderRadius = 16.0,
    this.highlightPadding = const EdgeInsets.all(4.0),
  });
}

class SpotlightOnboardingOverlay extends StatefulWidget {
  final List<SpotlightStep> steps;
  final int currentStepIndex;
  final GameTheme theme;
  final VoidCallback onNext;
  final VoidCallback onSkip;

  const SpotlightOnboardingOverlay({
    super.key,
    required this.steps,
    required this.currentStepIndex,
    required this.theme,
    required this.onNext,
    required this.onSkip,
  });

  @override
  State<SpotlightOnboardingOverlay> createState() =>
      _SpotlightOnboardingOverlayState();
}

class _SpotlightOnboardingOverlayState
    extends State<SpotlightOnboardingOverlay> {
  Rect? _measuredRect;
  int _lastMeasuredStep = -1;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant SpotlightOnboardingOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentStepIndex != widget.currentStepIndex ||
        oldWidget.steps != widget.steps) {
      _scheduleMeasure();
    }
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _measureTarget();
    });
  }

  void _measureTarget() {
    if (widget.currentStepIndex < 0 ||
        widget.currentStepIndex >= widget.steps.length) {
      return;
    }
    final step = widget.steps[widget.currentStepIndex];
    final overlayObj = context.findRenderObject();
    final targetObj = step.targetKey.currentContext?.findRenderObject();

    if (overlayObj is RenderBox &&
        overlayObj.hasSize &&
        targetObj is RenderBox &&
        targetObj.hasSize) {
      // Transform the full target rect (not just topLeft) so widgets inside FittedBox/Transform.scale
      // match their true on-screen bounds on every phone resolution without spilling onto neighbors.
      final Matrix4 transform = targetObj.getTransformTo(overlayObj);
      final Rect localBounds = Offset.zero & targetObj.size;
      final Rect transformedRect = MatrixUtils.transformRect(transform, localBounds);
      final Rect rect = step.highlightPadding.inflateRect(transformedRect);
      if (_measuredRect != rect || _lastMeasuredStep != widget.currentStepIndex) {
        setState(() {
          _measuredRect = rect;
          _lastMeasuredStep = widget.currentStepIndex;
        });
      }
    } else if (_measuredRect != null ||
        _lastMeasuredStep != widget.currentStepIndex) {
      setState(() {
        _measuredRect = null;
        _lastMeasuredStep = widget.currentStepIndex;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.steps.isEmpty ||
        widget.currentStepIndex < 0 ||
        widget.currentStepIndex >= widget.steps.length) {
      return const SizedBox.shrink();
    }

    final step = widget.steps[widget.currentStepIndex];
    final bool isLast = widget.currentStepIndex == widget.steps.length - 1;
    final Rect? targetRect =
        _lastMeasuredStep == widget.currentStepIndex ? _measuredRect : null;

    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final Size overlaySize = constraints.biggest;
          final double spaceAbove = targetRect == null
              ? 0.0
              : math.max(0.0, targetRect.top - 26.0);
          final double spaceBelow = targetRect == null
              ? overlaySize.height - 32.0
              : math.max(0.0, overlaySize.height - targetRect.bottom - 26.0);
          final bool fitsAboveOrBelow =
              targetRect != null && math.max(spaceAbove, spaceBelow) >= 225.0;
          final bool useBelow = spaceBelow >= 235.0 || spaceBelow >= spaceAbove;
          final double maxAvailableHeight = fitsAboveOrBelow
              ? (useBelow ? spaceBelow : spaceAbove)
              : math.max(140.0, overlaySize.height - 32.0);

          final Widget card = _buildTooltipCard(
            step: step,
            isLast: isLast,
            overlaySize: overlaySize,
            maxCardHeight: maxAvailableHeight,
          );

          final Widget positionedCard;
          if (targetRect == null) {
            positionedCard = Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: card,
              ),
            );
          } else if (!fitsAboveOrBelow) {
            // For large center targets on compact screens (e.g. 3x3 grid), float cleanly near bottom
            positionedCard = Positioned(
              top: 12.0,
              bottom: 16.0,
              left: 16,
              right: 16,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: card,
              ),
            );
          } else if (useBelow) {
            positionedCard = Positioned(
              top: math.max(12.0, targetRect.bottom + 14.0),
              bottom: 12.0,
              left: 16,
              right: 16,
              child: Align(
                alignment: Alignment.topCenter,
                child: card,
              ),
            );
          } else {
            positionedCard = Positioned(
              top: 12.0,
              bottom: math.max(12.0, overlaySize.height - targetRect.top + 14.0),
              left: 16,
              right: 16,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: card,
              ),
            );
          }

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {},
            child: Stack(
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('spotlight_cutout_paint'),
                      painter: SpotlightCutoutPainter(
                        targetRect: targetRect,
                        borderRadius: step.borderRadius,
                        glowColor: step.accentColor,
                      ),
                    ),
                  ),
                ),
                positionedCard,
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTooltipCard({
    required SpotlightStep step,
    required bool isLast,
    required Size overlaySize,
    required double maxCardHeight,
  }) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: math.min(350.0, overlaySize.width - 32.0),
        maxHeight: math.max(130.0, maxCardHeight),
      ),
      child: Material(
        color: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: widget.theme.panelBg.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: step.accentColor.withValues(alpha: 0.75),
              width: 1.6,
            ),
            boxShadow: [
              BoxShadow(
                color: step.accentColor.withValues(alpha: 0.30),
                blurRadius: 24,
                spreadRadius: 2,
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 18,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: step.accentColor.withValues(alpha: 0.18),
                        border: Border.all(
                          color: step.accentColor.withValues(alpha: 0.7),
                          width: 1.2,
                        ),
                      ),
                      child: Icon(step.icon, size: 16, color: step.accentColor),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        step.badge,
                        style: GoogleFonts.exo2(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3,
                          color: step.accentColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  step.title,
                  style: GoogleFonts.exo2(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  step.description,
                  style: GoogleFonts.exo2(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: widget.theme.textPrimary.withValues(alpha: 0.85),
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: widget.onSkip,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: Text(
                        'SKIP',
                        style: GoogleFonts.exo2(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color:
                              widget.theme.textPrimary.withValues(alpha: 0.55),
                        ),
                      ),
                    ),
                    NeonGlowPulse(
                      glowKey: const ValueKey('spotlight_next_glow'),
                      glowColor: step.accentColor,
                      borderRadius: 12,
                      builder: (context, smoothPulse) => ElevatedButton(
                        onPressed: widget.onNext,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: step.accentColor,
                          foregroundColor: Colors.black,
                          elevation: 4 + (smoothPulse * 4),
                          shadowColor: step.accentColor.withValues(alpha: 0.8),
                          side: BorderSide(
                            color: Colors.white.withValues(
                              alpha: 0.35 + (smoothPulse * 0.55),
                            ),
                            width: 1.4,
                          ),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          isLast ? 'START PLAYING!' : 'NEXT',
                          style: GoogleFonts.exo2(
                            fontSize: 11.5,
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
        ),
      ),
    );
  }
}

class SpotlightCutoutPainter extends CustomPainter {
  final Rect? targetRect;
  final double borderRadius;
  final Color glowColor;

  SpotlightCutoutPainter({
    required this.targetRect,
    required this.borderRadius,
    required this.glowColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final Path outerPath = Path()..addRect(Offset.zero & size);
    final Paint scrimPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.78);

    if (targetRect == null) {
      canvas.drawPath(outerPath, scrimPaint);
      return;
    }

    final RRect cutoutRRect = RRect.fromRectAndRadius(
      targetRect!,
      Radius.circular(borderRadius),
    );
    final Path cutoutPath = Path()..addRRect(cutoutRRect);
    final Path dimmedPath = Path.combine(
      PathOperation.difference,
      outerPath,
      cutoutPath,
    );

    canvas.drawPath(dimmedPath, scrimPaint);

    // Soft outer glow + crisp highlight ring around the spotlighted target
    final Paint glowPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.0
      ..color = glowColor.withValues(alpha: 0.55)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8.0);
    canvas.drawRRect(cutoutRRect, glowPaint);

    final Paint ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..color = glowColor;
    canvas.drawRRect(cutoutRRect, ringPaint);
  }

  @override
  bool shouldRepaint(covariant SpotlightCutoutPainter oldDelegate) {
    return oldDelegate.targetRect != targetRect ||
        oldDelegate.borderRadius != borderRadius ||
        oldDelegate.glowColor != glowColor;
  }
}
