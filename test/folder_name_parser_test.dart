import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/services/folder_name_parser.dart';

/// 用例全部取自真实媒体库的目录名，避免拿臆想的格式自娱自乐。
void main() {
  final FolderNameParser parser = FolderNameParser();

  group('首播日期与标题', () {
    test('解析 [YYYY.MM] 前缀与标题', () {
      final MediaMeta meta = parser.parse(
        '[1995.10] 新世纪福音战士 [タツノコプロ & GAINAX]'
        '[BDRip 1080p HEVC-10bit AAC][zh-Hans & zh-Hant]',
      );
      expect(meta.year, 1995);
      expect(meta.month, 10);
      expect(meta.title, '新世纪福音战士');
      expect(meta.premiereText, '1995.10');
      expect(meta.tags.length, 3);
    });

    test('月份超出 1..12 按没取到处理，不出假角标', () {
      final MediaMeta meta = parser.parse('[1995.99] 新世纪福音战士');
      expect(meta.year, 1995);
      expect(meta.month, isNull);
      expect(meta.premiereText, '1995');
    });

    test('月份 00 与 0 同样按没取到处理', () {
      expect(parser.parse('[1995.00] 甲').month, isNull);
      expect(parser.parse('[1995.0] 乙').month, isNull);
      expect(parser.parse('[1995.13] 丙').month, isNull);
    });

    test('标题里的空格与标点原样保留', () {
      final MediaMeta meta = parser.parse(
        '[2017.01] 为美好的世界献上祝福！ 第二季 [スタジオディーン]'
        '[VCB-Studio][KissSub & FZSD][BDRip 1080p HEVC-10bit FLAC][zh-Hans]',
      );
      expect(meta.year, 2017);
      expect(meta.month, 1);
      expect(meta.title, '为美好的世界献上祝福！ 第二季');
    });

    test('SSSS.古立特 这类带点的标题不会被截断', () {
      final MediaMeta meta = parser.parse(
        '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
        '[BDRip 1080p AVC-8bit AAC][zh-Hans]',
      );
      expect(meta.title, 'SSSS.古立特');
    });

    test('没有首播日期时年份为空', () {
      final MediaMeta meta = parser.parse('[存目] 败犬女主太多了！');
      expect(meta.year, isNull);
      expect(meta.premiereText, isNull);
      expect(meta.title, '败犬女主太多了！');
    });

    test('只有方括号的目录名不会丢掉标题', () {
      final MediaMeta meta = parser.parse('[1995.10] 新世纪福音战士');
      expect(meta.title, '新世纪福音战士');
      expect(meta.tags, isEmpty);
    });
  });

  group('标签分类', () {
    test('规格与语言由固定规则识别', () {
      final MediaMeta meta = parser.parse(
        '[1995.10] 新世纪福音战士 [タツノコプロ & GAINAX]'
        '[BDRip 1080p HEVC-10bit AAC][zh-Hans & zh-Hant]',
      );
      expect(meta.textsOf(TagKind.spec), <String>[
        'BDRip 1080p HEVC-10bit AAC',
      ]);
      expect(meta.textsOf(TagKind.language), <String>['zh-Hans & zh-Hant']);
    });

    test('不内置任何标签：没进名单的片段一律算「未知」', () {
      final MediaMeta meta = parser.parse(
        '[1995.10] 新世纪福音战士 [タツノコプロ & GAINAX]'
        '[BDRip 1080p HEVC-10bit AAC][zh-Hans & zh-Hant]',
      );
      expect(meta.textsOf(TagKind.studio), isEmpty);
      expect(meta.textsOf(TagKind.group), isEmpty);
      // 制作公司不再靠「假名特征」猜，与压制组一样等用户在设置里归类。
      expect(meta.textsOf(TagKind.unknown), <String>['タツノコプロ & GAINAX']);
    });

    test('命中名单的片段按名单归类，比较不分大小写', () {
      final FolderNameParser custom = FolderNameParser(
        groups: <String>{'vcb-studio', 'nc-raws'},
        studios: <String>{'trigger', 'wit studio × cloverworks'},
      );
      final MediaMeta meta = custom.parse(
        '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
        '[BDRip 1080p AVC-8bit AAC][zh-Hans]',
      );
      expect(meta.textsOf(TagKind.studio), <String>['TRIGGER']);
      expect(meta.textsOf(TagKind.group), <String>['VCB-Studio']);
      // 名单之外的字幕组仍是「未知」，不会被关键词规则顺手认成压制组。
      expect(meta.textsOf(TagKind.unknown), <String>['XKsub']);
    });

    test('从名单里删掉条目后不再按名单归类，退回「未知」', () {
      final FolderNameParser withoutVcb = FolderNameParser(
        groups: <String>{'mabors-raws'},
      );
      final MediaMeta meta = withoutVcb.parse(
        '[2018.10] SSSS.古立特 [VCB-Studio]',
      );
      expect(meta.tags.single.kind, TagKind.unknown);
    });

    test('导演 / 主演 / 其他三张名单同样参与归类', () {
      final FolderNameParser custom = FolderNameParser(
        directors: <String>{'新海诚'},
        actors: <String>{'花泽香菜'},
        others: <String>{'某工作室'},
      );
      final MediaMeta meta = custom.parse(
        '[2016.11] 你的名字 [新海诚][花泽香菜][某工作室]'
        '[BDRip 1080p AVC-8bit AAC]',
      );
      expect(meta.textsOf(TagKind.director), <String>['新海诚']);
      expect(meta.textsOf(TagKind.actor), <String>['花泽香菜']);
      expect(meta.textsOf(TagKind.other), <String>['某工作室']);
      expect(meta.textsOf(TagKind.unknown), isEmpty);
    });

    test('语言标签要求每一段都是语言代号，规格不会被误判成语言', () {
      final MediaMeta meta = parser.parse(
        '[2021.10] 宿命回响：命运节拍 [MAPPA & MADHOUSE]'
        '[Nekomoe kissaten & LoliHouse][WebRip 1080p AV1-10bit AAC][zh-Hans]',
      );
      expect(meta.textsOf(TagKind.language), <String>['zh-Hans']);
      expect(meta.textsOf(TagKind.spec), <String>[
        'WebRip 1080p AV1-10bit AAC',
      ]);
      // 制作公司与字幕组都还没归类，一起落在「未知」里。
      expect(meta.textsOf(TagKind.unknown), <String>[
        'MAPPA & MADHOUSE',
        'Nekomoe kissaten & LoliHouse',
      ]);
    });
  });

  group('版本名与系列键', () {
    test('版本名取规格标签', () {
      final MediaMeta meta = parser.parse(
        '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub]'
        '[BDRip 1080p HEVC-10bit FLAC][zh-Hans]',
      );
      expect(meta.versionLabel, 'BDRip 1080p HEVC-10bit FLAC');
    });

    test('同年同标题但不同规格的入口归入同一个系列键', () {
      final MediaMeta avc = parser.parse(
        '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub][BDRip 1080p AVC-8bit AAC][zh-Hans]',
      );
      final MediaMeta hevc = parser.parse(
        '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio][XKsub][BDRip 1080p HEVC-10bit FLAC][zh-Hans]',
      );
      expect(avc.seriesKey, hevc.seriesKey);
    });

    test('不同季或不同年份不会归入同一个系列键', () {
      final MediaMeta first = parser.parse('[2016.01] 为美好的世界献上祝福！ [A]');
      final MediaMeta second = parser.parse('[2017.01] 为美好的世界献上祝福！ 第二季 [A]');
      expect(first.seriesKey, isNot(second.seriesKey));
    });
  });
}
