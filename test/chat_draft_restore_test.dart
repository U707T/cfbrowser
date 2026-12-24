import 'package:cfbrowser/models/chat/chat_message.dart';
import 'package:cfbrowser/pages/chat/channel/chat_channel_page.dart';
import 'package:flutter_test/flutter_test.dart';

ChatMessage _message(int id, String text) =>
    ChatMessage(id: id, channelId: 1, message: text, cooked: '<p>$text</p>');

void main() {
  group('聊天编辑：普通草稿不被旧消息覆盖', () {
    test('进入编辑暂存输入与回复目标，结束编辑原样放回', () {
      final stash = ChatEditDraftStash();
      final reply = _message(7, '被回复的消息');

      stash.begin(input: '没发出去的草稿', reply: reply);

      expect(stash.isActive, isTrue);
      expect(stash.input, '没发出去的草稿');
      expect(stash.reply, reply);

      // 编辑中的输入框内容是被编辑的旧消息正文,不应进入暂存
      final restored = stash.end();
      expect(restored.input, '没发出去的草稿');
      expect(restored.reply, reply);
      expect(stash.isActive, isFalse);
      expect(stash.input, isEmpty);
      expect(stash.reply, isNull);
    });

    test('编辑前没有草稿时恢复为空，不会写入旧消息正文', () {
      final stash = ChatEditDraftStash();

      stash.begin(input: '', reply: null);
      final restored = stash.end();

      expect(restored.input, isEmpty);
      expect(restored.reply, isNull);
    });

    test('只暂存一份，重复取用不会把编辑正文当成草稿', () {
      final stash = ChatEditDraftStash();
      stash.begin(input: '草稿 A');
      expect(stash.end().input, '草稿 A');

      // 再次进入编辑(草稿 A 已经被放回输入框)
      stash.begin(input: '草稿 A');
      expect(stash.end().input, '草稿 A');
    });
  });

  group('编辑发送失败：不得覆盖用户已输入的新内容', () {
    test('输入框仍是暂存的草稿时允许放回编辑正文', () {
      expect(
        ChatEditDraftStash.canRestoreEditText(
          currentInput: '草稿 A',
          stashedInput: '草稿 A',
        ),
        isTrue,
      );
    });

    test('用户已经敲了新内容时不允许覆盖', () {
      expect(
        ChatEditDraftStash.canRestoreEditText(
          currentInput: '编辑失败后又写的新消息',
          stashedInput: '草稿 A',
        ),
        isFalse,
      );
    });
  });
}
