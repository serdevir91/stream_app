# Stream App — agent notes

Flutter app (Riverpod 3, Hive, Dio, media_kit). Movies/series via TMDB metadata plus
Stremio-style addons, anime extensions, downloads, subtitles. Distributed as APKs on
GitHub Releases (not on Play). Repo: `serdevir91/stream_app`.

## Layout
- `lib/core/backend/addon_service.dart` — source resolver. `resolveStream()` runs all
  addons in parallel (8 s each), streams progress, 20 min cache, shared jobs;
  `resolveFast()` returns on a trusted source or after a 3 s grace.
- `lib/core/backend/source_ranking.dart` — `SourceStats` (Hive `source_stats_box`),
  reliability and ranking.
- `lib/core/subtitles/` — subtitle engine (SRT/VTT/ASS, cp1254). The overlay is the only
  renderer; players' own subtitle tracks stay off. `subtitle_sync.dart` matches cue times
  with the loudness of the voice band (`audio_probe.dart`: a silent mpv that decodes only
  the sound). Samples for streams, whole film for local files, videos up to 30 min when
  the samples fail, and "Full check". Before changing the `reliable` limits run
  `dart run tool/sync_bench.dart <folder>` (pcm + srt of several films): no wrong film
  may be accepted. `video_name.dart` reads title/year/episode from a file name.
- `player/presentation/subtitles/` — `SubtitleSession` (search, compare, choose, retime)
  and its panel.
- `lib/features/open/` — "Open a video" (file or link). These have ids `open:…` and stay
  out of sync and Continue watching. Android files come through `MainActivity.pickVideo`
  (content URI); `file_picker` would copy the whole film to the cache.
- Brand: `python3 tool/brand.py` draws the mark and writes every icon; do not edit the
  PNGs. `core/widgets/brand.dart` has `BrandMark` and `SplashGate` (no
  "ERDEVIR LABS" line in this app, owner 2027-01-01); first-start dialogs
  wait for `SplashGate.gone(context)`. Colours: `AppColors`; font: Figtree (bundled, OFL).
- `lib/core/player/` — external player channel (`stream_app/external_player`),
  local proxy/subtitle server.
- `lib/features/downloads/` + download service — foreground service, HLS with
  resume, `.part` files, subtitles saved next to the video.
- `lib/core/theme/app_theme.dart` — light / dark / AMOLED. `theme_x.dart` has
  `context.fg/fgMuted/fgFaint/line/card/bg` and `DarkScope` (keeps poster/player
  screens dark in light mode). Use these instead of `Colors.white*` in new code.
- `lib/core/app_baseline.dart` — GitHub update check, review prompt (GitHub star),
  support link (hidden while `donationUrl` is empty). No IAP in the GitHub build.
- Text: `lib/core/i18n/app_text.dart` (`text.t('key')`, en + tr full, ar/fa partial).
  New keys go in `app_text_v2.dart` (`t()` falls back to it).
- UI kit: `lib/core/widgets/ui_kit.dart` — `PosterCard`,
  `MediaRail` (lazy rails), `posterGridDelegate` (grid tiles sized from real column
  width), `SectionHeader`, `EmptyState`, `SettingsGroup`, `Breakpoints` (rail ≥840).
  Shell `home_screen.dart`: 4 tabs Home/Search/Library/Settings, floating bar on phones,
  side rail on wide windows. Anime lives in home
  categories (owner 2026-12-16: no separate Anime tab).
- Player: `player/presentation/widgets/playback_bridge.dart` wraps ExoPlayer
  (video_player), media_kit, VLC, and `webview_playback_bridge.dart` (`assets/player/embed_bridge.js`
  + Android `WebViewCompat` multi-frame bridge) behind one API (state, seek, quality/audio/subtitle
  tracks); `player_controls.dart` draws the controls (double-tap ±10 s, hold 2x, lock, speed,
  fit, panels, plus "Use site player" fallback for web embeds). `_reconnect` in `player_screen.dart`
  retries after 1, 3, 6 and 10 s.
- Quality: `AppSettings.preferredQuality` (`auto`/2160/1080/720/480) feeds
  `SourceRanking.rank(targetHeight:)` and caps download quality.
- Fixed source: `AppSettings.preferredSourceId` (Settings > Sources > Fixed source) wins
  over the history source and plays without waiting for other add-ons, even with
  auto-pick off; falls back to the normal pick when it returns nothing.
- Watch tracking: `player_screen.dart` `_progressSample` / `_writeProgress` is the one save
  path (all engines). Saves every 15 s, on pause, on background, on mirror switch and
  before the next episode (counted watched near the end). Watched stays sticky while
  rewatching; the details checkmark is the only way to unmark.
- Watch providers with `select(...)`; a full `ref.watch(appSettingsProvider)` rebuilds on
  every settings change.

## Build and test
- `flutter analyze` and `flutter test` must be clean.
- `test/layout_test.dart` opens every screen in 5 sizes and 2 languages and fails on an
  overflow; `SHOTS=<folder>` also saves pictures.
- `test/vixsrc_extractor_test.dart` hits the live network and fails offline; ignore it.
- Smoke runs: a throwaway `lib/main_smoke.dart` calling `bootstrap()` from `main.dart`
  (never commit it); `flutter build apk --profile -t lib/main_smoke.dart`.
- Emulator on the Mac mini is arm64 (`Pixel_9_API_36`):
  `flutter build apk --debug --target-platform android-arm64`. Emulator storage is
  tight; uninstall before installing a new debug APK.
- Release: `flutter build apk --release` (universal `app-release.apk`) then
  `flutter build apk --split-per-abi --release`. Never in parallel.

## Signing (important)
- Since v1.0.29 releases are signed with `~/SigningBackup/stream_app/stream-release.jks`
  (cert SHA-256 `c8e04e6e1c22…`). Copy `~/SigningBackup/stream_app/key.properties` to
  `android/key.properties` (gitignored) before a release build.
- Without that file, release builds use the debug key and cannot update installed copies.
- Releases up to 1.0.28 used another key (`d5ac6ce5…`) whose password is lost; 1.0.28
  users had to uninstall once.

## Release
- Bump `pubspec.yaml` (`x.y.z+n` → `x.y.(z+1)+(n+1)`), tag `vX.Y.Z`, GitHub Release
  with the four APKs (+ Windows installer when built on the Windows laptop), release
  notes in `<en-US>…</en-US>`, update the README download table.
