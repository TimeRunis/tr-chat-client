import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tr_chat/data/app_update.dart';
import 'package:tr_chat/data/windows_update.dart';
import 'package:tr_chat/features/update_dialog.dart';

void main() {
  const name = 'tr-chat-1.2.3-windows-x64.zip';
  final asset = {
    'name': name,
    'browser_download_url': '$releases/download/v1.2.3/$name',
    'digest': 'sha256:${sha256.convert([1])}',
    'size': 1,
  };
  AppUpdate update(Map<String, Object> candidate) => AppUpdate.parse(
    {
      'tag_name': 'v1.2.3',
      'assets': [candidate],
    },
    platform: 'windows',
    current: '1.2.2',
  )!;

  test('Windows only accepts the matching x64 release ZIP with a digest', () {
    expect(update(asset).installer!.extension, 'zip');
    for (final other in [
      'setup.msi',
      'setup.exe',
      'source.zip',
      'tr-chat-1.2.2-windows-x64.zip',
      'tr-chat-1.2.3-windows-arm64.zip',
    ]) {
      expect(
        update({
          ...asset,
          'name': other,
          'browser_download_url': '$releases/download/v1.2.3/$other',
        }).installer,
        isNull,
      );
    }
    expect(update({...asset, 'digest': ''}).installer, isNull);
    expect(
      update({
        ...asset,
        'browser_download_url': '$releases/download/v1.2.3/other.zip',
      }).installer,
      isNull,
    );
  });

  testWidgets('Windows shows extraction and restart instructions', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(home: UpdateDialog(null, update(asset))),
    );
    await tester.pumpAndSettle();
    expect(find.text('下载并解压'), findsOneWidget);
    expect(find.textContaining('自动重启'), findsOneWidget);
    expect(find.textContaining('安装'), findsNothing);
  });

  group('Windows ZIP staging', () {
    late Directory base;
    late Directory stage;
    late File file;
    late Archive bundle;

    setUp(() {
      base = Directory.systemTemp.createTempSync('tr-update-test-');
      stage = Directory('${base.path}/staging')..createSync();
      file = File('${base.path}/update.zip');
      bundle = Archive()..add(ArchiveFile.directory('TR Chat/'));
      for (final entry in [
        'tr_chat.exe',
        'native_assets.json',
        'flutter_windows.dll',
        'sqlite3.dll',
        'data/app.so',
        'data/icudtl.dat',
        'data/tr_chat_update.exe',
        'data/flutter_assets/AssetManifest.bin',
      ]) {
        bundle.add(ArchiveFile.string('TR Chat/$entry', entry));
      }
    });
    tearDown(() => base.deleteSync(recursive: true));

    void extract({String? hash}) {
      final zip = ZipEncoder().encode(bundle);
      file.writeAsBytesSync(zip);
      WindowsUpdate.extract(
        file,
        hash ?? sha256.convert(zip).toString(),
        stage,
      );
    }

    test('keeps hierarchy and file contents', () {
      extract();
      expect(
        File('${stage.path}/TR Chat/data/app.so').readAsStringSync(),
        'data/app.so',
      );
    });

    test('checks the local ZIP again and rejects missing app files', () {
      expect(() => extract(hash: 'bad'), throwsFormatException);
      bundle.removeFile(bundle.findFile('TR Chat/tr_chat.exe')!);
      expect(extract, throwsFormatException);
      expect(stage.listSync(), isEmpty);
    });

    for (final invalid in [
      'tr_chat.exe',
      'TR Chat/other.txt',
      'TR Chat/data/../extra',
      'TR Chat/data/CON.txt',
      'TR Chat/data/C:/escaped',
      r'TR Chat/data/..\escaped',
      'TR Chat/data/APP.SO',
      'TR Chat/data/extra.',
      'TR Chat/data/app.so:stream',
    ]) {
      test('rejects invalid or ambiguous path $invalid before writing', () {
        bundle.add(ArchiveFile.string(invalid, 'bad'));
        expect(extract, throwsFormatException);
        expect(stage.listSync(), isEmpty);
      });
    }
  });
}
