# WebDAV 同步

把「观看标记 / 收藏 / 标签知识 / 命名规则」存到用户自己的 WebDAV 空间，多台设备之间用三路合并收敛。本文是设计定稿与实施清单，改这块代码前先读完。

> 状态：v1.57 已实现。落地时与本稿的差异只有两处 (都记在下面)：重新开启分类按正常三路合并走；证书指纹是 SHA-256，实现见 `lib/utils/sha256.dart`。

## 1. 范围

| 同步 | 不同步 |
| --- | --- |
| `watched` 已看完标记 | `recent` 播放记录 (各设备媒体库不同，绝对路径没有意义) |
| `favorites` 收藏的作品 id | mpv 的 watch_later (不在 config.json 里，内容是绝对路径) |
| `tagKnowledge` 标签知识 | `libraries` / `activeLibraryPath` 媒体库 |
| `namingRules` 命名规则 | `playerKind` / `mpvPath` / 播放器各项 |
| | `sortMode` / `hiddenHomeStats` / `hasCompletedFirstRun` |

三条硬约束：

- **不加 pub 依赖**：只用 `dart:io` 的 `HttpClient`、`dart:convert` 与本项目的既有模型。
- **`config.json` 不动**：同步配置与同步状态各自单独落文件，配置版本号仍是 11。
- **凭据不进同步载荷**，也绝不进 `config.json` (设置页顶栏会把配置路径显示出来，用户报问题时常常整份贴出去)。

## 2. 云端布局

```
<baseUrl>/<folder>/config.json                      最新快照
<baseUrl>/<folder>/versions/<时间>-<rev>-<设备>.json  最近 64 个历史版本
```

`<folder>` 默认 `local_media_center`，可在设置页改。版本文件名形如 `20261103T035016Z-000012-7f3a.json`：时间在前便于按名字排序，rev 补零，末尾是设备短 id，兜住「同一秒两台设备各传一份」的重名。

## 3. 数据契约

### 3.1 快照 (`config.json` 与每个历史版本)

复用既有模型的 `toJson`，不发明新格式：

```json
{
  "schema": 1,
  "app": "local_media_center",
  "revision": 13,
  "updatedAt": 1762142400000,
  "device": "7f3a9c",
  "categories": ["watched", "favorites", "tagKnowledge", "namingRules"],
  "watched": [
    {"hash": "9f2c...", "markedAt": 1762142400000, "label": "作品 · 第 3 集", "sizeBytes": 734003200}
  ],
  "favorites": ["2016|标题"],
  "tagKnowledge": {"groups": [], "studios": [], "directors": [], "actors": [], "others": []},
  "namingRules": {"premiere": "...", "episodeNumber": "...", "episodeFallbacks": ["..."],
                  "episodeNoise": "...", "tagSpec": "...", "tagLanguage": "...",
                  "titleSplit": "matchThenFirst"}
}
```

- `revision` 与 `updatedAt` **只用于展示**，不参与任何正确性判断 (正确性靠内容比较与本地 `base`)。
- `device` 是首次运行生成的 6 位十六进制短 id。
- `categories` 描述「这份载荷里有哪些分类」。读的时候**缺某个分类 = 该设备没在同步它，不推断成删除**。
- `schema` 高于本机支持的版本时拒绝应用 (历史版本可能来自更新的应用)，报「请先升级应用」。

### 3.2 本地凭据 (`sync.json`，明文，不同步)

```json
{
  "version": 1,
  "device": "7f3a9c",
  "enabled": true,
  "baseUrl": "https://dav.jianguoyun.com/dav/",
  "username": "me@example.com",
  "password": "应用密码",
  "folder": "local_media_center",
  "categories": ["watched", "favorites", "tagKnowledge", "namingRules"],
  "certificateSha256": "ab12..."
}
```

### 3.3 本地同步状态 (`sync_state.json`，不同步)

```json
{
  "version": 1,
  "etag": "\"5f2c...\"",
  "revision": 13,
  "lastSyncedAt": 1762142400000,
  "base": { }
}
```

`base` 是上次成功同步的完整快照，三路合并的另一只脚。它丢失或损坏时**降级成「从未同步」**：合并退化为并集，不会删任何东西 —— 这是刻意的安全方向。

两个文件都走与 `SettingsStore` 相同的原子写入 (tmp → bak → rename)，读时主文件 → 备份。

## 4. 三路合并

### 4.1 判定

逐键处理，不存在用 `null` 表示：

```
if (local == remote)      → local
else if (local == base)   → remote
else if (remote == base)  → local
else                      → local    // 真冲突，conflicts++
```

| base | local | remote | 结果 |
| --- | --- | --- | --- |
| — | A | — | A (本地新增) |
| — | — | A | A (云端新增) |
| — | A | B | A + B (两边各加各的) |
| A | — | A | — (本地删除传播) |
| A | A | — | — (云端删除传播) |
| A | — | — | — (两边都删) |
| A | B | A | B (只有本地改了) |
| A | A | B | B (只有云端改了) |
| A | B | C | B + 1 次冲突 |
| A,B | A | B | — (两边各删了一条不同的，两条删除都生效) |
| A | A,B | A,C | A,B,C (两边各加一条，两条都留下) |

### 4.2 键与值

| 分类 | 键 | 值 |
| --- | --- | --- |
| `watched` | `hash` | 整条记录 (`markedAt` / `label` / `sizeBytes`) |
| `favorites` | 系列 id 字符串 | 自身 |
| `tagKnowledge` | `(组名, 归一化标签)` 的成员关系 | 原始大小写文本 |
| `namingRules` | 7 个字段名 | 字段值 (`episodeFallbacks` 按列表比) |

输出的列表顺序固定为「本地顺序 + 只在云端出现的那些按云端顺序追加」，标签名单最后过一遍 `TagKnowledge.sanitized`。

### 4.3 分类开关

关掉的分类本机不读、不写、不上传，但仍会**原样透传**云端已有的那份 —— 否则一台设备关了某分类，下次上传就会把它从云端抹掉。`base` 里始终留着这一类，重新开启时走正常的三路合并：关掉期间本机新加的条目算「本地变了」，不会被云端那份盖掉。

### 4.4 比较口径

`watched` / `favorites` / 标签名单按**集合**比，顺序变化不算内容变化；`namingRules` 按字段比。否则两台设备同样内容、不同顺序会互相触发上传。

## 5. 一次同步周期

### 5.1 流程

```dart
Future<SyncOutcome> run() async {
  if (!enabled || categories.isEmpty) return disabled;
  local  = SyncSnapshot.fromSettings(settings(), categories);
  remote = await dav.get('$folder/config.json');          // null = 云端还没有

  if (remote == null) { await upload(local, ifNoneMatch: '*'); return uploaded; }

  if (sameContent(local, base, categories)) {             // 本地没动 → 快进
    if (sameContent(remote, base, categories)) return noop;
    applyRemote(remote); base = remote; return pulled;
  }

  merged = merge(base: base, local: local, remote: remote, categories: categories);
  if (!sameContent(merged, local, categories)) applyRemote(merged);
  if (!sameContent(merged, remote, categories)) await upload(merged, ifMatch: etag);
  base = merged;
  return merged;
}
```

必须守住的点：

- **`If-Match` 用本次 GET 拿到的 ETag**。`412` 说明别的设备刚写过，**整轮重跑一次** (重新 GET + 重新合并，两边的改动都保住)，最多一次。服务器不给 ETag 时退化为无条件 PUT (窗口很小，且有历史兜底)。
- **`applyRemote` 期间置 `_applyingRemote`**，期间产生的写入回调全部丢弃，否则「下载 → 落盘 → 又上传」会自己撞自己。
- `applyRemote` 走 `config.update(...)`，非同步字段原样保留。
- 应用之后如果 `namingRules` 或 `tagKnowledge` 变了，返回 `parsingChanged: true`，由 `AppState` 触发 `library.rescan()` —— 否则墙还是按旧判据画的，用户看不出同步生效。
- 上传前先写历史版本，失败不阻塞主文件；主文件成功后再剪枝。

### 5.2 触发与节流

| 触发 | 行为 |
| --- | --- |
| 本地写入成功 (`SettingsController.onSaved`) | 3 秒**尾部防抖**，发车时取最新快照 |
| 启动 (`bootstrap` 之后) | 立即一轮，不 await、15 秒超时，不挡首屏 |
| 回前台 (`onResumed`) | 本地有未上传改动 → 立刻跑；否则距上次成功 ≥ 60 秒才拉 |
| 退后台 (`onBackground`) | `flush()`，2 秒超时 |
| 手动「立即同步」 | 无视冷却与退避，仍在同一串行队列里 |

- **串行**：有周期在跑时只记 `pending`，跑完补一轮。
- **失败退避**：失败后 30 秒内非手动触发直接跳过，避免 NAS 拔了之后每 3 秒撞墙。
- **60 秒冷却只针对回前台**：Android 上播完一集回到应用就会触发一次 `onResumed`。

## 6. WebDAV 客户端

`lib/services/webdav_client.dart` 只做薄封装，接口 `DavTransport` 便于测试注入。

| 项 | 做法 |
| --- | --- |
| 认证 | `Authorization: Basic base64(user:pass)`，401 直接说「账号或应用密码不对」，不做 Digest |
| TLS | `badCertificateCallback` + 首见信任 (TOFU)，SHA-256 指纹存 `sync.json`；不符时拒绝并报错，界面给「信任这张证书」。零依赖的 SHA-256 在 `lib/utils/sha256.dart` |
| 重定向 | `followRedirects = false`，自己跟 301/302/303/307/308，最多 3 跳，重发同一方法同一 body |
| 超时 | 连接 5 秒，整请求 15 秒 |
| PROPFIND | `Depth` + `Content-Type: application/xml`，只要 `getlastmodified` / `getcontentlength` / `getetag` / `resourcetype` |
| 建目录 | MKCOL 逐段创建，405 / 201 都视为已存在 |
| 「不存在」 | 404 **与 409** 一律按「还没有」处理：坚果云对不存在的路径 (含父目录不存在) 回 409 |
| 编码 | 请求体 UTF-8，JSON 紧凑输出 (带缩进会让 64 份历史膨胀) |

XML 解析在 `lib/services/dav_xml.dart`，一个约 100 行的极简 tokenizer：按**本地名**匹配 (忽略 `d:` / `D:` / `lp1:` 前缀)、解实体、识别自闭合的 `<d:collection/>`。**不许用正则抠标签** —— 各服务器前缀不同，Nextcloud、群晖、坚果云各是一套。响应里没有 `multistatus` 时抛异常，别把一份 HTML 错误页当成「空目录」。

## 7. 生命周期与接线

| 位置 | 改动 |
| --- | --- |
| `SettingsController` | 加 `onSaved` 回调，`_store.save` 成功之后触发，异常不上抛 |
| `AppState` | 第六个控制器 `sync`；`bootstrap` 里 `sync.load()` 之后 `unawaited(sync.startup())`；`onResumed` / `onBackground` 接上；`onApplied` 里按 `parsingChanged` 触发重扫；`dispose` 里关客户端 |
| `testAppState` | 注入 `InMemorySyncStore`，默认配置为关闭，不排任何定时器 |

## 8. 界面

设置页最末新增面板 (扫描规则之后)：前几块都是「本机这些设置」，同步是跨设备的一层，收口在最后。

```
WebDAV 同步                              [测试连接] [立即同步]
云端只保存观看标记、收藏、标签知识与命名规则；媒体库与播放器设置不同步。

启用同步                                          [开关]

服务器地址  [例如 https://dav.jianguoyun.com/dav/     ]
用户名      [                                        ]
应用密码    [••••••••                                ]
云端子目录  [例如 local_media_center                 ]  [应用]
            将写入：https://…/dav/local_media_center/config.json

[✓] 已同步 · 12:03 已上传 2 项 / 已从云端更新 3 条记录 / 连不上服务器…

同步内容
  观看标记  已看完的分集，按视频内容指纹识别，换设备也能对上   [开关]
  收藏      收藏的作品 id，重扫或换设备都不丢                  [开关]
  标签知识  制作公司 / 压制组 / 导演 / 主演 / 其他名单         [开关]
  匹配规则  目录名与文件名的解析判据                          [开关]

[查看历史版本]
```

- 输入框一律 `ControlTextField`，按钮套 `ControlSlot`；「应用」是这一行唯一的主按钮，「测试连接」在标题行、`TextButton.icon` (与播放器的「验证」同档)。
- **四个输入框都是 36 高的标准框**：`ControlTextField` 内部补了 `decoration ?? const InputDecoration()` —— 当前 Flutter 版本的 `TextField` 只在 `decoration != null` 时才建 `InputDecorator`，不传就是一条 20 高的裸输入行。地址与子目录只放示例文案 (「例如 …」)，用户名与应用密码没有提示文案；子目录不预填默认值。
- **「应用」在四项都填好之前是禁用的**：地址、账号、应用密码、子目录缺一项都连不上，也没有「留空用默认」的暗门 (默认目录只作为旧配置与手改文件的兜底)。
- `ControlTextField` 新增 `obscureText` 参数 (默认 false)。
- 开关行复用 `SettingsSwitchRow`。
- 状态行仿播放器面板的 `_StatusRow`：正常绿勾、失败琥珀金警告、同步中进度图标。
- 历史版本对话框见 `sync_history_dialog.dart`，条目按时间倒序，恢复前给差异预览，并写明「恢复会作为一个新版本上传，所有已同步设备都会变成这一版」。

## 9. 代码落点

新增：

| 文件 | 职责 |
| --- | --- |
| `lib/models/sync_snapshot.dart` | 快照结构、`fromSettings` / `toJson` / `fromJson`、`mergeSnapshots`、`sameContent`、`diffSnapshots`、`applySnapshot` (纯函数) |
| `lib/services/dav_xml.dart` | PROPFIND 的极简 XML 解析 |
| `lib/services/webdav_client.dart` | `DavTransport` 接口与 HTTP 实现 |
| `lib/services/sync_store.dart` | `sync.json` / `sync_state.json` 原子读写 |
| `lib/services/sync_engine.dart` | 单轮周期：拉、合并、应用、上传、剪枝 |
| `lib/utils/sha256.dart` | 零依赖的 SHA-256，只用来算证书指纹 |
| `lib/state/sync_controller.dart` | `ChangeNotifier`：配置、状态、防抖/串行/退避、历史与恢复 |
| `lib/screens/settings/settings_sync.dart` | 设置面板 |
| `lib/screens/settings/sync_history_dialog.dart` | 历史列表与恢复确认 |

改动：`settings_controller.dart` (onSaved)、`app_state.dart` (第六个控制器与生命周期)、`settings_screen.dart` (插入面板)、`control_text_field.dart` (obscureText)、`AndroidManifest.xml` (INTERNET + `usesCleartextTraffic`)、`test_helpers.dart`、`android_manifest_test.dart`。

Android 发布版原本**没有** `INTERNET` 权限 (只有 debug / profile 的 Manifest 里有)，不加的话 release 包每次请求都是 `SocketException: Operation not permitted`；局域网 NAS 常年是 `http://`，Android 9+ 默认禁明文，所以还要 `usesCleartextTraffic="true"`。

## 10. 测试

| 套件 | 覆盖 |
| --- | --- |
| `test/sync_merge_test.dart` | 4.1 的判定表逐行；四个分类各一轮；冲突计数；分类缺失不推断删除；关闭再开启取并集；输出顺序稳定 |
| `test/sync_snapshot_test.dart` | 编解码往返；未知字段容忍；坏数据跳过；`applySnapshot` 只覆盖存在的分类；`diffSnapshots` 计数 |
| `test/dav_xml_test.dart` | Nextcloud / 群晖 / 坚果云三种前缀；实体解码；自闭合 collection；空 multistatus；HTML 错误页抛异常 |
| `test/webdav_client_test.dart` | 本机 `HttpServer` 起内存版 WebDAV：PUT/GET/PROPFIND/MKCOL(405)/DELETE、Basic 头、301 保方法保 body、404 → null、`If-Match` 回 412 |
| `test/sync_store_test.dart` | 原子写入；损坏文件降级；地址或子目录变化清空 base |
| `test/sync_engine_test.dart` | 首次建库；本地没动快进；只上传；两边改合并后上传；412 重跑一次；内容没变不 PUT；剪枝到 64；失败退避；3 秒防抖；60 秒拉取冷却 |
| `test/sha256_test.dart` | 标准测试向量 (空串 / `abc` / 两块 / 一百万个 `a`) |
| `test/settings_sync_test.dart` | 面板渲染；开关写回；状态行三态；密码框遮蔽；默认配置下无挂起定时器 |
| `test/android_manifest_test.dart` | 扩 INTERNET 与明文开关两条断言 |

引擎的依赖 (client / store / 时钟 / 防抖与冷却时长) 全部构造注入，测试传 `Duration.zero` 与内存实现，不依赖 `fake_async`。

## 11. 实施顺序

1. 快照格式与三路合并 (`sync_snapshot.dart` + 两个测试套件)。
2. WebDAV 客户端 (`dav_xml.dart` + `webdav_client.dart` + 本机 HttpServer 测试)。
3. 本地同步状态 (`sync_store.dart` + 测试)。
4. 同步引擎 (`sync_engine.dart` + 测试)。
5. 接线 (`SettingsController.onSaved`、`AppState`、生命周期、`testAppState`)。
6. 界面 (面板、历史对话框、密码框、Android Manifest、widget 测试)。
7. 收尾 (format、analyze、全量测试、README、CHANGELOG、版本号)。

## 12. 已知取舍

- **明文密码**：`sync.json` 里是明文；不进 `config.json`，分享配置文件或贴 bug 时不会带出去。这条只写在 README 的 FAQ 里，面板上不摆实现细节。
- **不做**：`recent` 与 watch_later 同步、媒体库与播放器同步、增量上传、压缩、Digest 认证、系统代理、多账号、交互式冲突选择。
- **服务器不支持 `If-Match` / ETag**：退化为无条件 PUT，并发窗口内可能丢一次，历史版本能捞回来。
- **坚果云实测** (2026-11-03)：GET 返回的 ETag **不带引号** (`1Ff5E60_xnxUi5nHggSS9g`)，`If-Match` 送回这个无引号值照样生效；PUT 应答**不带 ETag**；对已存在的集合 MKCOL 回 **201** (多数服务器回 405)；`If-None-Match: *` **被忽略**，文件已存在时仍会覆盖；不存在的路径 GET 回 **409** 而不是 404 (首次同步因此曾被误判成「下载失败」)，删除不存在的路径回 **403**。所以正确性以「先 GET 比内容 + `If-Match`」为准，`If-None-Match` 只当锦上添花。
- **服务器拒绝 DELETE**：历史不剪枝，界面显示实际条数。
- **移动端后台被杀**：`base` 与本地数据都在，下次启动按「本地有改动」自动补传。
- **尺寸**：单份快照约 2000 条标记 ≈ 180 KB，64 个版本上限约 11 MB。
