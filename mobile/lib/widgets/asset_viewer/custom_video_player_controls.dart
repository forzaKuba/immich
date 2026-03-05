import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/models/cast/cast_manager_state.dart';
import 'package:immich_mobile/providers/asset_viewer/current_asset.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/show_controls.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/cast.provider.dart';
import 'package:immich_mobile/utils/hooks/timer_hook.dart';
import 'package:immich_mobile/widgets/asset_viewer/center_play_button.dart';
import 'package:immich_mobile/widgets/common/delayed_loading_indicator.dart';

/// Seek duration applied when double-tapping the left or right zone.
const _kSeekDuration = Duration(seconds: 10);

/// How long the seek overlay indicator remains visible before auto-dismissing.
const _kSeekOverlayDuration = Duration(milliseconds: 600);

/// Taps left of this fraction of the widget width trigger a backward seek.
const _kLeftZoneFraction = 1.0 / 3.0;

/// Taps right of this fraction of the widget width trigger a forward seek.
const _kRightZoneFraction = 2.0 / 3.0;

class CustomVideoPlayerControls extends HookConsumerWidget {
  final String videoId;
  final Duration hideTimerDuration;

  const CustomVideoPlayerControls({
    super.key,
    required this.videoId,
    this.hideTimerDuration = const Duration(seconds: 5),
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assetIsVideo = ref.watch(currentAssetProvider.select((asset) => asset != null && asset.isVideo));
    final showControls = ref.watch(showControlsProvider);
    final status = ref.watch(videoPlayerProvider(videoId).select((value) => value.status));

    final cast = ref.watch(castProvider);

    // A timer to hide the controls
    final hideTimer = useTimer(hideTimerDuration, () {
      if (!context.mounted) {
        return;
      }
      final s = ref.read(videoPlayerProvider(videoId)).status;

      // Do not hide on paused
      if (s != VideoPlaybackStatus.paused && s != VideoPlaybackStatus.completed && assetIsVideo) {
        ref.read(showControlsProvider.notifier).show = false;
      }
    });
    final showBuffering = status == VideoPlaybackStatus.buffering && !cast.isCasting;

    // State for double-tap seek overlay
    final doubleTapPosition = useRef<Offset?>(null);
    final seekIndicatorVisible = useState(false);
    final seekForward = useState(true);
    final seekOverlayTimer = useRef<Timer?>(null);

    useEffect(() {
      return () => seekOverlayTimer.value?.cancel();
    }, const []);

    /// Shows the controls and starts the timer to hide them
    void showControlsAndStartHideTimer() {
      hideTimer.reset();
      ref.read(showControlsProvider.notifier).show = true;
    }

    // When playback starts, reset the hide timer
    ref.listen(videoPlayerProvider(videoId).select((v) => v.status), (previous, next) {
      if (next == VideoPlaybackStatus.playing) {
        hideTimer.reset();
      }
    });

    /// Toggles between playing and pausing depending on the state of the video
    void togglePlay() {
      showControlsAndStartHideTimer();

      if (cast.isCasting) {
        if (cast.castState == CastState.playing) {
          ref.read(castProvider.notifier).pause();
        } else if (cast.castState == CastState.paused) {
          ref.read(castProvider.notifier).play();
        } else if (cast.castState == CastState.idle) {
          // resend the play command since its finished
          final asset = ref.read(currentAssetProvider);
          if (asset == null) {
            return;
          }
          ref.read(castProvider.notifier).loadMediaOld(asset, true);
        }
        return;
      }

      final notifier = ref.read(videoPlayerProvider(videoId).notifier);
      if (status == VideoPlaybackStatus.playing) {
        notifier.pause();
      } else if (status == VideoPlaybackStatus.completed) {
        notifier.restart();
      } else {
        notifier.play();
      }
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        void handleDoubleTap() {
          final tapX = doubleTapPosition.value?.dx;
          if (tapX == null) return;

          if (tapX < width * _kLeftZoneFraction) {
            // Seek backward, clamped to the start of the video
            final playerState = ref.read(videoPlayerProvider(videoId));
            final raw = playerState.position - _kSeekDuration;
            final newPosition = raw.isNegative ? Duration.zero : raw;
            ref.read(videoPlayerProvider(videoId).notifier).seekTo(newPosition);
            seekForward.value = false;
            seekIndicatorVisible.value = true;
          } else if (tapX > width * _kRightZoneFraction) {
            // Seek forward, clamped to the end of the video
            final playerState = ref.read(videoPlayerProvider(videoId));
            final raw = playerState.position + _kSeekDuration;
            final newPosition = raw > playerState.duration ? playerState.duration : raw;
            ref.read(videoPlayerProvider(videoId).notifier).seekTo(newPosition);
            seekForward.value = true;
            seekIndicatorVisible.value = true;
          } else {
            // Center zone: toggle play/pause (existing behavior)
            togglePlay();
            return;
          }

          // Auto-dismiss the seek overlay after the configured duration
          seekOverlayTimer.value?.cancel();
          seekOverlayTimer.value = Timer(_kSeekOverlayDuration, () {
            if (context.mounted) {
              seekIndicatorVisible.value = false;
            }
          });
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: showControlsAndStartHideTimer,
          onDoubleTapDown: (details) {
            doubleTapPosition.value = details.localPosition;
          },
          onDoubleTap: handleDoubleTap,
          child: Stack(
            children: [
              AbsorbPointer(
                absorbing: !showControls,
                child: Stack(
                  children: [
                    if (showBuffering)
                      const Center(child: DelayedLoadingIndicator(fadeInDuration: Duration(milliseconds: 400)))
                    else
                      GestureDetector(
                        onTap: () => ref.read(showControlsProvider.notifier).show = false,
                        child: CenterPlayButton(
                          backgroundColor: Colors.black54,
                          iconColor: Colors.white,
                          isFinished: status == VideoPlaybackStatus.completed,
                          isPlaying:
                              status == VideoPlaybackStatus.playing || (cast.isCasting && cast.castState == CastState.playing),
                          show: assetIsVideo && showControls,
                          onPressed: togglePlay,
                        ),
                      ),
                  ],
                ),
              ),
              if (seekIndicatorVisible.value) _SeekIndicator(forward: seekForward.value),
            ],
          ),
        );
      },
    );
  }
}

/// A transient overlay that indicates the seek direction after a double-tap.
///
/// Displays a directional icon and the seek duration label. Positioned on
/// the corresponding side of the screen (left = backward, right = forward).
/// Auto-dismissed by the parent after [_kSeekOverlayDuration].
class _SeekIndicator extends StatelessWidget {
  const _SeekIndicator({required this.forward});

  /// Whether the seek direction is forward (`true`) or backward (`false`).
  final bool forward;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: forward ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40.0),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black54,
            borderRadius: BorderRadius.circular(12.0),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 12.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                forward ? Icons.forward_10 : Icons.replay_10,
                color: Colors.white,
                size: 40.0,
              ),
              const SizedBox(height: 4.0),
              Text(
                '${_kSeekDuration.inSeconds}s',
                style: const TextStyle(color: Colors.white, fontSize: 14.0),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
