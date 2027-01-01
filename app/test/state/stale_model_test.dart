import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/state/model_defaults_state.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/read_list_cache.dart' show ReadListStatus, ReadListView;
import 'package:dsh_app/state/turn_failure_text.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

ModelCatalog catalog({
  List<ProviderGroup> groups = const [
    ProviderGroup('custom-127-0-0-1-2', 'local', [ModelInfo(provider: 'custom-127-0-0-1-2', id: 'kept', name: 'Kept')]),
  ],
  List<({String provider, String name, String message})> failures = const [],
}) => ModelCatalog(defaultSelection: null, routableProviders: const [], groups: groups, failures: failures);

void main() {
  group('isStaleModelSelection', () {
    const deleted = ModelSelection(provider: 'custom-127-0-0-1-2', model: 'raccoon/sn-deepseek-v4-1-flash-1017');

    test('删掉的模型判失效,还在的不判', () {
      expect(isStaleModelSelection(catalog(), deleted), isTrue);
      expect(
        isStaleModelSelection(catalog(), const ModelSelection(provider: 'custom-127-0-0-1-2', model: 'kept')),
        isFalse,
      );
    });

    test('整个渠道删了也判失效', () {
      expect(isStaleModelSelection(catalog(), const ModelSelection(provider: 'gone', model: 'x')), isTrue);
    });

    test('目录说不清时不拦:无目录/空目录/该渠道列举失败', () {
      expect(isStaleModelSelection(null, deleted), isFalse);
      expect(isStaleModelSelection(catalog(groups: const []), deleted), isFalse);
      expect(
        isStaleModelSelection(
          catalog(failures: [(provider: 'custom-127-0-0-1-2', name: 'local', message: 'down')]),
          deleted,
        ),
        isFalse,
      );
      expect(isStaleModelSelection(catalog(), null), isFalse);
    });
  });

  test('pruneRecentModelKeys 只删被删的,顺序不变', () {
    final recent = [
      modelSelectionKey('p', 'raccoon/sn-deepseek-v4-1-flash-1017'),
      modelSelectionKey('p', 'kept'),
      modelSelectionKey('q', 'kept'),
    ];
    expect(pruneRecentModelKeys(recent, {modelSelectionKey('p', 'raccoon/sn-deepseek-v4-1-flash-1017')}), [
      modelSelectionKey('p', 'kept'),
      modelSelectionKey('q', 'kept'),
    ]);
  });

  test('目录刷新中也能选模型,离线/失败才只读', () {
    ReadListView<ModelCatalog> view(ReadListStatus status, bool readOnly) =>
        ReadListView(value: catalog(), status: status, readOnly: readOnly);
    expect(modelPickAllowed(view(ReadListStatus.current, false)), isTrue);
    // 换模型时先 invalidate 再开选单:刷新中点选不能是死的。
    expect(modelPickAllowed(view(ReadListStatus.updating, true)), isTrue);
    expect(modelPickAllowed(view(ReadListStatus.offline, true)), isFalse);
    expect(modelPickAllowed(view(ReadListStatus.failed, true)), isFalse);
    // 默认卡刷新中点选:校验用展示目录,不因 current 为空必丢。
    expect(pickableModelCatalog(view(ReadListStatus.updating, true)), isNotNull);
    expect(pickableModelCatalog(view(ReadListStatus.offline, true)), isNull);
    expect(
      isValidModelSelection(
        pickableModelCatalog(view(ReadListStatus.updating, true)),
        const ModelSelection(provider: 'custom-127-0-0-1-2', model: 'kept'),
      ),
      isTrue,
    );
  });

  test('新对话不被删掉的默认/待选污染', () {
    const deleted = ModelSelection(provider: 'custom-127-0-0-1-2', model: 'raccoon/sn-deepseek-v4-1-flash-1017');
    final staleDefault = ModelCatalog(
      defaultSelection: deleted,
      routableProviders: const [],
      groups: catalog().groups,
      failures: const [],
    );
    // 默认是删掉的 1017:显式改用目录里第一个还在的。
    expect(newChatModelOverride(staleDefault, null)?.model, 'kept');
    // 待选也是删掉的:同样绕开,不回落到坏默认。
    expect(newChatModelOverride(staleDefault, deleted)?.model, 'kept');
    // 待选还在:尊重待选。默认没坏:不干预。
    const kept = ModelSelection(provider: 'custom-127-0-0-1-2', model: 'kept');
    expect(newChatModelOverride(staleDefault, kept), kept);
    expect(newChatModelOverride(catalog(), null), isNull);
    expect(newChatModelOverride(null, kept), kept);
  });

  test('clearDefaultModelOps 卸掉默认三字段', () {
    expect(clearDefaultModelOps().map((op) => op.path), [
      ['provider'],
      ['model'],
      ['reasoningEffort'],
    ]);
  });

  group('UNKNOWN_MODEL 报错', () {
    test('人话文案,不再是泛出错', () {
      expect(turnFailureText('UNKNOWN_MODEL'), appL10n.chatErrModelUnsupported);
      expect(
        turnFailureText(
          'PI_AI_ERROR',
          message: 'pi-ai provider "custom-127-0-0-1-2" has no configured model "raccoon/x"',
        ),
        appL10n.chatErrModelUnsupported,
      );
    });

    test('算模型拒绝:给换模型,不给原样重试', () {
      expect(isModelRefusal('UNKNOWN_MODEL'), isTrue);
      expect(isModelRefusal('PI_AI_ERROR', message: 'has no configured model "x"'), isTrue);
      expect(isModelRefusal('RATE_LIMIT'), isFalse);
      expect(isModelRefusal(null), isFalse);
    });
  });
}
