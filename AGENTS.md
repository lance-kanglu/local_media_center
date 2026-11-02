# AGENTS.md

面向改代码的人 (或代理)。用户视角的功能、部署与常见问题在 [README.md](README.md)。

## 项目速览

Flutter Windows 桌面 / Android 平板应用：扫描用户指定的文件夹 → 把「直接含有 Thumbs 文件夹」的目录当作海报入口 → 海报墙展示 → 点进详情页选集。播放交给用户在「设置 → 播放器」里选的那一档 (Windows 上是 mpv / 弹弹 play / 系统默认，Android 上只有系统默认)，元数据全部由目录名与文件名推断，**不做任何刮削**。

**运行时零第三方依赖**是项目的明确取舍：只用 Flutter SDK 与 `dart:io` / `dart:ffi` 标准库，平台能力自建 (选择器在 `windows/runner` 里用 C++ 调 `IFileOpenDialog`，中文排序 FFI 调 `CompareStringEx`，PE 头解析手写；Android 侧的通道在 `MainActivity.kt`，拼音排序表由脚本生成)。引入任何 pub 依赖前先想清楚是否值得打破这条。

## 常用命令

```bash
flutter pub get                # 拉取依赖
flutter analyze                # 静态检查，提交前必须零告警
dart format lib test           # 提交前格式化
python utils/test.py           # 跑测试 (见下文「测试」)
flutter test test/xxx_test.dart          # 单跑某个套件 (也可能碰上抖动)
flutter test test_integration/mpv_launch_test.dart   # 真实拉起 mpv 的端到端用例
flutter test integration_test/android_smoke_test.dart -d <序列号>  # 真机冒烟：预置库 → 墙 → 详情 → 播放请求
flutter build windows --release          # 构建产物在 build\windows\x64\runner\Release\
flutter build apk --debug                # Android 调试包 (真机)
bash utils/build-droid.sh                # Android release 按 ABI 拆包并打开产物目录
flutter run -d <设备序列号>               # Android 真机调试
pwsh -File utils/smoke_shell.ps1         # C++ 壳冒烟 (原生单测 + 真进程全屏切换)
flutter run -d windows                   # 开发调试
```

> **注意：** 跑测试一律优先用 `python utils/test.py` 而不是裸 `flutter test`，原因见「测试稳定性」；它同时保证日志是 UTF-8 (别改回 PowerShell，理由见「测试稳定性」末尾)。
>
> **注意：改完代码只跑受影响的套件，别一上来就 `python utils/test.py` 全量。** 本机 `flutter_tester.exe` 会随机崩 (上游 [flutter/flutter#92428](https://github.com/flutter/flutter/issues/92428)，与项目代码无关)：全量跑时几乎每轮都有套件连挂三轮，而且**每轮换一个套件**。脚本一旦打印 **「挂点每轮漂移，形态与环境抖动一致」**，就是它已经判完抖动了 —— **停手，不要再跑一轮**，那只是再掷一次骰子；要确认就**单独**跑那一个套件 (能过即放过)，判据与成本见「测试稳定性」。

## 项目结构

```
lib/
  main.dart                  # 入口：主题、AppScope、启动参数解析交给 --windowed 壳
  app_info.dart              # 软件名与版本号的 Dart 侧镜像 (「关于」对话框用它)，
                             #   与 pubspec.yaml 的对账见「界面约定」
  models/                    # 纯数据：MediaEntry / MediaEpisode / MediaSeries /
                             #   MediaCover / MediaMeta / TagKnowledge / NamingRules /
                             #   LibraryConfig / ResumePoint / PlayerKind
  services/
    library_scanner.dart     # isolate 里的递归扫描 (scanSync 供测试用)；
                             #   顺带数出「有视频但缺 Thumbs」的未收录目录；
                             #   符号链接 / 目录联接按目标解析，环按下探栈断；
                             #   一次列举收齐指纹与解析的元数据 (每个入口只列
                             #   一次目录、每个文件只 stat 一次，见 scan_io_test)
    folder_name_parser.dart  # [1995.10] 标题 [标签]... 解析 (判据见 NamingRules)
    episode_name_parser.dart # 集数、单集名称与标记解析 (判据见 NamingRules)
    mpv_launcher.dart        # mpv 探测、命令行组装、PE 头 Subsystem 检查；
                             #   读 mpv 的输出按 UTF-8、读 where.exe 的输出按系统
                             #   ANSI —— 两者相反，别「顺手统一」 (实测见文件注释)
    player_launcher.dart     # 播放的唯一入口：按 PlayerKind 分发 (mpv / 弹弹 play /
                             #   系统默认)，只做「拦空集 / 滤掉已不在的文件 / 转发」
    dandanplay_launcher.dart # 弹弹 play：读 HKCR\ddplay\shell\open\command
                             #   推出 dandanplay.exe (用户手填的优先)，走命令行
                             #   整批交给它；解析不出才退回 ddplay: 专用链
    system_player_launcher.dart # 「系统默认」：把文件交给系统 (只带起播那一集)
    shell_open.dart          # 交给系统打开的 Dart 侧，壳实现在 runner/shell_open.cpp
    folder_picker.dart       # 选择器的 Dart 侧：MethodChannel 封装
    platform_bridge.dart     # Android 平台通道：filesDir / 全盘访问 / SAF / ACTION_VIEW
    storage_access.dart      # 「所有文件访问」状态 (Android 11+)；其它平台恒为已授权
    settings_store.dart      # config.json 原子写入 + 备份恢复
    scan_cache.dart          # 扫描结果缓存 (scan_cache.json)：启动先出墙，
                             #   后台重扫刷新；指纹失效见 LibraryController
    watch_later_store.dart   # 读 mpv 的续播记录 (同步 API)，定「续播点」；
                             #   读不出的条目计数进快照，供首页降级提示
    image_header.dart        # 图片文件头的尺寸解析 (判断封面横向 / 竖向)
    cover_palette.dart       # 主色调提取 + Mica 管线的纯函数 (移植自参考实现)
    cover_backdrop.dart      # 详情页背景：解码 → 烘焙 Mica → 树外模糊 + 缓存
    image_decode_switch.dart # 测试用的全局图片解码开关
  state/app_state.dart       # 组合根：启动编排与跨领域规则 (bootstrap、删库前先撤
                             #   选中的守卫、dispose)；五个领域控制器在同级文件
                             #   (config / library / catalog / player / watched)，
                             #   界面直接找对应控制器，别再往门面上加转发
  theme/app_theme.dart       # 颜色、字体链 (简→繁→日→韩)、解码宽度等设计常量
  utils/app_platform.dart    # 平台判定 (测试可 debugSetAndroid 覆盖)
  utils/app_paths.dart       # 应用数据目录：Android 取 Context.filesDir
  utils/pinyin_collator.dart # Android 拼音排序；表在 pinyin_table.dart (脚本生成，别手改)
  screens/
    home_screen.dart + home/        # 海报墙：工具条 / 筛选栏 / 网格 / 继续观看 / 引导页
                                    #   权限缺失时用 storage_permission_pane.dart 占位
    detail_screen.dart + detail/    # 详情页：背景 / 主视觉 / 版本 / 选集
    settings_screen.dart + settings/  # 设置页：媒体库 / 首页统计 / 播放器 / 标签知识 / 命名规则 / 扫描规则
                             #   + 顶栏的「关于」对话框 (settings_about_dialog.dart)
  widgets/                   # 跨屏复用组件 (PosterCard、FocusableCard、FocusRing、ControlSlot、ControlTextField、
                             #   EdgeCrop、MediaImage...)
test/                        # 单元 + widget 测试；test_helpers.dart 顶部有硬约束
test_integration/            # 真实拉起 mpv 的端到端用例，不进 flutter test
tool/
  transition_profile.dart    # 转场性能测量台 (profile 模式跑)
  scroll_profile.dart        # 滚动性能测量台 (profile 模式跑)
  generate_icon.py           # icon_windows.png → Windows .ico + Android mipmap / 自适应图标
  generate_pinyin_table.py   # 生成 Android 排序用的拼音表 (uv + pypinyin)
utils/                       # build / drop / install / smoke_shell 是 PowerShell
                             #   (编译打包与 C++ 壳冒烟)；build-droid.cmd / .sh 是
                             #   Android 分 ABI 打包；test.py 是 Python —— 测试包装
                             #   脚本，理由见「测试稳定性」
android/                     # Android 壳：Manifest / 图标 / MainActivity 里的平台通道
                             #   (filesDir、全盘访问、SAF 选目录、FileProvider + ACTION_VIEW)
assets/fonts/                # 随包字体 HarmonyOS Sans SC + 许可；原样保留，不许子集化
windows/runner/              # C++ 壳：窗口、全屏、--windowed、folder_picker 与
                             #   shell_open (交给系统打开) 两条方法通道
windows/runner_tests/        # C++ 壳冒烟：独立 CMake 工程，断言式无框架测试
                             #   (shim/ 里替换了 flutter_windows.h，见「工具脚本」)
```

## 测试

### 硬约束：widget 测试里不允许出现「不被等待的真实异步文件 I/O」

这类悬挂的 Future 在 `testWidgets` 的 FakeAsync 区里永远不会完成，会让测试 isolate 悬挂，现象是**同套件后续用例全部 `did not complete` 且日志无任何报错**。因此：

- 配置读写走内存替身 `InMemorySettingsStore`；
- 扫描走同步通道 `LibraryScanner.scanWithoutIsolate` (即 `scanSync`)；
- 图片解码由 `debugSkipMediaImageLoading` 关闭；
- mpv 探测 / 控制台检查 / 播放动作 / 弹弹 play 探测 (真实现跑 `reg.exe`) 全部经 `AppState` 构造参数注入替身；
- 存储权限状态注入已授权的 `StorageAccess` (`testAppState` 默认已注入)；Android 平台覆盖的用例不要真的发 `local_media_center/platform` 通道，FakeAsync 里等不到回复会让整个套件 `did not complete`；
- 扫描缓存注入 `NullScanCacheStore` / `InMemoryScanCacheStore` (`FileScanCacheStore` 是真实异步文件 I/O)；
- **悬停 / 聚焦类的用例要在 `setUp` 里钉住高亮模式**：`FocusableActionDetector` 的悬停回调被 `FocusManager.highlightMode` 门控 —— 桌面端 (Windows) 初始是 `traditional`，鼠标一停上去就亮；测试环境按 android 解析、初始是 `touch`，而且一旦有过指针按下就更回不去，**悬停回调根本不会触发**。写 `FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional` 才测的是真机那一档 (`test/detail_episodes_test.dart` / `test/detail_cover_flow_test.dart` 都这么做)；不钉住的话，悬停相关的断言测的是一个真机上不存在的状态 (v1.17 踩过：悬停换封面的用例一直是「没换」)。

新增用例前先读 `test/test_helpers.dart` 顶部的说明。

### 测试稳定性：上游运行器抖动

**先记住这一条，别用全量测试当门禁**：改完代码只跑**受影响的套件** (`flutter test test/xxx_test.dart`)；全量 `python utils/test.py` 是批次收尾的一次性动作。`flutter_tester.exe` 在 Windows 上随机 access violation (退出码 `-1073741819`，上游 [flutter/flutter#92428](https://github.com/flutter/flutter/issues/92428)，Flutter 2.x 起长期存在)，**与项目代码无关**：全量跑几乎每轮都有套件连挂三轮，而且**每轮换一个套件** (实测一个批次里 `detail_cover_flow` → `settings_naming` → `resume` → `settings_screen` 轮着来，每个单跑都全绿)。脚本重试耗尽时会打印 **「挂点每轮漂移，形态与环境抖动一致」** —— **看到这句话就停手**：它已经把该判的判完了，再跑一轮只是再掷一次骰子，不会拿到新信息；要确认只有一条路，把那个套件**单独**跑一次 (`python utils/test.py test/xxx_test.dart`，或裸 `flutter test`)，能过即放过。

脚本自己用的判别依据 (人工判断也认这套)：

- 失败一律是 `did not complete`、`Connection closed before test suite loaded` 或 exit 79 `No tests were found`；
- 日志里**没有** `Expected:` / `Actual:`；
- 挂点每轮漂移 (同一套件这轮第 3 条挂、下轮第 11 条挂)，且从挂点起整个 isolate 的后续用例全部连坐；
- **全量串行跑时连挂、但该套件单独跑能过**的，是同一抖动的另一形态 (实测 `test/keyboard_navigation_test.dart`：全量跑三轮连挂，单独跑第 2 轮全绿)，按抖动论；
- 事后残留 `flutter_tester.exe` 进程；
- 真回归则一定有 `Expected:` / `Actual:` 断言差异 —— **只有这一条值得改代码**，别的都放过。

处理方式已自动化：`python utils/test.py` 跑前清残留进程，失败时按上述特征判别，抖动自动重跑 (最多三轮)，有断言差异立即判真回归。**串行跑套件靠脚本显式传 `--concurrency=1`** —— `flutter test` 并不读 `dart_test.yaml` 里的 `concurrency`，不传参时它会并行编译多个套件 (实测同一套件：并行跑崩在第一条详情页用例，显式串行跑则全绿)，所以裸跑 `flutter test` 的崩溃率明显高于这个包装脚本。

**这个包装脚本是 Python 而不是 PowerShell (v1.28 换的)，别再改回去**：pwsh 7 在 Windows 上按**控制台代码页** (本机 GBK) 写重定向 / 管道输出，按 UTF-8 读它的父进程 (AI coding 工具、CI) 拿到的是乱码；Python 侧 `sys.stdout.reconfigure(encoding='utf-8')` 一次就够。PowerShell 的坑与实测矩阵见 `powershell-windows-pitfalls` 技能；脚本行为与旧版逐条对齐 (判据、三轮重试、逐套件策略、`--concurrency=1`、taskkill 清残留)，唯一的额外要求是本机有 `python` (≥3.8，只用标准库)。

## Android 端 (平台边界)

同一个工程带 `android/` 壳：Android 11+、锁横屏、沉浸式全屏。界面、扫描、解析、缓存与 Windows 共用，改平台相关代码前看这几条：

- **平台判定只走 `AppPlatform`** (`utils/app_platform.dart`)，业务代码里别散落 `Platform.isAndroid`；测试用 `debugSetAndroid(true/false)` 覆盖。`main.dart` 的启动分支是例外 (只在真机跑)。
- **播放**：Android 只有 `PlayerKind.system` (`PlayerKind.available` 是唯一来源)，配置里的 mpv / 弹弹 play 在读取时夹到 `system`。`ShellOpen` → `PlatformBridge.openFile` → Kotlin `FileProvider` + `ACTION_VIEW`；一次只起播一集，**没有集内进度**。别在 Android 上复活 `watch_later` (`PlayerController._watchLaterSnapshot` 里有提前返回)。
- **配置目录**：只认 `AppPaths.dataDirectory` (壳给的 `Context.filesDir`)。`resolveAppDataDirectory()` 的 `%APPDATA%` 分支只服务 Windows；Android 上读环境变量会落到临时目录，重启即丢。
- **全盘访问**：扫描前 `StorageAccess` 必须已授权；未授权时首页显示 `StoragePermissionPane`，不许退化成「没有找到海报入口」。从系统设置回来靠 `AppState.onResumed` 重查并补扫。**真机冒烟 (`flutter test integration_test/...`) 跑完会把包卸掉**，于是下次跑是全新安装、没有这个授权 → `bootstrap()` 直接跳过扫描，用例卡在「收下预置的那个入口」上且看不出原因；重跑前先 `adb install -r build/app/outputs/flutter-apk/app-debug.apk` 再 `adb shell appops set com.lmc.localmediacenter MANAGE_EXTERNAL_STORAGE allow`，随后测试自己的 `install -r` 覆盖安装不会丢这个授权。
- **选目录**：`FolderPicker.pickFolder` 在 Android 上走 SAF，Kotlin 把 tree URI 换算成真实路径；换算不出来返回 `unmappable_path`。**外置卷 (U 盘 / SD 卡) 的挂载点不能按 `/storage/<卷 id>` 硬拼**：本机 (TB371FC / ZUI, 2026-11-02 实测 U 盘 `1231-100E`) 应用能读的是 `/mnt/media_rw/1231-100E`，`/storage/1231-100E` 不存在 —— 硬拼出来的路径一路传到 `canRead()` 就变成「读不了这个目录，请先开启「所有文件访问」」，把用户引到权限设置里白转一圈。取卷根一律走 `StorageManager.storageVolumes` 的 `directory` (见 `volumeRoot` / `storageRoots`)。`file_paths.xml` 用 `<root-path>` 是为了覆盖 SD 卡，读权限只随单次 Intent 下发。该 ROM 上物理拔插 U 盘时动态注册的接收器收不到 `MEDIA_MOUNTED/UNMOUNTED` (拔插两次无记录)，所以**不要**把自动重扫挂在挂载广播上：手动「重新扫描」与「上一轮扫描有错时回前台补扫」才是可靠的两条路。
- **触摸替代悬停**：任何「悬停才出现」的操作在 Android 上都要有长按或常驻入口 (继续观看的小叉 = 长按卡片；标签归类 = 长按后拖)。`Tooltip` 触摸端会吃长按、与 `LongPressDraggable` 抢手势，用 `tagTooltipTriggerMode()` 关掉。
- **字体与排序**：双端都使用随包的 `HarmonyOS Sans SC` (见「字体」约束)；`TextCollator` 在 Android 上走 `PinyinCollator`，表由 `tool/generate_pinyin_table.py` 生成，**别手改 `pinyin_table.dart`**。Windows 的 `CompareStringEx` 路径不动。
- **Android 15 / 16 (edge-to-edge 与 targetSdk 36)**：Android 15 起 `targetSdk ≥ 35` 的应用强制 edge-to-edge —— 窗口拿到 `layoutInDisplayCutoutMode=always`，内容铺满整屏。本应用本来就锁横屏 + 沉浸式全屏，所以在 15 (iPlay60 mini Turbo / API 35，960 × 600 逻辑宽) 上界面与 Android 14 一致：系统栏浮现时浅色图标画在深色界面上、不盖住控件，启动画面在 15 上还额外画出了应用图标 (14 上那台 ROM 不画)。**别为了「安全区」再往根节点套 `SafeArea`**：沉浸式下 `MediaQuery.padding` 会随系统栏浮现/隐藏变化，套上去会在每次上滑时让整页跳一下。Android 16 目前没有设备可验，行为按「edge-to-edge 不可退出 + 预测性返回默认开启」预期，我们的开关与全屏布局都已经是那个状态。
- **构建与 release 签名**：`flutter build apk --debug` / `--release`，产物在 `build/app/outputs/flutter-apk/`。release 用**自有密钥**签名：口令与 keystore 路径在 `android/key.properties` (已进 `.gitignore`)，keystore 在仓库外 (`C:/Users/User/.android/lmc-release.p12`，别名 `local_media_center`)；该文件缺失时退回 debug 密钥，`--release` 仍能构建。**keystore 与 key.properties 必须一起备份**：换密钥等于换应用身份，已装的包只能卸载重装 (媒体库配置、收藏、已看完标记全丢)。另外 `--split-per-abi` 的包会被 Flutter 把 versionCode 加成 `1000 × ABI + 原值` (arm64 = 2046)，装过 split 包后再装全 ABI 包 (46) 会被判成降级 —— 侧载统一用全 ABI 的 `app-release.apk`，要换 debug 包先卸载。`android/app/build.gradle.kts` 刻意不写 `ndkVersion` (没有原生代码)；Flutter 3.47 + AGP 9.1 会强制装 NDK 28.2，若 `sdkmanager` 报 `Package ... not found`，用新版 CLI 的包路径分隔符 `ndk/28.2.13676358` (不是 `;`)。

## 打包分发 (Windows，utils 三脚本)

`utils\` 下三个 PowerShell 脚本串起 **编译 → 打包 → 安装** 链路：

| 脚本 | 职责 | 产物 |
| --- | --- | --- |
| `utils\build.ps1` | `flutter build windows --release`，并把产物归拢到 `dist\` | `dist\` (exe + `data\` + 运行库) |
| `utils\drop.ps1` | 把 `dist\` 压成 `Setup.7z`，再用 Gen-InstallScript3 生成安装脚本 | 桌面 `local_media_center\` 下的 `Setup.7z` / `Setup.ps1` / `Setup.cmd` |
| `utils\install.ps1` | 依次跑 build → drop，再新窗口启动桌面上的 `Setup.cmd` | — |

```powershell
pwsh -File utils\build.ps1      # 只编译 (产物进 dist\)
pwsh -File utils\install.ps1    # 编译 + 打包并安装 (一键链路)
```

打包还需要两个只在分发时用到的外部程序：`7za.exe` (7-Zip ≥26) 与 `Gen-InstallScript3.exe` (≥3.3，需在 `Path`)。

> **注意：** 三个脚本是 `.ps1` 而不是 `.cmd` —— 桌面快捷方式名是中文，`.cmd` 的参数要过系统 ANSI 代码页，中文会被写坏。含中文的 `.ps1` 必须存成 UTF-8 带 BOM，否则 Windows PowerShell 5.1 按 ANSI 解码会乱码。
> **注意：** 三个脚本**跑完即退、不停下来等按键** (`.ps1` 不可能被双击、总是从终端调用，等按键只会在被 `install.ps1` 串联或无人值守时干等)：成功 `exit 0`，失败打中文原因后 `exit 1`。`drop.ps1` 成功时仍会自动打开桌面的产物文件夹。这条是通用规范 `windows-build-drop-install` 对 .ps1 母版的要求 (`.cmd` 母版才 `PAUSE`)。
> **注意：** `drop.ps1` 会**先删掉**桌面上同名的 `local_media_center\` 文件夹再重建，别往那个文件夹里放别的东西。删之前有三道守卫，宁可停下也不删错：`dist\` 里必须恰好一个 exe (多个则项目名无法确定)、三件产物 (`Setup.7z` / `Setup.ps1` / `Setup.cmd`) 缺一不可、待删路径必须在桌面之内。
> **注意：** 引入 Flutter 插件 (如 `file_selector`) 需要 symlink 权限 (开发者模式)，零依赖壳方案可绕开这一步。

## 工具脚本

- **转场性能测量台** `tool\transition_profile.dart`：用真实配置扫描媒体库，反复「打开详情页 → 返回」，`addTimingsCallback` 收集每帧 build / raster 耗时，报告写 `build\profile_report.txt`。**必须用 profile 模式跑**，debug 数字没有意义：

  ```bash
  flutter run -d windows --profile -t tool/transition_profile.dart --dart-entrypoint-args=--windowed
  # 只看详情页长相：加 --capture，截图写 build\profile_detail.png
  flutter build windows --profile -t tool/transition_profile.dart
  build\windows\x64\runner\Profile\local_media_center.exe --windowed --series=福音战士 --capture
  ```

  参数：`--series=<标题关键字>` 点名要测哪一部作品 (不传取排序里的第一部，匹配不到时退回第一部)；`--library=<路径>` 用它替换配置里的媒体库列表 (可重复，给没有真实媒体库的机器复核同一组数字用)；`--list` 只列出扫到的作品与集数后退出。

  它只读配置、**绝不写盘**，`%APPDATA%\local_media_center\config.json` 不会被改动。

  **报告怎么读** (v1.14 修正过一次结论，按这个读)：

  - 报告开头先自述身份：时间、环境 (视口 / DPR / 刷新率)、扫描到的作品数、目标作品、`--library` 指定时的媒体库路径、测量协议 —— 报告常被留档、几份混着看，这几个字段必须在**文件里**，不能只打在控制台上；
  - `中位帧`：这一组所有帧光栅耗时的中位数，**比较方案只看它**。本机 (2278 × 1369 物理像素 / DPR 2 / 165 Hz) 实测稳定在 7 ms 上下，1 集的作品与 26 集的作品没有差别；
  - `每轮最差光栅 / 中位最差`：用来抓「每轮一次」的开销 (首帧、图片解码)，但它同时会把**偶发停滞**算进来 —— 同一个配置连跑多次，中位最差在 10 ~ 31 ms 之间跳，中位帧纹丝不动；同一次会话里 1 集的作品测出过 23.7 / 25.9 ms (中位帧 7.1)，26 集的作品测出过 10.6 / 12.3 ms (中位帧 7.5)；
  - `超过 10 ms 的帧`：逐帧列出慢帧落在第几毫秒。首帧开销总在 +0 ~ +30 ms 这一段，**随机分布的慢帧才是停滞**；
  - 报告里出现「这批『最差帧』由偶发停滞主导」那行时，这一组的最差值不能用来下结论。

  于是给「海报墙 ⇄ 详情页」提速的正确流程是：先看 `中位帧` 有没有变 → 再看慢帧落在第几毫秒 → 同一配置连跑 3 次以上取 `中位帧` 比较。停滞帧是纯光栅侧的 (~25 ms，build 只有 0.5 ms)、push 与 pop 都会出现、与页面内容无关 (拿 4 个满载 CPU 的后台进程做对照，数字不变)，所以**不要**看到「最差帧 31 ms」就去改页面绘制 —— v1.14 作废的那条选集网格 TODO 就是这么来的。

- **滚动性能测量台** `tool\scroll_profile.dart`：量「海报墙滚动一帧要花多少光栅时间」。它先按真实配置扫描媒体库，等封面解码完，然后每轮跑四种驱动方式各一段，逐帧记「这一帧滚了多少像素」与「这一帧光栅花了多少毫秒」，报告写 `build\scroll_profile_report.txt`。**必须用 profile 模式跑**：

  ```bash
  flutter build windows --profile -t tool/scroll_profile.dart
  build\windows\x64\runner\Profile\local_media_center.exe --windowed
  # 加 --skip-images 量「占位封面」那一档；--library=<路径> 换掉配置里的媒体库 (可重复)
  # --events / --interval / --rounds 缩放每一段的长度与滚轮节奏
  ```

  它只读配置、**绝不写盘**。

  **四组驱动方式各回答一个问题**：

  | 组 | 怎么驱动 | 回答什么 |
  | --- | --- | --- |
  | `wheel` | 往树上打真 `PointerScrollEvent` (一格 53 逻辑像素) | 用户现在的实际体验 |
  | `drive` | 按同一平均速度逐帧 `jumpTo` | 「滚动要是动画」的上限 —— 平滑滚动的每帧成本就是它 |
  | `driveSnap` | 同速，落点对齐设备像素 | 逐帧重画是不是小数位移让光栅缓存失效造成的 |
  | `driveSlow` | 四分之一速度 | 成本来自「新露出来的那一条」还是「每帧重画全部格子」 |

  **报告怎么读**：只看 `移动帧中位` 与 `fps` 两列 —— 没动的帧 (只剩滚动条淡出) 便宜，把中位数拉低，不能拿 `全体中位` 下结论。本机 (2278 × 1369 物理像素 / DPR 2 / 165 Hz，42 部作品) 的实测：**滚动一帧的光栅时间与「这一帧滚了多远」几乎无关** (每帧 1.6 px 的 `driveSlow` 与每帧 23 px 的 `drive` 都是 ~20 ms)，也就是说每一帧都在重画整面墙；`driveSnap` 与 `drive` 一样慢，说明对齐设备像素救不了它 (光栅缓存的键含位移，滚动时必然失效)。于是**要找的是「每帧重画一层墙」里最贵的那一项**，而不是「少滚一点」。

  **定位手法 (可照抄)**：拿真实封面与 `--skip-images` 各量一次 → 再把嫌疑项逐个从绘制里摘掉重编重测。本批就是这么做出来的：整张海报换成纯色块 1.1 ms (说明成本全在卡片内容里) → 去掉投影的模糊 20 ms (不是它) → 去掉封面图 20 ms (不是它) → 去掉文字与角标 1.0 ms，同一步里把底部渐隐换成纯色，锁定是**底部那条 `LinearGradient`** (1.2 ms/张 × 一屏 15 张)。每换一个变量重编约 25 秒、跑一轮 (加 `--rounds=1 --events=32`) 约 40 秒。

- **C++ 壳冒烟** `utils\smoke_shell.ps1`：C++ 壳 (窗口、全屏、`--windowed`、参数解析) 的自动化验证，两层都不碰 Flutter 引擎。其一 `windows\runner_tests`：**独立 CMake 工程，刻意不挂进 flutter build**，断言式无框架测试，36 条 —— 参数解析 (从 `main.cpp` 抽出的 `app_arguments.h` 纯头文件)、中文窗口名的 UTF-8 转换、真实隐藏窗口上的 `SetFullscreen` 样式保存/恢复、`WM_SYSKEYDOWN` 的 Alt+Enter 路径、960 × 600 最小尺寸、工作区居中；其二把真 exe 拉起来，断言两种启动形态的标题栏样式与每次 Alt+Enter (直接向顶层窗口发 `WM_SYSKEYDOWN`，不真敲键盘) 前后的切换，8 条：

  ```bash
  pwsh -File utils/smoke_shell.ps1           # 加 -Build 先跑 utils\build.ps1 重编译
  ```

  引擎入口的桩经 `windows\runner_tests\shim\flutter_windows.h` 提供：真头文件把入口声明成 `dllimport`，调用点走 `__imp_` 导入桩，普通定义接不上 (实测 LNK2019，`FLUTTER_DESKTOP_LIBRARY` 转发也不行) —— shim 只声明壳用到的两个入口 (`FlutterDesktopGetDpiForMonitor` / `FlutterDesktopResyncOutputStreams`)、普通链接，测试里给桩并把 DPI 钉在 96，尺度相关断言才有确定值。cmake 不在 `Path`，脚本按 vswhere 定位 VS 自带的那份。选择器的 `IFileOpenDialog` 要人对着对话框点，不进冒烟 (Dart 侧已有 `folder_picker_test.dart`)；真进程冒烟会在屏幕上闪出应用窗口几秒，属预期。

- **应用图标**：源是仓库根目录的 `icon_windows.png` (256 × 256)，替换后跑 `uv run --with pillow --no-project python tool/generate_icon.py`。脚本同时产出 Windows 的多尺寸 `.ico` 与 Android 的 `mipmap-*/ic_launcher*.png`、自适应图标 (`mipmap-anydpi-v26/`：前景只留金色图形，背景色是 `ic_launcher_background`)。

## 性能不变量 (有测试守着)

「海报墙 ⇄ 详情页」转场的卡顿根治史与对照数据见 `test/transition_performance_test.dart` 顶部注释与 `CHANGELOG.md` 的 v1.8 / v1.10：zoom 转场把整条路由同步光栅化成快照 (`SnapshotWidget` → `toImageSync`) 是一切离屏渲染被一次付清的地方；现在转场是不快照的纯淡入 (`FadePageTransitionsBuilder`，挂在 `AppTheme` 的 `pageTransitionsTheme` 上)，进详情页最差一帧从 42.5 ms 降到 10.0 ms。改 UI 时守住两类东西：

- **根因**：页面转场不许再出现整条路由的快照 (用例直接断言 `SnapshotWidget` 不上树)；也别换回「每帧改几何」的转场 (缩放 / 平移都算) —— 实测 zoom 不快照 84.1 ms、纯平移 63.9 ms，都比带快照更糟；
- **成本卫生** (与转场机制无关，任何设计下都是每帧 / 首帧的真金白银)：详情页背景不许出现 `ImageFiltered` 与 `Opacity` (压暗算进像素里，Mica 管线就是把对比度与黑遮罩烘焙进小图的)；`Hero` 穿梭 widget 只画封面与圆角；选集卡片不许用 `AnimatedOpacity` (透明度画进颜色里)；海报墙与详情页共用同一个封面解码宽度 (`AppTheme.coverCacheWidth`)；**封面条的缩略图另有解码宽度** (`AppTheme.coverThumbCacheWidth`，48 逻辑像素 × DPR) —— 十来张缩略图若按海报那个 232 逻辑像素的宽度解码要多占十几 MB，而其中九张永远只当缩略图看，这份重复 (当前那张在缓存里存两份) 是划算的；**详情页的封面预热推迟到转场之后 400 ms** 才开始逐张串行烤 (`CoverBackdropLoader.prefetchAll`)，一部作品十来张封面同时读盘 + 解码 + 模糊正好压在淡入的那几帧上；**切封面时不清空旧背景图**，留住旧的等新的烤好整张替换 (清掉会闪一下纯底色，悬停扫过选集时最明显)；
- **逐帧重画的东西里不许现算渐变**：滚动时**每一帧都在重画整面墙** (滚多远都一样 —— 每帧 1.6 px 与每帧 23 px 都是 ~20 ms，见「滚动性能测量台」)，所以卡片上的每一条 `LinearGradient` 都是每帧付一次的真金白银。本机实测 Impeller OpenGLES 后端下一条海报大小的渐变 1.2 ms，一屏 15 张海报 = 19.5 ms/帧 (165 Hz 下只有 32 fps)；把海报底部的渐隐与占位封面的底色渐变**烘焙成小图** (`bakedGradient` → `RawImage`) 之后，同样滚动的移动帧中位光栅 19.5 → 1.4 ms、32 → 109 fps，肉眼与逐像素对照都没有差别 (烘焙图与原渐变逐行最大差 1.25)。新增「会随滚动重画」的渐变一律先烘焙；不随滚动重画的 (详情页整屏背景那一条) 可以留，但要知道它也是每帧 1 ms 量级。`test/scroll_performance_test.dart` 守着这条：海报卡片与占位封面里出现 `gradient` 的 `BoxDecoration` 就红。

## 界面约定 (有测试守着)

- **解析判据集中在 `NamingRules`，默认值不许改语义**：目录名 / 文件名认哪些形态 (前导日期、方括号集数、方括号噪音、无括号集数写法、标签规格 / 语言、单集名称拆分策略) 全是 `NamingRules` 里的一条数据，解析器只按表比对；用户可在「设置 → 命名规则」改，写坏了 (非法正则 / 捕获组不够) 要拦住或回落默认，不许拖崩扫描。`NamingRules.defaults` 必须与 v1.19 及以前的解析结果**完全一致** —— 改它等于静默改所有人的墙；认新形态优先加判据数据，别回解析器里开分支 (`test/naming_rules_test.dart` 与两个解析器套件共同钉着)；
- **字号只有五档**：30 作品标题 / 17 页面与应用标题 / 15 区块标题 / 13 正文与控件标签 / 11.5 说明与角标，档位表在各档用途写在 `AppTheme` 里。新增界面照表取档，别再引入 12 / 12.5 这类中间档 —— `test/app_theme_test.dart` 会扫 `lib/` 下每一处字号声明，出现表外的值就红；
- **焦点只有一种表达**：谁拿到键盘焦点，谁就被一圈 2 像素琥珀金 `FocusRing` 圈住。它**只在键盘操作之后出现** (`FocusableCard` 判断 `FocusManager.highlightMode`，鼠标一按下就收走)，卡片自己的底色 / 描边 / 字重只跟着悬停走；「标签知识」的标签胶囊刻意不进焦点系统 (只能用鼠标拖拽归类)，同一栏的输入框与按钮照常可聚焦；
- **续播点由 mpv 的 watch_later 决定**：启动 mpv 时传 `--watch-later-directory=%APPDATA%\local_media_center\watch_later` 与 `--write-filename-in-watch-later-config=yes`，`WatchLaterStore` 从条目顶部的路径注释反查「上次看到哪一集」。应用自己的 `RecentPlay` 只记起播那一集 (「播放全部」时就是第一集)，只能当兜底 —— 别再拿它当续播依据；用弹弹 play 或系统默认播放时它**就是**唯一依据。watch_later 条目**读不出来**不算错误：解析结局分三类 (视频条目 / mpv 给目录写的 redirect entry / 读不出来)，读不出来的条目数进 `WatchLaterSnapshot.unreadableCount`，经 `PlayerController.watchLaterNotice` 在首页提示降级 —— 别把它改回静默跳过，也别改成抛异常 (`test/watch_later_store_test.dart` 守着)；
- **选集按钮的主行是单集名称**：文件名去掉所有方括号后，与入口目录标题 (也就是海报名) 同名的那一段是作品名，**剩下的一段**才是单集名称 —— 作品名由 `LibraryScanner` 解析目录名后经 `EpisodeNameParser.parse(seriesTitle:)` 传入，新增调用点必须带上它，否则解析器认不出作品名、面板上只剩「第 N 集」。`MediaEpisode.label` 的优先级是 单集名称 → `第 $number 集` → 文件名；方括号里的首播日期既不算集数也不算标记：**带月日** 的 (`[2016.11]`、`[2016-11-04]`) 写在哪儿都算首播日期，**裸四位** 的只在文件名开头算年份，跟在标题后 (`海贼王 [1000]`) 是集数 (标签保留原文、排序按数值)；`[1080p]` 仍是噪音。没有集数时徽章画 `Icons.movie_creation_rounded` (场记板)，别再画三角播放键 —— 行尾那颗播放图标已经表达了这个意思 (`test/detail_episodes_test.dart` 守着)；
- **封面是一组，不是一张**：`MediaEntry.covers` 是 `Thumbs` 里按序号排好的整组封面 (真实媒体库一集一张)，第 i 集用哪张由 `coverIndexForEpisode` (`floor(集序号 × 封面数 / 集数)`) 决定，反函数 `firstEpisodeOfCover` 是 `ceil`，两者互逆有单测 (`test/media_cover_test.dart`)。默认显示哪张 = 本版续播点所在的那一集 (`MediaSeries.coverForResume`) —— **海报墙 / 「继续观看」/ 详情页进来时必须是同一张**，否则 `Hero` 起飞与落点会中途换图；详情页的「当前封面」= 点封面条缩略图或键盘焦点**最后指向**的那一张，**悬停不参与切换** (v1.21 起：扫过选集区想找一集点开，不该连带换整页背景)，**离开不回落**，没人点过也没聚焦过时才是默认那张。点击路径要在 `onTap` 里**立即**换预览：点按不产生键盘焦点上报 (`FocusableActionDetector.onShowFocusHighlight` 被 `FocusManager.highlightMode` 门控，鼠标点过之后是 touch)，只靠「焦点落到那一集再上报」的话，鼠标操作下预览根本不会换。副作用是聚焦过别的集再按返回时，`Hero` 的穿梭 widget 取的是墙上那张 (见 `widgets/poster_card.dart` 的 `flightShuttleBuilder`) 而不是详情页当前那张，飞行开始那一瞬会有一次硬切换。新增显示封面的位置都走这套，别再把 `coverPath` 当成「这部作品的那张图」；扫描端要往 `Thumbs` 里加封面规则时看 `LibraryScanner._findCovers` (编号组优先，没编号才按常见封面名挑一张)；
- **「整份替换」默认文本样式的地方要从 `AppTheme.fontBase` 取字体**：普通 `Text` 的 `style` 是**合并**到继承来的 `DefaultTextStyle` 上，字体族与汉字回退链由 `MaterialApp` 那层带下来 —— 写个 `TextStyle(fontSize: 13)` 就够了；但组件主题 (`*ButtonTheme` 的 `textStyle`、`hintStyle`) 与**自己搭 `DefaultTextStyle` 的控件**是**整份替换**，只写字号与颜色就会把字体族和回退链丢掉，汉字掉回引擎自己挑的字体 (本机实测会挑中日文字体)。最常踩的是 `DropdownButton`：它把 `style` 整个塞进 `DefaultTextStyle` (框架 `dropdown.dart` 的 `_textStyle => widget.style ?? textTheme.titleMedium`)，展开后的菜单项用的还是同一份 —— v1.24 的「单集名称拆分」下拉就是这么与旁边几行变成两套字形的 (`RenderParagraph` 里读出来 `family=null`，旁边是 `family=Segoe UI` + 17 条回退链)。**下拉一律用 `ControlDropdown`** (`widgets/control_dropdown.dart`，那个文件的类注释里写着整套配方与理由：`DropdownButtonFormField` + `ButtonTheme(alignedDropdown: true)` + `isDense: false` + `itemHeight: null` + `selectedItemBuilder`，少一条就会与同栏输入框不同高、不同宽或不同字形)。`test/settings_naming_test.dart` 量「画出来的高度」、读 `RenderParagraph` 的字体链、并断言菜单与控件的宽度与左右边界一致；
- **字体双端共用且随包**：`assets/fonts/HarmonyOS_Sans_SC.ttf` 是可变字体 (wght 40~900，约 20.6 MB)，拉丁与简体汉字同一字族，`AppTheme.fontFamily` 是唯一入口；Flutter 会把 `fontWeight` 映射到 `wght` 轴，**不要**为字重再拆 asset。字体按 Huawei 的 HarmonyOS Sans Fonts License **原样分发**：不许子集化、不许改轴，`assets/fonts/LICENSE-HarmonyOS-Sans.txt` 与「关于」里的声明必须保留；换字体前先读许可；
- **Android 以 1280 逻辑宽为 UI 基准**：平板 (如 1385 × 866) 上同样的 dp 比 Windows 的 1280 × 800 小一截，`AppUiScale` 会用 `MediaQuery` + `FittedBox` 把整棵树缩到 1280 宽再放大绘制 (系数 1.0 ~ 1.3)；不要用 `Transform.scale` 直接包 `SizedBox` —— MaterialApp 的根约束是紧的，子树会被撑回整屏、缩放后右侧被裁。新增界面照常按逻辑像素写，缩放层统一负责。
- **会换行或被收窄的按钮组用 `Wrap`，不要用 `Row`**：详情页五个操作按钮 (续播 / 从头播放 / 打开目录 / 复制路径 / 收藏) 在 760 逻辑像素宽的窗口下用 `Row` 溢出过 123 像素 (`test/detail_hero_test.dart` 守着)；
- **标题行的动作按钮统一是 `TextButton.icon`**：设置页各面板标题行 (「添加媒体库」「验证」「恢复默认」) 与顶栏的「重新扫描」「关于」都是「裸文字 + 前置图标」，带底色 / 带框的留给主按钮 (「应用」「移除」)。顶栏那个原本是 `OutlinedButton.icon`，成了整个设置页唯一带框的标题行动作；`test/settings_screen_test.dart` 逐个断言这一档的按钮是 `TextButton` 且不存在同名的 `OutlinedButton`；
- **版本号只有 `pubspec.yaml` 一个来源，Dart 侧留一份受测的镜像**：`flutter build windows` 从 `pubspec.yaml` 的 `version` 往 `windows/runner/Runner.rc` 注入 `FLUTTER_VERSION*` (只落在 exe 的资源段，Dart 读不到)，而运行时零第三方依赖 (`package_info_plus` 是插件)、标准库没有取应用版本的渠道、分发包里也没有 `pubspec.yaml` —— 于是 `lib/app_info.dart` 的 `AppInfo` (应用名 + `version` + `buildNumber`) 是一份**手写镜像**，`test/app_info_test.dart` 拿 `pubspec.yaml` 的 version 逐字段对账，bump 版本号时漏改它就会红 (报 `Expected: '1.27.0' / Actual: '1.26.0'`)。别把它当「第二份版本号」删掉。设置页顶栏右上角的「关于」 (`showAppAboutDialog`，注意别与 Flutter 自带的 `showAboutDialog` 重名) 显示的就是它，对话框版式照播放器面板「验证」那个来 (17 号标题 + 13 号正文 + 「关闭」，正文 `SelectableText`)；
- **一行里的输入框与按钮要等高**：输入框一律用 `ControlTextField` (`widgets/control_text_field.dart`：局部 standard 密度 + `AppTheme.inputTextStyle` 的 20 行高；裸 `TextField` 在桌面 compact 与 Android standard 下会得到 28 / 44 两种高度)，按 `inputDecorationTheme` 画出来正好是 `AppTheme.controlHeight` (36)；Material 按钮只画到 32 —— 它的 `minimumSize` 与 `padding` 都要再减掉桌面端密度的 8 (`VisualDensity.compact` 的 `baseSizeAdjustment.dy`)，于是带边框 / 带底色的按钮看着像缩在输入框里。按钮要套 `ControlSlot` (固定高度的槽，紧约束把 `ConstrainedBox` 与 `Material` 一起撑满)；**按钮主题的纵向内边距不能超过 8**：36 高的槽里 16 的上下内边距只剩 4 像素，`Text` 会把文字裁成一条 (v1.38.1 的「添加」「应用」就是这个症状，换字体后才显形；`test/control_slot_test.dart` 量文字高度守着)；**要不要套按「它要不要与 36 的控件对齐」定，不按「旁边有没有输入框」定** —— 按钮的自然高度 (一行文字 + 上下各 8，真实字体下约 34) 本身就够不到 36，v1.26 里命名规则的「应用」就是因为「旁边没有输入框，不需要凑」而比播放器面板里两个同名按钮矮；`ControlSlot` 只统一高度，**宽度默认不钉** —— 并列的动作按钮各自的文案长短差得多时 (v1.8 的 mpv 行：78.6 与 66) 可以再传 `width:` 钉成同一个宽度，但那是设计意图问题而不是硬规则 (v1.25 用户要求把这一行改回各自的自然宽度)，标签顺手带上 `maxLines: 1` + 省略号，字体变化时最坏只出省略号而不会折行；**并列的按钮图标尺寸也要统一** —— 按钮高度 =「图标与文字里更高的那个」+ 同一份上下内边距，图标 18 与 17 量出来就是 34 与 33，`_kHeroActionIconSize` 与引导页那两个按钮都踩过这一下，统一到 18 之后都不高于文字行高，`test/home_flow_test.dart` 按桌面端密度量内部那层 `Material` 守着两条。**别**改用「加大输入框的 `contentPadding`」去凑，那份内边距会从插槽高度里扣掉，字一多就被裁。`test/settings_screen_test.dart` 按桌面端密度量「画出来的高度」守着这条 (输入框量 `InputDecorator` 里的 `CustomPaint`、按钮量内部那层 `Material`；测试环境默认按 android 解析密度，不显式指定 `VisualDensity.compact` 就会假通过)；**宽度关系的实测要用真实字体**：测试字体每个字形都是等宽方块，「浏览. . .」在它下面宽 127、真实字体只有 78.6，宽度差与真机不是一回事 —— 要量就临时加一个入口点 (`flutter build windows -t <只渲染那个界面的 main>.dart`，跑起来打印控件尺寸并 `RepaintBoundary.toImage` 截图)，本批的 78.6 / 66 → 88 就是这么量的；
- **实心填充按钮的色块每边比它自己的外框小 1 像素**：`FilledButton` 与 `OutlinedButton` 并排时「实心那个看着更大」，两者的**外框**其实完全等高同宽 (用户自己量过，本次也逐像素复核过)，差的是可见边界 —— 描边按钮的 1 像素线由 `RoundedRectangleBorder.paint` 用 `drawDRRect` 画在外框**内侧最外一圈** (`inner = borderRect.deflate(side.strokeInset)`)，实心按钮的色块却由 `Material` 的 `PhysicalShape` 按 `shape.getOuterPath()` 裁剪，而 `RoundedRectangleBorder.getOuterPath` **与 `side` 无关** (只有 `getInnerPath` 才按 `strokeInset` 内缩)，于是铺满整个外框。**给它加一条全透明的 1 像素描边是无效的**：实测加前加后逐像素相同 (色块不因 `side` 收缩，透明描边本身也画不出像素) —— Bootstrap 那套 `border: 1px solid transparent` 之所以有效，是因为 CSS 的背景会被 padding-box 裁掉，Flutter 这条路径不是。有效做法是让填充路径本身内缩：主题用 `_InsetRoundedRectangleBorder` (`app_theme.dart` 末尾，覆写 `getOuterPath` / `getInnerPath` 按 1 像素内收，`dimensions` 继承来仍是零所以布局尺寸一点不动，悬停 / 按下高亮跟着 `InkWell.customBorder` 一起内收)。**它刻意继承 `OutlinedBorder` 而不是 `RoundedRectangleBorder`** —— `Material` 每帧重建都会拿形状走一遍 `ShapeBorder.lerp` (收尾帧 t = 1)，而 `RoundedRectangleBorder.lerpFrom` 会把同类插值成**普通**圆角矩形，内缩会在收尾那一帧丢掉；不参与插值的形状会让 `ShapeBorder.lerp` 退回 `t < 0.5 ? a : b`，收尾帧拿到的仍是内缩后的形状。`test/app_theme_test.dart` 两条用例守着这条：形状级 (`getOuterPath` 的外框正好是 `Rect.fromLTWH(1, 1, 98, 38)`、`dimensions` 是零) 与绘制级 (真画出来的琥珀金像素外框比 `Material` 每边小 1 像素、且实心与描边按钮的 `Material` 等高)，对照组 (普通圆角矩形、普通圆角矩形 + 透明描边) 量出来是 0 / 0.5 会被拦住；
- **停用 = 灰，出错 = 红**：媒体库停用后不参与扫描，行首的文件夹图标用次级文字色 (`AppTheme.textSecondary`，与「标签知识」里当前扫描看不到的僵尸标签同一个灰)；只有扫描出错才用红色 + `folder_off_rounded`，优先级为出错 > 停用。琥珀金在这套配色里专表「在用」，别让它出现在已经停用的东西上；
- 贴边绘制的东西先确认它画在子节点之上：`DecoratedBox` 的 `border` 画在子节点**之下**，封面那层 `ClipRRect` 的圆角小 1 像素时，描边就会从那条缝里透出来 (海报卡片与详情页海报各踩过一次)；
- **封面最外一圈要切掉**：源图自带的亮边 (`BoxFit.cover` 在源图比 2:3 更宽时不裁上下) 会在海报上下边缘留一条 1 像素亮线，看着像描边 —— 本机实测第一行亮度比内部行高 11、最后一行高 32。海报墙与详情页主视觉都套 `EdgeCrop` (切 `AppTheme.posterEdgeCrop` 个逻辑像素)，`coverCacheWidth` 也把这 1 像素算进解码宽度；新增展示封面的位置照做，缩放倍数别随手改大 (`test/edge_crop_test.dart` 同时钉住「对照组看得见线」与「裁边组齐平」)；
- **横向封面按右侧裁切**：明显横向的封面 (宽高比 ≥ `AppTheme.landscapeCoverRatio`，光盘包装那类) 用 `Alignment.centerRight`，其余居中 —— 判据来自扫描时读出的 `MediaEntry.coverAspectRatio` (`ImageHeader` 只读图片文件头，别看扩展名)。**不要在 widget 里等图片解码再决定**：那样用户会看见封面先居中、随后跳一下。新增展示封面的位置都要带上 `AppTheme.coverAlignment(...)`，`Hero` 穿梭 widget 尤其不能漏 (漏了飞行途中画面与落点不一致)；
- **详情页背景走 Mica 管线，模糊在 widget 树外烘焙**：`CoverBackdropLoader` 把封面解码到 96 像素宽 → `cover_palette.dart` 的纯函数取主色调并算 Mica 像素 (调对比度 → 黑遮罩 → 往主色调染色) → 放大 2 倍后用**一次性**的离屏 `ImageFilter` 模糊 → 出图交给 `RawImage` 铺满。**不许**把模糊搬回树上 (`ImageFiltered` / `BackdropFilter`)：那会变成每帧的整屏代价 (v1.8 ~ v1.10 的教训)。主色调只用于这层背景的染色 —— 参考实现把它交给窗口强调色 (标题栏 / 按钮)，本应用的品牌强调色是琥珀金，**按钮 / 标题 / 选中态不要跟着封面变**。

## 文档维护约定

- **发版按批次，不按改动**：一批功能 / 修复攒在一起出一个版本 —— 功能若干条 `feat` / `fix` / `refactor` 提交 (每条自带测试、单独绿)，收尾 `chore: 更新项目版本号` + `docs: 更新项目文档` 两条，tag 打在 docs 上。小修小补不要一改动就 bump 一次版本号 (v1.25 ~ v1.30 的教训：每个像素级改动配一对 chore + docs 提交，提交历史里仪式占了将近一半)；
- `CHANGELOG.md` 单条收敛为「**一句结论 + 一两个关键数字 + 一段以内 root cause**」：结论给「改了什么、用户感知是什么」，数字只留能复现的实测值，踩坑判据挪进对应测试的文件注释 (执行现场) 或本文件 (通用约束)，别在 CHANGELOG 里展开成判例汇编；
- **AGENTS.md 新增约束前先删一条旧的**，或把新判据写进对应测试的文件注释 —— 本文件是「改代码前要读的宪法」，每加一条都在抬高所有人的入场成本，只留跨文件、跨测试的通用规则 (v1.30 时已到 229 行，再涨就该拆而不是加)；
- commit message 遵循个人 Angular 规范变体：type 中文动词开头、无 scope、半角括号外侧空格；
- 用户可见的功能、FAQ 写进 README；更新说明的完整记录写进 `CHANGELOG.md`；工程约束、脚本、性能背景、踩坑记录写进本文件。README 面向「用它的人」，本文件面向「改它的人」。
