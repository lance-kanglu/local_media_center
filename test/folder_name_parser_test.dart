import 'package:flutter_test/flutter_test.dart';
import 'package:local_media_center/models/media_meta.dart';
import 'package:local_media_center/models/tag_knowledge.dart';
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
    test('制作公司、压制组、规格、语言各归其位', () {
      final MediaMeta meta = parser.parse(
        '[1995.10] 新世纪福音战士 [タツノコプロ & GAINAX]'
        '[BDRip 1080p HEVC-10bit AAC][zh-Hans & zh-Hant]',
      );
      expect(meta.textsOf(TagKind.studio), <String>['タツノコプロ & GAINAX']);
      expect(meta.textsOf(TagKind.spec), <String>[
        'BDRip 1080p HEVC-10bit AAC',
      ]);
      expect(meta.textsOf(TagKind.language), <String>['zh-Hans & zh-Hant']);
    });

    test('VCB-Studio 是压制组，WIT STUDIO 是制作公司', () {
      final MediaMeta withGroup = parser.parse(
        '[2018.10] SSSS.古立特 [TRIGGER][VCB-Studio]',
      );
      expect(withGroup.textsOf(TagKind.studio), <String>['TRIGGER']);
      expect(withGroup.textsOf(TagKind.group), <String>['VCB-Studio']);

      final MediaMeta withStudio = parser.parse(
        '[2022.04] 间谍过家家 [WIT STUDIO × CloverWorks][NC-Raws]',
      );
      expect(withStudio.textsOf(TagKind.studio), <String>[
        'WIT STUDIO × CloverWorks',
      ]);
      expect(withStudio.textsOf(TagKind.group), <String>['NC-Raws']);
    });

    test('未收录进名单的组名落到「其他」而不是被误判', () {
      final MediaMeta meta = parser.parse('[2022.10] 假面骑士黑日 [MagicStar]');
      expect(meta.tags.single.kind, TagKind.group);
    });

    test('设置里的自定义名单参与命中判定', () {
      final FolderNameParser custom = FolderNameParser(
        groups: TagKnowledge().normalizedGroups.union(<String>{'mabors-raws'}),
      );
      final MediaMeta meta = custom.parse('[2024.07] 某番 [Mabors-Raws]');
      expect(meta.tags.single.kind, TagKind.group);
    });

    test('从名单里删掉默认条目后，不再按名单归类而退回关键词推断', () {
      final FolderNameParser withoutVcb = FolderNameParser(
        groups: <String>{'mabors-raws'},
      );
      final MediaMeta meta = withoutVcb.parse(
        '[2018.10] SSSS.古立特 [VCB-Studio]',
      );
      // 'VCB-Studio' 含特征词 studio，退回关键词规则归入制作公司而不是压制组。
      expect(meta.tags.single.kind, isNot(TagKind.group));
    });

    test('命中名单优先于大小写差异', () {
      final MediaMeta meta = parser.parse('[2018.10] SSSS.古立特 [vcb-studio]');
      expect(meta.textsOf(TagKind.group), <String>['vcb-studio']);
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
