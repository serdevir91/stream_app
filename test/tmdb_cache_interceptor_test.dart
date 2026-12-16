import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:stream_app/core/network/tmdb_cache_interceptor.dart';

/// Answers every request with [body] and counts the calls. When [fail] is
/// set it throws a connection error instead.
class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.body);

  String body;
  bool fail = false;
  int calls = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    if (fail) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'offline',
      );
    }
    return ResponseBody.fromString(body, 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

Dio _dio(_FakeAdapter adapter, TmdbCacheInterceptor cache) =>
    Dio()
      ..httpClientAdapter = adapter
      ..interceptors.add(cache);

Future<void> _waitForDisk(String key) async {
  final box = Hive.lazyBox<String>(TmdbCacheInterceptor.boxName);
  for (var i = 0; i < 100 && !box.containsKey(key); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  late Directory dir;
  const url = 'https://api.themoviedb.org/3/trending/all/week';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('tmdb_cache_test');
    Hive.init(dir.path);
    await TmdbCacheInterceptor.init();
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  test('second call is served from memory', () async {
    final adapter = _FakeAdapter('{"results":[{"id":1}]}');
    final dio = _dio(adapter, TmdbCacheInterceptor());

    final first = await dio.get<dynamic>(url);
    final second = await dio.get<dynamic>(url);

    expect(adapter.calls, 1);
    expect(second.data, first.data);
    expect(second.extra['fromCache'], true);
  });

  test('large body survives a restart through the disk cache', () async {
    final big = jsonEncode({
      'results': [
        for (var i = 0; i < 3000; i++) {'id': i, 'title': 'Title number $i'},
      ],
    });
    expect(big.length, greaterThan(48 * 1024));
    final adapter = _FakeAdapter(big);

    await _dio(adapter, TmdbCacheInterceptor()).get<dynamic>(url);
    await _waitForDisk(url);

    // A fresh interceptor has an empty memory cache, so this hits Hive and
    // decodes the large body off the UI isolate.
    final again = await _dio(adapter, TmdbCacheInterceptor()).get<dynamic>(url);
    expect(adapter.calls, 1);
    expect((again.data['results'] as List).length, 3000);
  });

  test('stale entry is used when offline, not when online', () async {
    final adapter = _FakeAdapter('{"page":1}');
    await _dio(adapter, TmdbCacheInterceptor()).get<dynamic>(url);
    await _waitForDisk(url);

    final staleCache = TmdbCacheInterceptor(ttl: Duration.zero);
    adapter.body = '{"page":2}';
    final online = await _dio(adapter, staleCache).get<dynamic>(url);
    expect(online.data['page'], 2);

    adapter.fail = true;
    final offline = await _dio(adapter, TmdbCacheInterceptor(ttl: Duration.zero))
        .get<dynamic>(url);
    expect(offline.data['page'], isNotNull);
    expect(offline.extra['fromCache'], true);
  });

  test('non-TMDB hosts are not cached', () async {
    final adapter = _FakeAdapter('{"a":1}');
    final dio = _dio(adapter, TmdbCacheInterceptor());
    await dio.get<dynamic>('https://example.com/x');
    await dio.get<dynamic>('https://example.com/x');
    expect(adapter.calls, 2);
  });

  test('box over the cap is cleared on startup', () async {
    final box = Hive.lazyBox<String>(TmdbCacheInterceptor.boxName);
    for (var i = 0; i < 601; i++) {
      await box.put('k$i', '0\n{}');
    }
    await box.close();

    await TmdbCacheInterceptor.init();
    expect(Hive.lazyBox<String>(TmdbCacheInterceptor.boxName).length, 0);
  });
}
