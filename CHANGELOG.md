# 更新说明

各版本的完整改动记录，倒序排列 (最新在上)。[README](README.md) 的「更新说明」只留各版本结论；这里每条是「一句结论 + 一两个关键数字 + 一段以内 root cause」，更细的踩坑判据在对应测试的文件注释与 [AGENTS.md](AGENTS.md) 里。

### v1.59

**凭据暴露面与持久化的失败路径收口，外加一批「静默失败」改成明说**：

- **WebDAV 认证头不再跟着跳转走**：手动跟重定向时每一跳都无条件带 `Authorization`，一条 302 就能把账号密码交给第三方主机。现在只发给与基址同源的那一跳 (协议 / 主机 / 端口任一变化都算换源)，因此被拒时错误行说明是跳转造成的、让用户把地址填成跳转后的那个；设置页对显式 `http://` 地址给出明文警告。同步错误行同时剥掉地址里的 `user:pass@` —— 用户把凭据写进地址栏时，它以前会原样显示在设置页的同步状态上。
- **一个坏字段不再废掉整份数据**：`config.json` 的 `version` 写成 `"11"`、扫描缓存里的计数写成字符串，裸 `as` 强转抛出的 `TypeError` 会被当成「整份文件损坏」 (配置按默认启动，媒体库 / 收藏 / 已看完陪葬；缓存全量重解析)。新增 `utils/json_read.dart` 的容错读取，坏字段退回落值、好字段照常留下。
- **原子写入的交错窗口**：配置与同步文件改成「主文件先改名进备份位，临时文件再顶上去」，失败即中止且两边原样；读取端补 `.tmp` 作为最后一手 (主文件 → 备份 → 临时文件) 并在提示里说明。以前先删旧备份再挪主文件，中间任何一步失败都可能让主文件与备份尽失。
- **Android 选择器不再永久卡死**：`pickFolder` / `pickFile` / `openFile` 以前只 catch `ActivityNotFoundException`，其它异常逃出去后 reply 不发出 (Dart 侧挂到 90 秒超时)，而待回复的 `Result` 不清会让之后每次选择都回 `busy`。现在一律收成 `picker_failed` / `open_failed` 并照常回复；`onActivityResult` 的回复统一走带 try/catch 的助手，并给待回复请求加 2 分钟过期 (系统始终不回时不再挡着后面的请求)。
- **FileProvider 映射收窄**：`file_paths.xml` 从 `<root-path path="."/>` (整个文件系统) 收成 `/storage/` 与 `/mnt/media_rw/` 两个父目录，应用私有目录下的 `config.json` / `sync.json` 不再能换出 `content://`。
- **扫描与解析的两处「静默少东西」**：超过 8 层的子树以前直接丢弃，墙上少了作品却没有任何线索，现在计入「过深未扫」诊断 (数量给全、路径留样本)，随缓存往返并显示在设置页与扫描提示行；弹弹 play 的注册命令解析改成取「后面紧跟分隔的第一个 `.exe`」，目录名里带 `.exe` 时不再截错、静默退回专用链 (表现是「播放全部只播一集」)。
- **几个开关与口径的修正**：命名规则表单改为跟随外部 (同步) 改动，不再把旧判据写回并顶掉另一台设备刚同步来的规则；watch_later 的路径归一化只在 Windows 折大小写 (Android 上 `EP1.mkv` 与 `ep1.mkv` 不再撞键)；PROPFIND 应答里的数字字符引用改用 `String.fromCharCodes`，`&#x1F600;` 这类非 BMP 码点不再被截成半个代理对；`rescan` 的通知与同步回调补上 `_disposed` 守卫。
- **Android 触摸端补上播放入口**：长按海报直接播放这一部 (播放按钮只在悬停 / 键盘聚焦时出现，触摸端两条都不成立)；README 的触摸操作表补上这一条。
- **工程**：解析热路径上的两条正则提成静态常量；`WebDavClient` 不再留密码字段、`SyncConfig` 的 `toString` 把密码遮成 `***`；详情页续播按钮的宽度量一次就缓存 (不再每次悬停重建都 layout 一整行字)；六栏标签池的复制接线收敛成一套 (比原来少 120 行)，`keyboard_navigation_test` 的固定悬挂随之消失；输入框与按钮「画出来多高」的度量助手收敛进 `test_helpers`；兜底集数不再拿整段匹配凑数 (曾写出「第 第01话 集」)。

### v1.58

**Android 播放器扩到四档、日志落盘，同步与解析的几处静默失败改成明说**：

- **Android 播放器四档**：新增「MX 播放器专业版」(`com.mxtech.videoplayer.pro`) 与「VLC」(`org.videolan.vlc`)，和「弹弹 play 概念版」一样用 `ACTION_VIEW` 指定包名、一次只起播一集。三个包名播放器收进 `android_player_launcher.dart` 的一份配置表，不为第三个播放器再抄一遍实现；包名同时写进 Manifest 的 `<queries>`，否则 Android 11+ 的包可见性会把它误报成「没装」。实测 MX 1.93.4 (iPlay60 mini Turbo) 与 VLC 3.7.1 (TB371FC) 收到 `content://` 后都能正常解码播放，退回应用时「继续观看」也记下了这一集。
- **日志落盘**：release 版是 GUI 子系统、没有控制台，14 处 `debugPrint` 以前全打在虚空里，扫描不到 / 同步不上时作者拿不到任何现场。新增 `AppLog`：UTF-8 行日志写 `<数据目录>/logs/app.log`，单条按 UTF-8 字节截到 4 KB，整份超过 256 KB 滚一份 `app.1.log`；启动记一行版本 / 平台 / 数据目录；「关于」对话框加「打开日志目录」。日志默认不落盘 (由 `main` 打开)，测试不打开就不会往真实 `%APPDATA%` 写文件；账号、密码、`Authorization` 头与 `sync.json` 内容不进日志，有一条红线用例 (真 WebDAV 客户端跑一轮同步) 守着。
- **数据目录收口**：`resolveAppDataDirectory` 从 `settings_store` 挪到 `AppPaths` —— 桌面端的 `AppPaths.dataDirectory` 原来只知道临时目录，按 TODO 的字面实现日志会落到 Temp。现在配置、扫描缓存、同步状态与日志从同一个入口派生。
- **同步**：PROPFIND 应答截断、`response` 没闭合或缺 `href` 时不再把攒下的半份列表交出去 (半份列表参与三路合并，云端文件看着就像凭空消失)，改为抛 `DavFormatException`，文案带「已解析 N 条 + 报文前 200 字符」；同步失败的提示补上「原因 · HTTP 状态 · 路径」，异常自己没带地址时退回配置里的服务器地址。
- **解析判据**：方括号噪音判据里的短词 (`bd` / `sc` / `tc` / `gb` / `v2` / `v3`) 补上词边界 —— 解析器拿它做子串匹配，以前 `[Scans]`、`[Escape]` 都会被 `sc` 吞掉。`bdrip` / `bdremux` / `bdmv` / `webrip` 等组合词显式留在噪音里，`[BDRip]` 的行为不变。默认判据自此随版本演进 (不再与 v1.19 逐字绑定)，已存配置要点一次「恢复默认」才会用上新默认值。
- **续播按钮**：单集名称没有集数时可能是整整一条标题，会把「续播」按钮撑到详情页文字栏的整宽、把同排另外四个按钮挤到下一行；改为按常态文案「续播 第 N 集」的 2 倍宽封顶并收省略号，宽度按按钮自己的文字样式现量，不写死像素。
- **工程**：`README` 首行的「当前版本」纳入 `app_info_test` 对账 (v1.57 的 tag 上它还写着 v1.56)；README 的 Android 播放器说明补成四档；删掉从来没生效过的 `dart_test.yaml` (`flutter test` 不读它的 `concurrency`)。

### v1.57

**新增 WebDAV 同步：四类配置与记录跨设备收敛，云端留 64 个版本**：

- **同步范围**：观看标记 (按视频内容指纹)、收藏、标签知识、匹配规则；媒体库、播放器、排序与播放记录一律不同步。
- **不丢数据的关键**：本地记一份「上次成功同步的快照」当基准，逐条取「变过的那边」，两边改了同一条才保留本地。首次同步与基准丢失时退化成并集，什么都不会删 —— 「启动时用云端覆盖本地」因此不会吃掉离线期间的改动。
- **触发与节流**：落盘后 3 秒尾部防抖、启动与回前台各一轮、退后台冲一次；`If-Match` 撞上别的设备刚写过的版本时整轮重来一次。
- **零依赖**：`dart:io` 的 `HttpClient` 直接发 PROPFIND / MKCOL / PUT / GET / DELETE，PROPFIND 的 XML 用手写 tokenizer 按本地名解析 (Nextcloud / 群晖 / 坚果云三种前缀都验过)，证书指纹用自己实现的 SHA-256。
- **坚果云实测**：ETag 不带引号、PUT 应答不带 ETag、`If-None-Match` 被忽略、不存在的路径 GET 回 409 而非 404 —— 正确性以「先 GET 比内容 + `If-Match`」为准。
- **Android**：release 包原本没有 `INTERNET` 权限 (只有 debug / profile 的 Manifest 里有)，补上并放行局域网明文 HTTP。

### v1.56

**Android 端多了「弹弹 play 概念版」这一档播放器，弹幕能自动加载**：

- **播放器选项**：设置 → 播放器里可选它，播放时用 `ACTION_VIEW` 指定包名 `com.xyoye.dandanplay`，经 `VideoFileProvider` 的 `content://` 把起播那一集交给它；没装时播放前拦下并提示。弹幕搜索、播放与进度由概念版自己管，「播放全部」只起播第一集。
- **弹幕一开始不加载的 root cause**：概念版用 `DocumentFileDanmuSource` 读文件算 hash，而 `DocumentFile.canRead()` 要求 `content://` 游标里有 `mime_type` 列；原生 FileProvider 只回 `_display_name` / `_size`，游标是「1 行 0 列」，`canRead()` 为 false → hash 算不出来 → 匹配静默放弃 (视频照播，不报错)。`VideoFileProvider` 子类补出 `mime_type` / `document_id` / `last_modified`，其余仍由 FileProvider 负责。真机验证：同一集经本程序打开后弹幕上屏，并写出第 1 话的弹幕 XML。

### v1.55

- **标签知识新增导演 / 主演 / 其他三栏**：加上原有的未知 / 制作公司 / 压制 · 字幕组，六栏之间都能自由拖放归类；导演、主演、其他写进配置与导入导出文件，旧配置与旧导出文件缺这三个键时按空名单读取。详情页把这三类标签画在 credits 里，「其他」与「未知」用同一种灰。

### v1.54

- **点标签搜索时搜索词包成 `[标签]`**：详情页与「标签知识」里的标签点一下，搜索框填的是 `[标签]` 而不是裸标签。目录名里的标签原本就是方括号形态，包上之后只命中这个标签，不会把标签当普通子串误命中标题或别的标签。

### v1.53.2

- **Android 详情页点封面也标出对应集**：点封面条缩略图后，它覆盖的第一集保持一圈琥珀金选中环，与 PC 端一致。触摸端没有 traditional 键盘高亮模式，之前 `requestFocus()` 虽然落上去了却没有可见反馈；选中态在点别处时收走，键盘聚焦选集时同步过去。

### v1.53.1

- **Android 加 U 盘库不再卡在「正在添加. . .」**：添加成功后对话框立即关闭，整盘扫描在后台跑 (冷扫实测 12 秒量级，以前这 12 秒全压在模态对话框里，看着像永久挂起)。`/storage/<卷 id>` 与 `/mnt/media_rw/<卷 id>` 也统一按卷 id 换算，大小写不同 (SAF tree id / 手输 / `StorageVolume.uuid` 三处不一致) 时照样能落到真实挂载点；系统选择器的路径换算同步改为按 `StorageVolume.directory` 的目录名匹配，不再拿卷 id 硬拼字符串。

### v1.53

**全库质量审查留下的 28 条待办全部清完**：一张跨版本持久化契约漂移就会让缓存与标记失效，一批静默失败 (结果丢了不报错) 会让用户看到「按钮没反应」，所以这一版以「正确性 + 有测试守着」为主：

- **七个用户能感知的正确性缺陷**：冷启动不再把全部入口报成「新增」；首播排序同年同月改按标题、同名重制版再按系列 id，顺序不再随重扫漂移；首页续播提示只求值一次、目录指纹一轮 build 只算一次；切版本后选集卡片与焦点节点按集身份走，不再串台；封面背景解码器显式 dispose；渐变烘焙缓存改用结构相等的键，hash 相撞不再串图；清表后在途烤图不再误删新挂的请求。
- **静默失败一档**：待确认的播放记录改队列，不再互相顶掉；扫描中断也带出已攒的指纹与诊断；Android 上选择器结果不再永久悬着 (伴生对象跨重建 + 90 秒超时兜底)，导入副本超过 7 天自动清掉；错误码按平台分表，Windows 的 1 / 13 不再被说成「权限不足」。
- **解析与平台边界**：多个数字方括号 first-wins (`某番 [01][02].mkv` 是第 01 集)；JPEG 的 SOF 贴着读窗末尾不再误判截断；平台判定统一走 `AppPlatform`；命名规则的兜底判据区分「键缺失」与「用户清空」，清空后不会重启又长回来。
- **性能**：扫描热路径上的正则全部预编译，`baseNameOf` 的两次正则编译改成手写分隔符扫描；封面扩展名优先级与 `imageExtensions` 同源，加新格式不会再静默排到最后。
- **工程与界面小刺**：C++ 壳在 `WM_DPICHANGED` 后重取缩放，混 DPI 多屏下 960 × 600 的下限成立 (`runner_tests` 39 条)；命名规则的「应用」回到主题形状；「继续观看」的「清空记录」补前置图标；FNV、方括号分词、UTF-16 转换三处重复实现各收口成一份 (前者是持久化契约，漂移即事故)。
- **文档**：AGENTS 273 → 196 行，测量台 / 打包分发的细节挪进 `docs/TOOLING.md`；CHANGELOG 近两版按自家约定收紧。

### v1.52

**四个待办收口：解析、Windows 链接、扫描 I/O 与文档**：

- **标题后的方括号四位数字算集数**：`海贼王 [1000].mkv` 以前集数丢失、排到所有编号集之后。root cause 是日期判据与集数判据在裸四位上重叠，而解析器对每个方括号都先判日期。现在按「形态 × 位置」区分：带月日的一律算首播日期，裸四位只在文件名开头算年份、跟在标题后算集数 (判据数据见 `NamingRules`)。
- **Windows 的符号链接 / 目录联接照常扫描**：`Thumbs` 是联接的作品以前整部从墙上消失，首页还会误报「缺少 Thumbs」。root cause 是列举用了 `followLinks: false`、而判断只认 `Directory` / `File`。现在按目标类型解析链接、用下探栈断环，坏链接按「读不了」记一笔。
- **扫描 I/O 砍半**：以前每个入口要列 3 次目录、`Thumbs` 2 次，每个视频 stat 2 次；现在一次列举收齐全部元数据，指纹退化成纯计算，命中项的旧条目也不再序列化穿过 isolate。2000 入口库首扫 7.3 s → 3.3 s。
- **README 补触摸操作**：新增「触摸操作 (Android)」一节，并写明「已看完」只改卡片样子、不推进续播点。

### v1.51

**首页排序与统计都能自己调了，Android 也能长按标记已看完**：

- **首页排序控件重做**：自绘的 `PopupMenuButton` 换成设置页同款的 `ControlDropdown`，四项名称改为「标题拼音 / 最近首播 / 最早首播 / 最近修改」，控件按内容收缩到 124 × 36。
- **首页统计可配置**：「设置 → 首页统计」的四颗开关分别控制作品数 / 海报入口 / 扫描用时 / 新增入口的显隐，允许全关也允许全开；第四项由「复用 N 个入口」改成「N 个新增入口」。
- **Android 长按标记已看完**：选集卡片长按切换，与右键 / E 键共用同一个回调；首次进详情页提示一次并记账 (`watchedHintShown`)，桌面端不弹。
- **Android release 签名与分 ABI 打包**：release 改用自己的 PKCS12 密钥签名，缺失时回退 debug 密钥；新增 `utils/build-droid.cmd` 与 `.sh`，跑 split-per-abi、列出产物并打开目录。

### v1.50

**Android 端从「能跑」收口到「能用」**：在 Android 14 (TB371FC) 与 Android 15 (iPlay60 mini Turbo) 两台真机上，把本机媒体、外置存储、权限与播放记录逐项验过，修掉挡路的问题：

- **扫描跳过系统目录**：把 `/storage/emulated/0` 整块当媒体库时，根下的 `Android/` (`data`、`obb` 从 Android 11 起对第三方不可读) 与 FAT 卡的 `LOST.DIR` 不再进入。判据分「名字表」与「位置规则」两层，用户媒体库里名叫 `Android` 的作品目录照常扫；手填这类路径做库时直接拦住。真机整库 4 个入口 / 649 ms、无权限错误提示。
- **读不了的目录说清是哪一类**：`FileSystemException` 的 `osError` 分成权限不足 / 目录不存在 / 其它三档 —— 库根读不了整库失败并写明原因，子目录读不了只记一笔继续扫，数量与样本进首页状态条与设置页行；空墙不再写「没有找到任何海报入口」，改成「媒体库现在读不了」。Windows 上造不出 EACCES，测试用 `debugSetDirectoryLister` 按路径抛真实错误码。
- **添加媒体库有三条路**：Android 上先给「快捷入口 / 系统选择器 / 手动输入」，快捷入口按 `StorageVolume` 列举 (内部存储 + 各外置卷，刚插上的 U 盘也在)；SAF 换算不出路径时改开「手动输入路径」对话框，校验在框内闭环。
- **外置卷路径修正**：SAF 选 U 盘原来一律报「读不了这个目录，请先开启「所有文件访问」」—— `treeUriToPath` 按 `/storage/<卷 id>` 硬拼，而这台机器上应用可见的是 `/mnt/media_rw/1231-100E`。改成先问 `StorageManager.storageVolumes` 的 `directory`、再退回常见挂载点；`getStorageRoots` 同步改按卷列举 (`getExternalFilesDirs` 看不到刚插的盘)。U 盘上的中文 / 空格 / 方括号目录名扫描、VLC / MX 播放 (`content://` 经 `FileProvider` 的 `<root-path>`) 都验过，U 盘库 29 入口 / 48 目录冷扫 787 ms。
- **未授权时不扫描**：没拿到「所有文件访问」时不再扫一轮 (那轮只会把每个库记成权限不足，还会用 0 入口的结果覆盖扫描缓存)；恢复权限后回前台自动补扫。设置入口三个 Intent 依次试并回报有没有真的打开，全打不开时改成教用户手动去找。
- **取消「打开方式」不再写继续观看**：`ACTION_VIEW` 成功只代表 Intent 发出去了。新增 `PlaybackConfirmation`：记录要等应用真的退到后台才落盘 (选中播放器是 `inactive → hidden → paused`，取消选择器只有 `inactive → resumed`)，并处理「平台通道回复晚于 paused」的竞态。
- **启动画面与启动耗时**：Android 12+ 的启动画面底色钉成应用背景色 (把该属性临时改红能整屏变红，证明生效；指向自适应图标的图标属性在那台 ROM 上不画，故未保留)，Android 15 上系统自己画出了应用图标。冷启动：debug 1255~1456 ms (Android 14) / 1929~2068 ms (Android 15 入门平板)，release 326~385 ms；500 入口库冷扫 2451 ms，2000 入口库 10189 / 11617 ms、增量重扫 4404 / 4566 ms。
- **交互**：「继续观看」长按唤出的小叉点空白处就收回；搜索框点外面或按「完成」收起输入法 (移动端 Flutter 默认不收)；打开 Android 13+ 预测性返回开关，但不接动画转场构建器 —— 避免把几何动画带回页面转场。
- **真机冒烟**：新增 `integration_test/android_smoke_test.dart` (自造库 → 墙 → 详情 → 播放请求)，`flutter test integration_test/android_smoke_test.dart -d <序列号>` 一条通过。

### v1.39.2

**Android 自适应图标前景从 52% 再缩到 42%** (用户反馈 52% 仍显满)：

- **原因**：自适应图标画布是 108dp，但启动器通常只展示中央约 72dp。52% 的前景 (约 56dp) 落在可见区域里约占 78%，所以 60% → 52% 的变化在桌面上不明显。
- **调整**：`FOREGROUND_SCALE` 0.52 → 0.42，前景约 45dp，可见占比约 63%；五个密度仍统一比例。
- **验证**：守护同一位置的桌面图标截图，按黑色图标外框对齐比较，52% 与 42% 的差异清晰可见；42% 被用户确认合适。

### v1.39.1

**Android 自适应图标前景缩小到 52%，并修正高密度下的缩放不一致**：

- **现象**：启动器里的前景图形偏满，圆形 / squircle 遮罩下几乎顶到安全区边缘。
- **修复**：`FOREGROUND_SCALE` 0.60 → 0.52 (约 56dp)；同时把 `thumbnail` 换成显式 `resize` —— `thumbnail` 不会放大小图，导致 xxxhdpi 前景实际只有约 39%，与低密度不一致。现在五个密度都是 52%。
- **验证**：生成 xhdpi 旧 / 新对照图，圆形与 squircle 两种遮罩下均能看到四周余量；`generate_icon.py` 重跑后各密度前景 bbox 比例一致。

### v1.39.0

**Android 全界面按 Windows 的 1280 逻辑宽基准放大** (用户报告)：

- **现象**：两端都是 16:10，但 Windows 的海报、文字、按钮都更大；Android 海报墙还算出 7 列，Windows 只有 6 列。
- **root cause**：布局全用逻辑像素，素材尺寸不随屏幕物理尺寸变。Windows 的逻辑视口是 1280 × 800，而平板是 1385 × 866 —— 同样的 168 ~ 226 海报格在平板上占屏更小，列数也因此多一列。不是文字缩放或字体问题。
- **修复**：新增 `AppUiScale`，Android 上按 `逻辑宽 / 1280` (1.0 ~ 1.3) 把整棵树缩到 1280 宽的视口再放大绘制；`MediaQuery.size`、padding、`devicePixelRatio` 同步调整。实现必须用 `FittedBox`：`Transform.scale` 直接包 `SizedBox` 时，MaterialApp 的紧约束会把子树撑回整屏，缩放后右侧被裁。
- **验证**：`ui_scale_test.dart` 断言 1385 宽 → 1280 宽视口；真机截图与 Windows 对照，海报宽度、顶栏、设置面板的相对尺寸一致。

### v1.38.3

**详情页操作按钮统一为桌面的 32 高** (用户报告)：

- **现象**：Android 详情页「播放全部 / 复制路径 / 收藏」这一排比 Windows 高 16 像素 (48 vs 32)。
- **root cause**：Android 默认 `standard` 密度 + `MaterialTapTargetSize.padded`，按钮外框被撑到 48；Windows 是 `compact` + `shrinkWrap`，只有 32。详情页这一排没有套 `ControlSlot`，于是直接跟着平台差异走。
- **修复**：这一排的 `Wrap` 局部套一层 `Theme`，把 `visualDensity` 与 `materialTapTargetSize` 钉成桌面那档；实心与描边按钮同高，设置页的 36 高输入框 / 按钮不受影响。
- **验证**：`test/detail_hero_test.dart` 断言播放按钮与复制按钮同高且小于 40；Android 真机截图和 Windows 端一致。

### v1.38.2

**统一输入框、添加按钮与应用按钮的高度** (用户报告)：

- **现象**：Android 上输入框比「添加」高 (44 vs 36)，「应用」又和「添加」不等高；Windows 看起来正常。
- **root cause**：输入框高度 = 文字行高 + `contentPadding`。HarmonyOS 在 13 号下的行高约 20，配上上下各 12 的 `contentPadding`，Android 的 standard 密度得到 44；Windows 的 compact 密度会再减 8，正好得到 36。按钮由 `ControlSlot` 钉死在 36，于是只有输入框在 Android 上变高。另外「应用」单独一颗时仍套着与描边按钮并排用的 1 像素内收，看起来比「添加」矮。
- **修复**：`AppTheme.inputTextStyle` 固定 20 行高；输入框 `contentPadding` 改为上下各 8 并加 `minHeight`；新增 `ControlTextField` 局部把密度钉成 standard，`SettingsDropdown` 同样处理；命名规则的单颗「应用」改用不内收的圆角形状，混合行仍保留 1 像素补偿。
- **验证**：真机截图确认输入框 / 添加 / 应用同为 36；`test/control_slot_test.dart` 与 `test/settings_screen_test.dart` 量高度，`test/settings_naming_test.dart` 量下拉与输入框等高。

### v1.38.1

**修复固定高度槽里的按钮文字被裁成一条横线** (用户报告)：

- **现象**：Android 上「标签知识」的「添加」与「命名规则」的「应用」只显示成一条横线；Windows 正常，换 HarmonyOS Sans 之后才明显。
- **root cause**：按钮主题给了上下各 16 的纵向内边距，而 `ControlSlot` 把按钮钉在 `AppTheme.controlHeight` (36)，文字只剩 `36 - 32 = 4` 像素，`Text` 默认 `overflow: clip` 把它裁成一条。旧字体在那一小条里几乎没有笔画，所以症状是「只看得见 `+` 图标」；HarmonyOS Sans 的横笔落在这一条里，才看起来像乱码。
- **修复**：填充 / 描边按钮的纵向内边距改为 8；`test/control_slot_test.dart` 量 `ControlSlot` 里「应用」「添加」的文字高度，4 像素会被拦住。
- **验证**：Android 真机与 Windows 重编后截图核对，标签知识添加行、命名规则应用按钮、详情页主按钮都正常；Windows 布局不变形。

### v1.38

**双端统一 HarmonyOS Sans SC，并修正权限提示的图标** (用户要求)：

- **字体**：把 HarmonyOS Sans SC (华为，可变字重 40~900，20.6 MB) 随包分发，拉丁与简体汉字同一字族；Windows 不再用 Segoe UI / 微软雅黑，Android 不再用 Roboto / Noto，两端逐字一致。Flutter 会把 `fontWeight` 映射到 `wght` 轴 (实测 w300~w900 逐档变化)，现有代码只写 `fontWeight` 即可；
- **许可**：字体按 Huawei 的 HarmonyOS Sans Fonts License **原样分发**，不许子集化或改轴；许可与版权声明随包放在 `assets/fonts/LICENSE-HarmonyOS-Sans.txt`，「关于」里加了一行字体声明；
- **代价**：debug APK 149 → 164 MB (+15 MB)，Windows 安装目录也 +20 MB；release 包同样会多出一个字体文件的体积；
- **权限提示**：「去开启」改用外跳箭头，不再与顶栏的设置齿轮撞图标；
- **验证**：Windows 与 Android 真机截图核对海报墙 / 详情页 / 设置页 / 关于，标题与正文的字重、按钮宽度、长标签换行都没有溢出。

### v1.37

**移植到 Android 真机 (TB371FC / Android 14)** (用户要求)：

- **同一个 Flutter 工程加 Android 壳**：界面、扫描、解析、缓存全部复用，平台边界收在 `PlatformBridge` / `StorageAccess` / `PlayerKind.available` 三处。配置目录改从 `Context.filesDir` 取 —— 不这么走会退到临时目录，重启即丢；
- **播放只有「系统默认」一档**：`FileProvider` 产出 `content://` 再发 `ACTION_VIEW`，一次只起播第一集；Android 上跳过 `watch_later` 探测，续播点退回 `RecentPlay` (只到集，没有集内进度)；
- **全盘访问是前置条件**：未授权时首页显示授权引导页 (`StoragePermissionPane`) 而不是空墙，从系统设置回来由 `AppState.onResumed` 重查并补扫。选目录走 SAF，把 `DocumentsContract` 的 tree id 换算成 `/storage/...` 真实路径；
- **触摸与排版**：锁横屏 + 沉浸式全屏；「继续观看」长按卡片唤出小叉 (命中区 36)；标签改 `LongPressDraggable`，并关掉触摸端 Tooltip 的长按 (它会和拖拽抢手势)；详情页隐藏「打开目录」；字体改 Roboto + Noto CJK 回退链，系统字号缩放夹在 1.2；
- **拼音排序**：`tool/generate_pinyin_table.py` 生成 20992 码点 / 410 音节的表 (约 65 KB Dart 源码)，`TextCollator` 在 Android 上按音节比较；Windows 仍走 `CompareStringEx`；
- **实测**：真机 3 部作品扫描 561 ms，缓存复用后 83~182 ms；15 部作品的海报墙滚动帧间隔中位 8.3 ms (120 Hz)，126 帧无一超过 16.7 ms；SAF 选目录换算出的路径与手写一致，VLC 正常播放 `content://` 视频；debug APK 含 3 个 ABI 约 163 MiB。

### v1.36

**「继续观看」按作品去重，并给卡片配上单独删除 (悬停小叉 + 键盘)** (用户要求 + 代码审核)：

- **同一部作品只留一条记录**：此前按「单集文件路径」去重，看完第 1 集再看第 2 集首页就多出一张一模一样的卡 —— 卡片上的作品标题、集名与封面都由续播点决定，两条记录长得毫无区别。身份改取系列 id (同一个入口目录的多个版本各播一集也收成一条)，写入时旧记录整条让位，读配置时把旧版本攒下的重复也收敛掉；手改 config.json 漏了 `seriesKey` 的记录按空串容错收下 (身份退回文件路径，同一集仍只留最新)，不再整条丢掉；
- **单条删除**：卡片右上角悬停露出小叉，点它只拿掉这一条 (标题行「清空记录」照旧整条清)，小叉**一露面就是红的** —— 分「先灰、压上去再红」两档时直奔右上角会先闪一帧灰 (实测第 0 帧灰、第 1 帧红)，指针在它边界上抖还会灰红乱跳。**键盘一路**：焦点在卡上按 `E` 唤出小叉并接管焦点，再按 `E` 焦点回到记录本身，小叉聚焦时按空格 / 回车删除 (按键由小叉自己吃掉，不泡成卡片的「打开详情页」)；点不开的僵尸记录 (库已移除 / 目录改名) 也进焦点系统，照样能删；
- **顺带修掉两个状态复用坑** (都由新用例守着)：删一条后 ListView 槽位腾挪，没 key 的话下一张卡会原样接盘上一张的唤出状态 (按 `E` 变成「收回」)；`Stack` 的条件子项没 key，焦点环时有时无会让小叉换槽位被重建 —— 刚拿到焦点就被换新，环随之消失。`_RecentCard` 按记录身份打 key，条件子项各给固定 key。

### v1.35

**修复重复标签让详情页红屏，并把「未收录的目录」提示改回键盘可达** (代码审核)：

- **同名标签撞 key**：同一个方括号在目录名里出现两次 (`[TRIGGER] 作品 [TRIGGER]`) 会解析出两枚同名标签，而详情页胶囊的 key 取自标签名，同一段里两枚于是共用一份 key —— debug 直接断言 `Duplicate keys found`、详情页红屏，release 下 assert 被裁掉，退回按槽位复用 Element。拼标签行时按名字去重，同名标签只画一枚 (`test/detail_hero_test.dart` 守着)；
- **未收录提示** (用户要求)：v1.34 把它从 `TextButton` 换成裸 `GestureDetector`，看着干净了，代价是掉出 Tab 序 —— 键盘用户打不开弹窗。改回 `TextButton` 但样子不变 (无底色、无悬停高亮、内边距为零，左缘仍与名字 / 路径齐平)，文字改琥珀金 `AppTheme.accent`；用例 (`test/scan_diagnostics_test.dart`) 量「左缘齐平、画出来的文字是琥珀金、Tab + Enter 打开弹窗」，撤掉修复时它报 `Found 0 widgets with type "TextButton"`。

### v1.34

**修复「标签知识」拖拽归类后标签持续处于高亮状态，并把「未收录目录」的提示收干净** (用户报告)：

- **现象与 root cause**：拖动一枚标签归类后，紧跟其后的那枚会接着亮着 —— 它挪进了前一枚空出来的槽位，而三栏的标签列表 (`Wrap`) 没有 key，Element 按序号复用，「正在悬停」这份状态就跟着槽位落到了它身上。给每枚标签按「栏名 + 标签名」补上 `key`，状态跟着标签本身走。详情页的两组 `TagChip` (制作公司 / 技术规格) 是同一类列表，一并补上 key；
- **回归用例** (`test/settings_screen_test.dart`)：三枚标签都在「未知」栏，把第一枚拖到「制作公司」，断言三栏里没有任何一枚还画着悬停那一档的底色 (0.22) 与描边 (0.75) —— 无 key 时它会报 `Actual: ['unknown/DMG']`。`_dragChip` 辅助函数一并改用**鼠标**指针：悬停态挂在 `MouseRegion` 上，触摸指针根本不进鼠标跟踪，用触摸拖测不出这一档。
- **媒体库行的未收录提示** (用户要求)：文案由「另有 N 个目录含视频但没有 Thumbs 文件夹，未收录」简化为「**存在未收录的目录**」，`TextButton` 换成「`MouseRegion` (手型光标) + `GestureDetector` + 一段与上方路径同色的 11.5 号文字」—— 去掉按钮那层底色与悬停高亮，左边缘也回到与名字 / 路径齐平 (实测用按钮时被它自带的 6 像素内边距顶进去，401 → 407)；弹窗标题由「未收录的目录 (「动画」)」改为「**未收录的目录**」；
- **守住的用例** (`test/scan_diagnostics_test.dart`)：新增一条量「提示文字的左边缘与路径一致、与路径同色、悬停光标是手型、祖先里没有 `TextButton`」，旧版在这条上量出 407 ≠ 401 与 `SystemMouseCursors.basic` 两处红。

### v1.33

**按代码审核清单修复 47 项问题** (高危 1 / 中危 7 / 测试与脚本 13 / 低危 26，清单本身随本版删掉)：

- **背景缓存的生命周期 (高危那一项)**：驱逐从 FIFO 改按最久没用，且**不再 dispose 正在绘制的图** (缓存上限 16 张约 4 MB，释放交 GC 终结器) —— 一集一张封面、集数 >16 的作品进来先插当前封面、400 ms 后再串行烤完整版，第 17 张的驱逐对象正好是屏幕上那张；同路径并发 `load` 共用一份在途烤图 (不再烤两次、也就没有没人认领的那张)，`clearCache` 连在途一起清并加代数守卫，过期在途结果不再写回；
- **写坏一个字段不再陪葬整份配置**：`AppSettings` / `LibraryConfig` / `RecentPlay` / `WatchedMark` / `NamingRules` 的标量字段全部改成类型容错读取 (类型不对就按「没有这个键」回落默认)，`namingRules` 逐字段独立回落；
- **扫描与续播**：「重新扫描」加重入守卫 (进行中的后续请求直接忽略)，缓存指纹改取开扫时的配置快照，扫描窗口里改过配置收尾自动补一轮；海报墙与「继续观看」的续播点改成每次墙 build 整批算一次 (单帧目录指纹调用 6 → 3 次)，继续观看的封面与集名也跟续播点走，与海报墙 / 详情页对齐；`scan` 与 `scanSync` 的重复编排抽成共用骨架；
- **封面选择与详情页**：`Thumbs` 里孤立的编号文件不再劫持整组封面 (同名主干下降重后 ≥2 张才算编号组，同号按扩展名去重)，没有编号组时回落常见封面名规则；无封面版本背景与 Hero 海报同源；元数据行改 `Wrap`，500 逻辑像素宽的窗口下不再溢出；封面预热 400 ms 延时受 `mounted` 守卫，页面关了不烤；
- **播放链路**：`PlayResult` 带上实际交出去的第一集 (弹弹 play / 系统默认档的续播不再指向被过滤掉的死文件)；回退启动改 `inheritStdio` (`normal` 会把 stdio 接成没人读的管道，管道一满子进程把自己堵死)；「打开目录」的启动失败不再漏成未处理异常；播放器探测记请求序号，过期结果不覆盖新结果；
- **解析边界**：`[11.5]` 这类小数集数不再退化成 11 (排序键按整段原文解析)；前导日期的月份不在 1..12 一律置 null (角标只留年份)；`watch_later` 里空路径的条目计入 `unreadableCount` (此前只有 `redirect entry` 算)；入口路径带尾分隔符时不再多截一个字符；
- **界面与主题**：成功绿 / 出错红收进 `AppTheme.okColor / errorColor` (五处字面量改引用)；`TagChip` 删掉无人调用的 `dense` 分支与 10.5 字号 (字号收敛到五档表的 11.5)；五个无状态的 `StatefulWidget` 改回 `StatelessWidget`；停用的媒体库胶囊改走次级灰且不可点选；「继续观看」缩略图的魔法数 120 收进 `AppTheme.recentThumbCacheWidth`；
- **测试与脚本**：`test_helpers` 的 `testAppState` 组装器收敛九个注入点 (30 处手写构造全部迁完，新增套件不再可能真跑 `where.exe` / `reg.exe` 或真拉起播放器，也不再枚举真实 `%APPDATA%` 目录)；补上「出错 = 红」优先级、封面条缩略图解码宽度、换封面不丢旧背景、400 ms 预热延时、`watchLaterNotice` 首页横幅、四档排序次序、PE 头与 `where.exe` ANSI 解码等缺口用例；`utils\test.py` 比对各轮挂点以区分「固定挂点的真实悬挂」与上游抖动，并加 300 秒看门狗；`smoke_shell.ps1` 的 `-Build` 补上实现，`drop.ps1` 打包前清掉残留的 `Setup.*` (否则旧产物会蒙混过「三件产物」守卫)，`build.ps1` 编译前探测 `flutter` 并给中文提示。

### v1.32

**播放器可选 mpv / 弹弹 play / 系统默认** (用户要求，设置页的播放器卡片重做)：

- **一个下拉选播放器，下面按选中的那一档显示各自的设置**，三档互不相干：mpv 那一档的旋钮 (路径 / 全屏 / 字幕子目录) 一字未动，弹弹 play 有一行与 mpv 同款的路径设置 (留空即按它注册的 `ddplay:` 专用链自动识别，填了就用手填的那个)，系统默认没有任何旋钮。播放调度抽成 `PlayerLauncher`，只做与播放器无关的三件事 (拦下空集、滤掉已不在的文件、按档转发)，参数组装留在各自的 launcher 里；
- **弹弹 play 的路径自动识别，也能手动换**：装过它的系统里都有 `ddplay:` 专用链注册项 (`HKCR\ddplay\shell\open\command`)，里面就带着 `dandanplay.exe` 的完整路径 —— 探测按系统 ANSI 解码读出它 (与 `where.exe` 同一条路)，再用命令行把整批集数一次交给它；路径行留空就是这个自动识别，填了则用手填的那个 (装了另一个版本时用得上)，**填错不悄悄换回自动识别的那个**，而是停下并提示点「自动」清掉。注册项解析不出程序时退回专用链本身 (按官方文档组装：`ddplay:` 前缀 + 整条路径的 URI 编码，前缀后面没有 `//`)，那条路一次只带得动一个文件。面板的「验证」会把注册项、最终用的程序与来源 (自动识别 / 手动指定) 都说出来；
- **系统默认**：把视频文件直接交给系统，由注册的默认关联程序打开，一次只打开起播那一集。Dart 侧没有查文件关联的渠道 (`Process.start` 走的是 `CreateProcessW`，对视频文件只会说「不是有效的 Win32 应用程序」)，所以新加了一条壳通道 `windows/runner/shell_open.cpp` (`ShellExecuteExW`)；
- **续播位置仍只有 mpv 给得出**：面板上 mpv 那一档写「续播位置由 mpv 的续播记录给出。」，另外两档写「续播位置由本程序的播放记录给出。」；
- 实测 (本机 Windows 11)：`ddplay:` 专用链确实拉起了弹弹 play；`ShellExecuteExW` 对没有默认程序的扩展名 **0.11 秒就返回** (拉起双击时那个「你要如何打开这个文件」提示)，不会卡住界面 —— 一度加上的「没有程序就先拦住」预检查因此撤回。

### v1.31

**收藏 / 标签知识导入导出 / 增量扫描** (功能补齐批次)：

- **收藏作品**：收藏的是**整部作品** (系列 id，与 `RecentPlay.seriesKey` 同一套身份) 而不是单集或单版本，落盘 `config.json` (配置版本 7，旧配置读到空表)。详情页操作按钮加「收藏 / 已收藏」切换 (琥珀金星)，海报卡片右上角画星标，顶部工具条加「只看收藏」开关 —— 这个开关刻意**不落盘**：它是「这次只想看收藏」的临时意图，不像排序那样属于浏览习惯。空态文案区分「还没有收藏的作品」与「没有匹配的作品」；
- **标签知识导入 / 导出**：名单只活在 `config.json` 里换机即丢。导出走「选文件夹 + 固定文件名 `tag_knowledge.json`」(格式 `{version: 1, tagKnowledge: {...}}`，**不给 C++ 壳加保存对话框** —— 导入用 `pickFile` 就够了)，导入走文件选择器并弹确认 (带两边条数) 后**整体替换**；解析失败或取消确认时现有名单一个字不动。标题行动作沿用 `TextButton.icon` 一档 (与「添加媒体库」「验证」「恢复默认」一致)；
- **增量扫描**：全量重扫时**遍历仍全量** (要发现新增 / 删除的入口)，但指纹没变的入口直接复用旧 `MediaEntry`，跳过解析与图片头读取。指纹覆盖解析语义范围 (入口直下、下探一层、`Thumbs` 直下 + 入口目录 mtime) 的文件元数据 (相对路径 / 大小 / mtime) 做 FNV-1a 64 位；语义范围精确对应解析时读过的文件，更深层目录的动静不让指纹白白失效。解析上下文 (`TagKnowledge` + `NamingRules` 的规范序列化) 一变整份作废 —— 改命名判据后的重扫是全量解析，不会拿旧规则的结果糊弄。指纹随 `scan_cache.json` 落盘，**启动后的后台重扫** (缓存载入 → 全量校验) 是最大的受益场景；首页统计行显示「复用 N 个入口」。指纹用文件元数据而不是内容哈希：stat 一次就够，「同大小同 mtime 的不同内容」在真实媒体库里基本不存在；
- **顺带**：`settings_about.dart` 的类名 `AboutSection` 与面板标题「扫描规则」历史错位更正为 `ScanRulesSection` / `settings_scan_rules.dart`；删掉空的 `TODO.md`；
- **测试稳定性判据补一条**：全量串行跑时连挂、但该套件单独跑能过，是 `flutter_tester` 上游抖动的另一形态 (实测 `test/keyboard_navigation_test.dart`)，按抖动论，别据此回滚 —— 写进 AGENTS.md 与 README。

### v1.30

**实心填充按钮的色块每边内缩 1 像素 (用户要求：它与描边按钮并排时「实心那个看着更大」)**：

- **用户原本的方案 —— 给实心按钮加一条 1 像素的全透明描边 —— 实测无效**。这条渲染路径上「填充」与「描边」是两回事：`FilledButton` 的底色由 `Material` 的 `PhysicalShape` 按 `shape.getOuterPath()` 裁剪，而 `RoundedRectangleBorder.getOuterPath` **与 `side` 无关** (只有 `getInnerPath` 才按 `strokeInset` 内缩)，于是加透明描边既不动色块边界、也画不出像素。逐像素实测 (测试环境 DPR 1，`RenderRepaintBoundary.toImage` 后扫琥珀金像素的外框；同一颗按钮，只换形状)：

  | 画法 | 布局尺寸 (`Material`) | 可见外沿 | 主题色填充区 | 色块每边比外框小 |
  | --- | --- | --- | --- | --- |
  | 实心 (原样) | 92 × 45 | 92 × 44 | 92 × 44 | 左 0.0 / 上 0.5 / 右 0.0 / 下 0.5 |
  | 实心 + 1 像素**全透明**描边 | 92 × 45 | 92 × 44 | **92 × 44** (与上一行逐像素相同) | 同上 |
  | 实心 + 1 像素底色描边 | 92 × 45 | 92 × 44 | 90 × 42 | 左 1.0 / 上 1.0 / 右 1.0 / 下 1.0 |
  | 实心 + 填充路径内缩 1 像素 (本次) | 92 × 45 | 90 × 42 | 90 × 42 | 左 1.0 / 上 1.5 / 右 1.0 / 下 1.5 |

  最后一列的 0.5 / 1.5 来自半像素布局 (按钮的 top 落在 x.5 上时，最外那一行只有一半被盖住，被混色过滤掉)。底色描边那一行也真的能收 1 像素，但它把最外一圈交给**固定底色** —— 按钮落在弹窗、海报背景或详情页那层 Mica 上就会露出一圈错的颜色，所以没采用。Bootstrap 那套 `border: 1px solid transparent` 之所以有效，是因为 CSS 的背景会被 padding-box 裁掉；Flutter 这条路径不是。
- **错觉的来路 (用户「实际测过像素是一样高」的前提是对的，本次复核也一致)**：描边按钮的 1 像素线由 `RoundedRectangleBorder.paint` 用 `drawDRRect` 画在外框**内侧最外一圈** (`inner = borderRect.deflate(side.strokeInset)`)，所以描边按钮的可见边界比它的内部区域大 1 像素；实心按钮的色块却铺满整个外框，并排看就「胖」这一圈。
- **做法**：`app_theme.dart` 末尾新增私有的 `_InsetRoundedRectangleBorder` (继承 `OutlinedBorder`)，`getOuterPath` / `getInnerPath` 一起按 `inset = 1` 内收，`filledButtonTheme` 用它替掉 `RoundedRectangleBorder`。**刻意不继承 `RoundedRectangleBorder`**：`Material` 每帧重建都会拿形状走一遍 `ShapeBorder.lerp` (收尾帧 t = 1)，而 `RoundedRectangleBorder.lerpFrom` 会把同类插值成**普通**圆角矩形，内缩会在收尾那一帧丢掉；不参与插值的形状让 `ShapeBorder.lerp` 退回 `t < 0.5 ? a : b`，收尾帧拿到的仍是内缩后的形状。继承来的 `dimensions` 仍是零，布局尺寸、与描边按钮的等高关系、`ControlSlot` 那套约束全不受影响，悬停 / 按下高亮跟着 `InkWell.customBorder` 一起内收。
- **守住的用例** (`test/app_theme_test.dart`)：形状级 —— `getOuterPath` 的外框必须正好是 `Rect.fromLTWH(1, 1, 98, 38)`、`dimensions` 必须是零；绘制级 —— 真画出来的琥珀金像素外框比 `Material` 每边小 1 像素 (区间断言，半像素布局下量出来是 1.5)，且实心与描边按钮的 `Material` 等高。对照组 (普通圆角矩形、普通圆角矩形 + 透明 1 像素描边) 量出来是 0 / 0.5，会被这条断言拦住。

### v1.29

**打包三脚本对齐最新技能规范 (用户要求；参考实现是姊妹项目 `intelligent_typer\utils\*.ps1`)**：

- **交互改成「跑完即退」** (本次的 root cause)：三个脚本原先结尾都调 `Wait-AnyKey` (读一个按键才退出)，`drop.ps1` 还会自动打开产物文件夹。技能的交互约定把两套分开 —— **批处理版** (`.cmd`) 才在 build / drop 结尾 `PAUSE` (可能被双击，窗口一闪而过)，**PowerShell 版** (`.ps1`) 三脚本一律不等待：`.ps1` 受执行策略限制不可能被双击、总是从终端调用 (窗口不会自己消失)，结尾等按键只会在被 `install.ps1` 串联或无人值守时干等 (`Wait-AnyKey` 里那句 `[Console]::IsInputRedirected` 只挡住了「输入被重定向」这一种形态，挡不住「被人忘在后台的新窗口」)。于是 `Wait-AnyKey` 整个删除，成功 `exit 0`、失败打原因后 `exit 1`，`drop.ps1` 保留成功时打开产物文件夹 (技能把这条列为批处理版的可选项，本项目从 v1.1 起就有，去掉反而丢功能)；
- **`drop.ps1` 补三道「宁可停下也不删错」的守卫**，都按参考实现与技能里的「删除铁律」来：
  1. **dist 里必须恰好一个 exe** —— 原先取 `$ExeFiles[0]`，多个 exe 时静默取第一个，项目名 (也就是安装目录名、快捷方式目标、桌面文件夹名、即将被删除重建的目录名) 会跟着错。`build.ps1` 每次都重建 dist，正常不会出现多个，出现就报错让人清干净；
  2. **三件产物缺一不可** —— 生成器要同时产出 `Setup.7z` / `Setup.ps1` / `Setup.cmd`，原先搬完才发现少了哪件 (去桌面上才看得出是半套)；现在搬之前逐件 `Test-Path`；
  3. **待删的桌面文件夹必须落在桌面之内** —— 下一步是 `Remove-Item -Recurse -Force` 整个删掉重建，删之前先断言路径以桌面目录开头；
- **错误处理改成 `$ErrorActionPreference = 'Stop'` + `try / catch / finally`**：原先压 `Continue`，靠每步比对 `$LASTEXITCODE`，`try { } finally { Pop-Location }` 的失败路径直接漏掉 (出错时 `Pop-Location` 与随后的 `Move-Item` 还会在错误的目录里继续跑)。现在压缩与生成放在同一个 `try` 里、`throw` 出去统一收尾；子脚本的 `exit 1` 也进了退出码约定 —— `build.ps1` 原先在 `Copy-Item` 之后用 `$LASTEXITCODE` 判成败，这个值可能还停在上一条原生命令 (flutter) 上；
- **UTF-8 控制台编码保持不动**：三个脚本开头的 `[Console]::OutputEncoding` / `$OutputEncoding` 是给子进程 (flutter / 7za / Gen-InstallScript3) 的中文输出用的，与本批删掉的「等按键」无关，删了中文日志就乱码。文件仍存成 **UTF-8 带 BOM** (含中文的 `.ps1` 用 Windows PowerShell 5.1 跑必须靠 BOM 才不被按 ANSI 解)；
- **没动的**：脚本名 (`build` / `drop` / `install`)、`utils\` 位置、`-uzp "*"` (gen3 的写法，不能换成 gen2 的 `#`)、三件产物一起移动、`install.ps1` 用独立进程跑子脚本 (它们以 `exit` 收尾，同进程调用会把本脚本一起结束)。

实测 (本机 pwsh 7.6.6 与 Windows PowerShell 5.1.26100.8115 各跑一遍，两版结果一致)：

- `build.ps1` 守卫失败路径 (临时把 `pubspec.yaml` 挪走) 打中文原因、不写盘、**退出码 1**；正常路径编译 release 并把产物归拢到 `dist\`、退出码 0；
- `drop.ps1` 全链路跑通：`dist\` 打包成 `Setup.7z` (29 942 963 字节 → 8 527 346 字节)、`Gen-InstallScript3 v3.3` 生成 `Setup.ps1` + `Setup.cmd`、三件一起落到桌面 `local_media_center\`；生成的 `Setup.ps1` 头部记录的完整命令与脚本发出的参数逐字一致 (`programs-notop -zf ".\Setup.7z" -uzp "*" -pf "local_media_center" -st "local_media_center\local_media_center.exe" -sn "本地媒体中心"`)，压缩包内 14 文件 / 7 目录、`local_media_center.exe` 与 `build\windows\x64\runner\Release\` 的那份同为 195 072 字节 (PE Subsystem=2，确非 Debug 的 1 423 360 字节)；
- `install.ps1` 端到端跑通：build → drop → 新窗口启动桌面 `Setup.cmd`，退出码 0；安装落地后 `%LocalAppData%\Programs\local_media_center\` 的 exe 从 16:19 的旧产物换成 17:00 那一份，桌面快捷方式「本地媒体中心.lnk」正常创建；
- 语法与兼容性：三个脚本过 `Parser::ParseFile` 无错误；`[System.IO.Path]::GetFileNameWithoutExtension` 与 `Get-Item` 的 `.BaseName` 在 5.1 上实测可用 (刻意不依赖 `Get-ChildItem` 的 `.BaseName`)。

### v1.28

**测试包装脚本从 PowerShell 换成 Python (`utils\test.ps1` → `utils\test.py`，用户要求)**：

- **做的事**：`utils/test.py` 与旧脚本逐条对齐 —— 跑前 `taskkill` 清残留 `flutter_tester`、失败按抖动特征判别并最多重跑三轮、有 `Expected:` / `Actual:` 立即判真回归、不带参数时逐个套件串行跑、显式补 `--concurrency=1` (调用方自己传了就以调用方为准)、其余参数原样透传给 `flutter test`、退出码 0/1 (找不到 `flutter` 时 2)。旧脚本删除，文档里的调用方式统一改成 `python utils\test.py`；
- **为什么换 (这是本批的 root cause，不是口味问题)**：pwsh 7 在 Windows 上按**控制台代码页** (本机 936/GBK) 写重定向与管道输出。同一个 `flutter test`，两种包装脚本落盘的日志逐字节实测：
  - `pwsh -File utils/test.ps1 … > log.txt`：`== flutter test (\xb5\xda 1/3 \xb4\xce) …` —— GBK 字节，按 UTF-8 读的父进程 (AI coding 工具、CI) 看到的是 `== flutter test (�� 1/3 ��)`；
  - `python utils/test.py … > log.txt`：`== flutter test (\xe7\xac\xac 1/3 \xe6\xac\xa1) …` —— UTF-8 无 BOM，同一双眼睛读出来就是「第 1/3 次」。
  - 迁移前逐项验证过 PowerShell 侧的修法 (见下面「顺带验证」)，结论是**能在 PowerShell 里修，但要在每个入口先设 `[Console]::OutputEncoding`，而 Python 只需 `sys.stdout.reconfigure(encoding='utf-8')` 一次**；子进程输出也按 UTF-8 解 (flutter test 自己写的就是 UTF-8，旧脚本是用 PowerShell 接管管道时被重新编码的)。
- **转换时踩到的两个真问题 (都靠跑一遍才暴露)**：
  1. `subprocess.Popen` 读完 stdout 不等于子进程已被回收 —— 此刻 `process.returncode` 还是 `None`，`None != 0` 会把**全绿的轮次判成失败**，还会顺着「有断言差异或无抖动特征串」的分支打出「真实回归特征」这种误导人的结论。必须 `process.wait()` 之后再取退出码。第一次冒烟就撞上了：`flutter test` 明确打印 `All tests passed!`，脚本却报失败；
  2. 开发这个脚本的验证脚本本身也踩了同一个编码坑：Python 在 Windows 上的**管道 stdout 默认走系统 ANSI 代码页** (本机 cp936)，第一版探针脚本自己就是乱码，甚至在打印替换字符 (U+FFFD) 时抛 `UnicodeEncodeError` 把验证打断。`sys.stdout.reconfigure(encoding='utf-8', errors='backslashreplace')` 之后才拿到可靠证据 —— 所以 `test.py` 里的 `force_utf8_stdio()` 是必需项，不是装饰。
- **顺带验证用户给的博客** ([修改 Powershell 7 默认编码为 UTF-8](https://blog.kaish.cn/posts/2026/fix-powershell-7-utf8-encoding-issue/)，只做验证，没动本机 profile —— 本机 `$PROFILE` 至今不存在)：博客的说法成立，且实测把它拆得更细 (pwsh 7.6.6 / 未加载 profile / 控制台 CP 936，判定一律看字节)：

  | 修正方式 | pwsh 自己写出的字节 | 原生命令输出 (UTF-8) 的解码 |
  | --- | --- | --- |
  | 不修正 | GBK (`\xd6\xd0\xce\xc4`) | 错误 (解成 `涓…`) |
  | 只 `[Console]::OutputEncoding` = UTF8 无 BOM | **UTF-8** | **正确** |
  | 只 `[Console]::InputEncoding` | GBK | 错误 |
  | 只 `$OutputEncoding` | GBK | 错误 |
  | 只 `$PSDefaultParameterValues['*:Encoding']='utf8'` | GBK | 错误 |
  | 只 `chcp 65001` | GBK | 错误 |
  | 博客四行全上 | UTF-8 | 正确 |

  - **起作用的是 `[Console]::OutputEncoding`** (PS 7 用它编码自己写出的文本、也用它解码原生命令的输出)，`[Console]::InputEncoding` 与 `$OutputEncoding` 单独设无效；
  - **`chcp 65001` 单独不够**：同一进程内实测 `chcp` 后 `cp=65001` 而 `[Console]::OutputEncoding` 仍是 `gb2312` (该值在进程内不随 chcp 变)。它的作用是把**控制台**的代码页改掉，且该属性属于控制台对象 —— 实测在子进程里 `chcp 65001` 会泄漏给同一控制台里的其它进程、并在调用方退出后继续有效 (本批的验证探针第一版就被自己泄漏的 65001 污染了后续实验，靠"每个子进程跑完由父进程还原"才拿到干净数据)；
  - **`$PSDefaultParameterValues['*:Encoding']='utf8'` 在 PS 7 上是冗余的**：实测 PS 7.6 的 `Out-File` / `Set-Content` 默认就写 UTF-8 无 BOM；而在 Windows PowerShell 5.1 (5.1.26100.8115) 上这行是**必需的** —— 那里 `Out-File` 默认写 UTF-16LE (`ff fe`)、`$OutputEncoding` 是 `us-ascii`、`[Console]::OutputEncoding` 是 `gb2312`；
  - 博客的场景被端到端复现：父进程按 UTF-8 读 `pwsh -Command "Get-Content <含中文的 UTF-8 文件>"` 的输出，不修正时是 `'��һ������ / ����ABC'`，加上那四行后是 `'第一行中文 / 中文ABC'` —— `Get-Content` 本身读得没错，坏在**往管道写回时按 GBK 重新编码**；
  - 这条链路的实测矩阵与结论已沉淀进 `powershell-windows-pitfalls` 技能 (含"不靠用户 profile、在脚本内部自救"的写法)，Flutter 侧的 Python 包装脚本配方沉淀进 `flutter-windows-desktop-pitfalls` 技能。

实测：Python 版包装脚本本身跑通了三件事 —— 单套件、`--name=关于` 中文参数透传 (过滤到那一条)、以及日志字节检查 (落盘 UTF-8 无 BOM、中文完好)；`app_info_test` 与 `settings_screen_test` 的定点跑在迁移前后各验证过一次。全量那一轮 33 个套件 **32 个绿**：`home_flow_test` 连续三轮被运行器抖动咬掉 (第 1 轮崩在第 6 条「详情页三个操作按钮等高」、其后 18 条连坐 `did not complete`；整轮日志里 `did not complete` 74 处、`Expected:` / `Actual:` **各 0 处**)，按既有判据不是回归 —— 该套件随后**单跑 3 次全绿** (每次 24 条)，且本批根本没碰 `lib/` 与 `test/` —— 单跑就是结论，不必再拉全量碰运气 (另两轮全量的首次失败点、`did not complete` 条数与 0 条断言差异完全一致，属同一形态；第三轮全量 33/33 全绿，只为留一份「全量曾经全绿」的档)。顺带印证了脚本的判别逻辑：它没有把这次抖动当成回归去报，而是按「环境抖动异常偏高」退出。

### v1.27

**设置页顶栏右上角加「关于」，弹出软件名称与版本信息 (用户要求)**：

- **入口**：`SettingsScreen` 顶栏 (「设置」标题与「重新扫描」那一行) 最右端加一个 `TextButton.icon`「关于」—— 样式跟着同一行的「重新扫描」与各面板标题行的「添加媒体库」/「验证」/「恢复默认」走：裸文字 + 前置图标、不带描边 (设置页里带底色 / 带框的只有主按钮「应用」「移除」那类)，图标 16 也是这一行的既有档位；
- **对话框**：版式照播放器面板「验证」弹出的 mpv 检测结果 —— 17 号标题「关于」+ 13 号正文 + 右下角一个「关闭」，正文用 `SelectableText` (报问题时能直接选中复制)。正文两行是软件名与「版本 1.27.0 (构建 28)」；
- **版本号从哪来 (本批唯一有取舍的一处)**：`pubspec.yaml` 的 `version` 仍是唯一来源 —— `flutter build windows` 从它往 `windows/runner/Runner.rc` 注入 `FLUTTER_VERSION*` (exe 属性页里看到的就是这份)，但 Dart 侧读不到它：运行时零第三方依赖 (`package_info_plus` 是插件)、标准库里没有取应用版本的渠道，分发包里也没有 `pubspec.yaml`。于是 `lib/app_info.dart` 里的 `AppInfo` (应用名 + `version` + `buildNumber`) 是一份**手写镜像**，由新增的 `test/app_info_test.dart` 拿 `pubspec.yaml` 的 version 逐字段对账 —— bump 版本号时漏改 `AppInfo` 就会报 `Expected: <1.27.0> / Actual: <1.26.0>` 这类断言差异。这条约定同时写进 `AppInfo` 的文档注释与 `AGENTS.md` 的「界面约定」，免得后来者以为这是第二份版本号而删掉它；
- **测试**：`settings_screen_test.dart` 新增「顶栏右上角的「关于」弹出软件名称与版本信息」 (点之前没有对话框；按钮位置在「重新扫描」右边；点开后对话框标题是「关于」，正文含软件名、版本号与构建号；点「关闭」后消失)。正文的断言**不写死版本号字面量**，值由 `app_info_test.dart` 与 `pubspec.yaml` 的对账守，这条只守「对话框确实把它显示出来了」—— 否则每版 bump 都要改两处测试。同一文件里「「重新扫描」与面板标题行的动作按钮同属一档样式」那条把「关于」也纳入清单；
- **反向验证**：把 `AppInfo.version` 改成上一版的 `1.26.0`，`app_info_test.dart` 报的正是 `Expected: '1.27.0' / Actual: '1.26.0'`；把「关于」换成 `OutlinedButton.icon`，`settings_screen_test.dart` 报 `关于 不该带描边` (`Expected: no matching candidates / Actual: Found 1 widget with type "OutlinedButton"`) —— 两条用例各自咬得住它要守的东西；
- 没动的：`lib/screens/settings/settings_about.dart` (类名 `AboutSection`、面板标题却是「扫描规则」) 与这个「关于」不是一回事，本批不碰它的历史错位，只把新对话框单独放进 `settings_about_dialog.dart` 并命名为 `showAppAboutDialog` (Flutter 自带同名 API `showAboutDialog`，照抄名字会让调用点歧义)。

实测：`utils\test.ps1` 全量 33 个套件**全绿** (新增 `app_info_test` 1 条；`settings_screen_test` 由 17 条增至 18 条)。本机 `flutter_tester.exe` 的运行器抖动 (上游 flutter/flutter#92428) 这一轮碰得比较密，判别均符合既有依据 (失败一律 `did not complete`、日志无 `Expected:` / `Actual:`、挂点每轮漂移、从挂点起后续用例连坐)：

- 全量那一轮里只有 `app_theme_test` 需要重跑 (第 1、2 次崩，第 3 次过)，其余 32 个套件一次通过；
- 定点跑 `utils\test.ps1 test/app_info_test.dart test/settings_screen_test.dart` 前两轮 `did not complete`、第三轮全绿 (18 条)；
- `settings_screen_test` 单跑三轮是 1 绿 2 崩，两轮的挂点都在第 8 条「字幕文件夹名那行」；
- **对照 (排除「本批改了设置页顶栏才更容易崩」)**：在 HEAD 的独立 worktree 里用同一条命令跑三轮，结果是 1 绿 2 崩 (崩的那两轮挂在最后一条「标签知识：三栏标签区固定等高」) —— 失败率与形态一致，挂点不同，与本批无关。

### v1.26

**设置页的「应用」按钮高度统一 (用户报的)**：

- **现象**：命名规则面板右下角那个「应用」比播放器面板里两个同名的「应用」矮 —— 它是设置页里唯一一个没套 `ControlSlot` 的按钮。Material 按钮的自然高度是「一行文字 + 上下各 8 的桌面端内边距」 (真实字体下约 34、测试字体下 32)，而另外两个被槽钉在 `AppTheme.controlHeight` (36)；按桌面端密度量内部那层 `Material`，实测 **32 与 36**；
- **修法**：给这个「应用」套上 `ControlSlot`。顺手改掉三处错话 —— `ControlSlot` 的文档原先写「只在『按钮旁边就是输入框』的行里用：别处按钮自带的高度已经是对的」，命名规则面板的注释也写着「旁边没有输入框，不需要 `ControlSlot` 凑等高」：**按钮的自然高度本身就够不到 36**，套不套槽该按「它要不要与 36 的控件对齐」来定，而不是按「旁边有没有输入框」。`ControlSlot`、`AppTheme.controlHeight` 与那处调用点的注释现在都这么写；
- **测试**：`settings_screen_test.dart` 的「设置页里输入框与旁边的按钮等高」把命名规则那个「应用」也纳入清单 (新增 `_namingApplyButton()`：`NamingRulesSection` 内 + `FilledButton` + 文案「应用」)。反向验证就是这次报上来的现象 —— 不套槽时那条断言报 `Expected: <36.0> / Actual: <32.0>`；
- 没跟着改的：设置页顶栏的「重新扫描」与各面板标题行的动作按钮 (「添加媒体库」「验证」「恢复默认」) —— 它们不与任何 36 高的控件同行，彼此之间是一致的。

实测：`utils\test.ps1` 全量 32 个套件这一轮 31 个绿 —— `detail_cover_flow_test` 连续三轮 `did not complete` (无断言差异，判据同 v1.23)，单跑一次即全绿，与本批无关；本批改到的 `settings_screen_test` (18 条) 与 `settings_naming_test` (5 条) 都全绿。

### v1.25

**设置页「播放器 (mpv)」面板的两行重排：mpv 路径行的三个按钮、字幕文件夹名那一行**：

- **mpv 路径行的三个按钮**：顺序改成「自动 → 浏览 → 应用」 (原来是「浏览. . .」「应用」「自动探测」)，名称按用户给的三个词简化；「自动探测」原本是裸文字的 `TextButton`，现在与「浏览」同为描边按钮，只有「应用」是填充的主按钮、靠右收尾；`_kPathActionWidth` (88) 一并撤掉 —— 那是 v1.8 为「两个标签宽度差近一倍、并排看着不齐」钉的同一个宽度，这次改回各自的自然宽度，`ControlSlot` 只负责把高度对齐到输入框；
- **字幕文件夹名那一行**：说明「相对视频目录，默认 Subs。」原来贴在这一行的右端，现在挪到「字幕文件夹名」下面 (与上面两行开关的「标题 + 说明」同一个排法)；输入框从固定 180 改成吃掉剩余宽度、右端留给「应用」，于是这一行的「应用」右缘与上面那行最后的「应用」右缘齐平 (实测两处右缘同为 1345 逻辑像素那一列)；
  - 这句「和上面的相同」曾有两种读法：「与上面两行开关同一排法」与「说明挂在输入框下面」。两种形态都出图给用户看过，**确认要的是前者** —— 说明挂在标题下面；
- 测试：`settings_screen_test.dart` 里原来的「浏览. . .」与「应用」等宽那条，换成「三个按钮按「自动 / 浏览 / 应用」从左到右排，样式分两档」 (断言顺序、`自动` 是 `OutlinedButton`、旧的 `TextButton`「自动探测」不再存在、宽度不再被钉成同一个值)；新增「字幕文件夹名那行：说明在标题下面，输入框拉长到「应用」之前，右缘与上面齐平」 (量说明与标题的位置关系、输入框宽度、两个「应用」的右缘)；「输入框与旁边的按钮等高」那条的按钮清单跟着改名；
  - 宽度那条为什么不断言「三个宽度互不相同」：测试字体每个字形都是等宽方块，「自动」与「浏览」同为两个字、同为描边按钮，自然宽度本来就相等 —— 断言改成「同为描边的两个相等、填充的那个不同」，它在旧实现 (两个都钉 88) 下是红的；
  - 反向验证：把 `_kPathActionWidth` 与顺序改回 v1.24 的形态，新用例报的是 `find.widgetWithText(OutlinedButton, '自动')` 找不到 / `browseWidth == applyWidth`；
- 人眼复核：临时入口点 (profile 构建 + `RepaintBoundary.toImage`，注入内存配置仓库与替身探测) 把这一面板出图两次 —— 说明在标题下面、说明在输入框下面各一张，两行「应用」右缘对齐在两张图里都成立，用户据图确认了前者；出图用的临时工具用完即删。

实测：`utils\test.ps1` 全量 32 个套件**全绿**；本批拆成两条提交，中间态 (只改按钮行) 与最终态各自跑过一次 `settings_screen_test` 的 18 条，都全绿；全量那一轮 `transition_performance_test` 连撞两次上游运行器抖动 (`did not complete`、无断言差异)，第三轮通过。

### v1.24

**「命名规则」里那个单集名称拆分的下拉，从字体到外观都归位到与同一栏输入框同一套**：

- **字体不是一套 (用户报的问题)**：`DropdownButton` 把它收到的 `style` **整份**塞进自己的 `DefaultTextStyle` (框架 `dropdown.dart` 的 `_textStyle => widget.style ?? textTheme.titleMedium`)，展开后的菜单项用的还是同一份 —— 不像普通 `Text` 那样与继承来的样式**合并**。代码里那份 `TextStyle(fontSize: 13, color: textPrimary)` 没带字体族与汉字回退链，于是下拉里 (含展开后的菜单项) 的汉字掉回引擎自己挑的字体，与旁边走回退链的标签 / 输入框不是一套字形。实测 (把 `RenderParagraph` 里那份解析完的样式打出来)：下拉与菜单项是 `family=null fallback=null`，而旁边那行的标签、输入框里的 `EditableText` 都是 `family=Segoe UI` + 17 条汉字回退链；
  - 修法：`AppTheme` 里的字体基座从私有的 `_fontBase` 提为公有的 `fontBase`(组件主题与「自己搭 `DefaultTextStyle`」的控件都从它取字体)，下拉的 `style` 改为 `AppTheme.fontBase.copyWith(fontSize: 13, height: 1.5, color: textPrimary)`；
- **顺带把外观也统一了 (同一处控件，用户确认一并改)**：裸 `DropdownButton` 画出来是 **48** 高 (`DropdownMenuItem` 自带 `_kMenuItemHeight` = `kMinInteractiveDimension` 48 的最小高度；`isDense` 的按钮也有 `_kDenseButtonHeight` 24 的硬下限)、底下还压着一条 1 像素的 `#BDBDBD` 浅灰下划线 —— 在近黑底上很显眼，而上面六行输入框都是 36 高、无下划线。改用 `DropdownButtonFormField`：它内部是 `DropdownButtonHideUnderline` + 带 `inputDecoration` 的 `DropdownButton`，直接吃主题的 `inputDecorationTheme` (surfaceHigh 底、divider 描边、8 圆角、上下各 12 内边距、焦点态琥珀金描边)，再配 `isDense: false` + `itemHeight: null` + `selectedItemBuilder`(按钮内容改由普通 `Text` 决定，绕开 `DropdownMenuItem` 的 48 下限) —— 量出来与输入框同为 **36**，菜单项仍按 48 排。`height: 1.5` 也是这一步的必需项：输入框里的文字走 `bodyLarge`(行高 1.5)，不带上的话这行字只有 13 高、整个控件比输入框矮 7 像素；
- **展开后的菜单比控件宽 40 像素 (用户接着报的)**：框架给菜单留的是一份 `_kUnalignedMenuMargin` (start 16 / end 24)，菜单宽度取「按钮矩形 + 这份边距」，于是比控件宽 40 像素、左右各探出去一截 —— 实测控件 `139 → 1579` (1440 宽)，菜单 `120 → 1600` (1480 宽)，看着像另一个控件。`DropdownButton` 没有公开的 `menuMargin` 参数，靠外面套一层 `ButtonTheme(alignedDropdown: true)`：这条路上边距取 `_kAlignedMenuMargin` (全零)，菜单宽度就取按钮自己的宽度。该开关的另一半效果 (给未带 `inputDecoration` 的按钮换内边距) 与本控件无关 —— 它走的是 `inputDecoration` 那条路。改后实测控件与菜单同为 `139 → 1579`；
  - 测试：同一条用例里加了「菜单宽度 = 控件宽度、左右边界对齐」三行断言 (面板里唯一的 `ListView` 就是菜单，6 个输入框用的是 `EditableText` 内部的 `Scrollable`)。**反向验证**：把 `alignedDropdown` 改回 false，用例报 `Expected: <1440.0> / Actual: <1480.0>`；
- 测试：`settings_naming_test.dart` 把原来那条字体用例扩成「下拉与同一张面板里的输入框同款：字体、高度、外观」—— 按桌面端密度 (`VisualDensity.compact`) 量 `InputDecorator` 里那个画底色与边框的 `CustomPaint`、与输入框对齐；读 `RenderParagraph` 的样式比对字体族与回退链 (展开后的菜单项也查)；断言 `InputDecorator` 与 `DropdownButtonHideUnderline` 都在，菜单与控件等宽对齐。**反向验证**：把下拉换回 v1.23 的裸 `DropdownButton`，用例报的正是 `Expected: 'Segoe UI' / Actual: <null>`；「恢复默认」那条也补了「下拉跟着回到默认策略」的断言 (它的值现在由 `DropdownButtonFormField` 自己存，`initialValue` 变了才同步)；
- 人眼复核：临时入口点 (profile 构建 + `RepaintBoundary.toImage`) 出图看过收起与展开两种形态 (展开菜单靠往树上打真指针事件点开)，字体与同栏的标签 / 输入框一致、菜单底为 `surfaceHigh`、选中项高亮、菜单与控件左右边界齐平；出图用的临时工具用完即删。

实测：本批分两次跑 `utils\test.ps1` 全量 32 个套件 —— 字体与外观那一轮**全绿** (中途 `media_image_test` 与 `settings_naming_test` 各撞一次上游运行器抖动，判据是 `did not complete`、无断言差异，脚本自动重跑后通过)；补上菜单对齐后再跑一轮 31/32，`resume_test` 连续三轮 `did not complete`，单跑一次即全绿 (本机运行器抖动的老毛病，与本批无关)，`settings_naming_test` 同样是重跑后全绿。本批改到的 `settings_naming_test` 5 条。

### v1.23

**两处设置页整改：「重新扫描」不再是与众不同的带框按钮，「验证」弹窗里 mpv 版本行的乱码修掉**：

- **「重新扫描」的样式归位**：它是设置页顶栏的 `OutlinedButton.icon`，整个设置页里只有它一个带框的标题行动作 —— 各面板标题行的「添加媒体库」「验证」「恢复默认」都是 `TextButton.icon` (裸文字 + 前置图标)。改成同一档之后，设置页里带底色 / 带框的只剩主按钮 (「应用」「移除」与对话框的「取消」那类)；
- **「验证」弹窗里 `©` 变成了「漏」**：`MpvLauncher.version()` 用 `stdoutEncoding: const SystemEncoding()` 读 `mpv --version` 的输出，而 `SystemEncoding` 在 Windows 上是系统 ANSI 代码页 (本机是 GBK) —— mpv 的版本行按 UTF-8 写出 `©` (本机逐字节实测是 `C2 A9`)，`C2 A9` 正好是「漏」的 GBK 编码，于是弹窗里显示成「Copyright 漏 2000-2025」。改为拿原始字节 (`stdoutEncoding: null`) 交给 `versionLine` 按 UTF-8 解，坏字节由 `allowMalformed` 换成替换字符 —— 一个非法字节不该让整个验证退化成「无法执行 $executable --version」；
  - **同一处的 `_where` 没跟着改，是对的**：`where.exe` 往管道里写的是 ANSI 字节 (实测造一个 `测试程序.exe` 放进 PATH，`where.exe` 输出的中文路径字节是 `B2 E2 CA D4 ...`，UTF-8 解出来全是替换字符、ANSI 解才是原名)，与 mpv 的 UTF-8 输出正好相反。这条已写进 `_where` 的注释，免得下一个人「顺手统一」；
  - 测试：`mpv_launcher_test.dart` 新增 `versionLine` 三条 —— 逐字节照抄本机 mpv 0.41.0 的 `--version` 前两行 (含 `C2 A9` 与 CRLF)、首行为空时顺延到下一个非空行、坏字节换替换字符。**反向验证**：把 `versionLine` 换回 `SystemEncoding` 解码，用例报出的正是 `Actual: 'mpv v0.41.0 Copyright 漏 2000-2025 mpv/MPlayer/mplayer2 projects'`；
- 测试：`settings_screen_test.dart` 新增一条「重新扫描与面板标题行的动作按钮同属一档样式」 (四个按钮逐个断言是 `TextButton` 且不存在同名的 `OutlinedButton`)，把顶栏那一处换回 `OutlinedButton.icon` 即红。

实测：`utils\test.ps1` 全量 32 个套件，30 个在包装脚本里全绿；`home_flow_test` 与 `keyboard_navigation_test` 连续 3 轮撞上游运行器抖动 (失败全是 `did not complete`、无 `Expected:` / `Actual:`、挂点每轮漂移；后者单跑 3 轮是 2 绿 1 崩，前者 v1.22 已记过)，与本批改动无关。本批碰到 / 新增用例的套件本轮全绿：`mpv_launcher_test` 13 条、`settings_screen_test` 16 条 (含新增那一条)。

### v1.22

**两处界面细节整改：初次启动引导页的两个按钮不再一高一矮，详情页封面条的缩略图补上悬停反馈**：

- **引导页两个按钮高矮差 1 像素**：按钮高度 =「图标与文字里更高的那个」+ 同一份上下内边距 (桌面端密度下是 16 像素)，而「选择文件夹」的图标是 18、「打开设置」是 17 —— 按桌面端的 `VisualDensity.compact` 量内部那层 `Material`，实测 34 与 33，并排看就是一高一矮。把两个图标都统一到 18 之后，两者都不高于文字行高，高度只由同一份内边距与行高决定，任何字体下都相等 (取值与理由同详情页三个操作按钮的 `_kHeroActionIconSize`)；
- **详情页封面条的缩略图悬停没有任何反馈**：v1.21 把「悬停切换预览」摘掉之后，那一层的 `MouseRegion` 只剩一个指针形状，十来张缩略图扫过去全是死的，用户只能靠猜哪张点了会变。现在悬停把这一张的描边从分隔线色 (`#232A36`) 点亮到强调色压到 0.65 (与选集卡片悬停同一个值)，120 ms 过渡；描边宽度不跟着悬停变 (选中 2 / 其余 1)，鼠标进出时缩略图本身不会跳。**切换预览仍然只认点击与键盘焦点**，悬停只点亮自己；
- 测试：`home_flow_test.dart` 新增「引导页的两个按钮等高」一条 (按桌面端密度量内部那层 `Material`，与「详情页三个操作按钮等高」同一套量法)，`detail_covers_test.dart` 新增「悬停点亮描边、移开收回、不抢选中那圈满强调色」一条。两条用例都做过反向验证：改前分别量到 34 / 33 与分隔线色，改后才相等 / 才变强调色。

实测：`utils\test.ps1` 全量 32 个套件，31 个在包装脚本里全绿；`home_flow_test` 这一轮连续 3 轮撞上游运行器抖动 (失败全是 `did not complete`、无 `Expected:` / `Actual:`、挂点每轮漂移 —— 第 5 条与第 17 条各挂一次)，与本批改动无关，证据是把新增用例摘掉、回到 HEAD 的 23 条版本单跑 3 轮同样是 1 绿 2 崩。新增的两条用例在每一轮跑到的部分里都通过。

### v1.21

**两处交互整改：详情页的封面预览不再跟着悬停走，命名规则面板的两个按钮归位**：

- **详情页预览只认「点击缩略图」与「键盘聚焦选集」**：
  - 原行为：光标扫过选集卡片或封面缩略图，左侧主视觉与整页背景就跟着换 —— 只是想扫过选集区找一集点开，背景也一路换过去 (每次换都要解码 + 烘焙一张背景)，扫完停在哪张全看运气；
  - 现行为：悬停只点亮卡片自己；**点封面条上的缩略图**才把预览换成那一张，并照旧滚到它覆盖的第一集、把焦点落上去；**键盘聚焦哪一集，预览就换哪一集**；焦点离开后预览停在原处 (不回落)。「当前封面」的取值从「光标或焦点最后指向的那张」改为「点击的缩略图或焦点最后指向的那张」；
  - 关键实现细节：点击路径在 `onTap` 里**立即** `_pointAt`，不能只靠「焦点落到那一集再上报」—— `FocusableActionDetector.onShowFocusHighlight` 被 `FocusManager.highlightMode` 门控 (框架源码 `actions.dart` 的 `shouldShowFocusHighlight = _focused && _canShowHighlight`)，鼠标点过之后 highlightMode 是 touch，此时 `requestFocus` 根本不触发 `onFocusChanged`；旧实现里这条路走得通是因为悬停先换好了预览，悬停一撤它就是断的；
  - 封面条右上角的提示文案从「悬停预览 · 点击跳到对应集」改为「点击预览 · 跳到对应集」；
  - 测试：`detail_cover_flow_test.dart` 两条悬停用例改写 (悬停不切换、点击才切换、键盘聚焦切换、焦点离开不回落)，`detail_covers_test.dart` 撤掉悬停上报用例，`EpisodeTile` 与 `FocusableCard` 的 `onHoverChanged` 参数随之删除 (零调用点)；顺带踩了一次测试惯性：在 800 × 600 的窄视口用例里补「点击后主视觉换图」的断言会挂 —— 滚到那一行时 `DetailHero` 早已滚出 sliver 缓存范围被回收，finder 找不到元素，这类断言只能放在整页放得下的宽视口用例里；
- **「设置 → 命名规则」按钮重排**：「恢复默认」挪到面板标题行右侧，与播放器面板的「验证」同一样式 (`TextButton.icon` 配 `settings_backup_restore_rounded` 图标)；「应用并重新扫描」改名「应用」，靠右下角收尾 —— 主按钮只有一个后不再与别的按钮配对钉宽，旁边也没有输入框，`ControlSlot` 一并撤掉；面板说明文字同步改为「改完点『应用』，会用新判据重新扫描」。改名带来一次测试惯性：「应用」在整个设置页不再唯一 (命名规则的也是 FilledButton)，`settings_screen_test` 两条等高 / 等宽用例的裸 `widgetWithText(FilledButton, '应用')` 直接命中多候选，已换成圈进 `PlayerSection` 的查找器。

实测：`utils\test.ps1` 全量 32 个套件逐个跑，30 个全绿；`home_flow` 连续三轮挂运行器抖动 (单跑 23 条全绿，与本批无关)，`settings_screen` 的两处失败是「应用」改名造成的候选不唯一 (真回归，修复后单跑 15 条全绿)，修复后整套复跑确认。

### v1.20

**三条整改，来自一次代码评审：命名规则别再堆分支、AppState 别再当门面、启动别再等全量扫描**：

- **命名规则改为可配置的判据表**：
  - 现象 (评审指出)：目录名 / 文件名的解析是「新形态就开一个分支」的补丁永动机 —— 方括号日期、集数、噪音、单集名称拆分各写死在 `FolderNameParser` / `EpisodeNameParser` 里，目录名与文件名的 `_specRe` 已经各写一份并漂移 (文件名那份多吞 `chs / v2 / repack`，目录名那份多认 `bluray / 4k / dts-hd`)；「对不上就把第一段当作品名」这类启发式没有出口，每个真实媒体库都会带来新形态，这条路的终点是规则表比业务逻辑还长；
  - 修法：判据收敛成 `NamingRules` 一张表 —— 前导日期、方括号集数、无括号集数写法 (按序的兜底列表)、方括号噪音、标签规格、标签语言、单集名称拆分策略共七条，解析器只做按表比对。表进 `config.json` 的 `namingRules` (配置版本 6)，**默认值就是历来内置的那套规则，解析结果与从前完全一致**；启发式「第一段当作品名」变成显式策略 `TitleSplitPolicy` (`matchThenFirst` / `matchOnly` / `off`)。设置页新增「命名规则」面板：六条判据 + 拆分策略 + 「恢复默认」，判据写坏了 (非法正则) 拦住不落盘也不重扫；
  - 防御：手改配置不再拖崩扫描 —— 非法正则回落默认判据 (`NamingRules.compile`)，捕获组不够按「没取到」处理 (此前 `match.group(2)` 直接 `RangeError`)；
  - 测试：`test/naming_rules_test.dart` 16 条 (JSON 往返、改一条判据就改一个解析结果、写坏回落、拆分策略三态)，`test/settings_naming_test.dart` 4 条 (填表 / 应用落盘并重扫 / 写坏拦住 / 恢复默认)，既有解析器与扫描套件照旧全绿；
- **AppState 拆成组合根**：
  - 现象 (评审指出)：AppState 用约 40 个纯转发成员把四个控制器抹平成一个上帝对象，每加一个功能都要在门面上开个口子 —— 转发只是把耦合换个地方集中，而且已经积了 `totalSkippedVideoDirs` / `entriesOf` 两个无人调用的死 API；
  - 修法：AppState 只留三件跨领域的事 —— `bootstrap` 的启动编排、`removeLibrary` 的「先撤选中再删库」守卫、`dispose` 收摊；其余全部归还四个控制器，界面按域直取 `config` / `library` / `catalog` / `player`。`playFrom` 的续播连播换算下放 `PlayerController` (与 `play` 同域)，媒体库清单归 `LibraryController`，`sortMode` 归 `CatalogController`。纯行为保持的重构：29 个测试套件结果与改前一致；
- **启动两段式：先出缓存墙，后台重扫刷新**：
  - 现象：每次启动都要等全量扫描完成才有墙，扫描虽在 isolate 里跑，首屏照样空着，媒体库越大等得越久；
  - 修法：扫描结果整份落盘 (`%APPDATA%\local_media_center\scan_cache.json`)，`MediaEntry` / `MediaEpisode` / `MediaCover` / `MediaMeta` / `LibraryScanResult` / `ScanReport` 补上 JSON 序列化。`bootstrap` 先 `loadCache` 把上次的墙放上屏，`rescan` 完成后整份替换；缓存按上下文指纹失效 —— 媒体库清单 / 标签名单 / **命名判据**任一变化，解析结果就会不同，旧缓存直接作废 (宁可退回「等扫描」，不拿旧规则的结果糊弄)。写入两步原子 (`.tmp` → 改名)，读坏 / 读不出一律当没有缓存、不报错；
  - 没做的事：**全量遍历本身不跳过任何目录** —— 目录 mtime 不向上传播 (深层改动不改父目录 mtime)，拿它跳过子树会漏改动。缓存解决的是首屏，不是遍历成本；
  - 测试：`test/scan_cache_test.dart` 9 条 (文件格式往返、指纹失效、损坏 / 版本不符防御、不留临时文件、`loadCache` 只出墙不扫描、`rescan` 替换并落盘、`bootstrap` 的 load → scan → save 次序)；构造 `AppState` 一律注入缓存替身 (真实异步文件 I/O 会让 widget 测试悬挂，`test_helpers.dart` 顶部约束已补这条)。

实测：`utils\test.ps1` 全量 32 个套件，31 个在包装脚本里全绿；`settings_screen_test` 三轮撞上 flutter_tester 抖动、单跑 15 条全绿 (v1.19 的基线跑同样会撞这个套件，与本批改动无关)。新增用例 29 条 (命名规则 20 + 扫描缓存 9)。

### v1.19

**三条工程加固，来自一次代码评审：续播降级要说出口、目录没被收录要说原因、C++ 壳要有冒烟**：

- **watch_later 解析防御**：
  - 现象 (评审指出)：`WatchLaterStore._parse` 对一切异常一律静默返回 null，续播悄悄退回应用内播放记录 —— mpv 换条目格式或记录损坏时，用户看到的是「续播忽然回到第一集」，无从排查；
  - 修法：解析结局分成三类 (视频条目 / mpv 给目录写的 redirect entry / 读不出来)，`readSnapshotSync` 把前两类之外的条目数进 `WatchLaterSnapshot.unreadableCount`；`PlayerController.watchLaterNotice` 把它换算成一句人话，首页在现有通知条区展示。降级行为本身不变 (续播记录仍是锦上添花，兜底依旧是应用内播放记录)，这次只把降级说出来；提示与海报墙每张卡的续播点查询共用同一份按目录指纹记忆化的快照，指纹没变时只多一次目录列取；
  - 测试：新增 `test/watch_later_store_test.dart` 13 条 —— mpv 0.41 实测格式、redirect entry 不算异常、合法与非法混存各归各位、目录缺失、`readSync` 兼容，以及提示随指纹刷新 (条目修好后提示消失)；
- **扫描可诊断性**：
  - 现象：「明明有视频，海报墙上却没有」此前无法自查 —— README 只能告诉用户这是设计如此，具体哪些目录没被收录、为什么，应用一概不说；
  - 修法：`LibraryScanner.walk` 在目录没有 Thumbs 但直接含视频文件时计入 `skippedVideoDirCount`，路径样本封顶 200 个 (计数永远给全，超出时界面提示「其余 N 个未列出」)；入口目录内部不再下探，所以 `SP\` 这类子目录不会误报，空目录与只有无关文件的目录也不算。设置页媒体库行在数量大于 0 时显示「另有 N 个目录含视频但没有 Thumbs 文件夹，未收录」，点开弹窗列出样本路径；首页在「某个媒体库一个入口都没扫到、但下面有含视频目录」时给出空墙提示，说清缺的是 Thumbs 而不是没东西 —— 库里有入口时不占首页，漏收的明细归设置页；
  - 测试：新增 `test/scan_diagnostics_test.dart` 4 条 (空墙提示、有入口不提示、设置页链接与弹窗、样本封顶)，`library_scanner_test.dart` 补「未收录目录的诊断」组 4 条 (入口与空目录不算、SP 子目录不误报、根目录散落视频、封顶计数)；
- **C++ 壳冒烟**：
  - 现象 (评审指出)：窗口、全屏、`--windowed` 这些 C++ 壳路径此前零自动化覆盖，改一行只能靠手点；
  - 修法：两层冒烟，都不碰 Flutter 引擎。其一 `windows\runner_tests`：独立 CMake 工程，**刻意不挂进 flutter build**，断言式无框架测试；参数解析从 `main.cpp` 抽成 `windows\runner\app_arguments.h` 纯头文件 (行为不变) 供测试包含，`win32_window.cpp` 与 `utils.cpp` 直接编进测试，两个引擎入口经 `shim\flutter_windows.h` 以普通链接声明、测试里给桩 (DPI 钉在 96，尺度相关断言才有确定值)，共 36 条断言。其二 `utils\smoke_shell.ps1`：定位 VS 自带的 cmake (通常不在 `Path`，脚本按 vswhere 探测) 编好原生测试后把真 exe 拉起来 —— 窗口模式启动要带标题栏、默认启动要没有，每次 Alt+Enter (直接向顶层窗口发 `WM_SYSKEYDOWN`，不真敲键盘) 前后各断言一次样式，共 8 条；
  - 踩坑：shim 头第一版把真头文件带着 `FLUTTER_DESKTOP_LIBRARY` 转发，结果 LNK2019 —— `dllexport` 声明的调用点走 `__imp_` 导入桩，普通定义接不上；shim 只声明壳真正用到的两个入口、普通链接即可；
  - 没做的事：选择器的 `IFileOpenDialog` 要人对着对话框点，不进冒烟 (Dart 侧 method channel 已有 `folder_picker_test.dart`)；真进程冒烟会在屏幕上闪出应用窗口几秒，属预期，脚本头部已注明。

实测：`utils\test.ps1` 全量 29 个套件全绿；冒烟 36 + 8 条断言全过，且用重构后的 `main.cpp` 重新编译的 Release 产物复跑通过。

### v1.18

**根治海报墙滚动卡顿：每张海报底部那条渐变，原先每一帧都在现算**：

- 现象：首页滚动「不平滑、卡卡的」；
- root cause：滚动时 Flutter **每一帧都在重画整面墙** (与这一帧滚了多远无关)，而卡片上的 `LinearGradient` 是这个后端上最贵的绘制之一 —— Windows 上跑的是 Impeller 的 OpenGLES 后端，本机实测**一条海报大小的渐变 1.2 ms**，一屏 15 张海报 = 19.5 ms/帧，165 Hz 的屏幕上只跑出 32 fps。也就是说：不是「滚太快画不过来」，而是「每滚一格都要把一屏渐变重算一遍」；
- 实测 (profile 模式，新写的 `tool\scroll_profile.dart`；条件：2278 × 1369 物理像素 / DPR 2 / 165 Hz / 42 部作品；逐帧推进滚动位姿，取「移动帧光栅耗时」的中位与这一段实际跑出的帧率)：

  | 海报墙 | 每帧光栅 | 帧率 |
  | --- | --- | --- |
  | 修前，真实封面 | 19.5 ~ 20.8 ms | 32 fps |
  | 修前，占位封面 (`--skip-images`) | 17.7 ms | 31 fps |
  | **修后，真实封面** | **1.4 ms** | **109 fps** |
  | **修后，占位封面** | **1.5 ms** | **106 fps** |

- 定位过程 (每一步都摘掉一个嫌疑项再重编重测)：整张海报换成纯色块 **1.1 ms** → 成本全在卡片内容里；去掉投影的模糊，仍 20 ms → 不是它；去掉封面图，仍 20 ms → 不是它；去掉文字与角标的同一步里把底部渐隐换成纯色 → **1.0 ms**，锁定就是那条渐变 (随后单独只换渐变也复现：1.4 ms)。另外两组对照排除了两条弯路：**成本与「这一帧滚了多远」无关** (每帧 1.6 px 的四分之一速度也要 18.9 ms，说明不是「新露出来的那一条」)；**落点对齐设备像素没用** (20.5 ms，说明不是小数位移让光栅缓存失效 —— 光栅缓存的键含位移，滚动时本来就会失效)；
- 修法：新增 `widgets/baked_gradient.dart`，把固定的 `LinearGradient` **烘焙成一张小图**并缓存 (`PictureRecorder` + `toImageSync`，同步出图，调用点在 build 里也不会缺帧)，逐帧绘制的两层渐变改画它 —— 海报底部的渐隐 (`BottomFade`，1 × 128 的竖向渐变图) 与占位封面的底色渐变 (32 × 48，按海报的 2:3 比例烘焙)。渐变是死的，没有理由每帧重算；观感完全一致 (见下)；
- 测试：新增 `test/scroll_performance_test.dart` —— ① 烘焙图必须与原 `LinearGradient` **逐行相符** (白底上逐行比三通道均值，实测逐行最大差 1.25，容差 3；同时断言对照组里那条渐隐真的看得出来，避免恒真)；② 海报卡片与占位封面里出现带 `gradient` 的 `BoxDecoration` 就红；③ 同一组参数必须复用同一张 `ui.Image` (每帧重新出图比现算还贵)；
- 文档：新增「滚动性能测量台」一节与「逐帧重画的东西里不许现算渐变」这条不变量 (AGENTS.md)。工具本身留在仓库里，`wheel` / `drive` / `driveSnap` / `driveSlow` 四组驱动方式各回答一个问题，报告写 `build\scroll_profile_report.txt`；
- 没做的事：滚轮本身仍是 Flutter 的默认行为 —— `ScrollPosition.pointerScroll` 一步到位地 `forcePixels`，一个滚轮格子 = 一次 53 逻辑像素的瞬移，不是动画。修好每帧成本之后这条路才走得通 (每帧 1.4 ms，离 6.1 ms 的预算还远)，但那是一次观感选择 (加了动画就有输入延迟)，留待需要时再定。

### v1.17

**一个入口目录的多张封面：它们与分集一一对应，界面按这条关系来显示**：

- 现象：真实媒体库的 `Thumbs` 里常常不是一张封面，而是 `Cover 01.jpg`、`Cover 02.jpg`……**一集一张**；此前的 `_findCover` 只按「常见封面名」找一张，找不到就按文件名取第一张，于是 `Cover 01` 之外的封面从来没进过内存 —— 第五集长什么样，界面上任何地方都看不到；
- 实测 (本机四个媒体库共 45 个海报入口)：**18 个是多封面**。`E:\里番` 18 个入口里 15 个多封面，其中 **14 个封面数与集数严格相等** (4/4、6/6、8/8、10/10…)，唯一例外是 `八尺八话快乐轮回` 的 3 集 2 封面；`D:\资源\[03] 兴趣\动画` 有 2 个 (「86 -不存在的战区-」与「间谍过家家」) 都是 **25 集 2 封面**，对应两季而不是两集。命名形态有两种：带前缀的 `Cover 01.jpg` 与裸序号的 `01.jpg` (`JK 风俗学园祭`)；
- 扫描 (`LibraryScanner._findCovers`)：**带编号的封面整组收下**并按序号排 (按数字而不是码点，`Cover 2` 在 `Cover 10` 前)，组里不带编号的图 (如 `fanart.jpg`) 不混进来；一个编号都没有时才回到旧规则 (按 `Cover` / `folder` / `poster`…挑一张)，因此单封面入口的行为与改动前完全一致。每张封面各读一次文件头，宽高比跟着**每张**走而不是整个入口一个值；
- 映射 (`MediaEntry.coverIndexForEpisode`)：`floor(集序号 × 封面数 / 集数)`。相等时它就是逐集对应；25 集 2 封面时前 13 集第 1 张、后 12 集第 2 张。反函数 `firstEpisodeOfCover` 是 `ceil(封面序号 × 集数 / 封面数)`，供「点封面条跳到对应集」用，两者互逆有单测钉着；
- 详情页：新增「当前封面」状态 = 光标或键盘焦点**最后指向**的那一张，没人指过时才是本版的默认那张 (续播点所在的那一集，没有续播点就是第一集)。**左侧主视觉与整页 Mica 背景跟着它换**。**离开不回落是刻意的**：选集卡片之间 (10 像素) 与封面缩略图之间 (10 像素) 都有空隙，光标从一格移到下一格必然先经过空隙 —— 回落默认那张会让预览一路上闪两下 (默认 → 目标)。代价是 `Hero` 飞回海报墙时飞行用的是**海报墙上那张**封面 (穿梭 widget 优先取 `toHero` 的，见 `heroes.dart` 的 `toHero.flightShuttleBuilder ?? fromHero.flightShuttleBuilder ?? 默认`)，所以悬停过别的集再按返回，飞行开始那一瞬画面会从预览那张切成墙上那张 —— 同一部作品的两张封面之间一次硬切换；要两边都要，就把回落改成「离开整个选集区 150 ms 之后」的延时回落 (光标在选集内部转移时不触发)，别改回「离开卡片就回落」；
- 详情页新增**封面条**：主视觉与选集之间横排全部封面，每张下面写它管哪几集 (`01`，跨多集是 `01-13`)，当前那张描一圈琥珀金；悬停预览、**点一下把选集网格滚到它管的第一集并把键盘焦点也落到那一集上** (一集一张时就是这一集，均分时是区间第一集 —— 都由 `firstEpisodeOfCover` 给出)，点完接着按方向键或 Enter 就从那儿走。滚动用网格自己的 `RenderSliverGrid` 算 (`precedingScrollExtent + 行号 × 行距`)，**不给每张卡片挂 `GlobalKey` 再 `Scrollable.ensureVisible`** —— 网格是懒构建的，要跳的那一集多半还没上树 (context 为 null)，`ensureVisible` 会静默不动；焦点也因此要等滚到位再落 (没上树的 `FocusNode` 收不到 `requestFocus`)，每集的 `FocusNode` 由详情页持有、按需增长、页面销毁时统一释放；
- 海报墙与「继续观看」：墙上那张海报改成**续播那一集的封面** (没有播放记录时仍是第一张)，「继续观看」的卡片用那条记录自己那一集的封面。这两处与详情页进来时的默认封面是同一张，`Hero` 起飞与落点是同一张图；
- 性能：① 切封面时**不再清空旧背景** (原先 `didUpdateWidget` 把图置空，悬停扫过选集会一张接一张地闪纯底色)，改为留住旧图等新的烤好整张替换，并用请求令牌丢掉过时的异步结果；② `CoverBackdropLoader` 缓存 8 → **16** 张 (一部作品就有十来张封面，边烤边丢等于每张都重烤)；③ 封面预热**推迟到转场之后 400 ms** 才开始逐张串行烤 —— 详情页是淡入进来的，十来张封面同时读盘 + 解码 + 模糊正好压在转场那几帧上；④ 封面条的缩略图用**自己的解码宽度** (`AppTheme.coverThumbCacheWidth`，48 逻辑像素 × DPR)，不与海报墙的 232 逻辑像素共用：十来张缩略图按后者解码要多占十几 MB，而其中九张永远只当缩略图看；
- 测试：新增 `test/media_cover_test.dart` (映射数学与系列取封面)、`test/detail_covers_test.dart` (封面条的标注 / 悬停 / 点击 / 选中描边)、`test/detail_cover_flow_test.dart` (海报墙 → 详情页 → 悬停换封面 → 点封面条滚动这条链)，`test/library_scanner_test.dart` 补一组多封面扫描，`test/detail_episodes_test.dart` 补选集卡片的悬停 / 聚焦上报；
- 踩到一个坑并写进了 [AGENTS.md](AGENTS.md)：`FocusableActionDetector` 的悬停高亮被 `FocusManager.highlightMode` 门控 —— 桌面端 (Windows) 初始是 `traditional`，鼠标一停上去就亮；而测试环境按 android 解析、初始是 `touch`，**悬停整个不生效**，一旦有过指针按下更是回不去。所以「悬停类」的 widget 测试必须在 `setUp` 里把 `highlightStrategy` 钉成 `alwaysTraditional`，否则测的是一个真机上不会存在的状态。

### v1.16

**选集按钮主行优先显示单集名称**：

- 现象：真实媒体库的文件名形如 `[2016.11] 八尺八话快乐轮回 ～异形怪异谈～ [01] 八尺大人.mp4`，选集按钮主行却一律是「第 01 集」，这一集讲的是谁只能从次行的标记里猜；左侧徽章在没有集数时画的是三角播放键，与行尾那颗播放图标重复，同一个按钮上出现两次；
- 解析规则 (`EpisodeNameParser.parse` 的 `seriesTitle` 参数)：去掉所有方括号后，文件名里与入口目录标题 (也就是海报名) 同名的那一段是作品名，**剩下的一段就是单集名称**；同名那段没找着时 (简繁用字差异 —— 本机库里 `榨精病栋` 目录配的是 `榨精病棟 [06] ～沼尻篇～.mp4`) 按位置认定第一段是作品名；去掉方括号后只剩一段文本时无从区分两者，这时不猜；
- 展示优先级 (`MediaEpisode.label`)：单集名称 → `第 N 集` → 文件名。作品名由 `LibraryScanner` 从目录名解析后传入解析器，不传 (旧调用点、解析器单测) 时行为与改动前完全一致；
- 顺手修掉两处次行噪音：文件名最前面的日期方括号 (`[2016.11]`) 此前落进标记，次行显示成 `2016.11 · 1.2 GB`，现在按首播日期排掉，它属于整部作品、详情页主视觉区已经在展示；四位数方括号 (`[1080]`) 此前被当集数解析成「第 1080 集」，现在判为年份或分辨率，不当集数 (集数编号不会到四位数)；
- 徽章：没有集数时改用 `Icons.movie_creation_rounded` (场记板)，颜色与集数文字一致 (默认主文字色，悬停转琥珀金)；
- 测试：`test/episode_name_parser_test.dart` 新增「单集名称」一组 (取自真实文件名)，`test/library_scanner_test.dart` 钉住作品名确实从目录名传到了集数解析，`test/detail_episodes_test.dart` 钉住卡片上画的是哪一行字、哪颗徽章图标；
- 顺带修掉测试包装脚本的一个真问题：`flutter test` **不读** `dart_test.yaml` 里的 `concurrency`，`utils/test.ps1` 以为串行、实际在并行编译多个套件 —— 而这正是 `flutter_tester` 崩溃 (0xC0000005，上游 [flutter/flutter#92428](https://github.com/flutter/flutter/issues/92428)) 的主要触发条件。本批验证时实测：同一个 `test/home_flow_test.dart` 并行跑崩在第一条详情页用例 (8 条 `did not complete`)，显式 `--concurrency=1` 跑 23 条全绿；改动前后各跑一次**未修改的 HEAD** 作对照，两边都崩，确认与本批代码无关。脚本现在显式传 `--concurrency=1` (调用方自己传了就以调用方为准)。

### v1.15

**设置页输入框与旁边的按钮等高**：

- 现象：设置页里「输入框 + 带边框 / 带底色按钮」的行 (mpv 路径、字幕文件夹名、标签知识的添加行)，按钮画出来比输入框矮 4 像素，带边框的按钮看着像缩在输入框里；按钮之间倒是一致；
- root cause：两边的高度各算各的 —— 输入框按 `inputDecorationTheme` 画出来正好 36 (`contentPadding` 上下各 12 加一行 13 号字 ~20，再减掉桌面端密度的 8)，而 Material 按钮只画到 32：`minimumSize` 的 40 同样被 `VisualDensity.compact` 的 `baseSizeAdjustment.dy(-8)` 压掉，`padding` 又是从 40 里扣的 (`button_style_button.dart` 里 `padding + dy`)。`InputDecorator` 的 `containerHeight` 只按内容高度算、外层给多高它都不填，所以「外套一个 SizedBox」治不了输入框这一侧，只能把按钮那一侧顶满；
- 修法：新增 `AppTheme.controlHeight = 36` 与 `ControlSlot` (固定高度的槽，紧约束把按钮的 `ConstrainedBox` 与 `Material` 一起撑满)，设置页四处按钮各套一层；顶部工具条原先私有的同值常量改用它，同一份高度只留一处；
- 实测 (widget 测试按桌面端密度 `VisualDensity.compact` 量「画出来的高度」，输入框量 `InputDecorator` 里的 `CustomPaint`、按钮量内部那层 `Material`)：修前输入框 36 / 按钮 32，修后两者都是 36；测试环境默认按 android 解析密度，不显式指定密度这条用例会假通过；
- 没走「加大输入框 `contentPadding`」那条路：多出来的内边距会从插槽高度里扣掉，字数一多就被裁。

**停用的媒体库前面的文件夹图标改成灰色**：

- 媒体库停用后不参与扫描，行首图标却还是琥珀金 —— 这套配色里琥珀金专表「在用」，停用了从图标上看不出来；现在用次级文字色 (`AppTheme.textSecondary`)，与「标签知识」里当前扫描看不到的僵尸标签同一个灰；
- 出错仍是红色 + `folder_off_rounded`，优先级为出错 > 停用；顺手把写了两遍的红色提成 `_LibraryRow._errorColor`。

**mpv 路径行的两个动作按钮等宽**：

- 「浏览. . .」与「应用」的标签宽度差近一倍 (真实字体下实测 42.6 与 26.0 逻辑像素)，各自按内容撑开就是 78.6 与 66 两个宽度，并排看着不齐；现在两个都钉在 88 (`_kPathActionWidth`)，比最宽的那个留约 9 像素余量，标签加了 `maxLines: 1` + 省略号，字体或文案再变最坏也只出省略号、不会在按钮里折成两行；
- `ControlSlot` 顺势支持钉宽度 (`width:`)，只统一高度时留空；
- 量法与验收：widget 测试的字体每个字形都是等宽方块，量不出真实宽度关系，所以另写了一个临时入口点 (`build/perf/measure_settings.dart`，不进版本库) 用真实字体渲染设置页、打印控件尺寸并截图 —— 修前 78.6 / 66，修后两个都是 88，截图目视确认这一行三个控件与输入框同高 (36)。

### v1.14

**复核「选集网格首帧开销」：原结论作废，测量口径修正**：

- **结论**：v1.13 记录的「26 集作品进详情页最差一帧 31 ms、1 集作品 12.5 ms，差值来自选集网格」不成立。同一份配置在同一台机器上连跑多次，「每轮最差光栅的中位数」能在 **10 ~ 31 ms** 之间跳，而**中位帧 (所有帧光栅耗时的中位数) 稳定在 6.9 ~ 7.5 ms，与集数无关**。本批**没有改详情页的任何绘制** —— 按可复现的口径看不到需要改的东西，`TODO.md` 里的三条待验证假设 (字形首次光栅化 / 每卡绘制成本 / 首帧上树数量) 与「选集网格分帧上树」的候选改法一并作废；
- **证据一 (本项目自己的记录)**：`build/prof_a.log` 与 `build/prof_b.log` (10-02 21:30 / 21:31，只差一分钟) 测的是**同一部 1 集作品、同一份代码**，最差帧中位数一个是 27.9 ms、一个是 9.4 ms；
- **证据二 (合成媒体库对照)**：造 15 部作品的合成库，各跑 3 次 —— 1 集作品 push 中位帧 7.4 / 6.9 / 7.1 ms、中位最差 14.8 / 10.1 / 23.7 ms；26 集作品 push 中位帧 7.5 / 7.5 / 7.3 ms、中位最差 10.8 / 10.6 / 12.3 ms。安静的一轮里 26 集作品本来就只有 10.6 ~ 12.3 ms，16.7 ms 这条线是满足的，选集网格的首帧开销在 1 ~ 2 ms 量级；
- **证据三 (排除干扰)**：4 个满载 CPU 的后台进程做对照，慢模式与数量级都不变；停滞帧是纯光栅侧的 (~25 ms，同一帧 build 只有 0.5 ms)、随机落在转场中途 (偏移从 +54 ms 到 +303 ms 不等)、push 与 pop 都会出现、与页面内容无关，判定为呈现路径上的偶发停滞；
- **测量台改造** (`tool/transition_profile.dart`)：新增 `--series=<标题关键字>` 点名要测的作品、`--library=<路径>` 用指定媒体库替换配置里那份 (可重复，配置仍然只读)、`--list` 只列出扫到的作品与集数；报告里加 `中位帧`、`p95 帧`、`>16.7 ms 落在几轮里`，以及「超过 10 ms 的帧」逐帧偏移 (首帧开销总在 +0 ~ +30 ms 这一段，随机分布的才是停滞)，并在最差帧超过中位帧 2 倍时直接打印一行提示说这批最差值不能用来下结论；
- **报告开头补自述字段**：时间 / 环境 (视口 / DPR / 刷新率) / 扫描到的作品数 / 目标作品 / `--library` 指定时的媒体库路径 / 测量协议。这几项原先只打在 stdout 上，而报告文件是会被留档、几份混着看的 —— 复核 v1.13 结论时最费事的一步就是旧报告里查不到测的是哪台环境、哪一部作品，只能靠同一时间留下的 `*_run.log` 去对时间，差点把两部作品的数字当成同一份；
- 判读规则与那三条证据写进 [AGENTS.md](AGENTS.md) 的「转场性能测量台」，`--library` 让没有真实媒体库的机器 (本次就是) 也能复核同一组数字。

### v1.13

**详情页背景改用参考实现的 Mica 管线**：

- 需求：背景原来是「封面按 64 像素宽解码后放大铺满」—— 那是 v1.10 为了绕开整屏模糊的转场代价做的近似。现在按参考实现 (WPF + GDI+ 的 `ImageHelper.cs`) 重做；
- 移植两段：`GetMajorColor` → `AdjustColor` (像素按 16 量化分桶、丢掉过黑过白、按 `数量 × 饱和度 × (1 − |亮度 − 0.6| × 1.8)` 取权重最大的桶并取桶内均值，再按 HSL 分层微调亮度与饱和度，含红 / 绿 / 蓝 / 黄四个色相区间的差异化处理)，以及 `ApplyMicaEffect` (调对比度 → 加黑白遮罩 → 放大 2 倍 → 大半径高斯模糊)。参数原样沿用：量化步长 16、过黑过白阈值 24 / 230、亮度锚点 0.6 与系数 1.8、暗色对比度 −1、遮罩 alpha 150 → 180、放大 2 倍；对应位与位之间可以逐行对照参考源码；
- 两处平台适配：数值部分改成对 RGBA 字节数组的**纯函数** (`cover_palette.dart`，可脱离 UI 单测)；模糊改为在 192 × 288 的小图上用**一次性**的离屏 `ImageFilter` 烘焙 (`cover_backdrop.dart`，参考是 GDI+ 的 `GdipBitmapApplyEffect`)。于是 widget 树里仍然没有 `ImageFiltered` / `Opacity`，「详情页不留整屏离屏图层」这条成本约定继续成立，`test/transition_performance_test.dart` 那两条断言原样保留；
- 主色调在本应用里**只用于这层背景的染色** (强度 0.18)：参考把它交给窗口强调色 (标题栏 / 按钮)，本应用没有那层 chrome、品牌强调色也统一是琥珀金，所以按钮、标题、选中态一概不动；
- 转场耗时对照 (profile 模式 8 轮取「每轮最差一帧」的中位)：同一部 26 集作品，旧背景 31.0 ms、新背景 32.7 ms，而两者的逐轮波动都是 8 ~ 52 ms —— 这个量级来自 26 集选集网格的首帧，与背景算法无关；换成 1 集的作品，新背景是 **12.5 ms** (进) / 13.0 ms (回)，与 v1.10 记录的 10.0 ms 基线同级，模糊那一步没有可见代价；
- 观感：旧版还看得清封面的大块形状，新版是更平滑的「材质」色块 (与参考文章的效果图一致)；背景带平均亮度几乎不变 (14, 16, 21 → 17, 18, 22)，平均饱和度 0.330 → 0.257；
- 测试开关 `debugSkipMediaImageLoading` 从 `widgets/media_image.dart` 搬到 `services/image_decode_switch.dart`：现在两条解码路径 (`MediaImage` 与 `CoverBackdropLoader`) 都要读它，`media_image.dart` 原样再导出，别处的 import 不用改。

### v1.12

**横向封面改为右侧裁切**：

- 需求：封面明显横向时 (通常是光盘包装的扫描图)，海报只显示中间那一段 —— 而这类图居中恰好切在书脊与画面接缝上，封面主体反而被切掉；
- 判据放在**扫描阶段**：新增 `ImageHeader`，只读图片文件头拿尺寸 (PNG / JPEG / GIF / BMP / WEBP 的 VP8 / VP8L / VP8X 三种子格式；按文件内容认格式，不看扩展名)，读不出尺寸时按居中处理。之所以不放在 widget 里等解码：那样用户会看见封面先居中、随后跳一下；
- 门槛取 1.2：本机真实媒体库实测 45 张封面 —— 竖版全在 0.60 ~ 0.75，光盘包装那类在 1.42 ~ 1.49，**0.75 ~ 1.42 之间一张都没有**，门槛切在 1.2 两边都留足余量；
- 裁切位置由 `Image.alignment` 表达 (`Alignment.centerRight` = 右侧留下、左侧裁掉)，海报墙卡片、详情页主视觉、`Hero` 穿梭 widget 与「继续观看」小缩略图共用同一份判断 —— 穿梭 widget 尤其不能漏，否则飞行途中画面与落点不一致；
- 解析器用真实封面校验过：45 张全部读出，尺寸与 PIL 的结果逐张一致 (13 张横向 = 1280 × 903、750 × 502、800 × 538 × 11)；
- 真机对照 (同一张 750 × 502 的光盘包装封面，截图里的海报区域与源图的右段 / 中段分别算平均绝对差)：居中时 MAD(中段) = 12.4、MAD(右段) = 88.3；改成右对齐后 MAD(右段) = 7.3、MAD(中段) = 89.3 —— 画面确实换到了右侧那一段。

### v1.11

**续播锚点改由 mpv 的续播记录决定**：

- root cause：「播放全部」把当前版本的整条列表交给 mpv 连播，应用只在播放记录里写下**起点那一集**，于是「看到第 7 集退出」再回来续播会从第一集重来 —— 播到第几集只有 mpv 自己知道；
- 现在拉 mpv 时传 `--watch-later-directory=%APPDATA%\local_media_center\watch_later` 与 `--write-filename-in-watch-later-config=yes`：条目文件名是路径哈希、认不出是哪一集，顶部那行路径注释认得出来 (mpv 0.41 实测格式 `# <路径>` 与 `start=<秒>`)；目录由应用先建好 —— 实测 mpv 不会创建还不存在的嵌套目录，缺目录时它只是不写记录；
- 新增 `WatchLaterStore` (全同步 API，`testWidgets` 里不引入异步文件 I/O) 与 `ResumePoint`；解析结果按「条目数 + 最新修改时间」的指纹缓存，mpv 写完条目指纹就变，下一次查询自动重读。读到 `# redirect entry` 这类目录条目与没有路径注释的条目一律跳过。读不到 watch_later 时退回应用自己的播放记录 (用户可能在 mpv 配置里关了续播)，仍然比「永远从头」强；
- 顺带修掉两处相关的错位：详情页主按钮改成「续播 第 N 集」 (把该集及其之后的集数一起交出去，连播不断档)，「播放全部」让位成描边的「从头播放」；打开详情页时停在上次看过的那个版本，原先每次都重置回第一个版本；切到别的版本后续播点对不上号，主按钮回到「播放全部」；
- 操作行从 `Row` 改成 `Wrap`：四个按钮在 760 逻辑像素宽的窗口下溢出 123 像素 (既有用例直接撞出这个异常)。

**焦点与字号**：

- 焦点表达原先有两套 (海报卡片画描边环，媒体库胶囊 / 版本胶囊 / 选集卡片 / 继续观看卡片改描边色与字重)，而且鼠标点过之后焦点框还在；现在全应用只有 `FocusRing` 一种表达，且**只在键盘操作之后出现** —— `FocusableCard` 判断 `FocusManager.highlightMode`，鼠标一按下就收走，再按键盘才回来；卡片自己的底色 / 描边 / 字重只跟着悬停走 (海报卡片的播放按钮除外，它是「按空格就播」的可见提示)；
- 「标签知识」的标签胶囊刻意不进焦点系统：`Draggable` 与 `GestureDetector` 都不是可聚焦控件，归类只能用鼠标拖拽 / 点击，撤销归类也只能用鼠标；同一栏下方的输入框与「添加」按钮是正常控件，键盘照常可用；
- 字号从 14 档收敛到 5 档：10.5 ~ 18 之间原本挤着 11 / 11.5 / 12 / 12.5 / 13 / 13.5 六档，全项目 71 处字号里 59 处落在这一段，0.5 像素的差别读不出层级，同一行里的媒体库胶囊 (12.5)、搜索框 (13)、统计文本 (12) 谁也看不出从属关系。现在只有 30 作品标题 / 17 页面与应用标题 / 15 区块标题 / 13 正文与控件标签 / 11.5 说明与角标，档位表写在 `AppTheme` 里，`test/app_theme_test.dart` 新增一条扫源码的用例，出现表外的值就红。

**会话状态与细节**：

- 首页记忆排序方式与选中的媒体库：`config.json` 升到版本 5，新增 `activeLibraryPath` (空串表示「全部媒体库」)；启动时先接回上次的选择再扫描，首次画出来的墙就是上次离开时的样子，不会先闪一下「全部」再切过去；存下来的库被删掉或被停用时退回「全部媒体库」并把过期值清掉 —— 停用的库不参与扫描，选中它只会得到一面空墙；
- 开关打开时的悬停反馈由「变浅」改为「压深」：原先往白色提亮，与同一个应用里黄色填充按钮悬停压深的方向相反；现在取 Material 给填充按钮的同一叠加强度 (8% `onPrimary`)，聚焦再深一档，取值集中在 `AppTheme.hoverOverlay`，用例让一个真的 `FilledButton` 悬停一次并把画出来的像素与主题取值比对；
- 详情页海报去掉那 1 像素描边：描边画在封面图**之下**，而封面那层 `ClipRRect` 的圆角比外框小 1 像素，描边正好从这条缝里透出来；与深色背景分开只留投影；
- 光去掉描边还不够 —— 封面**源图**自己最外一行常常就是亮的：本机那张 1080 × 1527 的封面，第 0 行均值 `(93, 63, 66)` 对第 1 行 `(41, 10, 14)`，最后一行 `(106, 125, 165)` 对倒数第二行 `(30, 51, 96)`；而 `BoxFit.cover` 只在源图比 2:3 更「窄高」时才裁上下，这张更宽，那两行被原样画在海报边缘，看着还是像描边。新增 `EdgeCrop`：把封面放大 1 个逻辑像素、再让圆角剪切掉最外一圈 (≈ 源图 2 ~ 5 行)，海报墙与详情页主视觉共用，`coverCacheWidth` 把这 1 像素一并算进解码宽度。并排 A/B 的像素读数 (行亮度均值)：不裁时第一行 39.5 / 内部行 28.6、最后一行 99.8 / 上一行 68.0；裁后 28.7 / 29.1 与 68.3 / 67.4，线没了。`test/edge_crop_test.dart` 用一张上下压了亮线的合成图同时钉住两件事：对照组必须看得见那条线，裁边组必须与内部行齐平。

### v1.10

**页面转场根治**：

- 「海报墙 ⇄ 详情页」转场卡顿的根源是 Material 默认的 zoom 转场把进入 / 退出的两条路由**同步光栅化成一张快照** (`SnapshotWidget` → `Layer.toImageSync`)，路由里任何离屏渲染都在这一刻一次性付清，还外加快照本身的固定开销；此前只能靠「详情页不许放 `ImageFiltered` / `Opacity` / `AnimatedOpacity`」的界面军规硬扛；
- 现在在主题上挂自定义 `FadePageTransitionsBuilder`：转场只动透明度，页面在自己的 `RepaintBoundary` 里录一次、每帧只做合成，`Hero` 照旧负责封面飞行。本机对照实测 (2278 × 1369 物理像素 / DPR 2.0 / 165 Hz 窗口模式，profile + `addTimingsCallback`，8 轮取「每轮最差一帧」的中位；165 Hz 每帧预算 6.1 ms)：

  | 转场方案 | 进详情页 | 返回海报墙 | >16.7 ms 帧数 (进 / 回) |
  | --- | :-: | :-: | :-: |
  | zoom 转场 (整条路由快照，修之前) | 42.5 ms | 30.5 ms | 17 / 23 |
  | zoom 转场但关掉快照 (对照) | 84.1 ms | 同量级 | 63 / — |
  | **纯淡入转场 (现在)** | **10.0 ms** | **9.9 ms** | **1 / 0** |

- zoom 关掉快照反而慢一倍，是因为每一帧都要按新的缩放比例把整条路由重光栅一遍 —— 快照恰恰是 zoom 唯一付得起的做法，所以根治只能换转场几何。v1.8 否决过的「关掉路由快照」与「纯平移转场」(63.9 / 65.8 ms) 与本轮对照同向：改几何 (缩放 / 平移) 的转场都贵；淡入只改透明度、走图层合成，才把转场压进 165 Hz 的预算；
- `test/transition_performance_test.dart` 相应调整：新增「转场不许再出现整条路由快照」的根因守卫 (直接断言 `SnapshotWidget` 不上树)，留下的检查改为成本卫生口径 (首帧光栅与逐帧动画里的离屏成本)，转场层面的成本不再要界面规则来扛。

**应用状态拆分**：

- `AppState` 原先把配置持久化、扫描编排、筛选排序与播放调度全塞在一个 `ChangeNotifier` 里 (746 行，手写三重缓存加手动失效)；现在按领域拆出 `SettingsController` / `LibraryController` / `CatalogController` / `PlayerController`，`AppState` 只留启动编排、跨控制器动作与统一接口，对外 API 不变，界面与测试无需改动；
- 浏览视图的派生缓存改为「输入即缓存键」的记忆化：扫描报告、排序、关键字、媒体库任一变化自然失效，不再依赖调用方记得清缓存。

**文档**：

- 更新说明拆分：完整改动记录逐字节迁入本文件，README 的更新说明只留各版本结论 (402 → 234 行)。

### v1.9

**文件选择器重写 (告别 PowerShell)**：

- 「选择文件夹 / 选择 mpv」原先靠内嵌 PowerShell 脚本 + `Add-Type` 现场编译 COM 互操作 DLL 实现：首次调用要把 C# 源码编译成 `folder_picker.dll` 缓存到 `%APPDATA%\local_media_center\bin\`，中文标题与过滤器要经环境变量传递绕开控制台代码页，还依赖系统装了 powershell.exe；
- 现在改为在 `windows/runner` 里注册方法通道 (`local_media_center/picker`)，用 C++ 直接调 `IFileOpenDialog` (与官方 `file_selector_windows` 同一做法)：进程内调用，点下去对话框立刻弹出，不再有「首次调用需要几秒准备」的等待，中文标题经 UTF-8 通道直传，错误码保持 ASCII、中文文案集中在 Dart 侧映射；
- 新增 `test/folder_picker_test.dart` 5 条用例，守住通道返回值的三种形态 (路径 / 取消 / 平台错误)。用例总数 125 个。

**界面代码分家**：

- 三个大屏文件按区块拆开，行为不变：`home_screen.dart` (1069 行) 拆出工具条、筛选栏 / 提示条、海报网格、继续观看、引导页五个文件；`detail_screen.dart` (865 行) 拆出背景、主视觉、版本切换、选集、小节标题；`settings_screen.dart` (1210 行) 拆出媒体库、播放器、标签知识、扫描规则与面板外壳。页面本体只剩骨架组装与播放调度；
- 页面统一留白 `kPagePadding` 移到 `lib/screens/page_layout.dart`，设置页不再从首页借常量。

**播放全部写进「继续观看」**：

- 原先只有单集播放才写播放记录，连播完一整部作品后「继续观看」里永远不会出现它。现在播放成功就写记录，记的是连播的**起点那一集**：悬停播放据此把第一集交给 mpv，实际续播进度仍由 mpv 的 `--save-position-on-quit` 自己记，应用层不追踪连播在 mpv 里停在哪。

**测试稳定性**：

- 本机 `flutter test` 抖动的根因落锤：`flutter_tester.exe` 随机 access violation (退出码 `-1073741819`)，属 Flutter 上游已知问题 ([flutter/flutter#92428](https://github.com/flutter/flutter/issues/92428)，Windows 独有)，现象是失败一律 `did not complete`、无断言差异、挂点漂移、事后残留进程；
- 应对方式从「人肉重跑」升级为 `utils\test.ps1`：跑前清残留 `flutter_tester`，失败时按特征判别 (有 `did not complete` 等特征串且没有 `Expected:` / `Actual:` 即抖动) 自动重跑最多三轮，出现真断言差异立即判回归。

**文档**：

- README 收缩为面向使用者的部署、使用与常见问题；工程约束、项目结构地图、打包脚本的坑与性能不变量移入新增的 [AGENTS.md](AGENTS.md)。

### v1.8

**转场卡顿**：

- 从海报墙点进详情页、或从详情页返回时，动画本来会**卡两下**：Material 的 zoom 转场会把整条路由**同步**光栅化成一张快照 (`SnapshotWidget` 内部是 `Layer.toImageSync`)，路由里任何一次离屏渲染都要在这一刻一次性付清。profile 模式实测 (2560 × 1600 @ 165 Hz，8 轮取「每轮最差一帧」的中位；平滑帧只要 0.8 ~ 2 ms，而 165 Hz 的每帧预算是 6.1 ms)：

  | 每轮最差一帧的光栅耗时 | 进详情页 | 返回海报墙 |
  | --- | :-: | :-: |
  | 修之前 | 61.8 ms | 59.2 ms |
  | 修之后 | 42.5 ms | 25.4 ms |

  一次 300 ms 的转场里原本有约 140 ms **完全不渲染** (光栅线程正卡在那次快照上)；
- 详情页背景不再做整屏高斯模糊：`ImageFiltered` (sigma 46) 再套一层 `Opacity(0.5)`，等于每次转场往光栅线程塞一次整屏离屏渲染。现在把封面按 **64 像素宽**解码、再交给 GPU 放大 —— 高斯模糊本来就是邻域求平均，降采样再线性放大做的正是同一件事，观感几乎没差别；压暗改成 `Image.opacity` 直接画进这次绘制，不再开图层；
- **海报墙与详情页共用同一个封面解码宽度** (`AppTheme.coverCacheWidth` = `posterWidth` × DPR)：此前两处各按各的宽度解码 (墙上 408 px、详情页 560 px)，同一张封面在缓存里存成两份，`Hero` 飞行途中还要为另一个宽度重新读盘 + 解码 —— 起飞那一刻海报是空的，等解码完才补上；
- `Hero` 飞行途中的穿梭 widget 改成只画封面与圆角 (`PosterCard.flightShuttleBuilder`)：原先沿用海报卡本体，模糊投影、角标与底部渐隐都得跟着逐帧重新光栅化，实测这一项占进详情页那次卡顿的三成。代价是这 300 ms 里少一层投影与角标，落回墙上原样恢复；
- 详情页选集卡片的播放图标不再用 `AnimatedOpacity`：一屏十几张卡片就是十几个离屏图层，转场开头那次整屏快照要逐个合成它们；现在把透明度画进图标颜色里。

**没有采用的两条路** (都实测过，反而更差)：

- 关掉路由快照 (`allowSnapshotting: false`)，整条路由改成逐帧重画；
- 换成不做快照的纯平移转场：进详情页 63.9 ms、返回 65.8 ms，掉帧帧数 82 对 15。

剩下那 42.5 / 25.4 ms 主要是快照自身的固定开销 —— 把两条路由都掏空仍有约 27 ms，再往下只能改导航动画本身，而实测那更糟。

**性能测量台**：

- 新增 `tool\transition_profile.dart`：用真实配置扫描媒体库，再反复「打开详情页 → 返回」，用 `addTimingsCallback` 收集每一帧的 build / raster 耗时并按轮次汇总；它只读配置、**绝不写盘**，用法见 [AGENTS.md](AGENTS.md) 的「工具脚本」。

**测试**：新增 `test/transition_performance_test.dart` 的 5 条用例，守的都是「别把这些离屏渲染加回来」—— 详情页背景不许出现 `ImageFiltered` 与 `Opacity`、海报墙与详情页必须用同一个解码宽度、`Hero` 的穿梭 widget 只有封面与圆角且用墙上那个解码宽度、选集卡片不许出现 `AnimatedOpacity`、海报墙最宽的格子不超过共用的解码宽度。用例总数 120 个。

### v1.7

**返回键**：

- 返回按钮的工具提示不再写「(Esc)」；
- 全应用支持 **Backspace** 返回上一页，**Esc 也一并修好了**：此前的 Esc 处理器写在 `MaterialApp.builder` 里，而 builder 拿到的 context 在 Navigator **之上** (`WidgetsApp.build` 用 `Builder` 包住路由)，`Navigator.maybeOf` 只往祖先找，于是永远拿到 null —— 提示上写着 Esc，按下去毫无反应 (实测探针输出 `navigator=null`)。现在 `navigatorKey` 交给 `lib/widgets/back_navigation.dart`，返回键与 context 挂在树的哪一层无关；Backspace 落在输入框上时原样放行，搜索框、mpv 路径框里的退格仍然是删字符。

**标签知识重做**：

- **不再内置任何标签**：`TagKnowledge` 的两张名单默认都是空的，删掉内置名单与「恢复默认名单」按钮；配置版本 3 → 4，升级时整份丢掉旧配置里那份名单 (内置默认，或在内置默认上改过的结果) 并在启动时提示一次 —— 留着它等于这次改动没落地，静默丢掉又会让用户以为标签分类坏了，所以提示里直接说清去哪重新归类；迁移结果立即按版本 4 落盘，之后不再提示；
- **新增「未知」分类**：解析器不再用「studio」「raws」这类特征词去猜，只认规格 / 语言两条固定规则，其余片段一律算「未知」。扫描后所有制作公司、字幕组、压制组都落在设置页的「未知」栏里 (这一栏从扫描结果现算，按出现次数从多到少排)，把标签拖到「制作公司」或「压制 / 字幕组」即完成归类，拖回「未知」即撤销，三栏之间都能自由拖动；改动立即落盘并重新扫描；
- **标签可点击**：详情页与设置页里的标签点一下就回到海报墙，并把标签原文写进搜索框 (搜索框不是发起搜索的一方，现在会跟到状态后面)。详情页的标签胶囊悬停时底色与边框亮一档，让人看得出它能点；
- **库中未见的标签显灰**：两张名单是落盘的，媒体库变动后不会自动跟着变。当前扫描里已经不出现的条目 (例如换了一个压制版本、整个系列被删掉) 渲染成灰色，悬停说明「当前扫描里没有这个标签」，点小叉即可清掉；没有扫描结果时 (一个媒体库都没有、或全部停用) 不做判断，一条都不画灰。**已知取舍**：停用的媒体库不参与扫描，因此它独有的标签在停用期间会显灰 —— 宁可多标也不漏标，因为清理动作始终由用户点下去。

**字体链**：

- 汉字回退链调整为四段，每段内部按「Windows 自带 → Noto 单区 (SC / TC / HK / JP / KR) → Noto CJK」排：

  | 段 | 回退顺序 |
  | --- | --- |
  | 简体 (CN / SC) | Microsoft YaHei UI → Microsoft YaHei → Noto Sans SC → Noto Sans CJK SC |
  | 繁体 (TC / HK) | Microsoft JhengHei UI → Microsoft JhengHei → Noto Sans TC → Noto Sans HK → Noto Sans CJK TC → Noto Sans CJK HK |
  | 日文 (JP) | Yu Gothic UI → Yu Gothic → Noto Sans JP → Noto Sans CJK JP |
  | 韩文 (KR) | Malgun Gothic → Noto Sans KR → Noto Sans CJK KR |

- 摘掉 `DengXian` / `SimHei` / `SimSun` (本机排在雅黑与 Noto 之后，几乎轮不到，真轮到也说明雅黑与 Noto 都缺字) 与 `MingLiU` / `PMingLiU` / `Meiryo UI` / `Meiryo` / `MS UI Gothic` / `MS Gothic` (本机装的几款要么没装、要么正是当年把汉字写成日文字形的那批)；
- 段序不能乱：日文与韩文字库同样覆盖大量汉字，排在简体 / 繁体前面会把汉字抢成日文或韩文字形 —— 「简体 < 繁体 < 日文 < 韩文」与段内的「自带 < Noto 单区 < Noto CJK」都写进 [test/app_theme_test.dart](test/app_theme_test.dart) 的链序用例，连同上面那份「已移除名单」一起守着；
- 实测各段在本机的命中情况 (GDI+ 字库族枚举 + fontTools 字形覆盖)：本机装的是 `Noto Sans SC` 与 `Noto Sans CJK {SC, TC, JP, KR, HK}`，**没有** `Noto Sans TC` / `Noto Sans HK` / `Noto Sans JP` / `Noto Sans KR` / `Noto Sans CJK TC` —— 这五条在本机被跳过 (列上是为了兼容只装单区 Noto 的机器)。谚文 (U+D55C / U+AC00) 覆盖：`Microsoft YaHei UI` / `Noto Sans SC` / `Microsoft JhengHei UI` / `Yu Gothic UI` 都**不含**，含的是 `Noto Sans CJK SC` / `JP` / `KR` / `HK` 与 `Malgun Gothic`，所以本机韩文实际由排在更前面的 `Noto Sans CJK SC` 渲染，`Malgun Gothic` 是「没装 Noto CJK」时的兜底 (干净系统上只有它一定有谚文)。要让 `Malgun Gothic` 真的接管韩文，得把它挪到 `Noto Sans CJK SC` 之前。

**打包分发**：

- 新增 `utils\` 三脚本，串起 **编译 → 打包 → 安装** 链路：`build.ps1` 编译并把产物归拢到 `dist\`，`drop.ps1` 压成 `Setup.7z` 后用 Gen-InstallScript3 生成 `Setup.ps1` + `Setup.cmd` 并移到桌面 `local_media_center\`，`install.ps1` 一键串联并新窗口启动 `Setup.cmd`；
- 三个脚本写成 `.ps1` 而非 `.cmd`：桌面快捷方式名是中文 (「本地媒体中心」)，`.cmd` 的参数要过系统 ANSI 代码页会把中文写坏；脚本本身落成 UTF-8 带 BOM + CRLF，含中文的 `.ps1` 少了 BOM 会被 Windows PowerShell 5.1 按 ANSI 解码而乱码；
- 安装器走 `programs-notop` 预设 (Release 目录是散文件)，装到 `%LocalAppData%\Programs\local_media_center\`，桌面快捷方式名为「本地媒体中心」。

**顺带修掉的界面问题**：

- 设置页标签栏里的标签名长短不一，窄栏里偏长的名字会把这一行撑破 (实测 `A RenderFlex overflowed by 107 pixels`)；标签名现在由 `Flexible` + 省略号兜底，悬停给出完整名字；
- 「标签知识」三栏的标签区原本是 `minHeight ~ maxHeight` 的**浮动高度**：栏里标签一多一少，三块底色、标题与下面的添加行就高高低低错开，看着零碎。现在统一固定成最高那一档 (`kTagPoolHeight` = 232)，内容超出时在这一栏内滚动，三栏永远齐平 (实测三块都是 232.0 × 276.7)；
- **开关打开时一悬停，里面的圆就没了**：Material 3 默认在「选中 + 悬停 / 聚焦 / 按下」时把滑块换成 `primaryContainer`，而色板没指定容器色 (`ColorScheme.primaryContainer` 的取值是 `_primaryContainer ?? primary`)，于是滑块与琥珀金轨道同色，只剩滑块自己那圈投影 (用户截图里那颗圆整个不见)；未选中时滑块取 `outline` (#232A36)，与轨道 `surfaceContainerHighest` (#1C2230) 也几乎同色。现在滑块颜色只跟开关状态走 (选中深色 / 未选中浅灰)，状态改由**轨道提亮** (悬停 / 按下) 与**一圈描边** (聚焦，选中时用与滑块同色的深色环，未选中时用琥珀金环) 表达 —— 新增 `AppTheme.switchTheme`，两条用例守着：一条解析主题色，一条直接量像素 (修之前滑块与轨道的色差只有 58，修之后 350 上下)。

**测试**：新增 `test/back_navigation_test.dart` (Backspace / Esc 返回、输入框里的退格只删字符)、详情页与设置页的标签点击用例，「库中未见显灰」的三条用例 (含停用媒体库的取舍与「没有扫描结果时不判断」)、「三栏标签区固定等高」一条 (去掉固定高度即红：`Expected: <232.0> / Actual: <132.0>`)，以及开关的两条 (主题解析 + 悬停像素，改回 M3 默认即红：色差 58)；设置页用例改为覆盖三栏拖放、撤销归类与点击搜索；用例总数 115 个。

### v1.6

**启动方式**：

- 程序改为默认**无边框全屏**启动，铺满整块屏幕 (含任务栏区域)；带 `--windowed` 参数启动才是窗口模式，窗口逻辑尺寸从 1560 × 980 改为 **1152 × 720**，并居中到屏幕工作区 (实测 2560 × 1600 @ 200% 缩放：窗口 2304 × 1440 物理像素即 1152 × 720 逻辑像素，中心与工作区中心分毫不差)。窗口样式与位置在进入全屏前会被记住，因此 **Alt + Enter** 来回切换能精确还原原来的大小与位置；
- `--windowed` 只在 Windows 壳 (`windows/runner`) 里解析，Dart 侧把一切以短横线开头的参数都当选项跳过，不会再把 `--windowed` 当成「要打开的作品」关键字。

**键盘操作**：

- 新增 `lib/widgets/focusable_card.dart`：把海报、选集卡片、版本胶囊、媒体库筛选条、继续观看卡片这些自绘控件统一接进焦点系统 —— 方向键按几何位置就近移动焦点并自动滚进视野，Enter (含小键盘回车) 等同点击，空格在海报上直接播放这一部；
- 海报的键盘焦点用压在封面之上的一圈琥珀金描边标出。描边画在 `Stack` 最上层而不是给海报框加 `border`：海报框的边框画在封面图之下，悬停放大到非整数尺寸时会从封面边缘渗出来 (v1.3 修过的那条细线)，焦点指示不能再踩一次。

**mpv 选项**：

- 「设置 → 播放器 (mpv)」新增两个开关：「播放时让 mpv 全屏」给 mpv 附加 `--fullscreen=yes` (关掉时不传，mpv 自己配置照常生效)，以及「自动读取子目录里的外挂字幕」；
- 外挂字幕搜索目录原先写死为扫描到的子目录名，现在可以在同一个面板里改 (默认 `Subs`)。目录名会清掉 `/ \ : * ? " < > | ;` 与不可见字符 —— 分号正是 mpv 在 Windows 上分隔 `--sub-file-paths` 列表的字符，留在名字里会把一个目录拆成两个；清空后退回默认名。关掉开关时一个目录都不传，mpv 只在视频同目录里找字幕；
- 配置里新增 `mpvFullscreen` / `autoLoadSubtitles` / `subtitleFolderName` 三个键 (配置版本 2 → 3)，旧配置缺键时按「不全屏、自动读取、目录名 `Subs`」的默认值补齐，行为与升级前一致。

**顺带修掉的一处溢出**：

- 首页「继续观看」卡片上的封面只有 38 × 58，而占位图 (封面缺失或无法解码时) 光内边距加一行 15 像素标题就放不下，会 RenderFlex 溢出并在调试构建里露出黄色警告条。现在小格子里只画渐变底色，并且标题外层加了 `Flexible` 兜底，字号再大也只会被裁掉而不是撑破布局。这条是「在海报墙上按空格播放」把「继续观看」条带出来之后才暴露的。

### v1.5

**三处界面修复**：

- 顶部工具条的「最近修改」**悬停时没有任何反馈**：按钮本体那层不透明底色把 ink 的悬停高亮整个盖住 (与 v1.3 那个「按下高亮露出方角」同源)，现在由按钮自己接管悬停态 —— 底色用与旁边图标按钮同强度的 8% 白提亮一档，边框同时转成琥珀金；
- 详情页「播放全部 / 打开目录 / 复制路径」**三个按钮高矮不齐**：高度取「图标与文字里更高的那个」加同一份内边距，而三个图标是 20 / 17 / 15、中文行高只有 18，于是画出来是 36 / 34 / 34 个逻辑像素；图标统一到 18 之后，三者高度只由行高与内边距决定，永远相等；
- 「打开所在文件夹」**只打开资源管理器的默认位置，没有打开对应目录**：`explorer.exe /select,<路径>` 只在路径不含空格时生效 —— 路径一含空格，Dart 给参数加引号后 explorer 就认不出这个开关，退回默认位置 (实测落在「文档」)；现在只把目录本身交给它，按钮也随之改名为「打开目录」。

### v1.4

**海报边缘那条半覆盖的细线**：

- 海报尺寸由网格算出来常常落在半个设备像素上 (本机实测是 188.5 × 282.75 逻辑像素，DPR 2 即 377 × 565.5 物理像素)，滚动位置也可能带小数，于是海报最外一圈像素只有部分覆盖率；卡片底部那层渐隐在那一行同样是半覆盖，两者叠加就在下边缘显出一条细线。悬停放大到 1.035 又得到另一组小数，同一条线便会在别的海报上冒出来 —— 「有的海报悬停才有、有的常态就有」正是这么来的；
- 新增 `lib/widgets/device_pixel_snap.dart`：**只改绘制、不动布局**，把海报 (含悬停放大后的) 落点与尺寸都取整到设备像素，再重新映射到对齐后的矩形上，边缘那一行因此是满覆盖，细线消失；海报卡片的放大也从 `AnimatedScale` 换成 `TweenAnimationBuilder` + 这层 widget，动画中间值一并参与对齐。

### v1.3

**两处视觉瑕疵修复**：

- 排序按钮**按下时高亮露出按钮之外**：`PopupMenuButton` 会把按钮本体包进自己的 `InkWell`，而 ink 层 (水波纹与按下 / 悬停高亮) 画在按钮本体**底下**，裁剪形状又只按整个矩形算 —— 按钮圆角处那四块方角便从按钮外面透出来。现在把按钮圆角一并交给 ink，水波纹与高亮都裁进按钮自己的形状里；
- 海报**悬停时边缘多出一条细描边**：海报框那 1 像素边框画在封面图之下，常态下正好被封面盖住看不见，可悬停时整张海报被放大到非整数尺寸，最外一圈像素只剩两三成覆盖度，边框就从封面边缘渗出来。现在去掉这层边框，悬停强调只留放大、投影加深与播放按钮。

### v1.2

**界面细节修复**：

- 顶部工具条的搜索框改成与旁边的排序按钮、图标按钮等高：输入框里画底色与边框的那一层只按内容高度铺开，而桌面端主题的 `VisualDensity.compact` 会把内容高度压掉 8 像素，于是常态下只画出一个 28 像素高的框，比旁边 36 像素的按钮矮一截 (输入了关键字、多出清空按钮时反而正常，因为内容被撑高了)；
- 全应用改用显式字体链，汉字优先取简体字形，再依次退到繁体、日文：此前不指定汉字字体、交给引擎按系统字符回退去挑，Windows 上会挑中日文字体 (实测本机是 MS Gothic)，「海」「画」这类中日字形有别的字都写成了日文字形；
- 应用图标换成 `icon_windows.png` (深色圆角底 + 金色文件夹与播放键)，`tool/generate_icon.py` 从「画一张图标」改为「把这张 PNG 转成多尺寸 ICO」。

### v1.1

**可配置的标签名单**：

- 压制 / 字幕组与制作公司名单从源码常量挪进配置文件，「设置 → 标签知识」里可以直接增删词条或一键恢复默认，修改后立即保存并重新扫描；
- 名单随扫描一起送进 isolate，归类行为与此前完全一致；内置默认名单顺便修正了一处拼写 (`Nekomoe Kissaten`，旧常量误写为 `nekome`，等于从未生效)。

**配置写入的可靠性**：

- `config.json` 改为「临时文件 → 备份 → 原子替换」写入，任何一步中断都不会留下半个 JSON；
- 主文件损坏或缺失时自动从 `config.json.bak` 恢复；连备份也读不了则按默认配置启动，并在海报墙与设置页明确提示，不再静默清零；
- 应用内的保存请求串行排队，杜绝并发写盘交叠。

**界面线程零同步磁盘 I/O**：

- 媒体库路径校验、mpv 路径探测、逐集确认视频存在、PE 头 Subsystem 检查全部改为异步 I/O 或移入 isolate，几百集的播放请求不再阻塞界面。

**排序**：

- 标题排序改调系统的中文排序规则 (Windows `CompareStringEx`，zh-CN 拼音序)，中文标题不再按码点排成随机顺序；排序结果与扫描解耦，重复排序顺序稳定；
- 「最近添加」更名为「最近修改」，如实反映它按目录修改时间排序的语义。

**清理**：

- 移除未使用的 `cupertino_icons` 依赖与脚手架残留 (`web/` 目录、模板注释)，`dart format` 重新过一遍全部源码；
- 测试增至 65 个：新增配置原子写入与备份恢复、旧版配置兼容、标签名单清理与传参 (含 isolate 通道)、拼音排序、设置页标签编辑区与配置损坏提示等用例。

### v1

第一个正式版本。

**海报墙与详情页**：

- 响应式海报网格，列数随窗口宽度自动增减，海报保持 2:3 比例，固定文字区高度并让元信息行贴底，保证整面墙的文字基线一致；
- 悬停放大 + 描边 + 播放按钮，海报到详情页有 Hero 过渡；
- 详情页用海报放大模糊作背景，展示首播时间、标签、集数与合计体积，可切换同作品的不同版本，并支持在资源管理器中打开入口目录。

**媒体库扫描**：

- 递归查找直接含 `Thumbs` 文件夹的目录作为海报入口，深度上限 8 层，跳过隐藏目录与 `$RECYCLE.BIN` 等系统目录；
- 封面按 `Cover` → 其它常见封面名 → 第一张图片的顺序取；
- 视频在入口目录及其下一层子目录中收集，记录体积并按集数排序；
- 扫描在独立 isolate 里完成，按媒体库逐个回报进度，界面不卡顿。

**播放**：

- 全部播放交给 mpv，单集只播一集，播放全部则按集数顺序连播；
- 自动探测 mpv，优先 `mpv.exe` 而非 `mpv.com`，并通过 PE 头的 Subsystem 字段判断是否为控制台程序以便提示；
- 传入 `--force-media-title` 让 mpv 窗口标题显示作品与集数，开启 `--save-position-on-quit` 由 mpv 续播，子目录里的外挂字幕通过 `--sub-file-paths` 交给 mpv。

**元数据推断**：

- 从 `[YYYY.MM] 标题 [标签]...` 解析首播年月与标题，前导非日期方括号 (如 `[存目]`) 只当标签；
- 标签分为制作 / 字幕压制 / 规格 / 语言 / 其他五类，`VCB-Studio` 这类压制组与 `WIT STUDIO` 这类制作公司能被区分开；
- 集数取方括号里的数字，兼容 `第03话`、` - 07`、结尾裸数字等写法，`[OVA][11]` 取 11 并把 `OVA` 作为附加标记；
- 同年同标题的多个入口归并为同一系列的多版本。

**其它**：

- 零第三方运行时依赖，配置直接用 `dart:io` 落在 `%APPDATA%`；
- 文件夹 / 文件选择器用内嵌 PowerShell 调用 Windows 现代对话框，互操作代码编译成 DLL 缓存复用；
- 支持带参数启动直接打开指定作品；
- 深色影院风格主题，琥珀金强调色，标题栏强制深色，窗口居中启动且不会超出屏幕工作区；
- 47 个单元测试与界面流程测试，另有 3 个真实拉起 mpv 的集成测试。
