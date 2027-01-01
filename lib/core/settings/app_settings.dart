const List<String> defaultHomeCategories = [
  'recommended_for_you',
  'trending_movies',
  'trending_series',
  'studio_marvel',
  'studio_disney',
  'studio_dc',
  'studio_dreamworks',
  'studio_paramount',
  'studio_netflix',
  'studio_hbo',
  'studio_prime',
  'studio_pixar',
  'studio_warnerbros',
  'studio_universal',
  'studio_ghibli',
  'animation_movies',
  'anime_series',
  'anime_movies',
  'top_rated_anime',
  'horror_movies',
  'drama_movies',
  'thriller_movies',
  'classic_movies',
  'western_movies',
  'movies_1950s',
  'movies_1960s',
  'movies_1970s',
  'movies_1980s',
];

class AppSettings {
  static const int schemaVersion = 14;

  final String appLanguage;
  final String subtitleLanguage;
  final String tmdbAccessToken;
  final String wyzieApiKey;
  final String backendUrl;
  final bool autoSelectSource;
  final String preferredSourceId;
  final String preferredMirror; // 'auto', 'vidx', 'cargo', 'cabin', 'glow', 'boxr', 'gale', 'tile', 'pixel', 'hatch', 'veil', 'crate', 'cube', 'aero', etc.
  final String videoPlayer; // 'native', 'media_kit', 'webview'
  final bool autoSelectSubtitle;
  final double defaultSubtitleOffset; // Subtitle delay in seconds (e.g. 0.0, 0.5, -1.0)
  final String themeMode; // 'dark', 'light', 'amoled'
  final String librarySort;
  final bool watchHistoryEnabled;
  final bool newEpisodeNotificationsEnabled;
  final int completionPercentage;
  final List<String> homeCategories;
  final bool hasSeenTutorial;
  /// '' = in-app player, 'ask' = ask every time, otherwise an Android package.
  final String externalPlayer;
  final int completedPlays;
  final bool reviewPromptShown;

  /// Preferred video quality: 'auto', '2160', '1080', '720' or '480'. Used to
  /// rank sources and as the default download quality.
  final String preferredQuality;

  /// Line subtitles up with the speech in the video.
  final bool autoSyncSubtitles;

  /// Preferred height in pixels, or null for automatic.
  int? get preferredHeight => int.tryParse(preferredQuality);

  const AppSettings({
    required this.appLanguage,
    required this.subtitleLanguage,
    required this.tmdbAccessToken,
    required this.wyzieApiKey,
    required this.backendUrl,
    required this.autoSelectSource,
    required this.preferredSourceId,
    this.preferredMirror = 'auto',
    required this.videoPlayer,
    required this.autoSelectSubtitle,
    this.defaultSubtitleOffset = 0.0,
    this.themeMode = 'dark',
    required this.librarySort,
    required this.watchHistoryEnabled,
    required this.newEpisodeNotificationsEnabled,
    required this.completionPercentage,
    required this.homeCategories,
    this.hasSeenTutorial = false,
    this.externalPlayer = '',
    this.completedPlays = 0,
    this.reviewPromptShown = false,
    this.preferredQuality = 'auto',
    this.autoSyncSubtitles = true,
  });

  static const AppSettings defaults = AppSettings(
    appLanguage: 'en',
    subtitleLanguage: 'en',
    tmdbAccessToken: '',
    wyzieApiKey: '',
    backendUrl: 'http://127.0.0.1:8000',
    autoSelectSource: true,
    preferredSourceId: '',
    preferredMirror: 'auto',
    videoPlayer: 'native',
    autoSelectSubtitle: true,
    defaultSubtitleOffset: 0.0,
    themeMode: 'dark',
    librarySort: 'recent',
    watchHistoryEnabled: true,
    newEpisodeNotificationsEnabled: true,
    completionPercentage: 90,
    homeCategories: defaultHomeCategories,
    hasSeenTutorial: false,
  );

  AppSettings copyWith({
    String? appLanguage,
    String? subtitleLanguage,
    String? tmdbAccessToken,
    String? wyzieApiKey,
    String? backendUrl,
    bool? autoSelectSource,
    String? preferredSourceId,
    String? preferredMirror,
    String? videoPlayer,
    bool? autoSelectSubtitle,
    double? defaultSubtitleOffset,
    String? themeMode,
    String? librarySort,
    bool? watchHistoryEnabled,
    bool? newEpisodeNotificationsEnabled,
    int? completionPercentage,
    List<String>? homeCategories,
    bool? hasSeenTutorial,
    String? externalPlayer,
    int? completedPlays,
    bool? reviewPromptShown,
    String? preferredQuality,
    bool? autoSyncSubtitles,
  }) {
    return AppSettings(
      appLanguage: appLanguage ?? this.appLanguage,
      subtitleLanguage: subtitleLanguage ?? this.subtitleLanguage,
      tmdbAccessToken: tmdbAccessToken ?? this.tmdbAccessToken,
      wyzieApiKey: wyzieApiKey ?? this.wyzieApiKey,
      backendUrl: backendUrl ?? this.backendUrl,
      autoSelectSource: autoSelectSource ?? this.autoSelectSource,
      preferredSourceId: preferredSourceId ?? this.preferredSourceId,
      preferredMirror: preferredMirror ?? this.preferredMirror,
      videoPlayer: videoPlayer ?? this.videoPlayer,
      autoSelectSubtitle: autoSelectSubtitle ?? this.autoSelectSubtitle,
      defaultSubtitleOffset:
          defaultSubtitleOffset ?? this.defaultSubtitleOffset,
      themeMode: themeMode ?? this.themeMode,
      librarySort: librarySort ?? this.librarySort,
      watchHistoryEnabled: watchHistoryEnabled ?? this.watchHistoryEnabled,
      newEpisodeNotificationsEnabled:
          newEpisodeNotificationsEnabled ?? this.newEpisodeNotificationsEnabled,
      completionPercentage: completionPercentage ?? this.completionPercentage,
      homeCategories: homeCategories ?? this.homeCategories,
      hasSeenTutorial: hasSeenTutorial ?? this.hasSeenTutorial,
      externalPlayer: externalPlayer ?? this.externalPlayer,
      completedPlays: completedPlays ?? this.completedPlays,
      reviewPromptShown: reviewPromptShown ?? this.reviewPromptShown,
      preferredQuality: preferredQuality ?? this.preferredQuality,
      autoSyncSubtitles: autoSyncSubtitles ?? this.autoSyncSubtitles,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'schemaVersion': schemaVersion,
      'appLanguage': appLanguage,
      'subtitleLanguage': subtitleLanguage,
      'tmdbAccessToken': tmdbAccessToken,
      'wyzieApiKey': wyzieApiKey,
      'backendUrl': backendUrl,
      'autoSelectSource': autoSelectSource,
      'preferredSourceId': preferredSourceId,
      'preferredMirror': preferredMirror,
      'videoPlayer': videoPlayer,
      'autoSelectSubtitle': autoSelectSubtitle,
      'defaultSubtitleOffset': defaultSubtitleOffset,
      'themeMode': themeMode,
      'librarySort': librarySort,
      'watchHistoryEnabled': watchHistoryEnabled,
      'newEpisodeNotificationsEnabled': newEpisodeNotificationsEnabled,
      'completionPercentage': completionPercentage,
      'homeCategories': homeCategories,
      'hasSeenTutorial': hasSeenTutorial,
      'externalPlayer': externalPlayer,
      'completedPlays': completedPlays,
      'reviewPromptShown': reviewPromptShown,
      'preferredQuality': preferredQuality,
      'autoSyncSubtitles': autoSyncSubtitles,
    };
  }

  factory AppSettings.fromMap(Map<dynamic, dynamic> map) {
    final storedSchema =
        map['schemaVersion'] is int ? map['schemaVersion'] as int : 0;
    // v14: one subtitle renderer with "+ = later" offsets. Old offsets had
    // mixed signs per engine, so they are reset, and auto subtitles turn on.
    final migrateTo14 = storedSchema < 14;
    return AppSettings(
      appLanguage: (map['appLanguage'] ?? 'en').toString(),
      subtitleLanguage: (map['subtitleLanguage'] ?? 'en').toString(),
      tmdbAccessToken: (map['tmdbAccessToken'] ?? '').toString(),
      wyzieApiKey: (map['wyzieApiKey'] ?? '').toString(),
      backendUrl: (map['backendUrl'] ?? 'http://127.0.0.1:8000').toString(),
      autoSelectSource: (map['autoSelectSource'] ?? true) == true,
      preferredSourceId: (map['preferredSourceId'] ?? '').toString(),
      preferredMirror: (map['preferredMirror'] ?? 'auto').toString(),
      videoPlayer: (map['videoPlayer'] ?? 'native').toString(),
      autoSelectSubtitle:
          migrateTo14 || (map['autoSelectSubtitle'] ?? true) == true,
      defaultSubtitleOffset: !migrateTo14 && (map['defaultSubtitleOffset'] is num)
          ? (map['defaultSubtitleOffset'] as num).toDouble()
          : 0.0,
      themeMode: (map['themeMode'] ?? 'dark').toString(),
      librarySort: (map['librarySort'] ?? 'recent').toString(),
      watchHistoryEnabled: (map['watchHistoryEnabled'] ?? true) == true,
      newEpisodeNotificationsEnabled:
          (map['newEpisodeNotificationsEnabled'] ?? true) == true,
      completionPercentage: map['completionPercentage'] is int
          ? map['completionPercentage'] as int
          : 90,
      homeCategories: (map['homeCategories'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          defaultHomeCategories,
      hasSeenTutorial: (map['hasSeenTutorial'] ?? false) == true,
      externalPlayer: (map['externalPlayer'] ?? '').toString(),
      completedPlays:
          map['completedPlays'] is int ? map['completedPlays'] as int : 0,
      reviewPromptShown: (map['reviewPromptShown'] ?? false) == true,
      preferredQuality: (map['preferredQuality'] ?? 'auto').toString(),
      autoSyncSubtitles: (map['autoSyncSubtitles'] ?? true) == true,
    );
  }
}

/// Choices for the preferred quality setting.
const List<String> supportedQualities = ['auto', '2160', '1080', '720', '480'];

const Map<String, String> supportedVidBoxMirrors = {
  'auto': 'Otomatik (En Hızlı)',
  'vidx': 'Vidx (1080p CineSrc)',
  'cargo': 'Cargo (1080p VidUp)',
  'cabin': 'Cabin (HD VidNest)',
  'boxr': 'Boxr (1080p Peachify)',
  'tile': 'Tile (1080p PrimeSrc)',
  'cube': 'Cube (HD Videasy)',
  'gale': 'Gale / Maze (ZxcStream)',
  'glow': 'Glow / Theta (CinemaOS)',
  'hatch': 'Hatch (1080p VidKing)',
  'veil': 'Veil / Ember (Xpass)',
  'pixel': 'Pixel (AirFlix)',
  'halo': 'Halo / Photon (VidFast)',
  'crate': 'Crate (1080p VidCore)',
  'aero': 'Aero / Atlas (VidRock)',
  'comet': 'Comet / Kite (MoviesApi)',
  'pulse': 'Pulse / Drift (VSEmbed)',
  'tide': 'Tide / Flux (VAPlayer)',
  'umbra': 'Umbra / Opal (VidZen)',
};

const Map<String, String> supportedThemeModes = {
  'system': 'System',
  'dark': 'Dark',
  'amoled': 'AMOLED black',
  'light': 'Light',
};

const Map<String, String> supportedVideoPlayers = {
  'native': 'Native Player (ExoPlayer)',
  'media_kit': 'Media Kit (MPV)',
  'vlc': 'VLC Media Player',
  'webview': 'WebView (Embed)',
};

const Map<String, String> supportedAppLanguages = {
  'tr': 'Türkçe',
  'en': 'English',
  'ar': 'العربية',
  'fa': 'فارسی',
};

const Map<String, String> supportedSubtitleLanguages = {
  'tr': 'Türkçe',
  'en': 'English',
  'es': 'Español',
  'de': 'Deutsch',
  'fr': 'Français',
  'it': 'Italiano',
  'pt': 'Português',
  'ru': 'Русский',
  'ar': 'العربية',
};

const Map<String, String> supportedLibrarySortOptions = {
  'recent': 'Recently Watched',
  'added': 'Recently Added',
  'title': 'Title',
  'rating': 'Rating',
  'type': 'Type',
};
