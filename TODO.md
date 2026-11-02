# TODO

Android 移植的后续工作。当前基线是 **v1.37** (commit `246a095`，tag `v1.37`)：真机 TB371FC / Android 14 上已完成海报墙、详情页、SAF 选目录、全盘访问引导、外部播放器、拼音排序与触摸适配。本文件只列还没做的事，已完成的部分见 [CHANGELOG.md](CHANGELOG.md) 的 v1.37。

## 已确认的决策 (2026-11-01)

- **发布形态**：先继续用 debug 包 (`flutter build apk --debug`)，暂不做 release 签名与 `--split-per-abi`。
- **播放**：接受外部播放器「一次只起播一集、续播只到集」的限制，本轮**只改文案**，不做 `.m3u` 连播，也不引入内嵌 libmpv。
- **测试素材**：SD 卡与 U 盘暂缓，先把**内部存储 (本机媒体)** 的路径跑稳。

## P0 本机媒体收口 (内部存储)

- [x] **扫描根目录的跳过表**：把 `/storage/emulated/0` 直接作为媒体库时，跳过 `Android/data`、`Android/obb`、`.thumbnails`、`lost+found` 等不可读或不该进的目录。判据分两层：名字表 (回收站一类) 与位置规则 (`isSystemDirectoryPath`，只认共享存储根下的 `Android/`)。
- [x] **不可读目录不静默变空墙**：扫描中遇到 `FileSystemException` 时区分「权限不足」「目录不存在」「其它」，至少让 `LibraryController.scanError` 说清是哪一类，不能只得到 0 个入口。
- [x] **SAF 换算失败的兜底**：`treeUriToPath` 返回 `unmappable_path` 时补了「手动输入路径」对话框 (路径校验在框内闭环)，没有做应用内目录浏览器。
- [x] **快捷入口接 UI**：`PlatformBridge.storageRoots()` (内部存储 + 各外置卷根目录) 接进了「添加媒体库」第一步的对话框，减少在 SAF 里逐层点。
- [x] **大库压测**：用 500 ~ 2000 个入口的内部存储库，记录扫描耗时、内存峰值、封面解码表现；扫描中切页面不卡死。
- [x] **权限边界**：撤销权限后重启、只给部分授权、国产 ROM 的入口差异；恢复权限后自动补扫是否稳定。
- [x] **冷启动检查**：Android 12+ splash 到首帧的时长与观感，启动底色是否还闪白。
- [x] **搜索框 + 横屏输入法**：键盘弹出时海报墙的 `Scaffold` 重排是否合适，搜索框是否被挡。

## P0 实测记录 (2026-11-01, TB371FC / Android 14, debug 包)

- **跳过表**：把 `/storage/emulated/0` 整个当媒体库 → 4 个入口、649 ms，无权限错误提示 (改动前会进 `Android/data`、`Android/obb` 白扫一轮)；把 `Android/data` 填成媒体库 → 首页红条「这个目录受系统保护，读不了」。
- **不可读目录**：私有目录里 `chmod 000` 的子目录被归成「权限不足」，首页红条「1 个目录读不了 (权限不足 1 个)，例如 …」，设置页行里「1 个海报入口 · 1 个目录读不了」；扫描本身没有中断。
- **SAF 兜底**：选第三方 DocumentsProvider 的根目录 → `unmappable_path` → 弹出手动输入对话框 (带原因)，不再是只弹一句错误。
- **快捷入口**：对话框列出 `/storage/emulated/0`，点一下即加进媒体库并扫描；重开显示「已添加」。
- **大库压测** (4 批 × 500，共 2000 个入口，每入口 1 张 53 KB 真实封面 + 1 个空视频)：
  - 500 个入口冷扫 **2688 ms**；2000 个入口冷扫 **10189 / 11617 ms**，增量重扫 **4404 / 4566 ms** (2000 个入口全部指纹复用)，`scan_cache.json` 3.6 MB；
  - PSS：引擎起来约 148 MB → 2000 入口扫描中峰值约 **402 MB** → 整墙出图约 **457 MB** → 滚过约 100 部后 **547 MB** (解码封面进缓存)；
  - 扫描中进设置页照常渲染 (扫描在独立 isolate)、无 ANR，返回后海报墙正常；
  - 缓存命中的冷启动：1.1 s 还在「正在加载配置」，1.6 s 首屏 12 张封面已解码；
  - 连滚 10 次 (每次约 1000 px) 期间 logcat 无 `Skipped N frames` (debug 包；启动阶段有 4 条)。

## 第二组实测记录 (2026-11-01, TB371FC / Android 14, debug 包)

- **权限边界**：`appops --uid … deny` 后重启 → 只显示授权面板，扫描缓存原样未动 (不再用 0 入口的结果覆盖)；改回 allow 后回到前台自动补扫，连切两轮分别是 121 / 283 ms，都能扫回 4 个入口。设置页入口的兜底 (三个 Intent + 手动指路) 本机走的是第一个，兜底路径由 widget 用例覆盖。
- **冷启动**：`am start -W` 的 TotalTime 1255 / 1260 / 1264 / 1272 / 1280 / 1456 ms (6 次)；录屏 10 fps 逐帧平均色全程深色，没有白帧；启动画面窗口约 1.4 s (debug 包，引擎起来之前)，随后是应用自己的深色加载页。
- **搜索框 + 横屏输入法**：会弹键盘的输入法下，键盘占位时顶栏与搜索框完整可见、海报墙按剩余高度重排、无溢出；点空白处或按「完成」收起键盘后墙立刻恢复整屏。用户的输入法本身不弹键盘 (只有候选条)，那种形态下布局完全不动。
- **取消「打开方式」**：修复前取消选择器会写下一条 `recent` (详情页随即变成「续播 第 01 集」)；修复后取消 → `recent` 为空、按钮仍是「播放全部」，选 VLC → 落盘一条、回到应用「继续观看」显示第 01 集。

## P1 播放文案 (只改 UI，不改架构)

- [x] 取消系统「打开方式」后仍会写「继续观看」：评估把播放记录延后到 Activity 真正进入前台，或至少不把取消当成播放成功。先记现象，动之前想清楚会不会把正常路径也延后。
- [x] README 的常见问题补一条「Android 上没有集内进度」的说明 (本来就有这一条，本次补上「取消「打开方式」不写记录」并说明只有集内进度没有的原因)。

## P2 SD 卡 / U 盘 (暂缓)

- [x] 真实 SD 卡 / U 盘上用 SAF 选根目录，验证 `treeUriToPath` 的 volume id 分支 (发现并修了：外置卷不能按 `/storage/<卷 id>` 硬拼，本机应用可见的是 `/mnt/media_rw/<卷 id>`)。
- [x] `FileProvider` 的 `<root-path>` 能否把外置存储上的视频正常交给 VLC / MX (能：VLC 播了 U 盘上的 mkv)。
- [x] 外置存储上的中文、空格、方括号目录名扫描与播放。
- [x] 慢卡上的扫描耗时与失败重试。

## P3 打磨 (可选，按体感排)

- [x] Android 14 预测性返回 (`android:enableOnBackInvokedCallback`) 与现有返回手势的配合。
- [x] 「继续观看」长按唤出小叉后，点空白处收起 (现在只能再长按一次)。
- [x] `integration_test` 真机冒烟：自定义入口预置 config，跑墙 → 详情 → 播放 Intent。
- [x] Android 15/16 的 edge-to-edge 与 `targetSdk 36` 行为 (只在 Android 14 上验过) —— 已在 Android 15 (iPlay60 mini Turbo, API 35) 上验过，见「第五组实测记录」；Android 16 仍无设备。
- [x] release 签名与 `--split-per-abi` (决策是暂缓，等要分发时再做) —— 体积与 release/debug 的启动对照已实测，取舍不变。

## 第三组实测记录 (2026-11-01, TB371FC / Android 14)

- **预测性返回**：开 `enableOnBackInvokedCallback` 后，详情页左缘右滑回墙、海报墙左缘右滑回桌面、返回键照常回墙；刻意不接 `PredictiveBackPageTransitionsBuilder` (会把几何动画带回页面转场，与性能不变量冲突)。
- **小叉收回**：长按「继续观看」卡片 → 小叉出现；点海报墙空白处 → 小叉消失、记录仍在。
- **真机冒烟**：`flutter test integration_test/android_smoke_test.dart -d HA20V1TT` 1 条通过 (首次 Gradle 编译 196 s，之后安装 6 s)。注意它会把 `app-debug.apk` 换成测试入口包并在收尾卸载应用 —— 之后要重新 `flutter build apk --debug` 安装并重授「所有文件访问」。
- **release 对照** (同一台机、同一个 500 入口的库)：冷启动 `am start -W` TotalTime **326 / 333 / 385 ms** (debug 1454 ms)；500 入口冷扫 **2451 ms** (debug 2473 ms) —— 扫描是 I/O + isolate 主导，AOT 没带来差别；整墙 PSS 约 **302 MB** (debug 338 MB)；启动画面深色段 debug 约 1.4 s、release 约 0.3 s。
- **APK 体积**：debug 全 ABI **171.1 MB**；release 全 ABI **67.2 MB**；`--split-per-abi` 的 arm64 **33.3 MB** / armv7 30.7 MB / x86_64 34.8 MB。

## 第四组实测记录 (2026-11-02, TB371FC + HIKSEMI U 盘 `1231-100E`)

- **U 盘挂载点**：这台机器上应用能读的外置卷路径是 `/mnt/media_rw/1231-100E`，`/storage/1231-100E` 根本不存在。`treeUriToPath` 原来按 `/storage/<卷 id>` 硬拼，于是 SAF 选 U 盘一律报「读不了这个目录，请先开启「所有文件访问」」(把用户引到权限设置里白转一圈)。改成先问 `StorageManager.storageVolumes` 的 `directory`，再退回两个常见挂载点；`getStorageRoots` 同步改成按卷列举 —— 改之前快捷入口里根本看不到 U 盘 (`getExternalFilesDirs` 只给已经有应用私有目录的卷)。
- **SAF**：选 U 盘根 → `/mnt/media_rw/1231-100E`；选 `待定` 子目录 → `/mnt/media_rw/1231-100E/待定`，两个都进了媒体库并扫出 29 个入口。
- **播放**：logcat 里 `START u0 {act=VIEW dat=content://com.lmc.localmediacenter.fileprovider/... typ=video/x-matroska}` → VLC 打开并播放 U 盘上的 `[2026.08] Re: …` 那集，说明 `file_paths.xml` 的 `<root-path>` 覆盖到外置卷。
- **目录名**：`待定/动画/[1995.10] 新世纪福音战士 [タツノコプロ][GAINAX][BDRip 1080p HEVC-10bit AAC][zh-Hans][zh-Hant]` 这类中文 + 空格 + 方括号 + 日文的目录名扫出 29 部作品，详情页标题 / 标签 / 集数（78~85 集、5.3 GB）都对。
- **扫描与失败**：U 盘库 29 入口 / 48 个目录冷扫 **787 ms** (冷启动 `am start -W` 1222~1260 ms)；`sm unmount` 后点「重新扫描」→ 首页红条「1231-100E：目录不存在」、空墙写明「媒体库现在读不了」，重新挂载后再扫即恢复 29 个入口。
- **挂载广播收不到**：这台 ROM 上物理拔插 U 盘时，动态注册的接收器一条 `MEDIA_MOUNTED/UNMOUNTED` 都没收到 (拔插两次、含 `RECEIVER_EXPORTED` 对照，logcat 无记录；`sm unmount` 与 `am broadcast` 也都验证不了 —— 后者因为是受保护广播被系统拒发)。因此**没有**做「插拔后自动重扫」，改成两条可靠兜底：手动「重新扫描」，以及**上一轮扫描有错时回前台自动补扫一轮**。后者真机验过：`sm unmount` → 重扫得到「1231-100E：目录不存在」、空墙写「媒体库现在读不了」；重新挂载后 HOME → 切回应用，**没点重新扫描**就自己扫回 29 个入口 (281 ms)。

## 第五组实测记录 (2026-11-02, iPlay60 mini Turbo / Android 15 / API 35)

设备：1200 × 1920 @ 320 dpi (横屏逻辑 960 × 600，AppUiScale 系数 1.0)、60 Hz、手势导航，`targetSdk` = 36。

- **界面**：海报墙 4 列、顶栏 / 筛选栏 / 详情页 / 设置页 / 添加媒体库对话框全部正常；`layoutInDisplayCutoutMode=always` (Android 15 对 `targetSdk ≥ 35` 的强制 edge-to-edge)，沉浸式全屏照旧生效；从屏幕底缘上滑让状态栏与手势条浮现时，浅色图标画在深色界面上、不盖住任何控件。
- **启动画面**：Android 15 上系统**画出了应用图标**(金色文件夹 + 播放键，深色底)——Android 14 那台当时一个像素都不画 (当时的对照实验结论仍成立：图标属性没生效，所以只留了背景色)。录屏 10 fps 逐帧亮度最高 45/255，没有白帧；冷启动 `am start -W` **1929 / 2004 / 2068 ms** (debug 包，比 TB371FC 慢一截)。
- **扫描**：真实媒体库 (动画 3 + 影视 1) 冷扫 **1171 ms**，增量重扫 **586 / 895 ms**。
- **播放**：Android 15 的新版「打开方式」选择器里选 MX 播放器专业版，正常播放 `/storage/emulated/0/…` 的 mkv (FileProvider 的 `content://` 照旧)；应用退到后台后播放记录才落盘 (「继续观看」出现第 01 集)；**取消选择器不写记录**，与 Android 14 一致。
- **权限**：撤销「所有文件访问」后重启 → 授权面板，扫描缓存未被覆盖；恢复权限 + 切回应用 → 自动补扫 (586 ms)。
- **预测性返回**：这台机器上我们的窗口注册的是**动画**回调 (`mIsAnimationCallback=true`，Android 14 上是非动画回调)，即 Flutter 在 15 上走了预测性返回的动画通道；返回键在详情页照常回墙。**返回手势没法用 `adb input swipe` 验证** —— 在这台设备上从左右边缘滑连「退出应用」都不触发 (桌面层也不行)，属注入手势不被系统手势识别器接受，不是应用问题。
- **16 KB 页**：本机 `getconf PAGESIZE` = 4096，不涉及 16 KB 页对齐问题。

## 明确不做

- Play Store 上架 (要放弃 `MANAGE_EXTERNAL_STORAGE`，把扫描与播放全改成 SAF 抽象层)。
- 手机竖屏与折叠屏适配 (先把平板横屏做扎实)。
- 后台播放、通知栏控制 (与「外部播放器」的定位冲突)。

## 验收口径

- 每个 P0 项都要在真机上过一遍，并留下可复现的数字 (扫描耗时、入口数、错误文案)。
- 改完先跑受影响的 `flutter test` 套件；批次收尾再跑 `python utils/test.py`，遇到 `did not complete` 先按 [AGENTS.md](AGENTS.md) 的抖动判据处理。
- 用户可感知的行为变化写进 README，版本号按批次 bump；没到发版就先留在这个文件里。
