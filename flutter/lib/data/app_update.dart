import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

import 'network_client.dart';
import 'chat_api.dart';
import 'update_proxies.dart';
import 'windows_update.dart';

const repository = 'TimeRunis/tr-chat-client';
const releases = 'https://github.com/$repository/releases';
const _updates = MethodChannel('tr_chat/updates');
typedef Installer = ({Uri url, int size, String hash, String extension});

class VersionUnavailable implements Exception {
  const VersionUnavailable();
}

Future<String> readInstalledVersion({
  String? platform,
  String? buildName = appBuildName,
}) async {
  String? valid(String? value) {
    if (value == null) return null;
    try {
      return Version.parse(value.trim()).toString();
    } on FormatException {
      return null;
    }
  }

  if ((platform ?? Platform.operatingSystem) == 'ios') {
    try {
      final native = await _updates
          .invokeMethod<String>('installedVersion')
          .timeout(const Duration(seconds: 2), onTimeout: () => null);
      final version = valid(native);
      if (version != null) return version;
    } on MissingPluginException {
      // The engine may not have registered the iOS channel.
    } on PlatformException {
      // Fall back to Flutter's compiled version.
    }
  }
  return valid(buildName) ?? (throw const VersionUnavailable());
}

class AppUpdate {
  const AppUpdate(
    this.current,
    this.tag,
    this.notes,
    this.installer, {
    this.mirrors = const [],
  });
  final String current, tag, notes;
  final Installer? installer;
  final List<Uri> mirrors;
  Uri get page => Uri.parse('$releases/tag/$tag');

  static AppUpdate? parse(
    Map<String, dynamic> data, {
    required String platform,
    required String current,
    bool tablet = false,
    List<Uri> mirrors = const [],
  }) {
    if (data['prerelease'] == true || data['draft'] == true) return null;
    final tag = data['tag_name'] as String;
    final version = Version.parse(tag.replaceFirst(RegExp('^v'), ''));
    // pub_semver orders +build metadata, but appBuildName and the iOS
    // marketing version both omit it. Only a new release should prompt.
    final release = Version(version.major, version.minor, version.patch);
    if (version.isPreRelease || release <= Version.parse(current)) return null;
    Installer? installer;
    for (final asset in data['assets'] ?? const []) {
      final name = (asset['name'] as String).toLowerCase();
      final extension = name.split('.').last;
      if (platform == 'android') {
        if (extension != 'apk' ||
            name.contains('tablet') != tablet ||
            RegExp('debug|x86|arm64|armeabi').hasMatch(name)) {
          continue;
        }
      } else if (platform == 'windows') {
        if (name != 'tr-chat-$version-windows-x64.zip' ||
            asset['browser_download_url'] != '$releases/download/$tag/$name') {
          continue;
        }
      } else {
        continue;
      }
      final url = Uri.tryParse(asset['browser_download_url'] ?? '');
      final digest = asset['digest'];
      final size = asset['size'];
      if (url == null ||
          !url.toString().startsWith('$releases/download/$tag/') ||
          url.hasQuery ||
          url.hasFragment ||
          size is! int ||
          size <= 0 ||
          digest is! String ||
          !RegExp(r'^sha256:[a-f0-9]{64}$').hasMatch(digest)) {
        continue;
      }
      installer = (
        url: url,
        size: size,
        hash: digest.substring(7),
        extension: extension,
      );
      break;
    }
    return AppUpdate(
      current,
      tag,
      data['body'] ?? '',
      installer,
      mirrors: mirrors,
    );
  }
}

class UpdateService {
  UpdateService(
    Uri? proxy, {
    this.readVersion = readInstalledVersion,
    HttpClientAdapter? adapter,
  }) : _client =
           Dio(
               BaseOptions(
                 followRedirects: false,
                 connectTimeout: const Duration(seconds: 8),
                 receiveTimeout: const Duration(seconds: 20),
                 headers: {'User-Agent': 'TR-Chat-Client'},
               ),
             )
             ..httpClientAdapter =
                 adapter ??
                 IOHttpClientAdapter(
                   createHttpClient: () =>
                       networkClient(Uri.parse(releases), proxy: proxy),
                 );
  final Dio _client;
  final Future<String> Function() readVersion;
  String? _current;
  String? get current => _current;

  Future<AppUpdate?> check({UpdateProxies? proxies}) async {
    final installed = _current ??= await readVersion();
    // Only mirror the package. The trusted digest must come from GitHub.
    final sites = Platform.isIOS ? null : proxies?.resolve();
    _client.options.headers['User-Agent'] = 'TR-Chat-Client/$installed';
    final response = await _client.get<String>(
      'https://api.github.com/repos/$repository/releases/latest',
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (s) => [200, 403, 404, 429].contains(s),
      ),
    );
    final Map<String, dynamic> data;
    if (response.statusCode == 200) {
      data = jsonDecode(response.data!);
    } else {
      // GitHub may rate-limit the unauthenticated API. The public redirect
      // still identifies the release, but cannot attest to asset hashes.
      final redirect = await _client.head<void>(
        '$releases/latest',
        options: Options(
          validateStatus: (s) => s == 302 || s == 301 || s == 404,
        ),
      );
      final url = redirect.headers.value('location');
      if (redirect.statusCode == 404 || url == releases) return null;
      if (url == null || !url.startsWith('$releases/tag/')) {
        throw const FormatException();
      }
      data = {'tag_name': Uri.parse(url).pathSegments.last};
    }
    return AppUpdate.parse(
      data,
      current: installed,
      platform: Platform.operatingSystem,
      tablet: ChatApi.deviceType == 'tablet',
      mirrors: await sites ?? const [],
    );
  }

  static Future<bool> verified(File file, Installer asset) async =>
      await file.length() == asset.size &&
      (await sha256.bind(file.openRead()).first).toString() == asset.hash;

  Future<File> download(
    Installer asset,
    CancelToken token,
    void Function(int received, int total) progress, {
    List<Uri> mirrors = const [],
  }) async {
    final root = await Directory(
      '${(await getTemporaryDirectory()).path}/tr-updates',
    ).create(recursive: true);
    final dir = await root.createTemp('release-');
    final name = asset.extension == 'zip' ? 'update.zip' : 'setup.apk';
    final file = File('${dir.path}/$name');
    try {
      for (final prefix in mirrors) {
        try {
          return await _fetch(asset, file, token, progress, prefix: prefix);
        } on FileSystemException {
          rethrow;
        } on Exception {
          if (token.isCancelled) rethrow;
          progress(0, asset.size);
        }
      }
      return await _fetch(asset, file, token, progress);
    } catch (_) {
      if (await file.exists()) await file.delete();
      await dir.delete();
      rethrow;
    }
  }

  Future<File> _fetch(
    Installer asset,
    File file,
    CancelToken token,
    void Function(int received, int total) progress, {
    Uri? prefix,
  }) async {
    var url = prefix == null ? asset.url : Uri.parse('$prefix${asset.url}');
    for (var hop = 0; hop < 4; hop++) {
      if (token.isCancelled) throw token.cancelError!;
      final result = await _client.get<ResponseBody>(
        url.toString(),
        cancelToken: token,
        options: Options(
          responseType: ResponseType.stream,
          validateStatus: (s) => [200, 301, 302, 303, 307, 308].contains(s),
        ),
      );
      if (result.statusCode != 200) {
        await result.data!.stream.drain<void>();
        final location = result.headers.value('location');
        if (location == null) throw const FormatException();
        url = storageUri(url.resolve(location).toString());
        if (!url.host.endsWith('.githubusercontent.com') &&
            url.host != 'github.com' &&
            url.origin != prefix?.origin) {
          throw const FormatException();
        }
        continue;
      }
      var received = 0;
      await result.data!.stream
          .map<List<int>>((bytes) {
            received += bytes.length;
            if (received > asset.size) throw const FormatException();
            progress(received, asset.size);
            return bytes;
          })
          .pipe(file.openWrite());
      if (!await verified(file, asset)) throw const FormatException();
      return file;
    }
    throw const FormatException();
  }

  Future<bool> install(File file, Installer asset, CancelToken token) async {
    if (Platform.isAndroid) {
      return await _updates.invokeMethod<bool>('install', file.path) ?? false;
    }
    if (!Platform.isWindows || asset.extension != 'zip') {
      throw UnsupportedError('installer');
    }
    await WindowsUpdate.apply(file, asset.hash, token);
    return true;
  }

  void close() => _client.close(force: true);
}

typedef UpdateFetcher = Future<File> Function(
  CancelToken token,
  void Function(int received, int total) progress,
);

/// Keeps update downloads alive while the update dialog is dismissed.
///
/// The task is owned by the app process and intentionally does not start an
/// Android foreground service or create a persistent notification.
class UpdateDownloadTask extends ChangeNotifier {
  UpdateDownloadTask({DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  static final shared = UpdateDownloadTask();

  final DateTime Function() _clock;
  Installer? _asset;
  Future<File>? _flight;
  CancelToken? _token;
  DateTime? _sampledAt;
  int _sampledBytes = 0;
  int received = 0;
  int total = 0;
  double? bytesPerSecond;
  File? file;
  Object? error;
  bool downloading = false;

  int get percent => total <= 0 ? 0 : (received * 100 ~/ total).clamp(0, 100);

  Future<File> download(Installer asset, UpdateFetcher fetch) async {
    final current = _asset;
    if (current?.hash == asset.hash) {
      final completed = file;
      if (completed != null && await completed.exists()) return completed;
      if (_flight case final running?) return running;
    } else if (downloading) {
      throw StateError('An update download is already running');
    }
    if (file != null) await clearCompleted();

    _asset = asset;
    file = null;
    received = 0;
    total = asset.size;
    bytesPerSecond = null;
    error = null;
    _sampledAt = _clock();
    _sampledBytes = 0;
    final token = CancelToken();
    _token = token;
    downloading = true;
    notifyListeners();

    late final Future<File> flight;
    flight = _run(asset, token, fetch);
    _flight = flight;
    return flight;
  }

  Future<File> _run(
    Installer asset,
    CancelToken token,
    UpdateFetcher fetch,
  ) async {
    try {
      final downloaded = await fetch(token, report);
      if (token.isCancelled) throw token.cancelError!;
      file = downloaded;
      received = total = asset.size;
      error = null;
      return downloaded;
    } catch (cause) {
      error = cause;
      rethrow;
    } finally {
      if (identical(_token, token)) {
        downloading = false;
        _token = null;
        _flight = null;
        notifyListeners();
      }
    }
  }

  void report(int value, int expected) {
    final now = _clock();
    if (value <= 0) {
      received = 0;
      total = expected;
      bytesPerSecond = null;
      _sampledAt = now;
      _sampledBytes = 0;
      notifyListeners();
      return;
    }
    final elapsed = _sampledAt == null
        ? 0
        : now.difference(_sampledAt!).inMicroseconds /
              Duration.microsecondsPerSecond;
    received = value.clamp(0, expected);
    total = expected;
    if (elapsed == 0) {
      _sampledAt = now;
      _sampledBytes = received;
      return;
    }
    if (elapsed >= .25) {
      final instantaneous = (received - _sampledBytes) / elapsed;
      bytesPerSecond = bytesPerSecond == null
          ? instantaneous
          : bytesPerSecond! * .65 + instantaneous * .35;
      _sampledAt = now;
      _sampledBytes = received;
      notifyListeners();
    }
  }

  void cancel() => _token?.cancel('Update download cancelled');

  Future<void> clearCompleted() async {
    if (downloading) return;
    final previous = file;
    file = null;
    _asset = null;
    error = null;
    bytesPerSecond = null;
    received = total = 0;
    notifyListeners();
    if (previous != null) {
      if (previous.path.endsWith('.zip')) {
        await WindowsUpdate.discardDownload(previous);
      } else {
        try {
          await previous.delete();
          await previous.parent.delete();
        } on FileSystemException {
          // The platform installer may still be reading the APK.
        }
      }
    }
  }
}
