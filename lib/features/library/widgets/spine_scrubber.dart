import 'package:flutter/material.dart';

import '../../../core/models/sort_key_normalizer.dart';
import '../../../core/theme/theme.dart';

/// Interactive right-edge A–Z + `#` spine scrubber with haptic ticks and a
/// floating tactile letter indicator pill (`docs/PRD.md` §4 Journey B).
class SpineScrubber extends StatefulWidget {
  const SpineScrubber({
    super.key,
    required this.availableLetters,
    required this.onLetterSelected,
    this.activeLetter,
  });

  /// Letters currently populated on the shelf (highlighted brightly).
  final Set<String> availableLetters;

  /// Callback fired whenever the user taps or scrubs to a letter.
  final ValueChanged<String> onLetterSelected;

  /// Optional currently visible top section letter.
  final String? activeLetter;

  @override
  State<SpineScrubber> createState() => _SpineScrubberState();
}

class _SpineScrubberState extends State<SpineScrubber> {
  String? _scrubbingLetter;
  double _scrubY = 0;

  void _handlePointerOffset(Offset localPosition, double totalHeight) {
    if (totalHeight <= 0) return;
    final count = kSpineSections.length;
    final clampedY = localPosition.dy.clamp(0.0, totalHeight - 0.001);
    final idx = ((clampedY / totalHeight) * count).floor().clamp(0, count - 1);
    final letter = kSpineSections[idx];
    if (_scrubbingLetter != letter) {
      BurnHaptics.spineTick();
      widget.onLetterSelected(letter);
    }
    setState(() {
      _scrubbingLetter = letter;
      _scrubY = clampedY;
    });
  }

  void _endScrub() {
    if (_scrubbingLetter != null) {
      setState(() => _scrubbingLetter = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final railHeight = constraints.maxHeight;
        final bubbleTop = (_scrubY - 26).clamp(0.0, (railHeight - 52).clamp(0.0, double.infinity));

        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerRight,
          children: [
            // Floating tactile letter indicator while scrubbing
            if (_scrubbingLetter != null)
              Positioned(
                right: BurnSpace.s600,
                top: bubbleTop,
                child: IgnorePointer(
                  child: Container(
                    key: const Key('spine_scrubber_bubble'),
                    width: BurnTouch.minTarget,
                    height: BurnTouch.minTarget,
                    decoration: BoxDecoration(
                      color: BurnColors.cabinetElevated,
                      borderRadius: BorderRadius.circular(BurnRadius.md),
                      border: Border.all(
                        color: BurnColors.laserAmber,
                        width: 1.5,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      _scrubbingLetter!,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: BurnColors.laserAmber,
                      ),
                    ),
                  ),
                ),
              ),
            // 44dp invisible hit zone wrapping a sleek 24dp translucent pill
            GestureDetector(
              key: const Key('az_spine_scrubber'),
              behavior: HitTestBehavior.opaque,
              onVerticalDragDown: (d) =>
                  _handlePointerOffset(d.localPosition, railHeight),
              onVerticalDragStart: (d) =>
                  _handlePointerOffset(d.localPosition, railHeight),
              onVerticalDragUpdate: (d) =>
                  _handlePointerOffset(d.localPosition, railHeight),
              onVerticalDragEnd: (_) => _endScrub(),
              onVerticalDragCancel: _endScrub,
              onTapUp: (_) => _endScrub(),
              child: SizedBox(
                width: BurnTouch.scrubberHitW,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    width: BurnTouch.scrubberBarW,
                    padding:
                        const EdgeInsets.symmetric(vertical: BurnSpace.s050),
                    decoration: BoxDecoration(
                      color: _scrubbingLetter != null
                          ? BurnColors.cabinetElevated.withValues(alpha: 0.92)
                          : BurnColors.cabinetSurface.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(BurnRadius.pill),
                      border: _scrubbingLetter != null
                          ? Border.all(
                              color:
                                  BurnColors.laserAmber.withValues(alpha: 0.6),
                            )
                          : null,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        for (final letter in kSpineSections)
                          Expanded(
                            child: Center(
                              child: Text(
                                letter,
                                style: TextStyle(
                                  fontSize: 10,
                                  height: 1.0,
                                  fontWeight: (_scrubbingLetter == letter ||
                                          widget.activeLetter == letter)
                                      ? FontWeight.w800
                                      : widget.availableLetters.contains(letter)
                                          ? FontWeight.w600
                                          : FontWeight.w400,
                                  color: _scrubbingLetter == letter
                                      ? BurnColors.laserAmber
                                      : widget.activeLetter == letter
                                          ? BurnColors.laserCyan
                                          : widget.availableLetters
                                                  .contains(letter)
                                              ? BurnColors.textPrimary
                                              : BurnColors.textMuted
                                                  .withValues(alpha: 0.45),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
