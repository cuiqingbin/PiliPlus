import 'package:PiliPlus/models_new/live/live_room_tab/item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LiveRoomScheduleTab.fromRoomData', () {
    test('returns empty when no schedule tab is present', () {
      expect(LiveRoomScheduleTab.fromRoomData(null), isEmpty);
      expect(
        LiveRoomScheduleTab.fromRoomData({
          'new_tab_info': {
            'outer_list': [
              {
                'title': '互动',
                'jump_url': 'https://live.bilibili.com/h5/chat',
                'tab': {'biz_type': 'chat', 'aggregation': 1},
              },
            ],
          },
        }),
        isEmpty,
      );
    });

    test('normalizes protocol-relative and http URLs and detects schedule tab', () {
      final tabs = LiveRoomScheduleTab.fromRoomData({
        'new_tab_info': {
          'outer_list': [
            {
              'title': '赛程',
              'jump_url': '//live.bilibili.com/h5/schedule?id=1',
              'tab': {'biz_type': 'schedule', 'aggregation': 0},
            },
            {
              'title': '数据',
              'jump_url': 'http://live.bilibili.com/h5/stats',
              'tab': {'biz_type': 'stats', 'aggregation': 1},
            },
            {
              'title': '无效',
              'jump_url': '',
              'tab': {'biz_type': 'stats', 'aggregation': 1},
            },
            {
              'title': '深链',
              'jump_url': 'bilibili://live/12345',
              'tab': {'biz_type': 'stats', 'aggregation': 1},
            },
            {
              'title': '脚本',
              'jump_url': 'javascript:alert(1)',
              'tab': {'biz_type': 'stats', 'aggregation': 1},
            },
          ],
        },
      });
      expect(tabs.length, 2);
      expect(tabs[0].title, '赛程');
      expect(tabs[0].isSchedule, isTrue);
      expect(tabs[0].url, 'https://live.bilibili.com/h5/schedule?id=1');
      expect(tabs[1].title, '数据');
      expect(tabs[1].isSchedule, isFalse);
      expect(tabs[1].url, 'https://live.bilibili.com/h5/stats');
    });
  });
}
