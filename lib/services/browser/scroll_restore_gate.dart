/// 阅读位置恢复期间，区分「程序化滚动」与「用户自己滚动」。
///
/// 页面里的滚动上报脚本会把 `window.scrollTo` 触发的 scroll 事件也回传
/// （500ms 节流）。若不区分，700ms 后的补滚会被自己刚触发的上报挡掉，
/// 而这正是「图片/字体晚到把文档撑高、第一次 scrollTo 被截断」最需要补滚
/// 的场景（审计 🟡2）。
///
/// 判定来源有两个，任一成立即视为程序化滚动：
/// - 页面脚本标记：恢复脚本在滚动前设一次性标记，JS 上报里带 `programmatic`；
/// - 位置容差：上报位置与恢复目标的距离不超过 [tolerance]（自愈兜底）。
class ScrollRestoreGate {
  double? _target;

  /// 上报位置与恢复目标之差在这个范围内时，视为程序化滚动。
  static const double tolerance = 8;

  /// 恢复期间的目标位置；null 表示当前不在恢复流程里。
  double? get target => _target;

  bool get isRestoring => _target != null;

  /// 开始一次恢复：记录目标位置（页面 CSS 像素）。
  void begin(double target) {
    _target = target;
  }

  /// 恢复流程结束（含失败/导航切换），之后的滚动一律按用户行为计。
  void end() {
    _target = null;
  }

  /// 这次滚动上报是否是程序化恢复造成的（不应当作「用户已经自己滚过」）。
  ///
  /// [pageMarkedProgrammatic] 是页面脚本回传的一次性标记；
  /// [y] 是本次上报的滚动位置。
  bool isProgrammaticReport(double y, {required bool pageMarkedProgrammatic}) {
    if (pageMarkedProgrammatic) return true;
    final target = _target;
    return target != null && (y - target).abs() <= tolerance;
  }
}
