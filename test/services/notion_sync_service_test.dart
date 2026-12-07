import 'dart:convert';

import 'package:cfbrowser/models/topic.dart';
import 'package:cfbrowser/services/discourse/discourse_service.dart';
import 'package:cfbrowser/services/notion/notion_client.dart';
import 'package:cfbrowser/services/notion/notion_config.dart';
import 'package:cfbrowser/services/notion/notion_sync_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

class _NotionStore extends NotionClient {
  _NotionStore({this.failAt}) : super('test-only');

  final String? failAt;
  final operations = <String>[];
  final visiblePages = {'old'};
  int savedBlocks = 0;

  @override
  Future<String?> queryPage(
    String databaseId, {
    required int topicId,
    int? postId,
    String topicIdProperty = 'Topic ID',
    String postIdProperty = 'Post ID',
  }) async => 'old';

  @override
  Future<Map<String, dynamic>> createPage({
    required String databaseId,
    required Map<String, dynamic> properties,
    List<Map<String, dynamic>>? children,
  }) async {
    operations.add('create');
    if (failAt == 'create') throw NotionApiException('创建失败');
    visiblePages.add('new');
    savedBlocks += children?.length ?? 0;
    return {'id': 'new', 'url': 'https://example.test/new'};
  }

  @override
  Future<Map<String, dynamic>> appendBlockChildren(
    String blockId,
    List<Map<String, dynamic>> children,
  ) async {
    operations.add('append');
    if (failAt == 'append') throw NotionApiException('追加失败');
    savedBlocks += children.length;
    return {};
  }

  @override
  Future<Map<String, dynamic>> archivePage(String pageId) async {
    operations.add('archive');
    if (failAt == 'archive') throw NotionApiException('归档失败');
    visiblePages.remove(pageId);
    return {};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final postJson = <String, dynamic>{
    'id': 21,
    'username': 'tester',
    'avatar_template': '',
    'cooked': '<p>正文</p>',
    'post_number': 1,
    'post_type': 1,
    'created_at': '2026-12-07T00:00:00Z',
  };
  final post = Post.fromJson(postJson);
  final raw = List.generate(105, (i) => '第 $i 段需要完整保存的正文。').join('\n\n');
  TopicDetail detail({List<int> ids = const [21]}) => TopicDetail(
    id: 11,
    title: '完整同步',
    slug: 'test',
    postsCount: ids.length,
    postStream: PostStream(posts: [post], stream: ids),
    categoryId: 1,
    closed: false,
    archived: false,
    canEdit: true,
  );
  NotionSyncService service(_NotionStore store) => NotionSyncService(
    config: const NotionConfig(
      integrationToken: 'test-only',
      databaseId: 'test',
    ),
    client: store,
  );

  setUp(() {
    final dio = DiscourseService().dio;
    final mock = InterceptorsWrapper(
      onRequest: (request, handler) {
        handler.resolve(
          Response(
            requestOptions: request,
            data: request.path == '/t/11/posts.json'
                ? jsonEncode({
                    'post_stream': {
                      'posts': [postJson],
                      'stream': [21],
                    },
                  })
                : {'raw': raw},
          ),
        );
      },
    );
    dio.interceptors.insert(0, mock);
    addTearDown(() => dio.interceptors.remove(mock));
  });

  for (final topic in [true, false]) {
    Future<NotionSyncResult> sync(
      _NotionStore store, {
      DuplicateAction action = DuplicateAction.overwrite,
    }) => topic
        ? service(store).syncTopic(
            detail: detail(),
            scope: NotionSyncScope.allPosts,
            onDuplicate: action,
          )
        : service(store)
              .syncPost(detail: detail(), post: post, onDuplicate: action);

    for (final failure in ['create', 'append']) {
      test('${topic ? '话题' : '单帖'}同步 $failure 失败时旧页面仍可见', () async {
        final store = _NotionStore(failAt: failure);
        await expectLater(sync(store), throwsA(isA<NotionApiException>()));
        expect(store.visiblePages, contains('old'));
        expect(store.operations, isNot(contains('archive')));
        expect(store.operations, contains(failure));
      });
    }
    test('${topic ? '话题' : '单帖'}全部内容保存成功后才归档旧页', () async {
      final store = _NotionStore();
      expect((await sync(store)).pageId, 'new');
      expect(store.savedBlocks, greaterThan(100));
      expect(store.operations, ['create', 'append', 'archive']);
      expect(store.visiblePages, {'new'});
    });
    test('${topic ? '话题' : '单帖'}归档失败保留新旧两份，跳过不会修改', () async {
      final store = _NotionStore(failAt: 'archive');
      await sync(store);
      expect(store.visiblePages, {'old', 'new'});
      final skipped = _NotionStore();
      expect((await sync(skipped, action: DuplicateAction.skip)).pageId, 'old');
      expect(skipped.operations, isEmpty);
    });
  }
  test('未获取全部楼层时不创建残缺页面，也不归档旧内容', () async {
    final store = _NotionStore();
    await expectLater(
      service(store).syncTopic(
        detail: detail(ids: [21, 22]),
        scope: NotionSyncScope.allPosts,
        onDuplicate: DuplicateAction.overwrite,
      ),
      throwsA(isA<NotionApiException>()),
    );
    expect(store.operations, isEmpty);
    expect(store.visiblePages, {'old'});
  });
}
