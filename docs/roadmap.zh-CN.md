# 岚映 MistWall 优化演进方案（性能与特性）

[English](roadmap.md) | 简体中文

本方案基于对 macOS 动态壁纸开源生态（重点吸收 **MIT** 许可证项目机制，严格隔离 GPL-3.0 与未授权代码）的调研与本机五屏实测基线制定。岚映的核心护城河保持不变：**本地视频、逐屏独立运行与恢复、原片/节能副本可逆切换、默认绝不改写系统静态壁纸，并以同机可复现数据证明低开销。**

## 许可证与参考边界

- **自身许可证**：MIT（见根目录 [LICENSE](../LICENSE)）。
- **代码隔离红线**：GPL-3.0 项目（Desktop Video Wallpaper、WallpaperMachine、MirageWallpaper、Open Wallpaper Engine）与未确认许可证项目（Loopwall）仅作产品面黑盒对照，不查阅或复用任何实现代码。
- **MIT 机制吸收重点**：
  - **Lively (MIT)**：`BookmarkData` 文件移动追踪、丢失原片重定位、明暗外观双片切换（不采用其易碰撞的 `desktopImageURL` Space 识别）。
  - **Muralume (MIT)**：素材元数据池与分屏配置解耦、切片交叉淡入淡出、直观媒体规格展示。
  - **WallFlow (MIT)**：分档帧率/画质上限控制、`AppIntents`（快捷指令 / Siri / 专注模式自动化）、严格默认关闭的可选静帧对齐。
  - **CineWall (MIT)**：零复制引用下的外置存储挂载/卸载自愈。
  - **SakuraWallpaper (MIT)**：本地文件夹轮播、「各屏独立 vs 多屏成组联动」模式。
  - **OpenWallpaperMac (MIT)**：导入兼容性与开销分级提示、多屏同源副本缓存共享。
  - **Phosphene / Driftwood (MIT)**：在跨产品横评中单列为“系统壁纸管线组”（合并统计 `WallpaperAgent` 等系统进程），不将私有 `WallpaperExtensionKit` 放入主线默认依赖。

## 四阶段执行计划

### 阶段一（P0）：性能底座加固、外置盘/文件自愈与诊断闭环
1. **消除休眠抓帧解码尖峰**：锁屏、睡眠或会话切出时跳过 `AVAssetImageGenerator` 抓帧并清空静态位图；桌面与全屏遮挡休眠直接复用缓存缩略图，兼顾零解码尖峰与 Mission Control / 切空间无黑屏。
2. **同源副本去重与引用计数**：多屏选用同一原片与同档预设时共享唯一编码任务与 `.mov` 副本，按全局引用计数安全回收。
3. **后台自适应遮挡检测**：将 `CGWindowListCopyWindowInfo` 与 `O(N log N)` 扫描线面积并集移出主线程，结合用户键鼠空闲与窗口哈希实施 `1.5s → 6.0s` 自适应退避，并对 `NSWindow.occlusionState` 不可见屏幕直接短路。
4. **三档副本预设与 HDR 色彩映射**：提供「极致省电 / 均衡默认 / 大屏清晰」三档离线 HEVC 预设；HDR（BT.2020 PQ/HLG）转 SDR 副本显式写入 Rec.709 色彩属性；控制面板首帧缩略图落盘缓存。
5. **Bookmark 追踪、外置盘回挂与诊断 HUD**：支持文件移动自动跟随、外置盘离线暂播本地副本、挂载自动恢复、一键重新定位原片、原片/副本规格与体积对照、以及逐屏实时帧率/延迟诊断浮层。

### 阶段二（P1）：素材池与分屏解耦、轻量轮播与多屏联动
1. **配置解耦与平滑迁移**：拆分 `MediaCatalog`（素材池、收藏、最近使用、共享副本）与 `DisplayBindings`（分屏策略），100% 兼容 `v0.1/v0.2` 的 `settings.json`。
2. **轻量本地组织**：最近使用/收藏快捷切换、本地文件夹与收藏轮播（顺序/随机、定时/唤醒触发、可选 `0.4s` 交叉淡入淡出）。
3. **独立 vs 联动与菜单栏增强**：支持「各屏独立轮播」与「多屏成组联动切换」；丰富状态栏菜单（分屏状态、单屏暂停/下一张、全局画质切换、可选登录静默自启）。

### 阶段三（P2）：明暗外观双片与原生自动化（AppIntents）
1. **浅色/深色外观双片**：支持单屏绑定明暗两支视频，随 macOS 外观切换自动平滑过渡。
2. **快捷指令 / Siri / 专注模式联动**：基于苹果公开 `AppIntents` 框架暴露切壁纸、下一张、暂停/恢复、节能模式动作，配合 macOS 专注模式优雅替代脆弱的私有 Space 切换。

### 阶段四（P3）：可选静帧对齐与跨竞品同机基准工具
1. **可选 Mission Control 静帧对齐**：严格默认关闭，开启时明示会修改系统静态壁纸并备份原壁纸路径以供一键还原。
2. **标准化横评脚本**：提供 `script/benchmark_peers.py`，统一采集主进程、`VTDecoderXPCService`、`WindowServer`、（系统管线组）`WallpaperAgent / WallpaperVideoExtension` 及可选 `powermetrics` 整机功耗。
