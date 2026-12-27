import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/obs_theme.dart';

/// Renders either real OBS screenshot bytes (via ValueListenable for zero full-screen
/// rebuilds) or crisp Demo Studio frames.
class ObsMonitorView extends StatelessWidget {
  final String tallyLabel;
  final Color tallyColor;
  final Color borderColor;
  final String sceneName;
  final Uint8List? screenshotBytes;
  final ValueListenable<Uint8List?>? frameListenable;
  final bool isDemo;
  final bool isStreaming;
  final bool isRecording;
  final bool isVirtualCam;
  final bool previewPaused;
  final VoidCallback? onTogglePause;
  final VoidCallback? onFullscreen;

  const ObsMonitorView({
    super.key,
    required this.tallyLabel,
    required this.tallyColor,
    required this.borderColor,
    required this.sceneName,
    this.screenshotBytes,
    this.frameListenable,
    required this.isDemo,
    this.isStreaming = false,
    this.isRecording = false,
    this.isVirtualCam = false,
    this.previewPaused = false,
    this.onTogglePause,
    this.onFullscreen,
  });

  Widget _demoFrame(String scene) {
    if (scene == 'Main Camera') {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/images/demo_studio_cam.jpg', fit: BoxFit.cover),
          Positioned(
            left: 10,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: const BoxDecoration(
                color: Color(0xCC17191D),
                border: Border(left: BorderSide(color: ObsColors.accent, width: 3)),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('LIVE STUDIO DESK', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: Colors.white)),
                  Text('Demo Feed · 1080p60', style: TextStyle(fontSize: 7.5, color: ObsColors.textSecondary)),
                ],
              ),
            ),
          ),
        ],
      );
    }
    if (scene == 'Gameplay') {
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.asset('assets/images/demo_gameplay.jpg', fit: BoxFit.cover),
          Positioned(
            right: 8,
            bottom: 8,
            width: 68,
            height: 38,
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: Colors.white38, width: 1.5),
              ),
              child: Image.asset('assets/images/demo_studio_cam.jpg', fit: BoxFit.cover),
            ),
          ),
        ],
      );
    }
    if (scene == 'Screen Share + Cam') {
      return Container(
        color: const Color(0xFF191C22),
        padding: const EdgeInsets.all(10),
        child: Stack(
          children: [
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF252932),
                borderRadius: BorderRadius.circular(3),
                border: Border.all(color: ObsColors.border),
              ),
              child: Column(
                children: [
                  Container(
                    height: 16,
                    color: const Color(0xFF323742),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.centerLeft,
                    child: const Text('OBS Composition — Screen Share', style: TextStyle(fontSize: 8, color: ObsColors.textSecondary)),
                  ),
                  const Expanded(
                    child: Center(
                      child: Icon(Icons.desktop_windows, color: ObsColors.textMuted, size: 28),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              right: 6,
              bottom: 6,
              width: 58,
              height: 33,
              child: Container(
                decoration: BoxDecoration(border: Border.all(color: Colors.white38)),
                child: Image.asset('assets/images/demo_studio_cam.jpg', fit: BoxFit.cover),
              ),
            ),
          ],
        ),
      );
    }
    final title = scene == 'Starting Soon'
        ? 'STARTING SOON'
        : scene == 'Intermission'
            ? 'BE RIGHT BACK'
            : scene == 'Ending'
                ? 'THANKS FOR WATCHING'
                : scene.toUpperCase();
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF181A1F), Color(0xFF252B36)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(8),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: ObsColors.textPrimary, letterSpacing: 0.6),
          ),
          const SizedBox(height: 3),
          Text(
            scene == 'Starting Soon' ? 'Audio Check Active' : 'Demo Scene',
            style: const TextStyle(fontSize: 9.5, color: ObsColors.textSecondary),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: ObsColors.bgDock,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: borderColor, width: 1.1),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Container(
            height: 24,
            color: ObsColors.bgDockHeader,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: tallyColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                  child: Text(
                    tallyLabel,
                    style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.white, letterSpacing: 0.4),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    sceneName.isEmpty ? '—' : sceneName,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: ObsColors.textPrimary),
                  ),
                ),
                if (isStreaming) _pill('LIVE', ObsColors.liveRed),
                if (isRecording) _pill('REC', ObsColors.recRed),
                if (isVirtualCam) _pill('VCAM', ObsColors.accent),
                if (onTogglePause != null && !isDemo)
                  GestureDetector(
                    onTap: onTogglePause,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Icon(
                        previewPaused ? Icons.play_arrow : Icons.pause,
                        size: 14,
                        color: previewPaused ? ObsColors.warnAmber : ObsColors.textSecondary,
                      ),
                    ),
                  ),
                if (onFullscreen != null)
                  GestureDetector(
                    onTap: onFullscreen,
                    child: const Padding(
                      padding: EdgeInsets.only(left: 5),
                      child: Icon(Icons.open_in_full, size: 13, color: ObsColors.textSecondary),
                    ),
                  ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (MediaQuery.sizeOf(context).height * 0.28).clamp(110.0, 260.0),
            ),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Container(
                color: ObsColors.bgCanvas,
                child: frameListenable != null && !isDemo
                    ? ValueListenableBuilder<Uint8List?>(
                        valueListenable: frameListenable!,
                        builder: (_, bytes, _) => _renderFrame(bytes),
                      )
                    : _renderFrame(screenshotBytes),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _renderFrame(Uint8List? bytes) {
    if (bytes != null) {
      return Image.memory(
        bytes,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        isAntiAlias: false,
        filterQuality: FilterQuality.low,
      );
    }
    if (isDemo) return _demoFrame(sceneName);
    return Center(
      child: Text(
        previewPaused ? 'Preview paused (0% OBS overhead)' : 'Waiting for video feed…',
        style: const TextStyle(fontSize: 11, color: ObsColors.textMuted),
      ),
    );
  }

  Widget _pill(String label, Color color) => Container(
        margin: const EdgeInsets.only(left: 3),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
        child: Text(label, style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, color: Colors.white)),
      );
}
