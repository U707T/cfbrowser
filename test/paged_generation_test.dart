import 'dart:async';

import 'package:cfbrowser/utils/paged_async_notifier.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

final _pagedProvider = AsyncNotifierProvider<_GenNotifier, List<int>>(
  _GenNotifier.new,
);

/// 可分阶段放行的翻页测试 Notifier：用它验证代次保护与提交合并
class _GenNotifier extends AsyncNotifier<List<int>>
    with PagedAsyncNotifierMixin<int> {
  Completer<void>? gate;
  bool failNext = false;
  int loadMoreCalls = 0;

  @override
  Future<List<int>> build() async {
    resetPagingState();
    return completePagedRefresh(
      const PagedPage<int>(items: <int>[1, 2], hasMore: true),
    );
  }

  Future<void> refresh() {
    return runPagedRefresh(() async {
      return const PagedPage<int>(items: <int>[9], hasMore: true);
    });
  }

  Future<void> loadMore() {
    return runPagedLoadMore((currentItems, nextPage) async {
      loadMoreCalls++;
      final pending = gate;
      if (pending != null) await pending.future;
      if (failNext) {
        failNext = false;
        throw StateError('load more failed');
      }
      return PagedPage<int>(
        items: [...currentItems, 3],
        hasMore: true,
        advancePage: true,
      );
    });
  }

  /// 翻页在途时模拟"已读状态/局部更新"改写当前列表
  void replaceLatestForTest(List<int> items) {
    state = AsyncData(items);
  }

  /// 带提交合并的翻页（对齐话题列表按 id 取最新实例的用法）
  Future<void> loadMoreWithMerge(PagedCommitMerger<int> merge) {
    return runPagedLoadMore((currentItems, nextPage) async {
      final pending = gate;
      if (pending != null) await pending.future;
      return PagedPage<int>(
        items: [...currentItems, 3],
        hasMore: true,
        advancePage: true,
      );
    }, merge: merge);
  }
}

void main() {
  late ProviderContainer container;

  setUp(() {
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  Future<_GenNotifier> loadedNotifier() async {
    expect(await container.read(_pagedProvider.future), [1, 2]);
    return container.read(_pagedProvider.notifier);
  }

  test('翻页在途时刷新：迟到的翻页成功结果被丢弃', () async {
    final notifier = await loadedNotifier();
    notifier.gate = Completer<void>();

    final pending = notifier.loadMore();
    await Future<void>.delayed(Duration.zero);
    // 刷新接管列表并作废在途翻页
    await notifier.refresh();
    expect(container.read(_pagedProvider).value, [9]);

    notifier.gate!.complete();
    await pending;

    expect(container.read(_pagedProvider).value, [9]);
    expect(notifier.currentPage, 0);
  });

  test('翻页在途时刷新：迟到的翻页失败不写回旧快照', () async {
    final notifier = await loadedNotifier();
    notifier.gate = Completer<void>();
    notifier.failNext = true;

    final pending = notifier.loadMore();
    await Future<void>.delayed(Duration.zero);
    await notifier.refresh();

    notifier.gate!.complete();
    await pending;

    expect(container.read(_pagedProvider).value, [9]);
    expect(notifier.isLoadMoreFailed, isFalse);
  });

  test('迟到的翻页结果被作废时不把状态卡在 loading', () async {
    final notifier = await loadedNotifier();
    notifier.gate = Completer<void>();

    final pending = notifier.loadMore();
    await Future<void>.delayed(Duration.zero);
    notifier.invalidatePagedRequests();

    notifier.gate!.complete();
    await pending;

    final state = container.read(_pagedProvider);
    expect(state.isLoading, isFalse);
    expect(state.value, [1, 2]);
  });

  test('翻页提交时与当前最新状态合并，不用旧快照覆盖', () async {
    final notifier = await loadedNotifier();
    notifier.gate = Completer<void>();

    final pending = notifier.loadMoreWithMerge((loaded, latest) {
      // 对齐话题列表：先保留最新状态，再补上翻页新拿到的项
      return [...latest, ...loaded.where((item) => !latest.contains(item))];
    });
    await Future<void>.delayed(Duration.zero);
    // 翻页在途，列表被局部更新改写（模拟已读同步换掉实例）
    notifier.replaceLatestForTest([1, 2, 99]);

    notifier.gate!.complete();
    await pending;

    expect(container.read(_pagedProvider).value, [1, 2, 99, 3]);
  });

  test('没有在途刷新时翻页照常提交并前进页码', () async {
    final notifier = await loadedNotifier();

    await notifier.loadMore();

    expect(container.read(_pagedProvider).value, [1, 2, 3]);
    expect(notifier.currentPage, 1);
  });
}
