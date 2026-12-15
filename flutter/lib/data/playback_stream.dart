import 'dart:async';
import 'dart:io';

import 'package:uuid/uuid.dart';

import 'network_client.dart';

/// Native players do not expose byte counts. Relay just this playback URL
/// over loopback, keeping credentials and the independent cache job out of
/// the player. A seek starts another range request on the same stream.
class PlaybackStream {
  PlaybackStream._(
    this._server,
    Uri source,
    Map<String, String> headers,
    Uri? proxy,
    bool ignoreCertificate,
  ) : _source = source,
      _headers = headers,
      _storage = networkClient(source, proxy: proxy)
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 8),
      _client =
          networkClient(
              source,
              proxy: proxy,
              ignoreCertificate: ignoreCertificate,
            )
            ..autoUncompress = false
            ..connectionTimeout = const Duration(seconds: 8);

  final HttpServer _server;
  final Uri _source;
  final Map<String, String> _headers;
  final HttpClient _client, _storage;
  late final uri = Uri.http(
    '127.0.0.1:${_server.port}',
    '/${const Uuid().v4()}',
  );
  int _received = 0;
  int get received => _received;
  bool _closed = false;

  static Future<PlaybackStream> open(
    Uri source,
    Map<String, String> headers, {
    Uri? proxy,
    bool ignoreCertificate = false,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stream = PlaybackStream._(
      server,
      source,
      headers,
      proxy,
      ignoreCertificate,
    );
    server.listen(stream._serve, onError: (Object _) => stream.close());
    return stream;
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      if (_closed ||
          request.uri.path != uri.path ||
          (request.method != 'GET' && request.method != 'HEAD')) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final range = request.headers.value(HttpHeaders.rangeHeader);
      const timeout = Duration(seconds: 30);
      var url = _source;
      late HttpClientResponse data;
      for (var hop = 0; ; hop++) {
        final upstream = await (hop == 0 ? _client : _storage).openUrl(
          request.method,
          url,
        );
        upstream.followRedirects = false;
        if (hop == 0) _headers.forEach(upstream.headers.set);
        upstream.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (range != null) upstream.headers.set(HttpHeaders.rangeHeader, range);
        data = await upstream.close().timeout(
          timeout,
          onTimeout: () {
            upstream.abort();
            throw TimeoutException('视频连接超时');
          },
        );
        if (data.statusCode != 302) break;
        await data.drain<void>();
        if (hop >= 3) throw const HttpException('视频重定向次数过多');
        url = storageUri(data.headers.value('location'));
      }
      response.statusCode = data.statusCode;
      for (final field in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.contentRangeHeader,
      ]) {
        final value = data.headers.value(field);
        if (value != null) response.headers.set(field, value);
      }
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      await response.addStream(
        data.timeout(timeout).map((chunk) {
          _received += chunk.length;
          return chunk;
        }),
      );
    } on StateError {
      // Closing the viewer can close the client before openUrl completes.
      if (!_closed) rethrow;
    } on Exception {
      // The player can discard a request mid-transfer during a seek.
      try {
        response.statusCode = HttpStatus.badGateway;
      } on StateError {
        // Response headers already sent.
      }
    } finally {
      try {
        await response.close();
      } on StateError {
        if (!_closed) rethrow;
      } on Exception {
        // Player disconnected.
      }
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    _storage.close(force: true);
    unawaited(_server.close(force: true));
  }
}
