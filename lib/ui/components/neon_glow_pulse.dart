import 'package:flutter/material.dart';

/// Wraps a widget in a smooth pulsing neon outer glow without altering layout size.
///
/// Reuses [animation] when supplied, or manages its own 900ms breathing controller
/// when mounted standalone inside dialogs or overlays.
class NeonGlowPulse extends StatefulWidget {
  final Color glowColor;
  final double borderRadius;
  final double? width;
  final bool subtle;
  final Key? glowKey;
  final Animation<double>? animation;
  final Widget Function(BuildContext context, double smoothPulse) builder;

  const NeonGlowPulse({
    super.key,
    required this.glowColor,
    required this.builder,
    this.borderRadius = 12.0,
    this.width,
    this.subtle = false,
    this.glowKey,
    this.animation,
  });

  @override
  State<NeonGlowPulse> createState() => _NeonGlowPulseState();
}

class _NeonGlowPulseState extends State<NeonGlowPulse>
    with SingleTickerProviderStateMixin {
  AnimationController? _ownedController;

  Animation<double> get _effectiveAnimation =>
      widget.animation ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.animation == null) {
      _ownedController = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      )..repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant NeonGlowPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation == null && _ownedController == null) {
      _ownedController = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      )..repeat(reverse: true);
    } else if (widget.animation != null && _ownedController != null) {
      _ownedController?.dispose();
      _ownedController = null;
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _effectiveAnimation,
      builder: (context, _) {
        final double smoothPulse =
            Curves.easeInOut.transform(_effectiveAnimation.value);
        final double primaryAlpha = widget.subtle
            ? 0.22 + (smoothPulse * 0.28)
            : 0.45 + (smoothPulse * 0.45);
        final double outerAlpha = widget.subtle
            ? 0.08 + (smoothPulse * 0.14)
            : 0.20 + (smoothPulse * 0.25);
        final double primaryBlur = widget.subtle
            ? 8.0 + (smoothPulse * 8.0)
            : 12.0 + (smoothPulse * 12.0);
        final double outerBlur = widget.subtle
            ? 14.0 + (smoothPulse * 6.0)
            : 24.0 + (smoothPulse * 10.0);

        return Container(
          key: widget.glowKey,
          width: widget.width,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            boxShadow: [
              BoxShadow(
                color: widget.glowColor.withValues(alpha: primaryAlpha),
                blurRadius: primaryBlur,
                spreadRadius:
                    widget.subtle ? (smoothPulse * 0.8) : (0.5 + smoothPulse * 2.0),
              ),
              BoxShadow(
                color: widget.glowColor.withValues(alpha: outerAlpha),
                blurRadius: outerBlur,
                spreadRadius: widget.subtle ? 0.0 : 1.0,
              ),
            ],
          ),
          child: widget.builder(context, smoothPulse),
        );
      },
    );
  }
}
