# TODO

## 待办

### 2026-11-04 代码质量审查

覆盖 services/models、state/screens/widgets、测试、平台边界四块；`flutter analyze` 零告警。下面只列**核对过源码、值得改**的，按「出事时的代价」排序；整体质量结论是上乘 (扫描器、状态层纪律、测试卫生都在同类项目之上)，短板集中在持久化的失败路径、凭据暴露面与「按钮背后的行为」没测。

**高**

1. [x] **WebDAV 重定向原样转发 Basic 认证头** (`lib/services/webdav_client.dart:139`、`:346`)：手动跟 3 跳重定向，每跳都无条件带 `Authorization`，主机变了也不剥；`_acceptCertificate` 的同主机检查只在「证书非法」时才被调用，持合法证书的第三方主机跳转完全放行 —— 一条 302 就能带走密码，`usesCleartextTraffic="true"` 下 http 端点更是明文过网。修：目标主机或协议变化时不发 `Authorization`，http 基址在设置页给明文警告。

**中**

2. [x] **一条坏字段废掉整份数据** (`settings_store.dart:445` 的 `as num?`，`media_entry.dart:127`、`media_episode.dart:53`、`media_library.dart:205` 同款裸强转)：手改 `config.json` 把 `version` 写成 `"11"` 就抛 `TypeError` → 整份判损坏 → 按默认启动，媒体库 / 收藏 / 已看完全部陪葬；与本文件「一个字段写坏不该整份配置判损坏」的口径自相矛盾。scan_cache 侧一条坏字段让整份缓存作废 (全量重解析)。修：标量读取走 `_readString` / `_readBool` 同款判别，列表条目坏的跳过、好的留下。
3. [x] **原子写入的「先删备份再改名」有交错窗口** (`settings_store.dart:580`，`sync_store.dart:368` 同款)：`backup.delete()` 成功而 `file.rename(backup)` 失败时旧备份已没；随后 `temp.rename` 在 Windows 上必失败、走「删主文件再改名」兜底，两步全失败就是主文件与备份尽失，而 `load()` 不认 `.tmp`，最后一次保存的内容无人认领。修：改「主文件先改名进备份位 (失败即中止，不动旧备份)」，`load()` 两者都读不出时兜 `.tmp`。
4. [x] **`dir.create` 落在 try 之外，破坏「写失败不抛」的契约** (`scan_cache.dart:91`，`sync_store.dart:354` 同款)：目录创建失败的异常直抛进 `rescan` 的 catch，把**已成功**的扫描报成「扫描失败」(`library_controller.dart:239`)，还跳过其后的缺 Thumbs 诊断汇总；`sync_controller` 的保存链路同理。修：挪进 try，失败只记日志。
5. [x] **Android 方法通道异常逃逸 → Dart 悬挂 + 选择器卡死** (`MainActivity.kt:115`、`:216`)：`pickFolder` / `pickFile` / `openFile` 只 catch `ActivityNotFoundException`，`SecurityException` 等逃出后 reply 不发出 (Dart 侧 `ShellOpen` 无超时，Future 永久悬挂)，且 `pendingFolderResult` 已赋值不清 → 此后所有选择永远回 `busy`。修：catch `Exception` 并 reply，照 `openAllFilesAccessSettings` 的口径。
6. [x] **`onActivityResult` 裸调 `result.success/error`** (`MainActivity.kt:247`)：跨 Activity 重建后拿到的是旧引擎的 Result，直接回复会抛 `IllegalStateException` (同文件 `replyPending` 自己都包了 try/catch)。修：统一走 `replyPending`。顺带 `pending*Result` 静态持有整个引擎引用 (`:453`)，无兜底过期清理。
7. [x] **命名规则表单与配置双源，会被反向覆盖** (`settings_naming.dart:32`、`:117`)：六个 `TextEditingController` 只在首帧 `_fill` 一次，而 `namingRules` 是同步类别 (`sync_snapshot.dart:19`) —— 后台同步写入后打开着的表单仍是旧文本，点「应用」把旧判据写回、顶掉另一台设备刚同步来的规则，还触发重扫 + 上传。修：照同文件 `TagKnowledgeSection` 每次 build 对齐，或检测外部变化时重新 `_fill`。
8. [x] **`rescan` 的通知缺 `_disposed` 守卫** (`library_controller.dart:198`、`:209`，`sync_controller.dart:406` 的 `onApplied` 同款)：同文件其余通知点都刻意加了守卫，这三处裸调；经同步合并后的 `unawaited(library.rescan())` (`app_state.dart:252`) 可在销毁窗口触发 debug 断言。修：补同款守卫。
9. [x] **`file_paths.xml` 的 `<root-path path="." />` 映射整个文件系统** (`android/app/src/main/res/xml/file_paths.xml:5`)：任意进程可读路径都能拿到 `content://` (含应用私有目录下的 `config.json` / `sync.json`)，`exported=false` + 一次性读权限只是缓解。修：映射收窄到各存储卷根。

**低**

10. [x] **海报上的播放按钮只在悬停 / 聚焦时出现，Android 无入口** (`poster_card.dart:262`)：触摸端 hover 不成立、`focused` 只在键盘后出现，墙上无法直达播放；`FocusableCard` 本就支持 `onLongPress`，`PosterCard` 没透传。修：长按即播。(与已排除的「长按手势无提示」不是同一条 —— 那个是提示文案，这个是功能入口；判为同类就把整条移进「已排除」)
11. [x] **favorites / watched 读取去重是 O(n²)** (`settings_store.dart:363`、`:381`)：`contains` / `any` 逐条线性查重，同文件 `recent` 用的是 `Set`；已看完按集累积无上限，数千条时冷启动可感知。修：换 Set。
12. [x] **watch_later 路径归一化一律 `toLowerCase`** (`watch_later_store.dart:11`)：大小写敏感卷 (Android) 上 `EP1.mkv` 与 `ep1.mkv` 撞 key，续播点指错集。修：Windows 之外保留大小写。
13. [x] **XML 数字实体解码截断非 BMP 码点** (`dav_xml.dart:361`、`:365`)：`String.fromCharCode` 只取 16 位，`&#x1F600;` 这类被截坏；应为 `String.fromCharCodes([code])`。
14. [x] **扫描热路径逐次编译 RegExp** (`episode_name_parser.dart:129`、`folder_name_parser.dart:178`)：与 `library_scanner.dart:721` 注释里「热路径正则提成顶层 final」的约定相悖，全量扫数千文件是上万次白付的编译。
15. [x] **超过 `maxDepth` 的子树静默丢弃** (`library_scanner.dart:822`)：既不进 `skippedVideoDirCount` 也不进 `unreadableDirs`，用户只看到墙少了作品且无提示。修：计入一类「过深未扫」诊断。
16. [x] **弹弹 play 路径解析与执行源** (`dandanplay_launcher.dart:164`、`:173`)：`parseExecutable` 按第一个 `.exe` 截断，目录名含 `.exe` 时解析错、静默退到单文件模式 (「播放全部」只播一集)；HKCR 合并了用户可写的 `HKCU\Software\Classes`，注册值可被同用户进程改指任意 exe。前者改解析，后者至少在设置页展示将要执行的路径。
17. [x] **同步错误文案可能带出 URL 里的凭据** (`sync_engine.dart:375`)：用户把 `https://user:pass@host/` 填进地址栏时 `normalizeBaseUrl` 不剥 userinfo，错误行把它显示到同步状态上 (进而被截图外传)。修：显示前剥掉 userinfo。
18. [x] **Win32 收尾瑕疵三处** (`win32_window.cpp:269` WM_DESTROY 之后 `DefWindowProc(window_handle_)` 已是空句柄、`main.cpp:66` `CoUninitialize` 与 `CoInitializeEx` 失败分支不成对、`flutter_window.cpp:68` `WM_FONTCHANGE` 未判 `flutter_controller_` 空)：都不易触发，顺手清。
19. [x] **测试盲点：按钮背后的行为没测** —— `sync_controller.testConnection` (`sync_controller.dart:254`) 零覆盖 (「测试连接」是排障第一入口)；「浏览」选 exe 的链路 (`picker_actions.dart:280`) 零覆盖；`utils/mime_type.dart:11` 的 13 档只测了 2 档 (写错一个扩展名 = 那类文件弹不出选择器)；`tag_search.dart:22` 的 `popUntil(isFirst)` 退栈无断言。各约 30 行可补，模式照抄现有 `setMockMethodCallHandler` 用例。
20. [x] **测试里的旧语义重复** (`resume_test.dart:143` 与 `watch_later_store_test.dart:41`)：两套覆盖同一批行为，且前者还断言「redirect 与无路径注释都算空」，与三类结局 (redirect 不算 unreadable、无路径注释算 unreadable) 的现行语义打架。修：删掉 `resume_test` 那一组或改写成断 `unreadableCount`。顺带：`text_collator_test.dart:14` 的 skip 文案「拼音排序只在 Windows 上生效」不准确 (实际 skip 的是 `CompareStringEx` 这条 FFI 路径)；源码扫描型测试 (`app_theme_test.dart:158`、`app_info_test.dart:14`) 用相对路径依赖 CWD。
21. [x] **可维护性杂项**：三处超长 build (`detail_screen.dart:144` ~190 行、`settings_player.dart:134` ~180 行、`settings_tag_knowledge.dart:78` ~160 行)；颜色硬编码绕开 `AppTheme` (`poster_card.dart:147`、`tag_chip.dart:12`、`home_bars.dart:82`)；`_PlayButton` 无 Tooltip / Semantics (`poster_card.dart:283`)；标签小叉的 Tooltip 没关触摸端长按、与外层拖拽抢手势 (`settings_tag_knowledge.dart:648`)。
22. **其余顺手项**：`WebDavClient.password` 是公开字段且 `SyncConfig.toJson` 全量输出密码 (调试打印会带出，宜遮蔽 `toString` / 收窄字段)；`episode_name_parser.dart:184` 兜底集数用 `hit.group(0)` 凑数会输出「第 第01话 集」畸形标签；`detail_hero.dart:279` 每次 build 新建 `TextPainter` 量宽；标签池六栏 `SingleChildScrollView + Wrap` 全量构建 (`settings_tag_knowledge.dart:433`)；长 await 之后 `showSnackBar` 缺 `mounted` 守卫 (`detail_screen.dart:504` 等)；`resume_test` / 三个设置套件对「36 高」的断言几乎同构，可收敛进 `test_helpers`。

**待调查**

23. **`keyboard_navigation_test` 固定悬挂** (2026-11-04 新发现，先记下来回头细查)：单跑 `test/keyboard_navigation_test.dart` 固定挂在「标签知识里的标签不进焦点系统」那条之后，其后用例全部 `did not complete`，日志无任何报错；在 `807f0c3` (本批改动之前) 的干净工作树上同样复现，所以**不是**运行器抖动 —— 按 AGENTS 的判据 (挂点固定、无 `Expected:` / `Actual:`)，这是「widget 测试里有不被等待的真实异步文件 I/O」的典型形态。要查的是那条用例点开设置页之后起了哪条真实 I/O (设置页的同步面板最可疑：`SyncController` 的启动一轮与定时器)。同批全量跑里 `settings_screen_test` 也大面积 `did not complete`，两者可能同源。

## 已排除 (不要再提)

- **上 CI / 自动化测试门禁** (2026-11-04)：没有预算上 CI；`flutter_tester` 的崩溃是上游 bug，现有「包装脚本 + 逐套件 + 特征判别」已是当前条件下的上限。
- **让普通文件夹变成海报入口** (2026-11-04)：生成 `Thumbs`、手动指定封面、扫描时自动收编都不做。这个工具也承担「引导用户用良好方式管理媒体库」的职责，工具与用户互相选择，只服务已经整理好的库。
- **解析器扩方言** (2026-11-02)：`EPxx` / `SxxExx` / 点分 `某番.01.1080p` / 全角括号与全角数字 / 中文数字。本工具面向「整理好的私人收藏」，没整理好的库识别不出来是预期。
- **Android 集内续播 / 播放队列** (2026-11-02)：不内嵌播放组件的前提下没有解，属已知取舍。
- **界面小刺** (2026-11-02)：首页统计默认显示遥测、排序下拉不标当前选中、内部存储的媒体库名为 `0`、长按手势在界面上无提示 —— 均不改，最后一条只进文档。
