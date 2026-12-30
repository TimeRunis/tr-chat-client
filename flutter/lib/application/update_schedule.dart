import 'package:flutter/foundation.dart';

import '../data/device_store.dart';
import '../data/update_proxies.dart';
import '../domain/network_settings.dart';

/// The update interval belongs to the installation and survives account changes.
class UpdateSchedule extends ChangeNotifier {
  UpdateSchedule(this.store, {this.network});
  final DeviceStore store;
  final NetworkSettings Function()? network;
  UpdateProxies? get proxies {
    final connection = network?.call();
    return connection == null ? null : UpdateProxies(store, connection);
  }

  static const _interval = 'update.days';
  static const _checked = 'update.checked';
  static const maxDays = 365;
  int days = 1;
  DateTime? checkedAt;
  bool loaded = false;
  int _revision = 0;

  Future<void> load() async {
    final revision = ++_revision;
    final value = int.tryParse(await store.read(_interval) ?? '');
    final last = DateTime.tryParse(await store.read(_checked) ?? '');
    if (revision != _revision) return;
    days = value != null && value >= 0 && value <= maxDays ? value : 1;
    checkedAt = last?.toLocal();
    loaded = true;
    notifyListeners();
  }

  Duration? remaining(DateTime now) {
    if (!loaded || days == 0) return null;
    final last = checkedAt;
    if (last == null || last.isAfter(now)) return Duration.zero;
    final delay = Duration(days: days) - now.difference(last);
    return delay.isNegative ? Duration.zero : delay;
  }

  Future<void> setDays(int value) async {
    RangeError.checkValueInInterval(value, 0, maxDays);
    await store.write(_interval, '$value');
    _revision++;
    days = value;
    notifyListeners();
  }

  Future<void> recordSuccess() async {
    final now = DateTime.now();
    _revision++;
    checkedAt = now;
    notifyListeners();
    try {
      await store.write(_checked, now.toUtc().toIso8601String());
    } catch (_) {
      // A storage failure must not hide an available release.
    }
  }
}
