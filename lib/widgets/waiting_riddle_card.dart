import 'dart:math';

import 'package:flutter/material.dart';

import '../data/waiting_riddles.dart';
import '../theme/app_theme.dart';

/// A tap-to-reveal riddle card for the story waiting screen.
///
/// Shows one riddle at a time from a fixed, reviewed list. The child taps to
/// see the answer, then taps again for the next riddle, so the pace is theirs
/// and nothing changes under a slow reader. The order is shuffled once per
/// wait and loops if the child gets through the whole list.
class WaitingRiddleCard extends StatefulWidget {
  final List<WaitingRiddle> riddles;

  /// Injected in tests for a predictable order.
  final Random? random;

  const WaitingRiddleCard({
    super.key,
    this.riddles = explorerWaitingRiddles,
    this.random,
  });

  @override
  State<WaitingRiddleCard> createState() => _WaitingRiddleCardState();
}

class _WaitingRiddleCardState extends State<WaitingRiddleCard> {
  late final List<WaitingRiddle> _order;
  int _index = 0;
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    _order = List<WaitingRiddle>.of(widget.riddles)
      ..shuffle(widget.random ?? Random());
  }

  void _advance() {
    setState(() {
      if (_revealed) {
        _index = (_index + 1) % _order.length;
        _revealed = false;
      } else {
        _revealed = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_order.isEmpty) return const SizedBox.shrink();
    final riddle = _order[_index];
    final textTheme = Theme.of(context).textTheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.gold.withValues(alpha: 0.55),
          width: 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Riddle time while you wait!',
            textAlign: TextAlign.center,
            style: textTheme.labelMedium?.copyWith(
              color: AppColors.gold,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            riddle.question,
            key: ValueKey<String>('riddle-q-$_index'),
            textAlign: TextAlign.center,
            softWrap: true,
            style: textTheme.bodyLarge?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: _revealed
                ? Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      riddle.answer,
                      key: ValueKey<String>('riddle-a-$_index'),
                      textAlign: TextAlign.center,
                      softWrap: true,
                      style: textTheme.bodyLarge?.copyWith(
                        color: AppColors.gold,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 44,
            child: FilledButton(
              onPressed: _advance,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.gold,
                foregroundColor: const Color(0xFF1A0E36),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                textStyle: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              child: Text(_revealed ? 'Another one!' : 'Show the answer'),
            ),
          ),
        ],
      ),
    );
  }
}
