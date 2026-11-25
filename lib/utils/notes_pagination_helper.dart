import 'package:inkpaper/models/load_more_state.dart';

class NotesPaginationState {
  const NotesPaginationState({
    required this.currentPage,
    required this.hasMoreData,
    required this.loadMoreState,
  });

  final int currentPage;
  final bool hasMoreData;
  final LoadMoreState loadMoreState;

  NotesPaginationState copyWith({
    int? currentPage,
    bool? hasMoreData,
    LoadMoreState? loadMoreState,
  }) =>
      NotesPaginationState(
        currentPage: currentPage ?? this.currentPage,
        hasMoreData: hasMoreData ?? this.hasMoreData,
        loadMoreState: loadMoreState ?? this.loadMoreState,
      );
}

NotesPaginationState initialNotesPaginationState() =>
    const NotesPaginationState(
      currentPage: 0,
      hasMoreData: true,
      loadMoreState: LoadMoreState.idle,
    );

bool canStartLoadMore(NotesPaginationState state) =>
    state.loadMoreState.canLoadMore && state.hasMoreData;

NotesPaginationState beginLoadMore(NotesPaginationState state) =>
    state.copyWith(
      currentPage: state.currentPage + 1,
      loadMoreState: LoadMoreState.loadingMore,
    );

NotesPaginationState applyInitialPageResult({
  required NotesPaginationState state,
  required int loadedCount,
  required int totalCount,
}) {
  final hasMore = loadedCount < totalCount;
  return state.copyWith(
    currentPage: 0,
    hasMoreData: hasMore,
    loadMoreState: hasMore ? LoadMoreState.idle : LoadMoreState.noMore,
  );
}

/// 续页返回之后的分页状态。
///
/// 是否到底只看 [fetchedRowCount]：数据库这次**实际返回的行数**等于 [pageSize]
/// 就说明后面还有，短批或空批才是真读完了。
///
/// 不能拿可见条数（[itemCount]）或「已加载 >= 总数」来判定：
/// - 待删除笔记会被过滤掉，整页 50 行可能一条可见的都没有，但库里还有后面几页；
/// - 总数快照是另一条语句查的，导入 / 恢复 / 后台同步都可能在它之后改动库，
///   偏小的总数会把还有几页的库提前判成读完。
NotesPaginationState applyLoadMoreResult({
  required NotesPaginationState state,
  required int itemCount,
  required int fetchedRowCount,
  required int pageSize,
}) {
  final safePageSize = pageSize <= 0 ? 1 : pageSize;
  final hasMore = fetchedRowCount >= safePageSize;
  if (!hasMore) {
    return state.copyWith(
      hasMoreData: false,
      loadMoreState: LoadMoreState.noMore,
    );
  }

  return state.copyWith(loadMoreState: LoadMoreState.success);
}

/// 从一页结果里去掉窗口已经有的 id。
///
/// 续页用 `OFFSET` 取，理论上不会与已加载窗口重叠；但引用回调、同步合并、
/// 重建引用这些路径都会改 `notes`，一旦某条被提前插进来，同一个 id 就会在
/// 列表里出现两张卡片。这里按 id 过滤一遍，返回值即「真正需要追加的部分」。
List<T> filterUnloadedNotes<T>(
  Iterable<T> loaded,
  Iterable<T> page,
  String Function(T item) idOf,
) {
  final seen = <String>{for (final item in loaded) idOf(item)};
  return <T>[
    for (final item in page)
      if (seen.add(idOf(item))) item,
  ];
}

/// 刷新「已浏览窗口」之后的分页状态。
///
/// 导入 / 恢复 / 同步完成后不是整库回填，而是按整页重读用户已经滚到的那一段
/// （见 `AppProvider.refreshLoadedNotesWindow`）。窗口长度对齐到 [pageSize] 的
/// 整数倍，所以这里把 `currentPage` 定在窗口最后一页：`beginLoadMore` 之后请求
/// 的下一页正好从窗口末端开始，既不跳过也不重复。
///
/// [loadedRowCount] 是窗口这次**实际读到的数据库行数**，不是可见条数：待删除
/// 的笔记会被过滤掉，但它们在库里的位置已经被这一页消费过了，页号要按行数算，
/// 否则下一页会把这几行再读一遍。
///
/// [hasMore] 由调用方按实际读取边界给出（多取一条探底），不接受「总数 > 已加载」
/// 这种跨语句推断：总数和窗口是两条独立查询，期间写入的笔记会让总数偏小，
/// 从而把还有下一页的窗口误判成读完了。
NotesPaginationState applyRefreshedWindow({
  required int loadedRowCount,
  required bool hasMore,
  required int pageSize,
}) {
  final safePageSize = pageSize <= 0 ? 1 : pageSize;
  final safeLoadedRows = loadedRowCount <= 0 ? 0 : loadedRowCount;
  final pages = (safeLoadedRows + safePageSize - 1) ~/ safePageSize;
  return NotesPaginationState(
    currentPage: pages <= 1 ? 0 : pages - 1,
    hasMoreData: hasMore,
    loadMoreState: hasMore ? LoadMoreState.idle : LoadMoreState.noMore,
  );
}

NotesPaginationState applyLoadMoreFailure(NotesPaginationState state) =>
    state.copyWith(
      currentPage: state.currentPage - 1,
      loadMoreState: LoadMoreState.failed,
    );

NotesPaginationState endLoadAttempt(NotesPaginationState state) {
  if (state.loadMoreState == LoadMoreState.noMore) {
    return state;
  }
  return state.copyWith(loadMoreState: LoadMoreState.idle);
}
