# TODO

Android 移植的后续工作。当前基线是 **v1.37** (commit `246a095`，tag `v1.37`)：真机 TB371FC / Android 14 上已完成海报墙、详情页、SAF 选目录、全盘访问引导、外部播放器、拼音排序与触摸适配。本文件只列还没做的事，已完成的部分见 [CHANGELOG.md](CHANGELOG.md) 的 v1.37。

## 已确认的决策 (2026-11-01)

- **发布形态**：先继续用 debug 包 (`flutter build apk --debug`)，暂不做 release 签名与 `--split-per-abi`。
- **播放**：接受外部播放器「一次只起播一集、续播只到集」的限制，本轮**只改文案**，不做 `.m3u` 连播，也不引入内嵌 libmpv。
- **测试素材**：SD 卡与 U 盘暂缓，先把**内部存储 (本机媒体)** 的路径跑稳。

## P0 本机媒体收口 (内部存储)

- [ ] **扫描根目录的跳过表**：把 `/storage/emulated/0` 直接作为媒体库时，跳过 `Android/data`、`Android/obb`、`.thumbnails`、`lost+found` 等不可读或不该进的目录。现在 `LibraryScanner._shouldSkipDirectory` 没有 Android 专属条目，可能白扫或报权限错误。
- [ ] **不可读目录不静默变空墙**：扫描中遇到 `FileSystemException` 时区分「权限不足」「目录不存在」「其它」，至少让 `LibraryController.scanError` 说清是哪一类，不能只得到 0 个入口。
- [ ] **SAF 换算失败的兜底**：`treeUriToPath` 返回 `unmappable_path` 时，现在只弹一句错误。补「手动输入路径」对话框，或做一个应用内目录浏览器。
- [ ] **快捷入口接 UI**：`PlatformBridge.storageRoots()` 已经有通道 (内部存储 + 各外置卷根目录)，但界面没用。加到「添加媒体库」流程里，减少在 SAF 里逐层点。
- [ ] **大库压测**：用 500 ~ 2000 个入口的内部存储库，记录扫描耗时、内存峰值、封面解码表现；扫描中切页面不卡死。
- [ ] **权限边界**：撤销权限后重启、只给部分授权、国产 ROM 的入口差异；恢复权限后自动补扫是否稳定。
- [ ] **冷启动检查**：Android 12+ splash 到首帧的时长与观感，启动底色是否还闪白。
- [ ] **搜索框 + 横屏输入法**：键盘弹出时海报墙的 `Scaffold` 重排是否合适，搜索框是否被挡。

## P1 播放文案 (只改 UI，不改架构)

- [ ] Android 上把「播放全部」改成「播放第 1 集」或等价文案；「续播 第 N 集」保留，但旁边补一句「从这一集开始，由外部播放器接管」。
- [ ] Android 设置页的「字幕文件夹名」只对 mpv 生效：隐藏或明确标注「仅 Windows 端 mpv 使用」，别让用户以为外部播放器会读 `Subs/`。
- [ ] 取消系统「打开方式」后仍会写「继续观看」：评估把播放记录延后到 Activity 真正进入前台，或至少不把取消当成播放成功。先记现象，动之前想清楚会不会把正常路径也延后。
- [ ] README 的常见问题补一条「Android 上没有集内进度」的说明与替代方案。

## P2 SD 卡 / U 盘 (暂缓)

- [ ] 真实 SD 卡 / U 盘上用 SAF 选根目录，验证 `treeUriToPath` 的 volume id 分支。
- [ ] `FileProvider` 的 `<root-path>` 能否把外置存储上的视频正常交给 VLC / MX。
- [ ] 外置存储上的中文、空格、方括号目录名扫描与播放。
- [ ] 慢卡上的扫描耗时与失败重试。

## P3 打磨 (可选，按体感排)

- [ ] Android 14 预测性返回 (`android:enableOnBackInvokedCallback`) 与现有返回手势的配合。
- [ ] 「继续观看」长按唤出小叉后，点空白处收起 (现在只能再长按一次)。
- [ ] `integration_test` 真机冒烟：自定义入口预置 config，跑墙 → 详情 → 播放 Intent。
- [ ] Android 15/16 的 edge-to-edge 与 `targetSdk 36` 行为 (当前只在 Android 14 上验过)。
- [ ] release 签名与 `--split-per-abi` (决策是暂缓，等要分发时再做)。
- [ ] 内嵌 libmpv / media_kit (决策是暂缓，除非改需求)。

## 明确不做

- Play Store 上架 (要放弃 `MANAGE_EXTERNAL_STORAGE`，把扫描与播放全改成 SAF 抽象层)。
- 手机竖屏与折叠屏适配 (先把平板横屏做扎实)。
- 后台播放、通知栏控制 (与「外部播放器」的定位冲突)。

## 验收口径

- 每个 P0 项都要在真机上过一遍，并留下可复现的数字 (扫描耗时、入口数、错误文案)。
- 改完先跑受影响的 `flutter test` 套件；批次收尾再跑 `python utils/test.py`，遇到 `did not complete` 先按 [AGENTS.md](AGENTS.md) 的抖动判据处理。
- 用户可感知的行为变化写进 README，版本号按批次 bump；没到发版就先留在这个文件里。
