# 工具脚本与打包分发

[AGENTS.md](../AGENTS.md) 是「改代码前要读的宪法」，这里放它的工程细节版：测量台怎么跑、怎么读报告、C++ 壳冒烟与 Windows 打包分发的口径。开发与测试的硬约束仍在 AGENTS.md。

## 打包分发 (Windows)

两条路线共用同一份 `dist\`：**NSIS 安装包** (`nsis\`，标准安装向导，能进「程序和功能」、带卸载程序) 与**简易安装脚本** (`utils\` 的 `Setup.ps1` + `Setup.cmd`)。

### 编译 (两条路线共用)

`utils\build.ps1` 跑 `flutter build windows --release`，并把产物归拢到 `dist\` (exe + `data\` + 运行库)。`drop.ps1` 要一个稳定的定位点、项目名也从这个目录反推，所以别直接拿 `build\windows\x64\runner\Release\`。

### NSIS 安装包 (nsis\)

| 文件 | 职责 |
| --- | --- |
| `nsis\installer.nsi` | 安装 / 卸载脚本本体。参数块在最上面：显示名、exe 名、注册表键、配置目录名、发布者、版权 |
| `nsis\build.ps1` | 生成入口：从 `pubspec.yaml` 读版本、校验 `dist\`、按需生成许可页 RTF 与图标、定位 makensis、编译 |
| `nsis\make-icons.py` | 从 `windows\runner\resources\app_icon.ico` 合成安装 / 卸载图标 (右下角绿 / 红徽标)，产物提交进仓库 |
| `nsis\icons\` | `installer.ico` / `uninstaller.ico`，只在换了程序图标后才重画 |

```powershell
pwsh -File utils\build.ps1      # 先出 dist\
pwsh -File nsis\build.ps1       # 再出 dist\local_media_center-<版本>-Setup.exe
```

- **安装范围是当前用户**：装进 `%LOCALAPPDATA%\Programs\local_media_center`，不弹 UAC；卸载信息写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\local_media_center`，控制面板里可见 (`DisplayIcon` 取程序 exe 自身)；
- **开始菜单快捷方式必建，桌面快捷方式默认勾选、可取消**：既有的 `Setup.cmd` 路线每次安装都会在桌面留一个「本地媒体中心」，README 的安装步骤也这么写，两条路线保持一致；
- **覆盖安装**先按注册表的 `InstallLocation` 静默卸载旧版 (用户改了安装目录也清得掉)，配置数据保留；旧 exe 还在运行则中止并保留旧卸载程序，现场不留半套；
- **卸载**先删 exe 判占用，再问「是否删除配置数据」(`%APPDATA%\local_media_center`，默认保留)，然后删快捷方式、已知文件与 `RMDir` 空目录；`data\` 整目录递归删 (全是安装时放进去的运行库)，**安装目录本身不递归**，用户放进去的东西不会被连带清掉；
- 本工程**不分发 LICENSE**，`dist\` 里没有许可文件时向导不含许可页 (字体许可随 `data\flutter_assets\assets\fonts\` 一起分发)；往 `dist\` 放一个 `LICENSE` 就会自动多出许可页；
- 版本号从 `pubspec.yaml` 的 `version: 1.59.0+57` 读：前三段进安装包，`+57` 是 VS_VERSIONINFO 的第四段。exe 的 ProductVersion 与它对不上直接报错 —— 那是 `dist\` 还是旧编译的信号；
- **`.nsi` 与 `nsis\build.ps1` 必须存成 UTF-8 带 BOM**：makensis 与 Windows PowerShell 5.1 都只按 BOM 认 UTF-8；
- 外部程序只需要 NSIS 3 (`makensis.exe`，按 PATH → 注册表 → 常见安装路径找) 与 `python` + Pillow (只在需要重画图标时)；
- 安装包**也落在 `dist\`** 里，和 `utils\` 那条路线共用一个目录：`installer.nsi` 的 `File /r /x "*-Setup.exe"` 不会把它装进程序目录，`drop.ps1` 打包前也会先清掉它，两条路线可以随便先后跑。

### 简易安装脚本 (utils\ 三脚本)

| 脚本 | 职责 | 产物 |
| --- | --- | --- |
| `utils\build.ps1` | `flutter build windows --release`，并把产物归拢到 `dist\` | `dist\` (exe + `data\` + 运行库) |
| `utils\drop.ps1` | 把 `dist\` 压成 `Setup.7z`，再用 Gen-InstallScript3 生成安装脚本 | 桌面 `local_media_center\` 下的 `Setup.7z` / `Setup.ps1` / `Setup.cmd` |
| `utils\install.ps1` | 依次跑 build → drop，再新窗口启动桌面上的 `Setup.cmd` | — |

```powershell
pwsh -File utils\build.ps1      # 只编译 (产物进 dist\)
pwsh -File utils\install.ps1    # 编译 + 打包并安装 (一键链路)
```

这条路线还需要两个只在分发时用到的外部程序：`7za.exe` (7-Zip ≥26) 与 `Gen-InstallScript3.exe` (≥3.3，需在 `Path`)。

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

- **C++ 壳冒烟** `utils\smoke_shell.ps1`：C++ 壳 (窗口、全屏、`--windowed`、参数解析) 的自动化验证，两层都不碰 Flutter 引擎。其一 `windows\runner_tests`：**独立 CMake 工程，刻意不挂进 flutter build**，断言式无框架测试，39 条 —— 参数解析 (从 `main.cpp` 抽出的 `app_arguments.h` 纯头文件)、中文窗口名的 UTF-8 转换、真实隐藏窗口上的 `SetFullscreen` 样式保存/恢复、`WM_SYSKEYDOWN` 的 Alt+Enter 路径、960 × 600 最小尺寸、工作区居中；其二把真 exe 拉起来，断言两种启动形态的标题栏样式与每次 Alt+Enter (直接向顶层窗口发 `WM_SYSKEYDOWN`，不真敲键盘) 前后的切换，8 条：

  ```bash
  pwsh -File utils/smoke_shell.ps1           # 加 -Build 先跑 utils\build.ps1 重编译
  ```

  引擎入口的桩经 `windows\runner_tests\shim\flutter_windows.h` 提供：真头文件把入口声明成 `dllimport`，调用点走 `__imp_` 导入桩，普通定义接不上 (实测 LNK2019，`FLUTTER_DESKTOP_LIBRARY` 转发也不行) —— shim 只声明壳用到的两个入口 (`FlutterDesktopGetDpiForMonitor` / `FlutterDesktopResyncOutputStreams`)、普通链接，测试里给桩并把 DPI 钉在 96，尺度相关断言才有确定值。cmake 不在 `Path`，脚本按 vswhere 定位 VS 自带的那份。选择器的 `IFileOpenDialog` 要人对着对话框点，不进冒烟 (Dart 侧已有 `folder_picker_test.dart`)；真进程冒烟会在屏幕上闪出应用窗口几秒，属预期。

- **应用图标**：源是仓库根目录的 `icon_windows.png` (256 × 256)，替换后跑 `uv run --with pillow --no-project python tool/generate_icon.py`。脚本同时产出 Windows 的多尺寸 `.ico` 与 Android 的 `mipmap-*/ic_launcher*.png`、自适应图标 (`mipmap-anydpi-v26/`：前景只留金色图形，背景色是 `ic_launcher_background`)。
