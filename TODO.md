# TODO

本文件记录 v1.32 代码审核发现的问题，按严重程度分组。状态三档：**未开始** / **进行中** / **已完成**，每项修完把状态改掉并可在括号里补一句修法与实测结论，别在这里展开踩坑判据 (那是 AGENTS.md 与测试文件注释的职责)。

修复方向有取舍的条目已与用户确认，标注「方向已定」；其余按一句话修法执行即可。

## 高危

1. **【已完成】详情页背景缓存驱逐会 dispose 正在绘制的 `ui.Image`** (lib/services/cover_backdrop.dart:95-101)

   `_remember` 按插入序 FIFO 驱逐并立即 `image.dispose()`，被驱逐的图可能正被 `DetailBackdrop` 的 `RawImage` 持有。一集一张封面、集数 >16 时必踩：进来先插入当前封面，400 ms 后 `prefetchAll` 串行烤完整版，插到第 17 张时 `keys.first` 就是屏幕上那张。

   修复方向 (已定)：**驱逐时不 dispose**，交给 `ui.Image` 的 GC 终结器释放 (缓存上限 16 张约 4 MB，延迟回收可接受)。

   已修 (f76fb29)：驱逐只摘表，释放交给 GC；`test/cover_backdrop_test.dart` 新增用例灌过缓存上限后断言被驱逐的图未 dispose 且仍能读出像素。

## 中危

2. **【已完成】`_findCovers` 的编号组会被单个杂散文件劫持** (lib/services/library_scanner.dart:661-693)

   `Thumbs` 里只要有一个主干末尾带数字的图 (`screenshot_2024.jpg` / `Cover_v2.jpg`)，就整组走编号分支，正牌 `Cover.jpg` 全被丢弃；同号双扩展名 (`Cover 01.jpg` + `Cover 01.png`) 还会双双入选，破坏一集一张的 1:1 映射。

   修复方向 (已定)：**同名主干 + 递增编号 ≥2 张才启用编号组**，孤立编号文件回退到常见封面名规则，同号按扩展名优先级去重。已修：同名主干下去重后 >=2 张才算编号组，否则回落常见封面名规则 (Cover 01 也算 Cover)；三条用例钉住新判据，均在旧代码上实测会红)改完留意现有媒体库的封面选择结果会变 (收紧是预期)。

3. **【已完成】`rescan()` 无重入守卫，且缓存指纹取在扫描结束后** (lib/state/library_controller.dart:162-211)

   `_scanning` 只做展示不拦重入，连点「重新扫描」两个扫描交错、后完成者覆盖结果；`_cache.save(cacheContext(), report)` 的指纹是扫描结束时的配置、内容是扫描开始时的库清单，中途增删/启停媒体库会落一份指纹与内容不配的缓存。

   修复方向 (已定)：**扫描进行中则忽略后续请求**；扫描开始时捕获 `cacheContext` 快照并以此落缓存。已修：进行中的后续请求直接忽略，指纹用开扫时的快照落缓存；扫描中途改过配置的话收尾自动补一轮，『添加媒体库』落在扫描窗口里不再静默丢扫）

4. **【已完成】「继续观看」封面按起播集取，与海报墙 / 详情页不一致** (lib/screens/home/continue_watching.dart:64)

   海报墙 (`poster_wall.dart:90`) 与详情页默认封面都走 `coverForResume(resumePointFor(...))`，唯独继续观看走 `coverForEpisodePath(item.episodePath)` (RecentPlay 的起播那一集)。连播看过几集后封面、角标与详情页「续播」三者对不上，违反 AGENTS「三处必须是同一张」。

   修复方向 (已定)：**改代码对齐契约** —— 改用 `coverForResume(state.player.resumePointFor(series))`，角标同步换成真续播集。已修：封面与集名都跟续播点走，没有续播点才退回播放记录的起播集；新增用例钉住『起播集与集名跟续播点走』的守护关系，旧代码上实测会红)

5. **【已完成】`TagChip` 混入第 6 档字号 10.5，且恰在测试盲区** (lib/widgets/tag_chip.dart:76)

   `fontSize: widget.dense ? 10.5 : 11.5` 的三元写法躲过 `test/app_theme_test.dart` 的 `fontSize:\s*([0-9.]+)` 正则；且 `dense` 参数全库无调用者，整条分支是死代码。

   修法：删掉 `dense` 参数与三元分支 (字号收敛到 11.5)，并把 `app_theme_test` 的扫描正则改成能抓住三元/变量形式的写法。已修：`dense` 整条删掉、字号定在 11.5；扫描改为「值整个抠出、非字面数字一律算表外」(10.5 回来就红，实测过)

6. **【已完成】配置解析裸 `as` 强转，一个字段类型写坏炸掉整份配置** (lib/services/settings_store.dart:230-338、lib/models/naming_rules.dart:148-191)

   列表元素非法能跳过，标量却是裸强转：`"mpvFullscreen": "yes"` 抛 `TypeError` 被吞成 `damaged`，媒体库、播放器、标签知识、收藏、已看完全部陪葬。与 NamingRules「写坏了要拦住或回落默认，不许拖崩扫描」的口径不完全一致。

   修法：标量读取改类型容错 (`json['x'] is bool ? json['x'] : 默认值`)，至少让 `namingRules` 每个字段独立回落默认。已修：AppSettings / RecentPlay / LibraryConfig / WatchedMark / NamingRules 的标量字段全部改成类型容错读取，写坏的字段按「当没有这个键」回落默认值，namingRules 逐字段独立回落；新增用例断言坏字段不拖垮整份，其好字段原样保留 (revert 实测会红)

7. **【已完成】`RecentPlay` 记的可能是被过滤掉、没播的那一集** (lib/state/player_controller.dart:242-253)

   `PlayerLauncher.play` 会滤掉已不存在的文件，播放记录却写请求的第一集。弹弹 play / 系统默认档下 `RecentPlay` 是唯一续播依据，续播会指向死文件，再被二次过滤后跳到下一集，与用户预期差一集。

   修法：让 `PlayResult` 带上实际起播的文件路径，`RecentPlay` 记它。已修：PlayResult 新增firstPlayedPath，三家启动器回传实际交出去的第一条，播放记录按它落（找不到才退回请求的第一集）；新增两条用例分别钉住过滤回传与记录两头，旧代码上实测会红)

8. **【已完成】海报墙每卡每次 build 同步重算 watch_later 目录指纹** (lib/screens/home/poster_wall.dart:90 → lib/state/player_controller.dart:367-377 → lib/services/watch_later_store.dart:93-113)

   签名无缓存，一屏 15 张海报每次重建就跑 15 遍 `listSync` + 15×N 次 `statSync`，全在 UI 线程 (N 为 watch_later 条目数，连播用户轻松几百条)。

   修复方向 (已定)：**PosterWall 批量预计算** —— 每次墙 build 只算一次全部续播点，传进各卡。已修：PlayerController 新增resumePointsFor（取一次快照，整批算完），海报墙与继续观看条改走去；用例数目录指纹次数（单帧量出的上限是3次，旧代码六张卡实测6次）)

## 测试与脚本

9. **【已完成】「出错 = 红」零 UI 测试** —— 渲染在 settings_libraries.dart:81,89-97,117-122 与 home_screen.dart:58-63，「优先级为出错 > 停用」的分支顺序一旦被调换没有任何用例会红。已补两条：设置页断言 folder_off + 红色且优先于停用的灰、原因文字同色；首页断言红色警示条与扫描原因 (library 路径指向不存在的目录走真实扫描器)。
10. **【已完成】`coverThumbCacheWidth` 无测试** —— 封面条缩略图的独立解码宽度 (app_theme.dart:175) 谁改回 `coverCacheWidth` 不会被发现，补断言。已补：详情页封面条逐张断言 `cacheWidth` 用 `coverThumbCacheWidth` 且与 `coverCacheWidth` 不同值。
11. **【已完成】「切封面时不清空旧背景图」无测试** (detail_backdrop.dart:49-50) —— 清掉会闪纯底色，补用例钉住换封面期间旧背景仍在。已补：换封面时新图未就绪 (load 回 null) 断言旧图仍在、空路径仍显式清空 —— 谁在 `_load` 开头清 `_backdrop` 这条会红。
12. **【已完成】详情页封面预热推迟 400 ms 无测试** (detail_screen.dart:289-308) —— 延时被删掉或改成并发烤没有任何用例会红。已补：`CoverBackdropLoader.debugPrefetchOverride` 测试缝 (仿 `debugSkipMediaImageLoading` 口径)，断言 399 ms 前不烤、到点整版一次、同一版不重复。
13. **【已完成】`watchLaterNotice` 首页横幅无 widget 测试** (home_screen.dart:69-74) —— 改回静默跳过在界面侧发现不了；对照 `configNotice` 有 home_flow_test 覆盖。已补：注入只出固定快照的 `WatchLaterStore` 替身 (不动真 %APPDATA%)，断言横幅图标、个数与「解读不了」文案。
14. **【已完成】`mpv_launcher` 的 PE 头解析与 `where.exe` ANSI 解码零单测** (mpv_launcher.dart:106,298) —— AGENTS 特意点名「别顺手统一」的两处逻辑，参照 `image_header_test.dart` 用构造字节钉住。已补：构造最小 PE 钉住 Subsystem 判定与各截断边界，中文临时目录 + PATH 前置钉住 ANSI 回环 (改回 UTF-8 解码会红)；`_where` 更名 `whereExecutable` 加 `environment` 测试缝。
15. **【已完成】`utils/smoke_shell.ps1` 的 `-Build` 是死参数** (smoke_shell.ps1:9-10,159) —— 文档与报错文案都提它，但无顶层 `param()` 也无调用 `build.ps1` 的代码。补实现或删文档。已补实现：顶层 `param([switch]$Build)`，传入时先跑 `utils\build.ps1` (照 install.ps1 的子进程调法)；带 / 不带 `-Build` 各跑一遍冒烟全绿。
16. **【已完成】`drop.ps1` 失败重跑会把上一轮残留的 `Setup.*` 打进新包** (drop.ps1:82-108) —— 7z 之前先删 `dist\Setup.*`，否则「三件产物」守卫被旧产物蒙混过关。已在打包前清掉 `Setup.*` (只删这三件，不动 exe 与 data)，临时目录实证清理范围正确。
17. **【已完成】`test.py` 抖动判据会把真悬挂误诊为环境问题，且无超时看门狗** (test.py:120-130,172-177) —— 硬约束违规的症状与 flutter_tester 崩溃完全相同；三连挂输出里补一句「挂点固定在同一用例时优先怀疑真实悬挂」，并给套件加超时兜底。已补：重试耗尽时自动比对各轮挂点 (固定改口提示真实悬挂、漂移才按抖动报)，单轮 300 秒看门狗超时杀进程树重来 (1 秒超时实测能杀、无残留进程)。
18. **【已完成】`test_helpers` 只集中 9 个注入点里的 3 个** (test/test_helpers.dart) —— `playHandler` / `detectHandler` 等 6 个靠 13 个套件各自手写样板，漏配会真跑 `where.exe` / `reg.exe` 或真拉起播放器 (transition_performance_test 已处于漏配 `playHandler` 的状态)。收敛出 `fakeMpvDetect` / `fakePlay` / `fakeFingerprint` / `fakeDandanplayProbe` 与组装器。已收敛：`testAppState` 组装器九点全有安全默认值，30 处手写构造全部迁完 (含 transition_performance_test 补上播放替身)。
19. **【已完成】12 个 widget 套件不注入 `watchLaterStore`** —— 同步枚举开发者真 `%APPDATA%\local_media_center\watch_later`，靠路径不匹配保证确定性，属巧合稳健。测试默认注入空替身。已补：`FakeWatchLaterStore` (只回固定快照、不碰磁盘) 作为 `testAppState` 的默认值，全部套件经组装器拿 `AppState` 后一律不再读真目录。
20. **【已完成】系列级排序次序无断言** —— `SortMode` 四档只测了落盘恢复，比较器的「排完是什么顺序」没有用例。已补 `test/catalog_sort_test.dart`：抽出 `CatalogController.comparatorFor` 测试缝，四档各钉一条完整顺序 (样例的标题序与年份序、年份序与修改时间序互相交叉，接错比较器就会红)。
21. **【已完成】`windows/runner_tests/CMakeLists.txt:23-25` 注释与现实相反** —— 注释说 shim 用 `FLUTTER_DESKTOP_LIBRARY` 宏转发，实际是只声明两个入口、普通链接 (宏转发实测 LNK2019)。订正注释，免得后人改回去踩同一个坑。已订正：写明 shim 只声明两个入口、普通链接，并记下 `FLUTTER_DESKTOP_LIBRARY` 转发会 LNK2019。

## 低危

22. **【已完成】watch_later 头部为 `#` 的空路径条目逃过 `unreadableCount`** (watch_later_store.dart:172-175) —— 空路径归 `_UnreadableEntry`，仅 `'redirect entry'` 归 redirect。已修：空路径改归 `_UnreadableEntry`，只有 `'redirect entry'` 算 redirect；用例断言两条空路径条目计 2 (旧代码计 0)。
23. **【已完成】`fingerprintOf` 入口路径带尾部分隔符时相对名多截一个字符** (library_scanner.dart:359,433) —— 入参先裁掉尾部分隔符再算 `rootLength`。已修：`path` 先 `replaceAll(RegExp(r'[\\/]+$'), '')` 再 +1；用例断言带 / 不带尾分隔符的指纹相等 (旧代码两个哈希不同)。
24. **【已完成】`[11.5]` 小数集数排序退化为 11** (episode_name_parser.dart:126-131) —— `numberValue` 换 `double` 或把小数部分拼进排序键。已修：`numberValue` 改 `double?` 并按整段原文解析 (`[11.5]` 记 11.5，解不出才退回捕获组 1，非有限值按没取到)，fromJson 改 `toDouble()` 兼容旧缓存；用例钉住 `[11.5]` 的数值与 11 → 11.5 → 12 的次序 (旧代码记 11)。
25. **【已完成】前导日期月份不校验** (folder_name_parser.dart:83-85) —— `[1995.99]` 会出 `1995.99` 角标，月超出 1..12 时置 null。已修：月不在 1..12 一律置 null (角标只留年份)；用例钉住 99 / 13 / 00 / 0 四种写法 (旧代码月字段原样带出)。
26. **【已完成】`mpv_launcher.versionLine` 的 doc 注释整段复制了两遍** (mpv_launcher.dart:366-370) —— 删重复段。已修：`allowMalformed` 那段删掉重复的第二份。
27. **【已完成】`CoverBackdropLoader` 缓存三处生命周期毛刺** (cover_backdrop.dart:54,62-69,93-101) —— ① FIFO 非 LRU、命中不重排；② 同 path 并发 `load` 后写覆盖先写且不 dispose，泄漏一张图；③ `clearCache` 只清表。与高危 #1 同根，一并处理。已修：① 命中重排 (驱逐改按最久没用)；② 加在途表并发共用一份烤图 (不再烤两次、也就没有没人认领的那张)；③ `clearCache` 连在途一起清 + 代数守卫，在途的烤图不写回 (与驱逐同口径：不 dispose、交 GC，注释写明)。三条用例分别钉住，旧实现实测全红。
28. **【已完成】`MediaSeries` 对空 `versions` 无守卫** (media_entry.dart:192-193,256-258) —— 构造器加 `assert(versions.isNotEmpty)` 或 `reduce` 换 `fold`。已修：构造器加 `assert(versions.isNotEmpty)`，顺手把构造器改成非 const (`versions.isNotEmpty` 不是常量表达式，const 构造器里写不了断言，唯一一处 const 调用点在 scroll_performance_test)；新增 `test/media_entry_test.dart` 钉住空列表抛断言 (旧代码静默构造成功)。
29. **【已完成】`AppSettings.withRecent` 按 `episodePath` 去重区分大小写** (settings_store.dart:192-203) —— 与 `normalizeWatchLaterPath` 的口径统一，比较前小写。已修：去重键取 `episodePath.toLowerCase()` (Windows 路径不分大小写，大小写不同算同一集)；用例钉住大小写不同的两条只剩最新一条 (旧代码留两条)。
30. **【已完成】`SettingsStore.save` 兜底分支的二次 rename 可不被吞地抛出** (settings_store.dart:511-520) —— 整个 fallback 包进 try，与 `FileScanCacheStore.save` 对齐。已修：先删后改整段包进 `try / on Object` 并 `debugPrint` (save 不往调用方抛，内容还在临时文件里)；用例用「config.json 是个目录」逼两次改名都失败，断言不抛且临时文件还在 (旧代码抛 `PathAccessException`)。
31. **【已完成】`LibraryScanner.scan` 与 `scanSync` 近乎整段重复** (library_scanner.dart:125-218) —— 抽共用骨架，改一处忘另一处会分叉。已修：编排 (跳过停用 / 上下文指纹 / 旧条目表 / 报告组装) 抽进 `_plan` / `_workOf` / `_toReport`，`_scanOneLibrary` 改收单个 `_ScanWork` 纯数据记录 (判据表不再在两处各摆一遍参数)，两条路只剩「一个媒体库怎么跑」一行不同；走真 isolate 的 `scan` 与走 `scanSync` 的套件各跑一遍全绿。
32. **【已完成】`startDetached` 回退路径不排空子进程 stdout/stderr** (utils/detached_process.dart:26-33) —— 回退用 `ProcessStartMode.inheritStdio` 或显式排空。已修：回退改 `inheritStdio` (normal 会把 stdio 接成没人读的管道，管道一满子进程把自己堵死)；加 `debugProcessStarter` 测试缝，三条用例钉住「detached 只试一次」「回退必须是 inheritStdio 不是 normal」「两档都失败时带原因回来」(改回 normal 实测会红)。
33. **【已完成】`defaultEpisodeNoisePattern` 短词无边界会吞正常标记** (naming_rules.dart:74-77) —— 默认值语义不许改，仅报备；新增判据时给短词补 `\b`，改动需过 `naming_rules_test` 逐字节对照。已报备：默认值一个字节不动，风险 (子串匹配吞掉 `[Scans]` 这类标记) 与「新增判据补 `\b`、改动过逐字节对照」的规矩写进该常量的文档注释。
34. **【已完成】`FocusableCard.onFocusChanged` 的文档与实现相反** (focusable_card.dart:88-92) —— 实际受 `highlightMode` 门控，订正注释并写明「鼠标点击路径请在 onTap 里直接换预览」。已修：注释改写成「与焦点环同一条门控」(接的是 `onShowFocusHighlight`，鼠标按下后模式变 touch 就不再上报)，并写明鼠标点击要走 `onTap`。
35. **【已完成】`openInExplorer` 的 `Process.run` 未 await、无错误兜底** (detail_hero.dart:339-343) —— 照 `player_controller.dart:276` 的 `unawaited(...)` 收口。已修：`unawaited(_runExplorer(path))` + `try / on Object` 里 `debugPrint`，启动失败不漏进 zone；加 `debugExplorerRunner` 测试缝 (只替换「启动进程」一步)，用例注入抛异常的替身断言不抛、不漏未处理异常 (摘掉 catch 实测会红)。
36. **【已完成】停用库胶囊用 `Opacity(0.5)` 压暗且仍可点选** (home_bars.dart:43-47,102-103) —— 点停用库会造出 catalog_controller 明确拒绝的「过期选择」，琥珀金描边出现在停用物上。改 `textSecondary`、`onTap: null`，去掉 `Opacity`。已修：停用库的胶囊 `onTap` 传 null (顺带 `mouseCursor` 改 basic)，文字走 `textSecondary`，`Opacity` 整层删掉，且 `active` 判定加 `&& !dimmed` 让琥珀金不落停用物；两条用例分别钉住「点不动」与「不挂琥珀金」，旧代码实测都会红。
37. **【已完成】五个 StatefulWidget 其实无任何状态** (poster_card.dart:56、detail_episodes.dart:92、detail_versions.dart:66、home_bars.dart:84、continue_watching.dart:107) —— 改回 `StatelessWidget`。已修：`PosterCard` / `EpisodeTile` / `_VersionChip` / `_LibraryChip` / `_RecentCard` 五个 State 子类只有 build，逐个改回 `StatelessWidget` (`widget.x` 改 `x`，PosterCard 里与字段同名的解析局部改叫 `shown`)；纯重构不改行为，八个相关套件逐个复跑全绿 (连挂按抖动重跑)。
38. **【已完成】详情页 `_MetaRow` 用不可换行的 `Row` 排多段文本** (detail_hero.dart:277-320) —— 窄窗口长字幕目录名会溢出，改 `Wrap` 或 `Flexible` + 省略号。已修：改 `Wrap` + 每段自带分隔圆点 (`_MetaItem`，文本 `maxLines: 1` + 省略号)，优先换行、单段比整行还宽才截断；新增 `test/detail_hero_test.dart` 用 500 逻辑像素窗口 + 长字幕目录名断言不溢出 (旧 `Row` 实测 overflow 12 px 以上)。
39. **【已完成】「继续观看」缩略图 `cacheWidth: 120` 魔法数** (continue_watching.dart:148) —— 挪进 `AppTheme` 成命名常量或复用 `coverThumbCacheWidth(context)`。已修：收成 `AppTheme.recentThumbCacheWidth` (值不动，仍是 120，注释写明为何不随 DPR 算：横向封面按高度撑满，38 × DPR 反而不够)，`cover_alignment_test` 改按常量定位。
40. **【已完成】当前版本无封面而主版本有时，Hero 海报与背景图不同源** (detail_screen.dart:105-108、detail_hero.dart:82) —— `cover` 判空回退到 `series.cover` 后再传 `DetailBackdrop`。已修：detail_screen 里 `entry.covers.isEmpty` 时改取 `series.cover` (Hero 侧本来就回退它)，背景与海报同源；用例用「Thumbs 空目录」的第二版本切过去，断言两边都是主版本那张 (旧代码背景为 null)。
41. **【已完成】`PlayerController.detect()` 无并发护栏** (player_controller.dart:128-148) —— 快速切换播放器时旧结果覆写新结果，记请求序号丢弃过期结果。已修：`_detectRequest` 序号，每段 `await` 之后先查「我还是不是最新一轮」，过期直接 return (连 `notifyListeners` 都不发)；两条用例分别钉住过期的探测路径与过期的控制台检查结论 (旧代码实测被旧值覆盖，撤掉护栏会红)。
42. **【已完成】「成功绿 / 出错红」魔法色跨文件重复** (tag_chip.dart:12、settings_player.dart:551、welcome_pane.dart:143、home_screen.dart:60、settings_libraries.dart:81) —— 收进 `AppTheme.okColor / errorColor`。已修：两支色只在 `AppTheme` 定义一次，五处全部改引用 (settings_libraries 的本地 `_errorColor` 别名一并删掉)；`app_theme_test` 两头守 —— 色值本身 + 扫 `lib/` 不许再出现这两支字面颜色，另断言 `tagColorOf(TagKind.group)` 与引导页对勾都指到 `okColor`，既有「出错 = 红」用例改按 `AppTheme.errorColor` 断言。
43. **【已完成】`MediaImage.opacity` 参数无任何调用方** (media_image.dart:26,48-53) —— 留作约定出口或删掉并同步 AGENTS 措辞，二选一，别停在「文档有、代码无」。已修 (与用户确认走删掉)：参数与 `Image.opacity` 传参一并删掉，AGENTS 那条改成「压暗算进像素里」(Mica 管线就是把对比度与黑遮罩烘焙进小图的)。
44. **【已完成】`WatchedController._drain` 可能在 dispose 后 `notifyListeners`** (watched_controller.dart:135-158) —— 加 `_disposed` 标志短路；同类：detail_screen 的 400 ms 延时 `prefetchAll` 页面销毁后仍会烤图。已修：`WatchedController` 加 `_disposed` (dispose 置位，`_drain` 的循环与收尾通知都短路，读盘该做完还是做完)；详情页延时回调先看 `mounted`，页面没了就不烤。两条用例分别钉住「dispose 后才读完指纹不通知」(旧代码把 ChangeNotifier 的已销毁断言漏进 zone) 与「400 ms 内退出详情页不再预热」(旧代码实测还会调预热)。
45. **【已完成】`LibraryController.unknownTags` / `scannedTagTexts` 每次 build 全量重扫标签** (library_controller.dart:311-335) —— 按 `_report` 实例身份记忆化，照 `CatalogController` 的做法。已修：`_scanTagIndex` 按 `_report` 实例身份记忆化 (含未归类标签的排序，免得每次 build 走一遍 TextCollator 的 FFI)，两个 getter 变成 O(1)；用例断言同一份报告里反复取是同一实例、换了报告才重算 (旧代码每次都是新实例)。
46. **【已完成】`build.ps1` 未探测 flutter 是否在 `Path`** (build.ps1:37) —— 缺失时抛裸异常，补中文友好提示，与其它脚本口径一致。已修：编译前先 `Get-Command flutter` 探测，缺了给中文提示 `exit 1` (照 drop.ps1 对 7za.exe 的口径)；两条路各冒烟一次 (断 PATH 时打人话并退 1、正常 PATH 下探测命中)。
47. **【已完成】`install.ps1` 用 `powershell.exe` (5.1) 跑子脚本而非常用的 `pwsh`** (install.ps1:21,29) —— 现状因 BOM 安全，但与日常口径不一，子脚本用上 PS7 语法会静默炸；确认后统一。已确认：**保持 powershell.exe 不动** (与用户确认过)，宿主与「子脚本不许用 PS7 语法」的理由写进脚本头部注释。
