/// 启动期下载残留清理的一次性提示计数（Wave B B4）。
///
/// 清扫本身只返回删除数量、原本只 `debugPrint`；这里只负责把「本次启动
/// 清掉了几个文件」攒起来，由下载页第一次打开时取走并显示可关闭提示条。
/// 取走后清零，保证同一次启动里反复进出下载页不会反复弹。
class DownloadSweepNotice {
  int _pending = 0;

  /// 本次启动是否已经提示过（取走即视为提示过）。
  bool get hasPending => _pending > 0;

  int get pendingCount => _pending;

  /// 记录一次清扫结果；0 不累计。
  void record(int removedCount) {
    if (removedCount <= 0) return;
    _pending += removedCount;
  }

  /// 取走并清零。
  int take() {
    final value = _pending;
    _pending = 0;
    return value;
  }
}
