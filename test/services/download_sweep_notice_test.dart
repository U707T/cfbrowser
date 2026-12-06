import 'package:cfbrowser/services/download/download_sweep_notice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('记录非零清理数量并在取走后清零', () {
    final notice = DownloadSweepNotice();
    expect(notice.hasPending, isFalse);
    expect(notice.take(), 0);

    notice.record(0);
    expect(notice.hasPending, isFalse);

    notice.record(3);
    notice.record(2);
    expect(notice.hasPending, isTrue);
    expect(notice.take(), 5);
    expect(notice.hasPending, isFalse);
    expect(notice.take(), 0);
  });
}
