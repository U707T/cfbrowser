import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pagination_helper.dart';

class PagedPage<T> {
  const PagedPage({
    required this.items,
    required this.hasMore,
    this.advancePage = true,
  });

  factory PagedPage.fromPagination(
    PaginationState<T> state, {
    bool advancePage = true,
  }) {
    return PagedPage<T>(
      items: state.items,
      hasMore: state.hasMore,
      advancePage: advancePage,
    );
  }

  final List<T> items;
  final bool hasMore;

  /// Whether a successful load-more response should move the page cursor.
  ///
  /// Empty responses should usually keep this false so a stale or repeated
  /// server cursor cannot make the notifier skip through page numbers.
  final bool advancePage;
}

typedef PagedRefreshLoader<T> = Future<PagedPage<T>> Function();
typedef PagedLoadMoreLoader<T> = Future<PagedPage<T>> Function(
  List<T> currentItems,
  int nextPage,
);

/// 翻页结果提交前与"当前已读状态"的合并器。
///
/// [loaded] 是基于发起时快照拼接出来的完整列表，[latest] 是提交那一刻
/// 的列表（翻页期间可能被已读同步/局部更新替换过实例）。返回最终要写回
/// 状态的列表；不提供时按 [loaded] 原样提交。
typedef PagedCommitMerger<T> = List<T> Function(List<T> loaded, List<T> latest);

/// Shared paging state for `AsyncNotifier<List<T>>` providers.
///
/// UI coordination still lives in `LoadMoreCoordinator`; this mixin keeps the
/// provider-side contract consistent: has-more, load-more failure, previous
/// data retention while loading, and retry semantics.
mixin PagedAsyncNotifierMixin<T> on AsyncNotifier<List<T>> {
  int _page = 0;
  bool _hasMore = true;
  bool _isLoadMoreFailed = false;

  /// 请求代次:刷新/重置时自增;翻页请求带着发起时的代次提交,
  /// 过期(期间发生过刷新/重建)就不许再写状态
  int _generation = 0;

  int get currentPage => _page;
  bool get hasMore => _hasMore;
  bool get isLoadMoreFailed => _isLoadMoreFailed;
  bool get isLoadingMore => state.isLoading && state.hasValue;

  /// 当前请求代次(便于调用方在提交前做额外校验)
  int get pagingGeneration => _generation;

  void resetPagingState({int page = 0, bool hasMore = true}) {
    _page = page;
    _hasMore = hasMore;
    _isLoadMoreFailed = false;
  }

  /// 作废在途请求:之后到达的成功/失败结果一律丢弃。
  /// 不清空已有数据,调用方按需要自行设置 state。
  void invalidatePagedRequests() {
    _generation++;
  }

  List<T> completePagedRefresh(PagedPage<T> page, {int pageNumber = 0}) {
    _page = pageNumber;
    _hasMore = page.hasMore;
    _isLoadMoreFailed = false;
    return page.items;
  }

  Future<void> runPagedRefresh(
    PagedRefreshLoader<T> loadPage, {
    int pageNumber = 0,
  }) async {
    final generation = ++_generation;
    resetPagingState(page: pageNumber);
    state = AsyncLoading<List<T>>();
    try {
      final page = await loadPage();
      if (generation != _generation) return;
      state = AsyncValue.data(
        completePagedRefresh(page, pageNumber: pageNumber),
      );
    } catch (error, stack) {
      // 过期的失败同样不能落状态:新的刷新已经接手了
      if (generation != _generation) return;
      state = AsyncValue.error(error, stack);
    }
  }

  Future<void> runPagedLoadMore(
    PagedLoadMoreLoader<T> loadPage, {
    PagedCommitMerger<T>? merge,
  }) async {
    if (_isLoadMoreFailed || !_hasMore || state.isLoading) return;
    final currentItems = state.value;
    if (currentItems == null) return;

    final generation = _generation;
    _isLoadMoreFailed = false;
    final nextPage = _page + 1;

    // ignore: invalid_use_of_internal_member
    state = AsyncLoading<List<T>>().copyWithPrevious(state);

    try {
      final page = await loadPage(currentItems, nextPage);
      // 翻页期间发生过刷新/作废:丢弃这次结果,别用旧快照覆盖新状态
      if (generation != _generation) {
        _discardStaleLoadMore();
        return;
      }
      _hasMore = page.hasMore;
      if (page.advancePage) {
        _page = nextPage;
      }
      final latest = state.value;
      state = AsyncValue.data(
        merge == null || latest == null
            ? page.items
            : merge(page.items, latest),
      );
    } catch (_) {
      if (generation != _generation) {
        _discardStaleLoadMore();
        return;
      }
      _isLoadMoreFailed = true;
      state = AsyncValue.data(state.value ?? currentItems);
    }
  }

  /// 过期翻页结果丢弃后收尾：状态还停在本次的 loading 上就还原数据，
  /// 否则界面会一直转圈（新请求若已接管状态则原样不动）
  void _discardStaleLoadMore() {
    final current = state;
    final value = current.value;
    // copyWithPrevious 会把 loading 信息挂在 AsyncData/AsyncError 上，
    // 所以不能用 `is AsyncLoading` 判断，只能看 isLoading 标志
    if (current.isLoading && value != null) {
      state = AsyncValue.data(value);
    }
  }

  Future<void> retryPagedLoadMore(Future<void> Function() loadMore) async {
    if (!_isLoadMoreFailed) return;
    _isLoadMoreFailed = false;
    await loadMore();
  }
}
