@Tags(['widget'])
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:immich_mobile/providers/asset_viewer/current_asset.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/show_controls.provider.dart';
import 'package:immich_mobile/providers/asset_viewer/video_player_provider.dart';
import 'package:immich_mobile/providers/cast.provider.dart';
import 'package:immich_mobile/services/gcast.service.dart';
import 'package:immich_mobile/widgets/asset_viewer/custom_video_player_controls.dart';
import 'package:mocktail/mocktail.dart';

import '../../fixtures/asset.stub.dart';
import '../../modules/asset_viewer/asset_viewer_mocks.dart';

// ---------------------------------------------------------------------------
// Test doubles
// ---------------------------------------------------------------------------

/// A [VideoPlayerNotifier] subclass that records every [seekTo] call and does
/// NOT attempt to interact with a native video player.
class _FakeVideoPlayerNotifier extends VideoPlayerNotifier {
  _FakeVideoPlayerNotifier(VideoPlayerState initialState) {
    state = initialState;
  }

  final List<Duration> seekPositions = [];

  @override
  void seekTo(Duration position) {
    seekPositions.add(position);
    state = state.copyWith(position: position);
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> restart() async {}
}

/// A mock [GCastService] that silently accepts all callbacks.
class _MockGCastService extends Mock implements GCastService {}

/// A [CastNotifier] that stays in the non-casting idle state and uses a
/// silent mock for the underlying cast service.
class _FakeCastNotifier extends CastNotifier {
  _FakeCastNotifier() : super(_MockGCastService());
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

const _videoId = 'test-video-id';
const _widgetWidth = 600.0;
const _widgetHeight = 400.0;

/// Pumps [CustomVideoPlayerControls] inside a constrained [SizedBox] so that
/// [LayoutBuilder] sees a known width, making zone arithmetic predictable.
Future<void> _pumpControls(
  WidgetTester tester, {
  required _FakeVideoPlayerNotifier notifier,
  MockCurrentAssetProvider? assetProvider,
}) async {
  assetProvider ??= MockCurrentAssetProvider(AssetStub.image2);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        videoPlayerProvider(_videoId).overrideWith((ref) => notifier),
        currentAssetProvider.overrideWith(() => assetProvider!),
        castProvider.overrideWith((ref) => _FakeCastNotifier()),
      ],
      child: const MaterialApp(
        home: Material(
          child: SizedBox(
            width: _widgetWidth,
            height: _widgetHeight,
            child: CustomVideoPlayerControls(videoId: _videoId),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// Returns a global [Offset] at [xFraction] × width and [yFraction] × height
/// of the [CustomVideoPlayerControls] widget's bounding rect.
Offset _offsetAt(WidgetTester tester, double xFraction, double yFraction) {
  final rect = tester.getRect(find.byType(CustomVideoPlayerControls));
  return Offset(
    rect.left + rect.width * xFraction,
    rect.top + rect.height * yFraction,
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  late _FakeVideoPlayerNotifier notifier;

  setUp(() {
    notifier = _FakeVideoPlayerNotifier(
      const VideoPlayerState(
        position: Duration(seconds: 30),
        duration: Duration(seconds: 60),
        status: VideoPlaybackStatus.playing,
      ),
    );
  });

  group('CustomVideoPlayerControls – double-tap seek', () {
    testWidgets('double-tap left zone seeks backward 10 seconds', (tester) async {
      await _pumpControls(tester, notifier: notifier);

      // 15 % from the left is well inside the left third (< 33 %).
      await tester.doubleTapAt(_offsetAt(tester, 0.15, 0.5));
      await tester.pump();

      expect(notifier.seekPositions, isNotEmpty);
      expect(notifier.seekPositions.last, const Duration(seconds: 20));
    });

    testWidgets('double-tap right zone seeks forward 10 seconds', (tester) async {
      await _pumpControls(tester, notifier: notifier);

      // 85 % from the left is well inside the right third (> 66 %).
      await tester.doubleTapAt(_offsetAt(tester, 0.85, 0.5));
      await tester.pump();

      expect(notifier.seekPositions, isNotEmpty);
      expect(notifier.seekPositions.last, const Duration(seconds: 40));
    });

    testWidgets('seek is clamped to Duration.zero when position < 10 s', (tester) async {
      notifier = _FakeVideoPlayerNotifier(
        const VideoPlayerState(
          position: Duration(seconds: 5),
          duration: Duration(seconds: 60),
          status: VideoPlaybackStatus.playing,
        ),
      );
      await _pumpControls(tester, notifier: notifier);

      await tester.doubleTapAt(_offsetAt(tester, 0.15, 0.5));
      await tester.pump();

      expect(notifier.seekPositions.last, Duration.zero);
    });

    testWidgets('seek is clamped to duration when near end of video', (tester) async {
      notifier = _FakeVideoPlayerNotifier(
        const VideoPlayerState(
          position: Duration(seconds: 55),
          duration: Duration(seconds: 60),
          status: VideoPlaybackStatus.playing,
        ),
      );
      await _pumpControls(tester, notifier: notifier);

      await tester.doubleTapAt(_offsetAt(tester, 0.85, 0.5));
      await tester.pump();

      expect(notifier.seekPositions.last, const Duration(seconds: 60));
    });

    testWidgets('forward seek overlay appears after double-tap on right zone', (tester) async {
      await _pumpControls(tester, notifier: notifier);

      // No seek icon visible before any gesture.
      expect(find.byIcon(Icons.forward_10), findsNothing);
      expect(find.byIcon(Icons.replay_10), findsNothing);

      await tester.doubleTapAt(_offsetAt(tester, 0.85, 0.5));
      await tester.pump();

      expect(find.byIcon(Icons.forward_10), findsOneWidget);
    });

    testWidgets('backward seek overlay appears after double-tap on left zone', (tester) async {
      await _pumpControls(tester, notifier: notifier);

      await tester.doubleTapAt(_offsetAt(tester, 0.15, 0.5));
      await tester.pump();

      expect(find.byIcon(Icons.replay_10), findsOneWidget);
      expect(find.byIcon(Icons.forward_10), findsNothing);
    });

    testWidgets('seek overlay disappears after 600 ms', (tester) async {
      await _pumpControls(tester, notifier: notifier);

      await tester.doubleTapAt(_offsetAt(tester, 0.85, 0.5));
      await tester.pump();
      expect(find.byIcon(Icons.forward_10), findsOneWidget);

      // Advance past the 600 ms auto-dismiss duration.
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.byIcon(Icons.forward_10), findsNothing);
    });

    testWidgets('center double-tap does not trigger a seek', (tester) async {
      await _pumpControls(tester, notifier: notifier);

      // 50 % is the center zone (between 33 % and 66 %).
      await tester.doubleTapAt(_offsetAt(tester, 0.5, 0.5));
      await tester.pump();

      expect(notifier.seekPositions, isEmpty);
      expect(find.byIcon(Icons.forward_10), findsNothing);
      expect(find.byIcon(Icons.replay_10), findsNothing);
    });

    testWidgets('single tap does not trigger a seek', (tester) async {
      await _pumpControls(tester, notifier: notifier);

      await tester.tapAt(_offsetAt(tester, 0.15, 0.5));
      // Advance past the double-tap disambiguation timeout.
      await tester.pump(const Duration(milliseconds: 500));

      expect(notifier.seekPositions, isEmpty);
    });

    testWidgets('single tap shows controls (existing behaviour preserved)', (tester) async {
      late WidgetRef capturedRef;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            videoPlayerProvider(_videoId).overrideWith((ref) => notifier),
            currentAssetProvider.overrideWith(() => MockCurrentAssetProvider(AssetStub.image2)),
            castProvider.overrideWith((ref) => _FakeCastNotifier()),
          ],
          child: MaterialApp(
            home: Material(
              child: SizedBox(
                width: _widgetWidth,
                height: _widgetHeight,
                child: Consumer(
                  builder: (context, ref, _) {
                    capturedRef = ref;
                    return const CustomVideoPlayerControls(videoId: _videoId);
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Hide controls first.
      capturedRef.read(showControlsProvider.notifier).show = false;
      await tester.pump();
      expect(capturedRef.read(showControlsProvider), isFalse);

      // Single tap at an arbitrary position should restore controls.
      await tester.tapAt(_offsetAt(tester, 0.5, 0.5));
      // Advance past the double-tap disambiguation window.
      await tester.pump(const Duration(milliseconds: 500));

      expect(capturedRef.read(showControlsProvider), isTrue);
    });
  });
}
