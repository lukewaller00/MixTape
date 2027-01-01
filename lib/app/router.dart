import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/models/models.dart';
import '../core/storage/library_storage.dart';
import '../core/theme/theme.dart';
import '../features/burn/presentation/burn_screens.dart';
import '../features/burn/presentation/transfer_hub_screen.dart';
import '../features/burn/presentation/widgets/duplicate_album_dialog.dart';
import '../features/import/audio_import_service.dart';
import '../features/library/album_detail_view.dart';
import '../features/library/cd_shelf_view.dart';
import '../features/library/widgets/library_sheets.dart';
import '../features/lyrics/presentation/lyrics_editor_sheet.dart';
import '../features/player/domain/playback_state.dart';
import '../features/player/presentation/mini_player_bar.dart';
import '../features/player/presentation/now_playing_screen.dart';
import '../features/playlists/presentation/playlist_detail_view.dart';
import '../features/playlists/presentation/playlist_track_picker_sheet.dart';
import '../features/playlists/presentation/playlists_view.dart';
import '../features/studio/presentation/album_editor_sheet.dart';
import '../features/studio/presentation/audio_splicer_screen.dart';
import '../features/studio/presentation/custom_album_creator_screen.dart';
import '../features/studio/presentation/track_editor_sheet.dart';
import 'floating_bottom_dock.dart';
import 'providers.dart';

/// Canonical `go_router` route paths for BurnDrop.
abstract final class BurnRoutes {
  static const String shelf = '/';
  static const String albumDetailPattern = '/album/:albumId';
  static const String burnPattern = '/burn/:albumId';
  static const String receive = '/receive';
  static const String nowPlaying = '/player';
  static const String playlists = '/playlists';
  static const String playlistDetailPattern = '/playlist/:playlistId';
  static const String customAlbumCreator = '/studio/custom-album';
  static const String audioSplicer = '/studio/splicer';

  static String albumDetail(String albumId) => '/album/$albumId';
  static String playlistDetail(String playlistId) => '/playlist/$playlistId';
  static String burn(String albumId, {String? resumeSessionId}) =>
      resumeSessionId != null && resumeSessionId.isNotEmpty
          ? '/burn/$albumId?resume=${Uri.encodeQueryComponent(resumeSessionId)}'
          : '/burn/$albumId';
  static String receiveWithResume(String resumeSessionId) =>
      '/receive?resume=${Uri.encodeQueryComponent(resumeSessionId)}';
}

/// Optional screen builder hooks so widget tests can override Burn / Receive
/// screens cleanly if needed while production routes wire straight to
/// [BurnSendScreen] and [BurnReceiveScreen].
typedef BurnRouteBuilder = Widget Function(
  BuildContext context,
  String albumId, {
  String? resumeSessionId,
});
typedef ReceiveRouteBuilder = Widget Function(
  BuildContext context, {
  String? resumeSessionId,
});

final burnScreenBuilderProvider = Provider<BurnRouteBuilder>((ref) {
  return (context, albumId, {resumeSessionId}) => BurnSendScreen(
        albumId: albumId,
        resumeSessionId: resumeSessionId,
      );
});

final receiveScreenBuilderProvider = Provider<ReceiveRouteBuilder>((ref) {
  return (context, {resumeSessionId}) => TransferHubScreen(
        resumeSessionId: resumeSessionId,
      );
});

final routerProvider = Provider<GoRouter>((ref) {
  final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');
  final shellNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'shell');

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: BurnRoutes.shelf,
    routes: [
      ShellRoute(
        navigatorKey: shellNavigatorKey,
        builder: (context, state, child) => _LibraryShell(child: child),
        routes: [
          GoRoute(
            path: BurnRoutes.shelf,
            pageBuilder: (context, state) => buildTabFadeTransitionPage(
              key: state.pageKey,
              child: const _ShelfRouteScreen(),
            ),
          ),
          GoRoute(
            path: BurnRoutes.albumDetailPattern,
            pageBuilder: (context, state) {
              final albumId = state.pathParameters['albumId'] ?? '';
              final previewAlbum = state.extra is Album ? state.extra as Album : null;
              return buildAlbumDetailTransitionPage(
                key: state.pageKey,
                child: _AlbumDetailRouteScreen(
                  albumId: albumId,
                  previewAlbum: previewAlbum,
                ),
              );
            },
          ),
          GoRoute(
            path: BurnRoutes.playlists,
            pageBuilder: (context, state) => buildTabFadeTransitionPage(
              key: state.pageKey,
              child: const PlaylistsView(),
            ),
          ),
          GoRoute(
            path: BurnRoutes.playlistDetailPattern,
            pageBuilder: (context, state) {
              final playlistId = state.pathParameters['playlistId'] ?? '';
              return buildModalFadeScaleTransitionPage(
                key: state.pageKey,
                child: PlaylistDetailView(playlistId: playlistId),
              );
            },
          ),
          GoRoute(
            path: BurnRoutes.receive,
            pageBuilder: (context, state) {
              final resumeId = state.uri.queryParameters['resume'];
              return buildTabFadeTransitionPage(
                key: state.pageKey,
                child: Consumer(
                  builder: (context, ref, _) =>
                      ref.watch(receiveScreenBuilderProvider)(
                    context,
                    resumeSessionId: resumeId,
                  ),
                ),
              );
            },
          ),
        ],
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: BurnRoutes.customAlbumCreator,
        pageBuilder: (context, state) {
          final paths = state.extra is List<String>
              ? state.extra as List<String>
              : const <String>[];
          return buildModalFadeScaleTransitionPage(
            key: state.pageKey,
            child: CustomAlbumCreatorScreen(initialExternalPaths: paths),
          );
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: BurnRoutes.audioSplicer,
        pageBuilder: (context, state) {
          final args = state.extra is AudioSplicerRouteArgs
              ? state.extra as AudioSplicerRouteArgs
              : const AudioSplicerRouteArgs();
          return buildModalFadeScaleTransitionPage(
            key: state.pageKey,
            child: AudioSplicerScreen(
              initialFilePath: args.initialFilePath,
              returnClipsToCaller: args.returnClipsToCaller,
              initialStartMs: args.initialStartMs,
              initialEndMs: args.initialEndMs,
              initialSplitPointsMs: args.initialSplitPointsMs,
              initialTitle: args.initialTitle,
            ),
          );
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: BurnRoutes.burnPattern,
        pageBuilder: (context, state) {
          final albumId = state.pathParameters['albumId'] ?? '';
          final resumeId = state.uri.queryParameters['resume'];
          return buildModalFadeScaleTransitionPage(
            key: state.pageKey,
            child: Consumer(
              builder: (context, ref, _) => ref.watch(burnScreenBuilderProvider)(
                context,
                albumId,
                resumeSessionId: resumeId,
              ),
            ),
          );
        },
      ),
      GoRoute(
        parentNavigatorKey: rootNavigatorKey,
        path: BurnRoutes.nowPlaying,
        pageBuilder: (context, state) => buildNowPlayingTransitionPage(
          key: state.pageKey,
          child: const _NowPlayingRouteScreen(),
        ),
      ),
    ],
  );
});

File? _resolveCoverSafe(LibraryStorage storage, String? coverPath) {
  if (coverPath == null || coverPath.isEmpty) return null;
  try {
    return storage.resolveLibraryFile(coverPath);
  } catch (_) {
    return null;
  }
}

/// Persistent shell hosting the docked `MiniPlayerBarView` across Shelf,
/// Album Detail, and Playlist routes (`docs/ARCHITECTURE.md` §3) plus OS
/// Share Sheet intake for external audio files.
class _LibraryShell extends ConsumerStatefulWidget {
  const _LibraryShell({required this.child});

  final Widget child;

  @override
  ConsumerState<_LibraryShell> createState() => _LibraryShellState();
}

class _LibraryShellState extends ConsumerState<_LibraryShell> {
  StreamSubscription<List<String>>? _sharedFilesSub;
  bool _isMiniPlayerCollapsed = false;
  double _scrollDeltaAccum = 0;
  String? _lastLocation;
  bool _hadTrack = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_initShareIntake());
    });
  }

  Future<void> _initShareIntake() async {
    try {
      final client = ref.read(burnTransportClientProvider);
      _sharedFilesSub = client.sharedFilesReceived.listen((paths) {
        if (paths.isNotEmpty && mounted) {
          _showSharedAudioIntake(paths);
        }
      });
      final pending = await client.consumePendingSharedFiles();
      if (pending.isNotEmpty && mounted) {
        _showSharedAudioIntake(pending);
      }
    } catch (_) {
      // Headless tests or desktop environments may not register platform channels.
    }
  }

  void _showSharedAudioIntake(List<String> paths) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        builder: (sheetCtx) => Padding(
          padding: EdgeInsets.fromLTRB(
            BurnSpace.s250,
            BurnSpace.s100,
            BurnSpace.s250,
            BurnLayout.modalBottomPadding(sheetCtx),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('RECEIVED SHARED AUDIO', style: BurnTextStyles.rackLabel),
              const SizedBox(height: BurnSpace.s075),
              Text(
                '${paths.length} ${paths.length == 1 ? 'track' : 'tracks'} ready for Studio',
                style: Theme.of(sheetCtx).textTheme.titleLarge,
              ),
              const SizedBox(height: BurnSpace.s200),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(
                      context.push(BurnRoutes.customAlbumCreator, extra: paths),
                    );
                  },
                  icon: const Icon(Icons.album_rounded),
                  label: const Text('Add to New Custom Album'),
                ),
              ),
              const SizedBox(height: BurnSpace.s150),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () {
                    Navigator.of(sheetCtx).pop();
                    unawaited(
                      context.push(
                        BurnRoutes.audioSplicer,
                        extra: AudioSplicerRouteArgs(
                          initialFilePath: paths.first,
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.content_cut_rounded),
                  label: const Text('Open First Track in Audio Splicer'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _sharedFilesSub?.cancel();
    super.dispose();
  }

  void _onSelectDestination(int index) {
    BurnHaptics.tap();
    if (index == 0) {
      context.go(BurnRoutes.shelf);
    } else if (index == 1) {
      context.go(BurnRoutes.playlists);
    } else if (index == 2) {
      context.go(BurnRoutes.receive);
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollEndNotification) {
      _scrollDeltaAccum = 0;
      return false;
    }
    if (notification is ScrollUpdateNotification) {
      if (notification.metrics.maxScrollExtent <= 0) return false;
      if (notification.metrics.pixels <= 8) {
        _scrollDeltaAccum = 0;
        if (_isMiniPlayerCollapsed) {
          setState(() => _isMiniPlayerCollapsed = false);
        }
        return false;
      }
      if (notification.metrics.pixels >= notification.metrics.maxScrollExtent) {
        return false;
      }
      final delta = notification.scrollDelta ?? 0;
      if (delta == 0) return false;
      if ((_scrollDeltaAccum > 0 && delta < 0) ||
          (_scrollDeltaAccum < 0 && delta > 0)) {
        _scrollDeltaAccum = 0;
      }
      _scrollDeltaAccum += delta;
      if (_scrollDeltaAccum >= 24 && !_isMiniPlayerCollapsed) {
        _scrollDeltaAccum = 0;
        setState(() => _isMiniPlayerCollapsed = true);
      } else if (_scrollDeltaAccum <= -16 && _isMiniPlayerCollapsed) {
        _scrollDeltaAccum = 0;
        setState(() => _isMiniPlayerCollapsed = false);
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final playbackAsync = ref.watch(playbackStateProvider);
    final playback = playbackAsync.valueOrNull ?? const BurnPlaybackState();
    final controller = ref.watch(playbackControllerProvider);
    final storage = ref.watch(libraryStorageProvider);

    final location = GoRouterState.of(context).uri.path;
    if (location != _lastLocation) {
      _lastLocation = location;
      _isMiniPlayerCollapsed = false;
      _scrollDeltaAccum = 0;
    }
    if (playback.hasTrack && !_hadTrack) {
      _isMiniPlayerCollapsed = false;
      _scrollDeltaAccum = 0;
    }
    _hadTrack = playback.hasTrack;

    final isPlaylists = location == BurnRoutes.playlists ||
        location.startsWith('/playlist/');
    final isReceive = location == BurnRoutes.receive;
    final isRootTab =
        location == BurnRoutes.shelf || location == BurnRoutes.playlists || isReceive;
    final selectedIndex = isReceive ? 2 : (isPlaylists ? 1 : 0);
    final windowClass = BurnBreakpoints.of(context);
    final useRail = windowClass != WindowClass.compact;
    final showBottomNav = !useRail && isRootTab;

    final coverFile = _resolveCoverSafe(storage, playback.album?.coverPath);
    final scrollAwareChild = NotificationListener<ScrollNotification>(
      onNotification: _handleScrollNotification,
      child: widget.child,
    );

    if (useRail) {
      final railStack = Stack(
        children: [
          Positioned.fill(child: scrollAwareChild),
          if (playback.hasTrack)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: BurnLayout.miniPlayerMaxWidth,
                  ),
                  child: MiniPlayerBarView(
                    state: playback,
                    coverFile: coverFile,
                    onTogglePlayPause: () =>
                        unawaited(controller.togglePlayPause()),
                    onSkipPrevious: () =>
                        unawaited(controller.skipToPrevious()),
                    onSkipNext: () => unawaited(controller.skipToNext()),
                    onTap: () => context.push(BurnRoutes.nowPlaying),
                    applyBottomSafeArea: true,
                  ),
                ),
              ),
            ),
        ],
      );

      return Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        body: Row(
          children: [
            NavigationRail(
              extended: windowClass == WindowClass.expanded,
              selectedIndex: selectedIndex,
              onDestinationSelected: _onSelectDestination,
              labelType: windowClass == WindowClass.expanded
                  ? NavigationRailLabelType.none
                  : NavigationRailLabelType.all,
              leading: Padding(
                padding: const EdgeInsets.only(
                  top: BurnSpace.s200,
                  bottom: BurnSpace.s200,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: BurnGradients.cdrBadgePill,
                      ),
                      child: const Icon(
                        Icons.album_rounded,
                        size: 16,
                        color: BurnColors.cabinetBg,
                      ),
                    ),
                    if (windowClass == WindowClass.expanded) ...[
                      const SizedBox(width: BurnSpace.s125),
                      const Text(
                        'BurnDrop',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                          color: BurnColors.textPrimary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              destinations: const [
                NavigationRailDestination(
                  icon: Icon(Icons.album_outlined),
                  selectedIcon: Icon(Icons.album_rounded),
                  label: Text('Shelf'),
                ),
                NavigationRailDestination(
                  icon: Icon(
                    Icons.queue_music_outlined,
                    key: Key('shelf_playlists_btn'),
                  ),
                  selectedIcon: Icon(Icons.queue_music_rounded),
                  label: Text('Playlists'),
                ),
                NavigationRailDestination(
                  icon: Icon(
                    Icons.wifi_tethering_rounded,
                    key: Key('shelf_receive_cd_btn'),
                  ),
                  selectedIcon: Icon(Icons.wifi_tethering_rounded),
                  label: Text('Receive'),
                ),
              ],
            ),
            const VerticalDivider(
              width: 1,
              thickness: 1,
              color: BurnColors.cabinetHairline,
            ),
            Expanded(child: railStack),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: BurnColors.cabinetBg,
      body: Stack(
        children: [
          Positioned.fill(child: scrollAwareChild),
          if (showBottomNav || playback.hasTrack)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: FloatingBottomDock(
                showBottomNav: showBottomNav,
                selectedIndex: selectedIndex,
                onDestinationSelected: _onSelectDestination,
                playback: playback,
                coverFile: coverFile,
                isCollapsed: _isMiniPlayerCollapsed,
                onTogglePlayPause: () =>
                    unawaited(controller.togglePlayPause()),
                onSkipPrevious: () => unawaited(controller.skipToPrevious()),
                onSkipNext: () => unawaited(controller.skipToNext()),
                onOpenNowPlaying: () => context.push(BurnRoutes.nowPlaying),
              ),
            ),
        ],
      ),
    );
  }
}

class _ShelfRouteScreen extends ConsumerStatefulWidget {
  const _ShelfRouteScreen();

  @override
  ConsumerState<_ShelfRouteScreen> createState() => _ShelfRouteScreenState();
}

class _ShelfRouteScreenState extends ConsumerState<_ShelfRouteScreen> {
  bool _isLoadingSamples = false;
  bool _isImporting = false;

  Future<void> _loadSampleAlbums() async {
    if (_isLoadingSamples) return;
    setState(() => _isLoadingSamples = true);
    try {
      final generator = ref.read(sampleAlbumGeneratorProvider);
      final result = await generator.loadSampleAlbums();
      if (!mounted) return;
      final message = result.addedCount > 0
          ? 'Loaded ${result.addedCount} playable sample ${result.addedCount == 1 ? 'album' : 'albums'}.'
          : 'All sample albums are already on your shelf.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not generate sample albums: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoadingSamples = false);
      }
    }
  }

  Future<void> _removeSampleAlbums() async {
    if (_isLoadingSamples) return;
    setState(() => _isLoadingSamples = true);
    try {
      final removed =
          await ref.read(sampleAlbumGeneratorProvider).removeSampleAlbums();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            removed > 0
                ? 'Removed $removed sample ${removed == 1 ? 'album' : 'albums'}.'
                : 'No sample albums to remove.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to remove sample albums: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoadingSamples = false);
      }
    }
  }

  Future<DuplicatePolicy?> _resolveImportDuplicate(
    ImportDuplicatePrompt prompt,
  ) async {
    if (!mounted) return null;
    final choice = await showDuplicateAlbumDialog(
      context,
      albumTitle: prompt.albumTitle,
      artistName: prompt.artistName,
      senderName: 'Local Import',
      trackCount: prompt.trackCount,
    );
    return switch (choice) {
      DuplicateAlbumChoice.keepBoth => DuplicatePolicy.keepBoth,
      DuplicateAlbumChoice.replace => DuplicatePolicy.replace,
      DuplicateAlbumChoice.cancel => null,
    };
  }

  Future<void> _runImport(
    Future<ImportResult> Function(AudioImportService service) action,
  ) async {
    if (_isImporting) return;
    setState(() => _isImporting = true);
    try {
      final service = ref.read(albumImportServiceProvider);
      final result = await action(service);
      if (!mounted || result.cancelled) return;
      final summary = result.hasImported
          ? 'Imported ${result.importedAlbums.length} ${result.importedAlbums.length == 1 ? 'album' : 'albums'}.'
          : (result.warnings.isNotEmpty
              ? result.warnings.first
              : 'No new albums imported.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(summary)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isImporting = false);
      }
    }
  }

  void _openImportSheet() {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetCtx) => ImportMusicSheet(
          onImportFolder: () => unawaited(
            _runImport(
              (s) => s.pickAndImportDirectory(
                onDuplicate: _resolveImportDuplicate,
              ),
            ),
          ),
          onImportAudioFiles: () => unawaited(
            _runImport(
              (s) => s.pickAndImportFiles(
                onDuplicate: _resolveImportDuplicate,
              ),
            ),
          ),
          onImportZip: () => unawaited(
            _runImport(
              (s) => s.pickAndImportZip(
                onDuplicate: _resolveImportDuplicate,
              ),
            ),
          ),
          onCreateCustomAlbum: () =>
              unawaited(context.push(BurnRoutes.customAlbumCreator)),
          onOpenAudioSplicer: () =>
              unawaited(context.push(BurnRoutes.audioSplicer)),
          onLoadSampleAlbums: () => unawaited(_loadSampleAlbums()),
        ),
      ),
    );
  }

  void _openSettingsSheet() {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetCtx) => Consumer(
          builder: (context, sheetRef, _) {
            final settings =
                sheetRef.watch(settingsProvider).valueOrNull ?? const AppSettings();
            final hasSamples =
                sheetRef.watch(hasSampleAlbumsProvider).valueOrNull ?? false;
            final settingsRepo = sheetRef.read(settingsRepositoryProvider);

            return LibrarySettingsSheet(
              settings: settings,
              hasSampleAlbums: hasSamples,
              isBusySamples: _isLoadingSamples,
              onToggleIgnoreLeadingThe: (value) =>
                  unawaited(settingsRepo.setIgnoreLeadingThe(value)),
              onSaveDeviceName: (name) =>
                  unawaited(settingsRepo.setDeviceDisplayName(name)),
              onToggleBurnSfx: (value) =>
                  unawaited(settingsRepo.setBurnSfxEnabled(value)),
              onLoadSampleAlbums: () {
                Navigator.of(sheetCtx).pop();
                unawaited(_loadSampleAlbums());
              },
              onRemoveSampleAlbums: () {
                Navigator.of(sheetCtx).pop();
                unawaited(_removeSampleAlbums());
              },
            );
          },
        ),
      ),
    );
  }

  void _openAlbumContextMenu(Album album) {
    final storage = ref.read(libraryStorageProvider);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => AlbumContextMenuSheet(
          album: album,
          coverFile: _resolveCoverSafe(storage, album.coverPath),
          onEditAlbum: () async {
            final detail =
                await ref.read(libraryRepositoryProvider).getAlbum(album.id);
            if (!mounted || detail == null) return;
            await showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => AlbumEditorSheet(
                detail: detail,
                existingCoverFile:
                    _resolveCoverSafe(storage, detail.album.coverPath),
                onSave: (update) async {
                  await ref
                      .read(libraryRepositoryProvider)
                      .updateAlbumMetadata(update);
                },
              ),
            );
          },
          onBurnAlbum: () => unawaited(context.push(BurnRoutes.burn(album.id))),
          onDownloadLyrics: () async {
            final detail =
                await ref.read(libraryRepositoryProvider).getAlbum(album.id);
            if (!mounted || detail == null) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('Downloading lyrics for "${album.title}"…'),
              ),
            );
            final result = await ref
                .read(lyricsServiceProvider)
                .downloadAlbumLyrics(detail);
            if (!mounted) return;
            final message = result.downloadedCount > 0
                ? 'Downloaded lyrics for ${result.downloadedCount} of ${result.totalCount} tracks.'
                : (result.skippedCount == result.totalCount
                    ? 'All tracks already have saved lyrics.'
                    : 'No matching lyrics found online.');
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(message)),
            );
          },
          onPlayAlbum: () async {
            final detail =
                await ref.read(libraryRepositoryProvider).getAlbum(album.id);
            if (!mounted || detail == null || detail.tracks.isEmpty) return;
            await ref.read(playbackControllerProvider).playAlbum(detail);
          },
          onDeleteAlbum: () async {
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Remove Album?'),
                content: Text(
                  'Delete "${album.title}" by ${album.artistName} and its local audio files from BurnDrop? This cannot be undone.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: BurnColors.statusError,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () => Navigator.of(ctx).pop(true),
                    child: const Text('Delete'),
                  ),
                ],
              ),
            );
            if (confirmed != true || !mounted) return;
            final playback = ref.read(playbackStateProvider).valueOrNull;
            if (playback?.album?.id == album.id) {
              await ref.read(playbackControllerProvider).stop();
            }
            await ref.read(libraryRepositoryProvider).deleteAlbum(album.id);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sectionsAsync = ref.watch(shelfSectionsProvider);
    final settings =
        ref.watch(settingsProvider).valueOrNull ?? const AppSettings();
    final playback =
        ref.watch(playbackStateProvider).valueOrNull ?? const BurnPlaybackState();
    final storage = ref.watch(libraryStorageProvider);

    return sectionsAsync.when(
      loading: () => const Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        body: Center(
          child: CircularProgressIndicator(color: BurnColors.laserAmber),
        ),
      ),
      error: (err, _) => Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Could not load library: $err',
              style: const TextStyle(color: BurnColors.statusError),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
      data: (sections) => CdShelfView(
        sections: sections,
        settings: settings,
        isLoadingSamples: _isLoadingSamples,
        isImporting: _isImporting,
        showInlineNavActions: false,
        bottomInset: BurnLayout.miniPlayerClearance(
          context,
          hasTrack: playback.hasTrack,
          includeFloatingNav: true,
        ),
        resumableBanner: const ShelfResumableBurnBanner(),
        resolveCoverFile: (coverPath) => _resolveCoverSafe(storage, coverPath),
        onOpenAlbum: (album) => unawaited(
          context.push(BurnRoutes.albumDetail(album.id), extra: album),
        ),
        onQuickBurnAlbum: (album) =>
            unawaited(context.push(BurnRoutes.burn(album.id))),
        onAlbumLongPress: _openAlbumContextMenu,
        onOpenReceive: () => context.go(BurnRoutes.receive),
        onOpenImport: _openImportSheet,
        onOpenSettings: _openSettingsSheet,
        onOpenPlaylists: () => unawaited(context.push(BurnRoutes.playlists)),
        onLoadSampleAlbums: () => unawaited(_loadSampleAlbums()),
      ),
    );
  }
}

class _AlbumDetailRouteScreen extends ConsumerStatefulWidget {
  const _AlbumDetailRouteScreen({
    required this.albumId,
    this.previewAlbum,
  });

  final String albumId;
  final Album? previewAlbum;

  @override
  ConsumerState<_AlbumDetailRouteScreen> createState() =>
      _AlbumDetailRouteScreenState();
}

class _AlbumDetailRouteScreenState
    extends ConsumerState<_AlbumDetailRouteScreen> {
  bool _isDownloadingLyrics = false;
  String? _lyricsProgressLabel;

  Future<void> _downloadAlbumLyrics(AlbumDetail detail) async {
    if (_isDownloadingLyrics) return;
    setState(() {
      _isDownloadingLyrics = true;
      _lyricsProgressLabel = '0/${detail.tracks.length}';
    });
    try {
      final result = await ref.read(lyricsServiceProvider).downloadAlbumLyrics(
        detail,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() {
            _lyricsProgressLabel = '${progress.completed}/${progress.total}';
          });
        },
      );
      if (!mounted) return;
      final message = result.downloadedCount > 0
          ? 'Downloaded lyrics for ${result.downloadedCount} of ${result.totalCount} tracks.'
          : (result.skippedCount == result.totalCount
              ? 'All tracks already have saved lyrics.'
              : 'No matching lyrics found online.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not download lyrics: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isDownloadingLyrics = false;
          _lyricsProgressLabel = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(albumDetailProvider(widget.albumId));
    final lyricsTrackIds =
        ref.watch(albumLyricsTrackIdsProvider(widget.albumId)).valueOrNull ??
            const <String>{};
    final playback =
        ref.watch(playbackStateProvider).valueOrNull ?? const BurnPlaybackState();
    final controller = ref.watch(playbackControllerProvider);
    final storage = ref.watch(libraryStorageProvider);

    return detailAsync.when(
      loading: () {
        final preview = widget.previewAlbum;
        if (preview != null) {
          return AlbumDetailView(
            detail: AlbumDetail(
              album: preview,
              artist: Artist(
                id: preview.artistId,
                name: preview.artistName,
                sortKey: '',
                createdAt: preview.createdAt,
              ),
              tracks: const [],
            ),
            coverFile: _resolveCoverSafe(storage, preview.coverPath),
            bottomInset: BurnLayout.miniPlayerClearance(
              context,
              hasTrack: playback.hasTrack,
            ),
            onBurnCopy: () =>
                unawaited(context.push(BurnRoutes.burn(preview.id))),
            onPlayTrack: (_) {},
            onDeleteAlbum: () {},
          );
        }
        return const Scaffold(
          backgroundColor: BurnColors.cabinetBg,
          body: Center(
            child: CircularProgressIndicator(color: BurnColors.laserAmber),
          ),
        );
      },
      error: (err, _) => Scaffold(
        backgroundColor: BurnColors.cabinetBg,
        appBar: AppBar(title: const Text('Album')),
        body: Center(child: Text('Error loading album: $err')),
      ),
      data: (detail) {
        if (detail == null) {
          return Scaffold(
            backgroundColor: BurnColors.cabinetBg,
            appBar: AppBar(title: const Text('Album')),
            body: const Center(child: Text('Album not found.')),
          );
        }

        final lyricsCount =
            detail.tracks.where((t) => lyricsTrackIds.contains(t.id)).length;

        return AlbumDetailView(
          detail: detail,
          coverFile: _resolveCoverSafe(storage, detail.album.coverPath),
          activeTrackId: playback.album?.id == detail.album.id
              ? playback.currentTrack?.id
              : null,
          isPlaying: playback.album?.id == detail.album.id && playback.isPlaying,
          bottomInset: BurnLayout.miniPlayerClearance(
            context,
            hasTrack: playback.hasTrack,
          ),
          lyricsDownloadedCount: lyricsCount,
          isDownloadingLyrics: _isDownloadingLyrics,
          lyricsProgressLabel: _lyricsProgressLabel,
          onDownloadAlbumLyrics: () => unawaited(_downloadAlbumLyrics(detail)),
          onBurnCopy: () => unawaited(context.push(BurnRoutes.burn(detail.album.id))),
          onPlayTrack: (index) => unawaited(
            controller.playAlbum(detail, initialTrackIndex: index),
          ),
          onEditAlbum: () {
            unawaited(
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => AlbumEditorSheet(
                  detail: detail,
                  existingCoverFile:
                      _resolveCoverSafe(storage, detail.album.coverPath),
                  onSave: (update) async {
                    await ref
                        .read(libraryRepositoryProvider)
                        .updateAlbumMetadata(update);
                  },
                ),
              ),
            );
          },
          onEditTrack: (track) {
            unawaited(
              showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => TrackEditorSheet(
                  track: track,
                  onSave: (update) async {
                    await ref
                        .read(libraryRepositoryProvider)
                        .updateTrackMetadata(update);
                  },
                ),
              ),
            );
          },
          onAddTrackToPlaylist: (track) async {
            final playlists =
                await ref.read(playlistRepositoryProvider).watchPlaylists().first;
            if (!context.mounted) return;
            await showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              builder: (_) => AddTrackToPlaylistSheet(
                track: track,
                playlists: playlists,
                onSelectPlaylist: (playlistId) async {
                  await ref
                      .read(playlistRepositoryProvider)
                      .addTracksToPlaylist(playlistId, [track.id]);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Added to playlist')),
                    );
                  }
                },
                onCreateAndAdd: (name) async {
                  final repo = ref.read(playlistRepositoryProvider);
                  final pl = await repo.createPlaylist(name: name);
                  await repo.addTracksToPlaylist(pl.id, [track.id]);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Added to "$name"')),
                    );
                  }
                },
              ),
            );
          },
          onDeleteTrack: (track) async {
            await ref.read(libraryRepositoryProvider).deleteTrack(track.id);
          },
          onReorderTracks: (orderedIds) async {
            await ref
                .read(libraryRepositoryProvider)
                .reorderAlbumTracks(detail.album.id, orderedIds);
          },
          onDeleteAlbum: () async {
            if (playback.album?.id == detail.album.id) {
              await controller.stop();
            }
            await ref.read(libraryRepositoryProvider).deleteAlbum(detail.album.id);
            if (context.mounted) {
              context.pop();
            }
          },
        );
      },
    );
  }
}

class _NowPlayingRouteScreen extends ConsumerStatefulWidget {
  const _NowPlayingRouteScreen();

  @override
  ConsumerState<_NowPlayingRouteScreen> createState() =>
      _NowPlayingRouteScreenState();
}

class _NowPlayingRouteScreenState
    extends ConsumerState<_NowPlayingRouteScreen> {
  bool _isDownloadingLyrics = false;

  Future<void> _downloadLyrics(Album album, Track track) async {
    if (_isDownloadingLyrics) return;
    setState(() => _isDownloadingLyrics = true);
    try {
      final fetched = await ref
          .read(lyricsServiceProvider)
          .downloadTrackLyrics(album: album, track: track);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fetched != null
                ? (fetched.isSynced
                    ? 'Downloaded synced lyrics.'
                    : 'Downloaded plain lyrics.')
                : 'No matching lyrics found on LRCLIB.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lyrics download failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _isDownloadingLyrics = false);
      }
    }
  }

  void _openLyricsEditor(
    Album album,
    Track track,
    BurnPlaybackState playback,
  ) {
    final lyricsKey = (albumId: album.id, trackId: track.id);
    final currentLyrics = ref.read(trackLyricsProvider(lyricsKey)).valueOrNull;
    final storage = ref.read(libraryStorageProvider);
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (_) => LyricsEditorSheet(
          track: track,
          album: album,
          initialLyrics: currentLyrics,
          currentPlaybackPosition: playback.position,
          onSave: (updated) async {
            await ref.read(lyricsServiceProvider).saveTrackLyrics(updated);
          },
          onDownload: () => ref
              .read(lyricsServiceProvider)
              .downloadTrackLyrics(album: album, track: track),
          onDelete: () => ref
              .read(lyricsServiceProvider)
              .deleteTrackLyrics(album.id, track.id),
          onEditSongFromLyrics: (startMs, endMs, splitPointsMs) {
            final absPath = storage.resolveLibraryFile(track.filePath).path;
            unawaited(
              context.push(
                BurnRoutes.audioSplicer,
                extra: AudioSplicerRouteArgs(
                  initialFilePath: absPath,
                  initialStartMs: startMs,
                  initialEndMs: endMs,
                  initialSplitPointsMs: splitPointsMs,
                  initialTitle: track.title,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final playback =
        ref.watch(playbackStateProvider).valueOrNull ?? const BurnPlaybackState();
    final controller = ref.watch(playbackControllerProvider);
    final storage = ref.watch(libraryStorageProvider);
    final album = playback.album;
    final track = playback.currentTrack;
    final lyrics = (album != null && track != null)
        ? ref
            .watch(trackLyricsProvider((albumId: album.id, trackId: track.id)))
            .valueOrNull
        : null;

    return NowPlayingView(
      state: playback,
      controller: controller,
      coverFile: _resolveCoverSafe(storage, album?.coverPath),
      lyrics: lyrics,
      isDownloadingLyrics: _isDownloadingLyrics,
      onClose: () => context.pop(),
      onBurnAlbum: (albumId) => unawaited(context.push(BurnRoutes.burn(albumId))),
      onDownloadLyrics: (album != null && track != null)
          ? () => unawaited(_downloadLyrics(album, track))
          : null,
      onEditLyrics: (album != null && track != null)
          ? () => _openLyricsEditor(album, track, playback)
          : null,
      onSeekToLyric: (pos) => unawaited(controller.seek(pos)),
    );
  }
}
