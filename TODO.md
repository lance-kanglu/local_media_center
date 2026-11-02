# TODO

2026-11-02 那一批待办已在 **v1.52** 全部完成，条目已删除。

以下是 v1.52 收尾后的一次全库质量审查留下的待办 (services / models / state / screens / widgets / 测试与脚本 / 文档一致性)，按「值不值得改」分三档。只列要做的；被明确排除的写在下面，免得下次又被当成问题提一遍。

## 一、正确性缺陷 (用户能感知，值得先修)

1. ✅ **扫描缓存丢 `reusedEntryCount`，冷启动时「新增入口」虚报为全部入口数**：`LibraryScanResult.toJson` 不写这个字段、`fromJson` 也不还原 (`lib/models/media_library.dart:236-298`)，而 `ScanReport.newEntryCount = totalEntries - reusedEntryCount` (`:339`)。缓存载入后 `reusedEntryCount` 恒为 0，于是每次开程序、后台重扫完成之前，首页顶栏的「N 个新增入口」里 N 就是入口总数。`fromJson` 连 `parseContext` 都认真还原了，唯独漏它。补进 JSON 往返即可。

2. ✅ **按首播排序在「同年同月」时返回 0，违反自己注释里的全序约定**：`_byYearAsc` / `_byYearDesc` (`lib/state/catalog_controller.dart:335-370`) 注释写「其次按月，最后按标题」，实际同月即 `return 0`，`_byTitle` 只在双年份缺失分支才用上。同一季度首播的一簇作品互相 tie，相对顺序退化为分组插入序，增删作品或重扫后墙内顺序可能整体重排。`TextCollator` 自己都为等值补了 tie-break，这两处破坏了同一条约定；`_byTitle` 对同名不同年份的重制版也返回 0。month 比较为 0 时落到标题、标题再以 `series.id` 兜底。

3. ✅ **首页 build 里做同步磁盘 I/O，且 `watchLaterNotice` 同一帧求值两次、第二次强解包**：`lib/screens/home_screen.dart:71-76` 先 `!= null` 判空再 `!`，两次独立求值之间若 mpv 正好写完 watch_later 条目 (常态场景)，第二次可能拿到 null → 空断言崩溃。底层 `WatchLaterStore.signatureSync()` 每次都是 `existsSync + listSync + 每条一次 statSync` (`lib/state/player_controller.dart:459-474`)，指纹本身没被缓存，首页一轮 build 至少跑 4 轮 (notice ×2 + 海报墙 + 继续观看)。先把 getter 存进局部变量消掉双次求值；再把「指纹 + 快照」按 notify 周期整份缓存，别在 build 里重算。

4. ✅ **详情页选集按下标打 key，切版本时状态串台**：`key: ValueKey<String>('episode-$i')` 与 `_episodeFocusNodes` 按下标持有 (`lib/screens/detail_screen.dart:63,257,266`)。切版本后第 i 集的 Element/State (悬停态、播放图标动画进度、焦点节点) 原样接盘给另一集；焦点停在第 5 集时切到 2 集的版本，节点连焦点一起掉出树，预览与焦点环错位。`continue_watching.dart` 已经用身份 key 修过同一类「槽位接盘」，这里漏了。key 与焦点节点都按集身份 (路径或 `dirPath|i`) 来。

5. ✅ **`CoverBackdropLoader` 的 `ui.Codec` 从不 dispose**：`lib/services/cover_backdrop.dart:158-163` 里 source / baked / blurred / picture 都有 dispose，唯独 `instantiateImageCodec` 返回的 codec 没有 —— 没人持有它，与「图被 widget 持有所以交给 GC」的论述不是一回事。详情页连切封面时原生解码器堆积。`finally` 里补 `codec.dispose()`。

6. ✅ **`bakedGradient` 的缓存键只用 `hashCode`，碰撞即串图**：`lib/widgets/baked_gradient.dart:25-38` 拿 `Object.hash(...)` 当 Map 键，没有等值校验，两组不同渐变散列撞上时后到者拿到先到那张图 (海报渐隐/占位底色画错且不可复现)。改用 `(LinearGradient, int, int)` record 作键，或桶里存原对象比 `==`。

7. ✅ **`clearCache()` 与在途烤图之间会误删新挂的 Future**：`cover_backdrop.dart:102-104` 的 `finally` 无条件 `_inFlight.remove(path)`，`clearCache` 清表后新 `load` 挂的同 key Future 会被旧 Future 的收尾删掉，导致再起一份并行烤图。`finally` 里只在 `identical(_inFlight[path], self)` 时删。

8. ✅ **`PlaybackConfirmation.expect` 静默覆盖上一条待确认记录**：`lib/services/playback_confirmation.dart:33-39` 单槽 `_pending`，第二次播放直接顶掉第一次的 record，那条播放记录永远不落盘 (Android 上两次「交给系统播放」间隔内发起第二次就丢)。改队列，或覆盖前按 `dedupeKey` 语义先决定哪条该留，别无声丢数据。

## 二、应该修 (潜在缺陷 / 测试缺口 / 约定违背)

9. ✅ **平台判定绕过 `AppPlatform`**：`lib/services/mpv_launcher.dart:99`、`lib/services/dandanplay_launcher.dart:183`、`lib/screens/detail/detail_hero.dart:401` 直接读 `Platform.isWindows`，`debugSetAndroid` 覆盖不到，相关分支无法在 widget 测试里验。统一换 `AppPlatform` (`text_collator.dart:45` 那处有 FFI 取舍的注释，可留)。

10. ✅ **JPEG SOF 尺寸读取过严一格**：`lib/services/image_header.dart:157-161` 最大访问下标是 `index+6`，合法条件是 `index + 7 <= bytes.length`，守卫却写 `index + 7 >= bytes.length` —— SOF 恰好贴着读窗边界时误判截断，封面读不出宽高比、裁切退回居中。改 `>`。

11. ✅ **同一文件多个数字方括号时「最后一个赢」**：`lib/services/episode_name_parser.dart:153-163` 循环里 `number` 被后一个覆盖，`某番 [01][02].mkv` 静默解析成第 02 集。first-wins 或记一条冲突标记更安全。

12. ✅ **`_scanOneLibrary` 的错误返回路径丢掉已积累的指纹与诊断**：`lib/services/library_scanner.dart:592-609` 两个出错返回只带 entries/error，`entryFingerprints`、`unreadableDirs`、`skippedVideoDirs`、`reusedKeys` 全回落空值 —— 一旦走到，部分入口静默消失 + 诊断清零。错误路径也从 `context` 带全。

13. ✅ **三个控制器缺 `_disposed` 守卫**：`library_controller.dart:207-211,237-247` (扫描回调与补扫递归)、`player_controller.dart:180` (探测 await 之后)、`settings_controller.dart:38,44` 都会在跨 await 后 `notifyListeners()`；`watched_controller.dart:54` 已经用 `_disposed` 防同一问题，没贯彻到全部。应用退出 / 测试 teardown 时 debug 断言崩溃。统一补守卫。

14. ✅ **`MpvLauncher.detect()` 整条探测链无单测**：`test/mpv_launcher_test.dart` 只测 `buildArguments / versionLine / subtitleDirsFor / isConsoleSubsystem / whereExecutable` 单个原语，`detect()` 的「preferred 回退 → where → 常见安装位置 → mpv.com 换 mpv.exe」分支零覆盖 (设置页「自动」定位不到 mpv 是最常见故障点)。给文件存在性判定与候选环境留注入缝，补分支用例。顺带把 `_verifyMpv` 起真进程的路径也改成可注入 handler，与弹弹 play 的「验证」对称。

15. ✅ **两处纯状态逻辑零测试**：① `CatalogController.openTarget` 的「路径精确 → 目录名 → 标题模糊」三级回退 (`catalog_controller.dart:200`，`startup_arguments_test` 只测参数过滤)；② 删媒体库链路 —— `AppState.removeLibrary` 的「被删的库若正被选中先撤选择」守卫 (`app_state.dart:169-176`) 没有任何断言，正是 AGENTS 点名的故障形态。两条都能靠 `testAppState` 现成链路补，成本很低。

16. ✅ **Android 上不复活 watch_later 的提前返回无断言**：`player_controller.dart:462` 那句 `if (AppPlatform.isAndroid) return const WatchLaterSnapshot();` 是 AGENTS 承诺的行为，没有用例钉住。注入会「一调用就炸」的 WatchLaterStore，断言续播仍从 RecentPlay 得出。

17. ✅ **`MainActivity` 选择器挂起时 `MethodChannel.Result` 可能永久不回**：`android/app/src/main/kotlin/com/lmc/localmediacenter/MainActivity.kt:26-27,173-211` 把 Result 存在 Activity 字段里等 `onActivityResult`；Activity 被销毁重建后 `folderResult == null` 直接 `return`，Dart 侧 Future 永不完成、「添加媒体库」永久卡住。`onCreate` 检测 pending 时回 `error("picker_lost")`，或 Dart 侧给 picker 加超时。顺带：`copyToCache` 拷进 `cacheDir/imports` 的导入副本 (`:264-276`) 没有任何清理路径，长期缓慢累积。

18. ✅ **`WM_DPICHANGED` 后 `scale_factor_` 不更新**：`windows/runner/win32_window.cpp:149,228,207-215` —— 只在 Create 时赋值，拖到别的 DPI 屏后最小窗口尺寸仍按旧尺度钳制，AGENTS/README 承诺的 960 × 600 下限在混 DPI 多屏下不成立。在 `WM_DPICHANGED` 里重取窗口 DPI。

19. ✅ **AGENTS「界面约定 (有测试守着)」段内有条目实际无测试**：① 「会换行的按钮组用 Wrap」没有窄窗溢出用例；② 「字体许可与关于声明必须保留」没有断言 `assets/fonts/LICENSE-HarmonyOS-Sans.txt` 存在、关于正文含字体声明。各补一条廉价用例，或把两条移出该段。顺带：同段说「详情页四个操作按钮」，实际是五个 (含「收藏」)，README 已写五个。

20. ✅ **其余测试缺口 (按性价比)**：搜索 `_matches` 的五路命中只测了标题与标签 (`catalog_controller.dart:265`)；`resolveAppDataDirectory()` 的 APPDATA/回落分支全靠真机 (`settings_store.dart:514-528`)；封面条缩略图键盘不可达 (`detail_covers.dart:144-149` 只有 MouseRegion/GestureDetector) —— 要么套 `FocusableCard`，要么像标签胶囊那样写注释声明产品豁免。

21. ✅ **扫描热路径反复编译正则**：`baseNameOf` 每次调用编 2 个 (`lib/models/media_library.dart:88-95`)、`normalizedTitle` 每次 2 个 (`lib/models/media_meta.dart:123-128`)、`_splitTrailingNumber` 在封面排序比较器里被 O(n log n) 次调用 (`library_scanner.dart:1130-1141`)、指纹捕获每次 1 个 (`:688,1308`)。全量扫数千文件是数万次正则编译，与 v1.52「I/O 砍半」的方向相反。都提成 `static final`；`baseNameOf` 直接手写分隔符扫描。

22. ✅ **`ScanIssueKind.fromOsErrorCode` 两套错误码硬合并**：`lib/models/media_library.dart:118-130` 把 `1/5/13` 一律判 `permissionDenied`，但 Windows 上 `1` 是 `ERROR_INVALID_FUNCTION`、`13` 是 `ERROR_INVALID_DATA` —— 诊断面板把用户引去开权限，真实原因无关。按平台分流两张码表。

23. ✅ **`settings_naming` 的「应用」绕过主题的 `_InsetRoundedRectangleBorder`**：`lib/screens/settings/settings_naming.dart:222-232` 用 `RoundedRectangleBorder` 覆盖主题形状，与全应用其它实心按钮差一圈 1 像素色块，注释里「让它和『添加』的描边外框一样高」的理由不成立 (`_InsetRoundedRectangleBorder` 的 `dimensions` 为零，内缩不动布局高度)。删掉 override 走主题。

## 三、可以顺手改 (可维护性 / 小刺)

24. ✅ **重复实现收口**：FNV-1a 64 有两份 (`library_scanner.dart:710-720` 与 `video_fingerprint.dart:69-101`，都是跨版本持久化契约，漂移即事故)；方括号分词器两份 (`folder_name_parser.dart:150-178` 与 `episode_name_parser.dart:247-278`，只差未闭合尾括号的处置)；`folder_picker.cpp:32-41` 的 UTF-16→UTF-8 是 `utils.cpp:50 Utf8FromUtf16` 的第二份分叉实现，且写入长度含 NUL 槽，脆弱。各抽一份。

25. ✅ **`_coverExtRank` 的优先级表复制了 `imageExtensions`** (`library_scanner.dart:1107-1124` vs `:241-250`)：加新格式不会跟着长，静默变最低优先级。从集合派生或加一致性断言；顺带把 106 行的 `_findCovers` 拆成编号组 / 常见名两个私有函数。

26. ✅ **`NamingRules.fromJson` 分不清「键缺失」与「用户清空」** (`naming_rules.dart:184-186`)：空列表被吞成默认兜底，用户想禁用一切兜底规则做不到。区分两种语义。

27. ✅ **杂项**：`dropdown_indicator.dart:6-8` 注释仍说首页排序是 `PopupMenuButton` (实为 `ControlDropdown`)；AGENTS 项目结构写「四个领域控制器」实为五个 (watched 已存在)；「继续观看」标题行的「清空记录」是无图标的 `TextButton`，与「标题行动作按钮统一 TextButton.icon」不一致；`utils/build-droid.cmd` 缺 flutter 依赖检查与编译失败提示 (与 .sh 不对称)；`android/app/build.gradle.kts:46-52` key.properties 缺键时抛 Kotlin NPE 而非中文提示；`windows/runner/main.cpp:28` `CoInitializeEx` 返回值未检查；`tool/generate_pinyin_table.py:85` / `generate_icon.py:104` 未钉 `newline='\n'`，重新生成会造成整文件行尾 diff；`utils/smoke_shell.ps1:86` `GetWindowLongPtrW` 返回类型声明成 `int`。

28. ✅ **文档漂移**：CHANGELOG 近两版条目数字堆到 6~8 个、把判据正则写进条目，违背自家「一句结论 + 一两个关键数字 + root cause 一段内、判据下沉测试注释」的约定 (`CHANGELOG.md:11,34`)；AGENTS.md 已 273 行，越过自己写的「229 行就该拆」阈值 —— 下次动它时先把工具脚本/打包细节挪去独立文档或测试注释，回到阈值内。

## 已排除 (2026-11-02 确认，不要再提)

- **解析器扩方言**：`EPxx` / `SxxExx` / 点分 `某番.01.1080p` / 全角括号与全角数字 / 中文数字。本工具面向「整理好的私人收藏」，没整理好的库识别不出来是预期。
- **Android 集内续播 / 播放队列**：不内嵌播放组件的前提下没有解，属已知取舍。
- **界面小刺**：首页统计默认显示遥测、排序下拉不标当前选中、内部存储的媒体库名为 `0`、长按手势在界面上无提示 —— 均不改，最后一条只进文档。
