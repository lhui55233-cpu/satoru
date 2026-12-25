import 'dart:async';

import 'package:dsh_app/state/phone_state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PhoneStatus snap(int revision, {bool enabled = true}) =>
    PhoneStatus(statusRevision: revision, statusRevisionPresent: true, enabled: enabled);

class _FakeChannel extends PhoneChannel {
  _FakeChannel(this.pulls);

  /// Statuses handed out by successive [status] pulls; the last one repeats.
  final List<PhoneStatus> pulls;
  final pushes = StreamController<PhoneStatus>.broadcast();
  var statusCalls = 0;

  @override
  Stream<PhoneStatus> get statusChanges => pushes.stream;

  @override
  Future<PhoneStatus> status() async {
    final index = statusCalls < pulls.length ? statusCalls : pulls.length - 1;
    statusCalls++;
    return pulls[index];
  }

  @override
  Future<PhonePolicies?> getPolicies() async => null;

  @override
  Future<List<PhoneLogEntry>> actionLog({int limit = 100}) async => const [];
}

Future<void> settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  ProviderContainer containerFor(_FakeChannel channel) {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(overrides: [phoneChannelProvider.overrideWithValue(channel)]);
    addTearDown(() async {
      container.dispose();
      await channel.pushes.close();
    });
    return container;
  }

  test('推送跟随断连/重连,过期推送不回退', () async {
    final channel = _FakeChannel([snap(5)]);
    final container = containerFor(channel);
    container.read(phoneProvider);
    await settle();
    expect(container.read(phoneProvider).status.enabled, isTrue);

    channel.pushes.add(snap(6, enabled: false));
    await settle();
    expect(container.read(phoneProvider).status.enabled, isFalse);
    expect(container.read(phoneProvider).status.statusRevision, 6);

    channel.pushes.add(snap(4, enabled: true));
    await settle();
    expect(container.read(phoneProvider).status.enabled, isFalse);
  });

  test('原生重启 revision 回退:拉取接受并重置基线,后续推送继续跟随', () async {
    final channel = _FakeChannel([snap(9), snap(1, enabled: false)]);
    final container = containerFor(channel);
    container.read(phoneProvider);
    await settle();
    expect(container.read(phoneProvider).status.statusRevision, 9);

    final accepted = await container.read(phoneProvider.notifier).refreshStatus();
    expect(accepted, isTrue);
    expect(container.read(phoneProvider).status.statusRevision, 1);
    expect(container.read(phoneProvider).status.enabled, isFalse);

    channel.pushes.add(snap(2, enabled: true));
    await settle();
    expect(container.read(phoneProvider).status.enabled, isTrue);
  });

  test('同 revision 拉取算已同步(刷新不误报失败)', () async {
    final channel = _FakeChannel([snap(3)]);
    final container = containerFor(channel);
    container.read(phoneProvider);
    await settle();
    expect(await container.read(phoneProvider.notifier).refresh(), isTrue);
  });

  test('推送通道断开:先标未就绪,拉取重同步并重新订阅', () async {
    final channel = _FakeChannel([snap(5), snap(1, enabled: false)]);
    final container = containerFor(channel);
    container.read(phoneProvider);
    await settle();
    expect(container.read(phoneProvider).status.ready, isTrue);

    channel.pushes.addError(StateError('native went away'));
    await settle();
    // Re-synced from the restarted native side (revision reset accepted).
    expect(container.read(phoneProvider).status.ready, isTrue);
    expect(container.read(phoneProvider).status.statusRevision, 1);
    expect(container.read(phoneProvider).status.enabled, isFalse);

    // Resubscribed: later pushes land again.
    channel.pushes.add(snap(2, enabled: true));
    await settle();
    expect(container.read(phoneProvider).status.enabled, isTrue);
  });

  test('推送通道断开且原生不在:标未就绪保留快照,不空转重连', () async {
    final channel = _FakeChannel([snap(5), const PhoneStatus.notReady('gone')]);
    final container = containerFor(channel);
    container.read(phoneProvider);
    await settle();

    channel.pushes.addError(StateError('native went away'));
    await settle();
    final state = container.read(phoneProvider);
    expect(state.status.ready, isFalse);
    expect(state.status.enabled, isTrue, reason: 'last trusted snapshot is kept');
    final calls = channel.statusCalls;
    await settle();
    expect(channel.statusCalls, calls, reason: 'no resubscribe/error loop');
  });
}
