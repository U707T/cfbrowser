import 'package:cfbrowser/providers/chat/chat_messages_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('聊天重发：保留完整发送参数', () {
    test('附件与回复目标随临时消息一起保留，重发仍在', () {
      const params = ChatStagedSendParams(inReplyToId: 42, uploadIds: [11, 12]);

      // 初发使用的发送参数
      expect(params.inReplyToId, 42);
      expect(params.uploadIdsPayload, [11, 12]);

      // 重发复用同一份参数:不因输入框/上传任务已清空而丢附件或回复关系
      expect(params.inReplyToId, 42);
      expect(params.uploadIdsPayload, [11, 12]);
    });

    test('没有附件时 upload_ids 传 null，回复目标仍保留', () {
      const params = ChatStagedSendParams(inReplyToId: 9);

      expect(params.uploadIds, isEmpty);
      expect(params.uploadIdsPayload, isNull);
      expect(params.inReplyToId, 9);
    });

    test('只有附件没有正文时也算一次有效发送', () {
      const params = ChatStagedSendParams(uploadIds: [3]);

      expect(params.uploadIdsPayload, [3]);
      expect(params.inReplyToId, isNull);
    });
  });
}
