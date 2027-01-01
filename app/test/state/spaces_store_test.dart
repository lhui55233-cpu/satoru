import 'package:dsh_app/state/spaces_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _Disk extends InMemorySharedPreferencesStore {
  _Disk() : super.empty();
  String? deny;

  @override
  Future<bool> setValue(String type, String key, Object value) async =>
      key == deny ? false : super.setValue(type, key, value);

  @override
  Future<bool> remove(String key) async => key == deny ? false : super.remove(key);
}

void main() {
  final store = SpacesStore();
  for (final raw in ['{', 42]) {
    test('preserves damaged list $raw and rejects writes', () async {
      SharedPreferences.setMockInitialValues({'spaces.entries.v1': raw});
      await expectLater(store.createSpace('test'), throwsA(SpaceWriteFailure.damaged));
      expect((await SharedPreferences.getInstance()).get('spaces.entries.v1'), raw);
      SharedPreferences.setMockInitialValues({'spaces.items.v1': raw});
      final space = await store.createSpace('test');
      await expectLater(
        store.addItem(spaceId: space.id, title: 't', source: 's', kind: SpaceItemKind.doc),
        throwsA(SpaceWriteFailure.damaged),
      );
      await expectLater(store.deleteSpace(space.id), throwsA(SpaceWriteFailure.damaged));
      expect((await store.load()).$2, space.id);
      expect((await SharedPreferences.getInstance()).get('spaces.items.v1'), raw);
    });
  }

  test('refused first, second and final writes restore disk and cached selection', () async {
    SharedPreferences.setMockInitialValues({});
    final disk = _Disk();
    SharedPreferencesStorePlatform.instance = disk;
    final prefs = await SharedPreferences.getInstance();
    final a = await store.createSpace('a');
    final b = await store.createSpace('b');
    await store.addItem(spaceId: b.id, title: 'test', source: 'body', kind: SpaceItemKind.doc);
    for (final key in ['entries', 'selected', 'items']) {
      disk.deny = 'flutter.spaces.$key.v1';
      await expectLater(store.deleteSpace(b.id), throwsA(SpaceWriteFailure.io));
      expect((await store.load()).$1.length, 2);
      await prefs.reload();
      expect((await store.load()).$2, b.id);
      expect((await store.loadItems(b.id)).single.source, 'body');
    }
    disk.deny = null;
    await store.deleteSpace(b.id);
    await prefs.reload();
    expect((await store.load()).$1.single.id, a.id);
    expect((await store.load()).$2, isNull);
    expect(await store.loadItems(b.id), isEmpty);
  });
}
