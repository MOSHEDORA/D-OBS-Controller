import 'dart:math';
import 'package:material_ui/material_ui.dart';

/// Authentic OBS Studio horizontal dB VU meter bar (green -> yellow -> red).
class ObsVuMeter extends StatelessWidget {
  final double peakMul; // 0..1 linear
  final bool muted;

  const ObsVuMeter({super.key, required this.peakMul, required this.muted});

  double _fraction() {
    if (peakMul <= 0.0005) return 0;
    final db = 20 * log(peakMul) / ln10;
    return ((db + 60) / 60).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final frac = _fraction();
    return Container(
      height: 8,
      decoration: BoxDecoration(
        color: const Color(0xFF141619),
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: const Color(0xFF2B2F38)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Opacity(
            opacity: 0.25,
            child: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Color(0xFF26A65B),
                    Color(0xFF26A65B),
                    Color(0xFFD9B02E),
                    Color(0xFFD93838),
                  ],
                  stops: [0.0, 0.68, 0.85, 1.0],
                ),
              ),
            ),
          ),
          FractionallySizedBox(
            alignment: Alignment.centerLeft,
            widthFactor: frac,
            child: Opacity(
              opacity: muted ? 0.3 : 1.0,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: muted
                        ? const [Color(0xFF6B7280), Color(0xFF6B7280)]
                        : const [
                            Color(0xFF26A65B),
                            Color(0xFF26A65B),
                            Color(0xFFD9B02E),
                            Color(0xFFD93838),
                          ],
                    stops: muted ? const [0.0, 1.0] : const [0.0, 0.68, 0.85, 1.0],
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
