import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'file_card.dart';

/// Only network playback supplies a byte counter. Sample while waiting,
/// without rebuilding the rest of the player on each received chunk.
class MediaLoading extends StatefulWidget {
  const MediaLoading({super.key, this.received});
  final int Function()? received;

  @override
  State<MediaLoading> createState() => _MediaLoadingState();
}

class _MediaLoadingState extends State<MediaLoading> {
  Timer? timer;
  int rate = 0;

  @override
  void initState() {
    super.initState();
    if (widget.received == null) return;
    var previous = widget.received!();
    final clock = Stopwatch()..start();
    timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      final bytes = widget.received!();
      final elapsed = clock.elapsedMicroseconds;
      if (elapsed == 0) return;
      final next =
          (bytes - previous) * Duration.microsecondsPerSecond ~/ elapsed;
      if (next != rate) setState(() => rate = next);
      previous = bytes;
      clock.reset();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox.square(
          dimension: 32,
          child: CircularProgressIndicator(
            color: Colors.white,
            strokeWidth: 2.5,
          ),
        ),
        if (widget.received != null) ...[
          const SizedBox(height: 10),
          Text(
            '${readableSize(rate)}/s',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              shadows: [Shadow(blurRadius: 4, color: Colors.black)],
            ),
          ),
        ],
      ],
    ),
  );
}
