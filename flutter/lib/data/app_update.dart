import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

import 'network_client.dart';
import 'chat_api.dart';

const repository = 'TimeRunis/tr-chat-client';
const releases = 'https://github.com/$repository/releases';
const installedVersion = appBuildName ?? '0.1.0';
typedef Installer = ({Uri url, int size, String hash, String extension});

class AppUpdate {
  const AppUpdate(this.tag, this.notes, this.installer);
  final String tag, notes;
  final Installer? installer;
  Uri get page => Uri.parse('$releases/tag/$tag');

  static AppUpdate? parse(
    Map<String, dynamic> data, {
    required String platform,
    String current = installedVersion,
    bool tablet = false,
  }) {
    if (data['prerelease'] == true || data['draft'] == true) return null;
    final tag = data['tag_name'] as String;
    final version = Version.parse(tag.replaceFirst(RegExp('^v'), ''));
    if (version.isPreRelease || version <= Version.parse(current)) return null;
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
        if (!{'msi', 'exe'}.contains(extension) ||
            !name.contains('setup') && !name.contains('installer')) {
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
    return AppUpdate(tag, data['body'] ?? '', installer);
  }
}

class UpdateService {
  UpdateService(Uri? proxy)
    : _client =
          Dio(
              BaseOptions(
                followRedirects: false,
                connectTimeout: const Duration(seconds: 8),
                receiveTimeout: const Duration(seconds: 20),
                headers: {'User-Agent': 'TR-Chat-Client/$installedVersion'},
              ),
            )
            ..httpClientAdapter = IOHttpClientAdapter(
              createHttpClient: () =>
                  networkClient(Uri.parse(releases), proxy: proxy),
            );
  final Dio _client;

  Future<AppUpdate?> check() async {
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
      platform: Platform.operatingSystem,
      tablet: ChatApi.deviceType == 'tablet',
    );
  }

  static Future<bool> verified(File file, Installer asset) async =>
      await file.length() == asset.size &&
      (await sha256.bind(file.openRead()).first).toString() == asset.hash;

  Future<File> download(
    Installer asset,
    CancelToken token,
    void Function(double) progress,
  ) async {
    final root = await Directory(
      '${(await getTemporaryDirectory()).path}/tr-updates',
    ).create(recursive: true);
    final dir = await root.createTemp('release-');
    final file = File('${dir.path}/setup.${asset.extension}');
    try {
      var url = asset.url;
      for (var hop = 0; hop < 4; hop++) {
        final result = await _client.get<ResponseBody>(
          url.toString(),
          cancelToken: token,
          options: Options(
            responseType: ResponseType.stream,
            validateStatus: (s) => [200, 302, 307].contains(s),
          ),
        );
        if (result.statusCode != 200) {
          await result.data!.stream.drain<void>();
          url = storageUri(result.headers.value('location'));
          if (!url.host.endsWith('.githubusercontent.com') &&
              url.host != 'github.com') {
            throw const FormatException();
          }
          continue;
        }
        var received = 0;
        await result.data!.stream
            .map<List<int>>((bytes) {
              received += bytes.length;
              if (received > asset.size) throw const FormatException();
              progress(received / asset.size);
              return bytes;
            })
            .pipe(file.openWrite());
        if (!await verified(file, asset)) throw const FormatException();
        return file;
      }
      throw const FormatException();
    } catch (_) {
      if (await file.exists()) await file.delete();
      await dir.delete();
      rethrow;
    }
  }

  Future<bool> install(File file) async {
    if (Platform.isAndroid) {
      return await const MethodChannel('tr_chat/updates')
              .invokeMethod<bool>('install', file.path) ??
          false;
    }
    if (!Platform.isWindows) throw UnsupportedError('installer');
    if (file.path.endsWith('.msi')) {
      await Process.start('msiexec.exe', [
        '/i',
        file.path,
      ], mode: ProcessStartMode.detached);
    } else {
      await Process.start(file.path, [], mode: ProcessStartMode.detached);
    }
    return true;
  }

  void close() => _client.close(force: true);
}
