import 'dart:async';

import 'package:burndrop/app/floating_bottom_dock.dart';
import 'package:burndrop/core/models/library_models.dart';
import 'package:burndrop/core/theme/theme.dart';
import 'package:burndrop/features/lyrics/domain/lyrics_models.dart';
import 'package:burndrop/features/lyrics/presentation/lyrics_editor_sheet.dart';
import 'package:burndrop/features/player/domain/playback_state.dart';
import 'package:burndrop/features/player/presentation/mini_player_bar.dart';
import 'package:burndrop/features/player/presentation/now_playing_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakePlaybackController implements PlaybackController {
  _FakePlaybackController(this._state);

  BurnPlaybackState _state;
  final _ctrl = StreamController<BurnPlaybackState>.broadcast();

  bool toggleCalled = false;
  bool nextCalled = false;
  bool prevCalled = false;
  Duration? lastSeek;
  int? lastSkippedIndex;

  @override
  BurnPlaybackState get currentState => _state;

  @override
  Stream<BurnPlaybackState> get stateStream => _ctrl.stream;

  void emit(BurnPlaybackState next) {
    _state = next;
    _ctrl.add(next);
  }

  @override
  Future<void> playAlbum(AlbumDetail detail, {int initialTrackIndex = 0}) async {}

  @override
  Future<void> playPlaylist(PlaylistDetail detail, {int initialTrackIndex = 0}) async {}

  @override
  Future<void> play() async {
    emit(_state.copyWith(status: PlaybackStatus.playing));
  }

  @override
  Future<void> pause() async {
    emit(_state.copyWith(status: PlaybackStatus.paused));
  }

  @override
  Future<void> togglePlayPause() async {
    toggleCalled = true;
    emit(
      _state.copyWith(
        status: _state.isPlaying ? PlaybackStatus.paused : PlaybackStatus.playing,
      ),
    );
  }

  @override
  Future<void> seek(Duration position) async {
    lastSeek = position;
    emit(_state.copyWith(position: position));
  }

  @override
  Future<void> skipToNext() async {
    nextCalled = true;
    if (_state.hasNext) {
      emit(_state.copyWith(currentIndex: _state.currentIndex + 1));
    }
  }

  @override
  Future<void> skipToPrevious() async {
    prevCalled = true;
    if (_state.currentIndex > 0) {
      emit(_state.copyWith(currentIndex: _state.currentIndex - 1));
    }
  }

  @override
  Future<void> skipToQueueIndex(int index) async {
    lastSkippedIndex = index;
    emit(_state.copyWith(currentIndex: index));
  }

  @override
  Future<void> stop() async {
    emit(const BurnPlaybackState());
  }

  void dispose() => _ctrl.close();
}

Album _sampleBurnedAlbum() => Album(
      id: 'alb-1',
      artistId: 'art-1',
      artistName: 'The Midnight Press',
      title: 'Late Night FM',
      releaseYear: 2019,
      sourceType: AlbumSourceType.burnedCd,
      burnedFromName: "Maya's Pixel",
      burnedAt: DateTime.utc(2026, 2, 14),
      contentFingerprint: 'f' * 64,
      totalBytes: 3175332,
      createdAt: DateTime.utc(2026, 2, 14),
      trackCount: 3,
    );

List<Track> _sampleTracks() => const [
      Track(
        id: 't-1',
        albumId: 'alb-1',
        discNumber: 1,
        trackNumber: 1,
        title: 'Dead Air',
        durationMs: 12000,
        filePath: 'alb-1/tracks/01_01_dead_air.wav',
        mimeType: 'audio/wav',
        fileSizeBytes: 1058444,
        sha256: 'a',
      ),
      Track(
        id: 't-2',
        albumId: 'alb-1',
        discNumber: 1,
        trackNumber: 2,
        title: 'Tower Lights',
        durationMs: 12000,
        filePath: 'alb-1/tracks/01_02_tower_lights.wav',
        mimeType: 'audio/wav',
        fileSizeBytes: 1058444,
        sha256: 'b',
      ),
      Track(
        id: 't-3',
        albumId: 'alb-1',
        discNumber: 1,
        trackNumber: 3,
        title: 'Sign-Off Static',
        durationMs: 12000,
        filePath: 'alb-1/tracks/01_03_sign_off_static.wav',
        mimeType: 'audio/wav',
        fileSizeBytes: 1058444,
        sha256: 'c',
      ),
    ];

void main() {
  group('Player presentation UI', () {
    testWidgets('MiniPlayerBarView hides when idle and renders active track controls',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: MiniPlayerBarView(
              state: const BurnPlaybackState(),
              onTogglePlayPause: () {},
              onSkipNext: () {},
              onTap: () {},
            ),
          ),
        ),
      );
      expect(find.byKey(const Key('mini_player_bar')), findsNothing);

      var toggled = false;
      var skippedNext = false;
      var skippedPrev = false;
      var tapped = false;

      // Track 0 at 0s -> Previous button disabled
      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: MiniPlayerBarView(
              state: BurnPlaybackState(
                status: PlaybackStatus.playing,
                album: _sampleBurnedAlbum(),
                queue: _sampleTracks(),
                currentIndex: 0,
                position: Duration.zero,
                duration: const Duration(seconds: 12),
              ),
              onTogglePlayPause: () => toggled = true,
              onSkipPrevious: () => skippedPrev = true,
              onSkipNext: () => skippedNext = true,
              onTap: () => tapped = true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      final disabledPrevBtn = tester.widget<IconButton>(
        find.byKey(const Key('mini_player_prev')),
      );
      expect(disabledPrevBtn.onPressed, isNull);

      // Track 1 (or >3s position) -> Previous button enabled
      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: MiniPlayerBarView(
              state: BurnPlaybackState(
                status: PlaybackStatus.playing,
                album: _sampleBurnedAlbum(),
                queue: _sampleTracks(),
                currentIndex: 0,
                position: const Duration(seconds: 4),
                duration: const Duration(seconds: 12),
              ),
              onTogglePlayPause: () => toggled = true,
              onSkipPrevious: () => skippedPrev = true,
              onSkipNext: () => skippedNext = true,
              onTap: () => tapped = true,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);
      expect(find.text('Dead Air'), findsOneWidget);
      expect(find.text('The Midnight Press • Late Night FM'), findsOneWidget);

      await tester.tap(find.byKey(const Key('mini_player_prev')));
      expect(skippedPrev, isTrue);

      await tester.tap(find.byKey(const Key('mini_player_play_pause')));
      expect(toggled, isTrue);

      await tester.tap(find.byKey(const Key('mini_player_next')));
      expect(skippedNext, isTrue);

      await tester.tap(find.byKey(const Key('mini_player_bar')));
      expect(tapped, isTrue);
    });

    testWidgets(
        'FloatingBottomDock renders icon-only nav and morphs mini-player into right-side album orb',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final selected = <int>[];
      var openedNowPlaying = false;
      final activeState = BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: _sampleBurnedAlbum(),
        queue: _sampleTracks(),
        currentIndex: 1,
        position: const Duration(seconds: 5),
        duration: const Duration(seconds: 12),
      );

      // Expanded state
      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: FloatingBottomDock(
                    showBottomNav: true,
                    selectedIndex: 0,
                    onDestinationSelected: selected.add,
                    playback: activeState,
                    isCollapsed: false,
                    onTogglePlayPause: () {},
                    onSkipPrevious: () {},
                    onSkipNext: () {},
                    onOpenNowPlaying: () => openedNowPlaying = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Floating nav pill is icon-only (zero visible Text labels inside it)
      final navFinder = find.byKey(const Key('floating_nav_bar'));
      expect(navFinder, findsOneWidget);
      expect(
        find.descendant(of: navFinder, matching: find.byType(Text)),
        findsNothing,
      );

      await tester.tap(find.byKey(const Key('nav_shelf_btn')));
      await tester.tap(find.byKey(const Key('shelf_playlists_btn')));
      await tester.tap(find.byKey(const Key('shelf_receive_cd_btn')));
      expect(selected, [0, 1, 2]);

      // Mini-player bar visible with prev/play/next; docked orb hidden
      expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_prev')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_play_pause')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_next')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_docked_orb')), findsNothing);

      // Collapsed/morphed state
      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: Stack(
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: FloatingBottomDock(
                    showBottomNav: true,
                    selectedIndex: 0,
                    onDestinationSelected: selected.add,
                    playback: activeState,
                    isCollapsed: true,
                    onTogglePlayPause: () {},
                    onSkipPrevious: () {},
                    onSkipNext: () {},
                    onOpenNowPlaying: () => openedNowPlaying = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final orbFinder = find.byKey(const Key('mini_player_docked_orb'));
      expect(orbFinder, findsOneWidget);
      expect(find.byKey(const Key('mini_player_bar')), findsNothing);

      final navRect = tester.getRect(navFinder);
      final orbRect = tester.getRect(orbFinder);
      expect(orbRect.left, greaterThanOrEqualTo(navRect.right));

      await tester.tap(orbFinder);
      expect(openedNowPlaying, isTrue);
    });

    testWidgets(
        'Scroll-driven morph collapses on vertical scroll down, expands on scroll up, ignores horizontal scroll',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final activeState = BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: _sampleBurnedAlbum(),
        queue: _sampleTracks(),
        currentIndex: 1,
        position: const Duration(seconds: 5),
        duration: const Duration(seconds: 12),
      );

      var isCollapsed = false;
      var deltaAccum = 0.0;

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: StatefulBuilder(
            builder: (context, setState) {
              return Scaffold(
                body: Stack(
                  children: [
                    NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        if (notification.metrics.axis != Axis.vertical) {
                          return false;
                        }
                        if (notification is ScrollEndNotification) {
                          deltaAccum = 0;
                          return false;
                        }
                        if (notification is ScrollUpdateNotification) {
                          if (notification.metrics.maxScrollExtent <= 0) {
                            return false;
                          }
                          if (notification.metrics.pixels <= 8) {
                            deltaAccum = 0;
                            if (isCollapsed) {
                              setState(() => isCollapsed = false);
                            }
                            return false;
                          }
                          final delta = notification.scrollDelta ?? 0;
                          if (delta == 0) return false;
                          if ((deltaAccum > 0 && delta < 0) ||
                              (deltaAccum < 0 && delta > 0)) {
                            deltaAccum = 0;
                          }
                          deltaAccum += delta;
                          if (deltaAccum >= 24 && !isCollapsed) {
                            deltaAccum = 0;
                            setState(() => isCollapsed = true);
                          } else if (deltaAccum <= -16 && isCollapsed) {
                            deltaAccum = 0;
                            setState(() => isCollapsed = false);
                          }
                        }
                        return false;
                      },
                      child: ListView.builder(
                        key: const Key('vertical_list'),
                        itemCount: 30,
                        itemExtent: 80,
                        itemBuilder: (ctx, i) {
                          if (i == 0) {
                            return SizedBox(
                              height: 80,
                              child: ListView.builder(
                                key: const Key('horizontal_carousel'),
                                scrollDirection: Axis.horizontal,
                                itemCount: 10,
                                itemBuilder: (_, j) => SizedBox(
                                  width: 100,
                                  child: Center(child: Text('H$j')),
                                ),
                              ),
                            );
                          }
                          return ListTile(title: Text('Row $i'));
                        },
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: FloatingBottomDock(
                        showBottomNav: true,
                        selectedIndex: 0,
                        onDestinationSelected: (_) {},
                        playback: activeState,
                        isCollapsed: isCollapsed,
                        onTogglePlayPause: () {},
                        onSkipPrevious: () {},
                        onSkipNext: () {},
                        onOpenNowPlaying: () {},
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // Horizontal scroll must NOT collapse mini-player
      await tester.drag(
        find.byKey(const Key('horizontal_carousel')),
        const Offset(-200, 0),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_docked_orb')), findsNothing);

      // Vertical scroll down -> collapses into orb
      await tester.drag(
        find.byKey(const Key('vertical_list')),
        const Offset(0, -240),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('mini_player_docked_orb')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_bar')), findsNothing);

      // Vertical scroll up -> re-expands full mini-player bar
      await tester.drag(
        find.byKey(const Key('vertical_list')),
        const Offset(0, 120),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const Key('mini_player_bar')), findsOneWidget);
      expect(find.byKey(const Key('mini_player_docked_orb')), findsNothing);
    });

    testWidgets('NowPlayingView displays spinning disc, provenance, transport, and tracklist drawer',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final state = BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: _sampleBurnedAlbum(),
        queue: _sampleTracks(),
        currentIndex: 1,
        position: const Duration(seconds: 5),
        duration: const Duration(seconds: 12),
      );
      final fakeController = _FakePlaybackController(state);
      addTearDown(fakeController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: NowPlayingView(
            state: state,
            controller: fakeController,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byKey(const Key('now_playing_spinning_disc')), findsOneWidget);
      expect(find.text('Tower Lights'), findsOneWidget);
      expect(find.text('The Midnight Press'), findsOneWidget);
      expect(find.text('TRACK 2 OF 3'), findsOneWidget);
      expect(find.textContaining("Burned from Maya's Pixel"), findsOneWidget);
      expect(find.text('0:05'), findsOneWidget);
      expect(find.text('0:12'), findsOneWidget);

      // Transport buttons
      await tester.tap(find.byKey(const Key('now_playing_play_pause')));
      expect(fakeController.toggleCalled, isTrue);

      await tester.tap(find.byKey(const Key('now_playing_next')));
      expect(fakeController.nextCalled, isTrue);

      await tester.tap(find.byKey(const Key('now_playing_prev')));
      expect(fakeController.prevCalled, isTrue);

      // Burn button removed from top bar; replaced by Tracklist drawer button
      expect(find.byKey(const Key('now_playing_burn_cta')), findsNothing);
      await tester.tap(find.byKey(const Key('now_playing_tracklist_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('UP NEXT • ALBUM QUEUE'), findsOneWidget);
      expect(find.text('Sign-Off Static'), findsOneWidget);

      await tester.tap(find.text('Sign-Off Static'));
      await tester.pump();
      expect(fakeController.lastSkippedIndex, 2);
    });

    testWidgets('NowPlayingView displays synced lyrics, seeks on tap, and triggers edit/download',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tracks = _sampleTracks();
      final state = BurnPlaybackState(
        status: PlaybackStatus.playing,
        album: _sampleBurnedAlbum(),
        queue: tracks,
        currentIndex: 1,
        position: const Duration(seconds: 6),
        duration: const Duration(seconds: 20),
      );
      final fakeController = _FakePlaybackController(state);
      addTearDown(fakeController.dispose);

      final lyrics = TrackLyrics.parseLrc(
        trackId: tracks[1].id,
        albumId: 'alb-1',
        rawLrc:
            '[00:02.00] First line\n[00:05.00] Active line\n[00:12.00] Future line',
      );
      Duration? sought;
      var downloaded = false;
      var edited = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: NowPlayingView(
            state: state,
            controller: fakeController,
            lyrics: lyrics,
            onSeekToLyric: (d) => sought = d,
            onDownloadLyrics: () => downloaded = true,
            onEditLyrics: () => edited = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('now_playing_lyrics_card')), findsOneWidget);
      expect(find.text('SYNCED'), findsOneWidget);
      expect(find.text('Active line'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('now_playing_lyric_line_2')));
      await tester.tap(find.byKey(const Key('now_playing_lyric_line_2')));
      expect(sought, const Duration(seconds: 12));

      await tester.tap(find.byKey(const Key('now_playing_lyrics_download_btn')));
      expect(downloaded, isTrue);

      await tester.tap(find.byKey(const Key('now_playing_lyrics_edit_btn')));
      expect(edited, isTrue);
    });

    testWidgets('LyricsEditorSheet adjusts sync offset, pins range for splicer, and saves edits',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(412, 915));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final tracks = _sampleTracks();
      final album = _sampleBurnedAlbum();
      final initial = TrackLyrics.parseLrc(
        trackId: tracks[0].id,
        albumId: album.id,
        rawLrc: '[00:02.00] Line one\n[00:08.00] Line two\n[00:14.00] Line three',
      );
      TrackLyrics? savedLyrics;
      int? spliceStart;
      int? spliceEnd;

      BuildContext? hostCtx;
      await tester.pumpWidget(
        MaterialApp(
          theme: BurnTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                hostCtx = ctx;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      void openSheet() {
        unawaited(
          showModalBottomSheet<void>(
            context: hostCtx!,
            isScrollControlled: true,
            builder: (_) => LyricsEditorSheet(
              track: tracks[0],
              album: album,
              initialLyrics: initial,
              onSave: (l) async => savedLyrics = l,
              onEditSongFromLyrics: (start, end, _) {
                spliceStart = start;
                spliceEnd = end;
              },
            ),
          ),
        );
      }

      openSheet();
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('lyrics_offset_plus_500')));
      await tester.pump();
      expect(
        tester.widget<Text>(find.byKey(const Key('lyrics_offset_label'))).data,
        '+0.5s',
      );

      await tester.tap(find.byKey(const Key('lyrics_save_btn')));
      await tester.pumpAndSettle();
      expect(savedLyrics?.offsetMs, 500);

      // Re-open, shift +0.5s, pin In (line 0) & Out (line 2), jump to splicer
      openSheet();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lyrics_offset_plus_500')));
      await tester.pump();

      final syncListScrollable = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );

      await tester.drag(syncListScrollable, const Offset(0, -180));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lyrics_pin_in_0')));
      await tester.pump();

      await tester.scrollUntilVisible(
        find.byKey(const Key('lyrics_pin_out_2')),
        120,
        scrollable: syncListScrollable,
      );
      await tester.drag(syncListScrollable, const Offset(0, -120));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lyrics_pin_out_2')));
      await tester.pump();

      await tester.scrollUntilVisible(
        find.byKey(const Key('lyrics_open_splicer_btn')),
        -120,
        scrollable: syncListScrollable,
      );
      await tester.drag(syncListScrollable, const Offset(0, 140));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('lyrics_open_splicer_btn')));
      await tester.pumpAndSettle();
      expect(spliceStart, 2500);
      expect(spliceEnd, 14500);
    });
  });
}
