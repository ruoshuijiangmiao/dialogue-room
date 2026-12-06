import 'dart:io';

import 'package:dialogue_studio/src/sync_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saves and reloads remembered host addresses', () async {
    final directory =
        await Directory.systemTemp.createTemp('dialogue-settings');
    addTearDown(() => directory.delete(recursive: true));
    final store =
        JsonSyncSettingsStore(directoryProvider: () async => directory);
    const settings = SyncSettings(savedHosts: [
      SavedSyncHost(
        name: '创作电脑',
        address: 'http://192.168.1.20:47821',
      ),
    ]);

    await store.save(settings);

    expect((await store.load()).toJson(), settings.toJson());
  });

  test('moves a remembered address to the front instead of duplicating it', () {
    const settings = SyncSettings(savedHosts: [
      SavedSyncHost(name: '旧地址', address: 'http://192.168.1.20:47821'),
      SavedSyncHost(name: '备用电脑', address: 'http://192.168.1.21:47821'),
    ]);

    final updated = settings.rememberHost(const SavedSyncHost(
      name: '创作电脑',
      address: 'http://192.168.1.20:47821',
    ));

    expect(updated.savedHosts, hasLength(2));
    expect(updated.savedHosts.first.name, '创作电脑');
    expect(updated.savedHosts.last.address, 'http://192.168.1.21:47821');
    expect(updated.toJson()['savedHosts'].toString(), isNot(contains('code')));
  });

  test('removes a remembered host by address', () {
    const settings = SyncSettings(savedHosts: [
      SavedSyncHost(name: '创作电脑', address: 'http://192.168.1.20:47821'),
    ]);

    expect(
        settings.removeHost('http://192.168.1.20:47821').savedHosts, isEmpty);
  });

  test('round-trips auto-save interval and LAN overwrite direction', () {
    const settings = SyncSettings(
      autoSaveIntervalMinutes: 15,
      syncDirection: SyncDirection.androidToPc,
    );

    final restored = SyncSettings.fromJson(settings.toJson());

    expect(restored.autoSaveIntervalMinutes, 15);
    expect(restored.syncDirection, SyncDirection.androidToPc);
  });

  test('defaults auto-save to five minutes and transfer to downloading PC data',
      () {
    final settings = SyncSettings.fromJson(const {});

    expect(settings.autoSaveIntervalMinutes, 5);
    expect(settings.syncDirection, SyncDirection.pcToAndroid);
  });
}
