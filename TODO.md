# TODO

2026-11-02 两批待办 (v1.52 的四个问题收口 + 全库质量审查留下的 28 条) 已在 **v1.53** 全部完成，条目已删除。

## 进行中

### WebDAV 同步

把「观看标记 / 收藏 / 标签知识 / 命名规则」同步到用户自己的 WebDAV 空间，多台设备用三路合并收敛；媒体库、播放器与 `recent` 不参与同步。设计定稿、数据契约、合并判据与已知取舍见 [docs/WEBDAV_SYNC.md](docs/WEBDAV_SYNC.md)。

- [x] 快照格式与三路合并 (`lib/models/sync_snapshot.dart`)
- [x] WebDAV 客户端与 PROPFIND 解析 (`dav_xml.dart` / `webdav_client.dart`)
- [x] 本地同步状态 (`sync.json` / `sync_state.json`)
- [x] 同步引擎 (拉取 / 合并 / 应用 / 上传 / 剪枝)
- [x] 生命周期与落盘触发接线 (`SettingsController.onSaved` / `AppState`)
- [x] 设置页面板与历史版本恢复
- [x] Android Manifest 补 `INTERNET` 与明文开关
- [x] README / CHANGELOG / 版本号收尾

## 已排除 (2026-11-02 确认，不要再提)

- **解析器扩方言**：`EPxx` / `SxxExx` / 点分 `某番.01.1080p` / 全角括号与全角数字 / 中文数字。本工具面向「整理好的私人收藏」，没整理好的库识别不出来是预期。
- **Android 集内续播 / 播放队列**：不内嵌播放组件的前提下没有解，属已知取舍。
- **界面小刺**：首页统计默认显示遥测、排序下拉不标当前选中、内部存储的媒体库名为 `0`、长按手势在界面上无提示 —— 均不改，最后一条只进文档。
