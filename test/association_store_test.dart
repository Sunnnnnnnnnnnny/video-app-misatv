// 跨源关联决定持久化纯逻辑用例（摘自上游 r4_history_and_association_test
// 的关联部分；上游成员作用域键在流光是单用户直通普通键，成员/订阅隔离
// 靠决定记录里的 memberKey/subscriptionKey 过滤，memberKey 固定 'default'）。
import 'package:flutter_test/flutter_test.dart';
import 'package:juju/models/viewer_identity.dart'
    show AssociationEvidence, AssociationState;
import 'package:juju/services/local_store.dart';
import 'package:juju/services/matching/association_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('C2 关联决定持久化与订阅隔离', () {
    test('拒绝/拆分/撤销跨重启保留；订阅隔离；人工拒绝不被自动建议覆盖；无痕不写', () async {
      SharedPreferences.setMockInitialValues({});
      final localStore = await LocalStore.create();
      final store = AssociationStore(localStore);
      AssociationDecision make({
        required String id,
        required String subscriptionKey,
        AssociationState state = AssociationState.rejected,
      }) => AssociationDecision(
        id: id,
        memberKey: 'default',
        subscriptionKey: subscriptionKey,
        canonicalKey: '$subscriptionKey|合成长剧|2024|电视剧',
        pairKey: 'pair-$id',
        siteKey: 'siteB',
        flag: '线路',
        episodeName: '第16集',
        sourceTitle: '合成长剧',
        sourceSiteKey: 'siteA',
        sourceFlag: 'A',
        sourceEpisodeName: '第16集',
        state: state,
        decidedBy: AssociationEvidence.human,
        updatedAtMs: 100,
      );

      // 默认成员 + p1 订阅：人工拒绝。
      await store.humanDecision(make(id: 'd1', subscriptionKey: 'p1'));
      final book = store.bookFor(memberKey: 'default', subscriptionKey: 'p1');
      expect(book.stateOf('default', 'pair-d1'), AssociationState.rejected);
      // 不同订阅不串用。
      final otherSub = store.bookFor(
        memberKey: 'default',
        subscriptionKey: 'p2',
      );
      expect(otherSub.stateOf('default', 'pair-d1'), isNull);

      // 自动建议不能覆盖人工拒绝。
      await store.applyAutomaticSuggestion(
        make(
          id: 'd1',
          subscriptionKey: 'p1',
          state: AssociationState.candidate,
        ).copyWith(decidedBy: AssociationEvidence.trustedMetadata),
      );
      expect(
        store.loadSync().decisions.firstWhere((e) => e.id == 'd1').state,
        AssociationState.rejected,
      );

      // 拆分保留原始目标键；撤销回退到上一步决定。
      await store.humanDecision(
        make(id: 'd1', subscriptionKey: 'p1', state: AssociationState.split),
      );
      final split = store.loadSync().decisions.firstWhere((e) => e.id == 'd1');
      expect(split.state, AssociationState.split);
      expect(split.originalTargetKey, isNotNull);
      await store.undo();
      expect(
        store.loadSync().decisions.firstWhere((e) => e.id == 'd1').state,
        AssociationState.rejected,
      );

      // 无痕不写：持久化结果保持不变。
      final before = localStore.readScopedString(LocalStore.kAssociations);
      expect(before, isNotNull);
      await store.humanDecision(
        make(
          id: 'd-ghost',
          subscriptionKey: 'p1',
          state: AssociationState.split,
        ),
        incognito: true,
      );
      expect(localStore.readScopedString(LocalStore.kAssociations), before);
      expect(store.loadSync().decisions.any((e) => e.id == 'd-ghost'), isFalse);

      // 重启（新 LocalStore 读同一持久化）后决定仍在。
      final restarted = AssociationStore(await LocalStore.create());
      expect(
        restarted.loadSync().decisions.firstWhere((e) => e.id == 'd1').state,
        AssociationState.rejected,
      );
      expect(
        restarted
            .bookFor(memberKey: 'default', subscriptionKey: 'p1')
            .stateOf('default', 'pair-d1'),
        AssociationState.rejected,
      );
    });
  });
}
