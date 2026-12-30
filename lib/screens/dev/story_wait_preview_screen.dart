import 'package:flutter/material.dart';

import '../../widgets/magical_loading_view.dart';

/// Dev-only preview of the story waiting screen ([MagicalLoadingView]) so it
/// can be looked at without generating (and paying for) a real story.
/// Reached at `/dev/story-wait-preview`. Not linked from any user-facing UI.
class StoryWaitPreviewScreen extends StatefulWidget {
  const StoryWaitPreviewScreen({super.key});

  @override
  State<StoryWaitPreviewScreen> createState() => _StoryWaitPreviewScreenState();
}

enum _WaitVariant { sprout, explorer, older }

class _StoryWaitPreviewScreenState extends State<StoryWaitPreviewScreen> {
  _WaitVariant _variant = _WaitVariant.explorer;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Story wait preview')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            SegmentedButton<_WaitVariant>(
              segments: const [
                ButtonSegment(value: _WaitVariant.sprout, label: Text('3-5')),
                ButtonSegment(value: _WaitVariant.explorer, label: Text('6-8')),
                ButtonSegment(value: _WaitVariant.older, label: Text('9+')),
              ],
              selected: {_variant},
              onSelectionChanged: (s) => setState(() => _variant = s.first),
            ),
            const SizedBox(height: 12),
            Center(
              child: MagicalLoadingView(
                // Rebuild from scratch on switch so timers restart.
                key: ValueKey(_variant),
                status: 'Writing your adventure...',
                onCancel: () {},
                isSproutBand: _variant == _WaitVariant.sprout,
                showRiddles: _variant == _WaitVariant.explorer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
