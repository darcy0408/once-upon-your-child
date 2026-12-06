import 'package:flutter/material.dart';

import '../utils/motion_utils.dart';

/// Marks something a child has just earned: a gentle repeating bounce and a
/// "NEW" tag. With [active] false it is only its [child].
///
/// When the device asks for reduced motion the tag stays and the bounce goes.
class NewRevealBounce extends StatefulWidget {
  const NewRevealBounce({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  State<NewRevealBounce> createState() => _NewRevealBounceState();
}

class _NewRevealBounceState extends State<NewRevealBounce>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  // Two quick hops, then a rest, so it draws the eye without nagging.
  late final Animation<double> _lift = TweenSequence<double>([
    TweenSequenceItem(
      tween: Tween(begin: 0.0, end: -10.0)
          .chain(CurveTween(curve: Curves.easeOut)),
      weight: 12,
    ),
    TweenSequenceItem(
      tween: Tween(begin: -10.0, end: 0.0)
          .chain(CurveTween(curve: Curves.bounceOut)),
      weight: 28,
    ),
    TweenSequenceItem(tween: ConstantTween(0.0), weight: 60),
  ]).animate(_controller);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(NewRevealBounce oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final shouldRun = widget.active && !MotionPrefs.reduceMotion(context);
    if (shouldRun && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldRun && _controller.isAnimating) {
      _controller
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return widget.child;
    return AnimatedBuilder(
      animation: _lift,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, _lift.value),
        child: child,
      ),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          Positioned(
            top: -8,
            right: -4,
            child: IgnorePointer(
              child: Semantics(
                label: 'New',
                child: Container(
                  key: const ValueKey('new_reveal_tag'),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFD54F),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black38,
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const ExcludeSemantics(
                    child: Text(
                      'NEW',
                      style: TextStyle(
                        color: Color(0xFF2A1048),
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
