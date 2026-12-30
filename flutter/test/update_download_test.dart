import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;
import 'package:flutter_test/flutter_test.dart';
import 'package:tr_chat/data/app_update.dart';

void main() {
  test('update download survives dialog ownership and reports speed', () async {
    var now = DateTime.utc(2026, 12, 22);
    final task = UpdateDownloadTask(clock: () => now);
    final root = await Directory.systemTemp.createTemp('tr-update-task-');
    final result = File('${root.path}/setup.apk');
    final finish = Completer<File>();
    final asset = (
      url: Uri.parse(
        'https://github.com/TimeRunis/tr-chat-client/releases/download/v2.0.0/app.apk',
      ),
      size: 100,
      hash: 'a' * 64,
      extension: 'apk',
    );
    var fetches = 0;
    Future<File> fetch(
      CancelToken token,
      void Function(int received, int total) progress,
    ) async {
      fetches++;
      progress(10, 100);
      now = now.add(const Duration(seconds: 1));
      progress(30, 100);
      return finish.future;
    }

    final first = task.download(asset, fetch);
    expect(task.downloading, isTrue);
    expect(task.percent, 30);
    expect(task.bytesPerSecond, 20);

    final joined = task.download(asset, (_, _) async => result);
    expect(fetches, 1);
    expect(task.downloading, isTrue);

    await result.writeAsString('verified');
    finish.complete(result);
    expect(await first, same(result));
    expect(await joined, same(result));
    expect(task.downloading, isFalse);
    expect(task.percent, 100);

    expect(
      await task.download(
        asset,
        (_, _) async => throw StateError('redownload'),
      ),
      same(result),
    );
    await task.clearCompleted();
    expect(task.file, isNull);
  });

  test('update download can be explicitly cancelled and retried', () async {
    final task = UpdateDownloadTask();
    final started = Completer<void>();
    final finish = Completer<File>();
    final root = await Directory.systemTemp.createTemp('tr-update-cancel-');
    final asset = (
      url: Uri.parse(
        'https://github.com/TimeRunis/tr-chat-client/releases/download/v2.0.0/app.apk',
      ),
      size: 100,
      hash: 'b' * 64,
      extension: 'apk',
    );
    final future = task.download(asset, (token, _) {
      started.complete();
      token.whenCancel.then((_) => finish.completeError(token.cancelError!));
      return finish.future;
    });
    await started.future;
    task.cancel();
    await expectLater(future, throwsA(anything));
    expect(task.downloading, isFalse);
    expect(task.file, isNull);
    await task.clearCompleted();
    await root.delete(recursive: true);
  });
}
