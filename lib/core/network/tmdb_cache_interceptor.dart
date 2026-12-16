import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';

/// Caches successful TMDB GET responses in memory and in Hive. Fresh entries
/// skip the network; stale ones are served when the network fails, so home
/// rows still show offline.
///
/// The disk box is lazy: only keys load at startup, values are read on
/// demand. Large bodies are decoded and encoded off the UI isolate, and the
/// memory cache keeps decoded objects so repeat hits cost nothing.
class TmdbCacheInterceptor extends Interceptor {
  TmdbCacheInterceptor({this.ttl = const Duration(hours: 6)});

  static const String boxName = 'tmdb_cache_box';
  static const int _maxEntries = 600;
  static const int _isolateThreshold = 48 * 1024;

  final Duration ttl;
  final Map<String, ({int at, Object data})> _memory = {};

  static Future<void> init() async {
    if (Hive.isBoxOpen(boxName)) return;
    try {
      final box = await Hive.openLazyBox<String>(boxName);
      // It is a cache: when it grows past the cap, start over instead of
      // reading every entry to find the oldest.
      if (box.length > _maxEntries) await box.clear();
    } catch (_) {}
  }

  LazyBox<String>? get _box =>
      Hive.isBoxOpen(boxName) ? Hive.lazyBox<String>(boxName) : null;

  static bool _cacheable(RequestOptions o) =>
      o.method == 'GET' &&
      o.uri.host == 'api.themoviedb.org' &&
      o.extra['noCache'] != true;

  static String _key(RequestOptions o) => o.uri.toString();

  static Future<Object?> _decode(String body) => body.length > _isolateThreshold
      ? compute(_jsonDecode, body)
      : Future.value(jsonDecode(body));

  static Object? _jsonDecode(String body) => jsonDecode(body);
  static String _jsonEncode(Object data) => jsonEncode(data);

  Future<({int at, Object data})?> _lookup(String key) async {
    final mem = _memory[key];
    if (mem != null) return mem;
    final box = _box;
    if (box == null || !box.containsKey(key)) return null;
    try {
      final raw = await box.get(key);
      if (raw == null) return null;
      final nl = raw.indexOf('\n');
      if (nl < 0) return null;
      final data = await _decode(raw.substring(nl + 1));
      if (data == null) return null;
      final entry = (at: int.tryParse(raw.substring(0, nl)) ?? 0, data: data);
      _remember(key, entry);
      return entry;
    } catch (_) {
      return null;
    }
  }

  void _remember(String key, ({int at, Object data}) entry) {
    _memory[key] = entry;
    if (_memory.length > 300) _memory.remove(_memory.keys.first);
  }

  Response<dynamic> _response(RequestOptions options, Object data) =>
      Response<dynamic>(
        requestOptions: options,
        data: data,
        statusCode: 200,
        extra: {'fromCache': true},
      );

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (_cacheable(options)) {
      final entry = await _lookup(_key(options));
      final now = DateTime.now().millisecondsSinceEpoch;
      if (entry != null && now - entry.at < ttl.inMilliseconds) {
        return handler.resolve(_response(options, entry.data));
      }
    }
    handler.next(options);
  }

  @override
  void onResponse(Response<dynamic> response, ResponseInterceptorHandler handler) {
    final options = response.requestOptions;
    final data = response.data;
    if (_cacheable(options) &&
        response.statusCode == 200 &&
        response.extra['fromCache'] != true &&
        (data is Map || data is List)) {
      final at = DateTime.now().millisecondsSinceEpoch;
      final key = _key(options);
      _remember(key, (at: at, data: data as Object));
      // Disk write happens in the background; the caller does not wait.
      () async {
        try {
          final body = await compute(_jsonEncode, data);
          await _box?.put(key, '$at\n$body');
        } catch (_) {}
      }();
    }
    handler.next(response);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    final offline = err.type == DioExceptionType.connectionError ||
        err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.receiveTimeout;
    if (offline && _cacheable(options)) {
      final entry = await _lookup(_key(options));
      if (entry != null) return handler.resolve(_response(options, entry.data));
    }
    handler.next(err);
  }
}
