import 'package:flutter/material.dart';

class CrosshairDigitizer extends StatelessWidget {
  const CrosshairDigitizer({
    super.key,
    required this.onCaptureVertex,
    required this.onFinish,
    required this.onCancel,
  });

  final VoidCallback onCaptureVertex;
  final VoidCallback onFinish;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        const IgnorePointer(
          child: Center(
            child: Icon(
              Icons.add_circle_outline,
              size: 42,
              color: Colors.deepOrange,
            ),
          ),
        ),
        Positioned(
          left: 16,
          bottom: 16,
          child: Row(
            children: <Widget>[
              FilledButton.icon(
                onPressed: onCaptureVertex,
                icon: const Icon(Icons.add_location_alt),
                label: const Text('Titik'),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: onFinish,
                child: const Text('Selesai'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: onCancel,
                child: const Text('Batal'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
