# 岚映 MistWall

[English](README.md) | 简体中文

[官网](https://whynpc9.github.io/MistWall/?lang=zh) · [下载最新版 DMG](https://github.com/whynpc9/MistWall/releases/latest) · [发布流程](docs/releasing.md)

适用于 Apple Silicon 和 macOS 26 及以上版本。打开 DMG 后将岚映拖入「应用程序」。当前版本采用临时签名，未经 Apple 公证，首次打开时可能被 macOS 拦截。

为 Apple Silicon（实测 M4 Max）制作的可测、可控低开销本地视频壁纸应用。Swift 6、AppKit、SwiftUI、AVFoundation、AppIntents，部署目标为 macOS 26，原生 arm64，MIT 许可证。运行时不依赖 FFmpeg，无联网目录、账号或常驻特权辅助进程。

界面默认跟随 macOS 的语言偏好。点击侧栏底部的齿轮，在**设置 → 语言**中选择**跟随系统**、**简体中文**或 **English**。切换即时生效，重启后保留选择。快捷指令、专注模式和系统控件使用 macOS 指定的语言。

![岚映五屏模拟布局，四块屏幕播放中，一块已暂停](docs/panel.zh-CN.png)

*当前原生控制面板，使用模拟的五屏布局和示例视频。*

[五屏实测（0.2，M4 Max）](docs/multi-display.zh-CN.md)中，五路同时播放时，使用节能副本后主进程平均 CPU 占用从 11.43% 降至 5.58%。副本帧率为 15–20 fps，原片为 30–60 fps。

## 核心特性

1. **逐屏本地播放与零侵入默认策略**：每块扩展显示器可独立选片、暂停、设置填满/适应/拉伸。默认仅放置不可抢焦点的桌面覆盖层，**不改写系统静态壁纸**，不请求录屏与辅助功能权限；退出应用立即露出原系统壁纸。
2. **三档可逆节能副本与同源共享**：支持按需离线生成无 B 帧、低 DPB 的硬件 HEVC 节能副本（`极致省电` 1080p·15fps / `均衡默认` 1080p·20–24fps / `大屏清晰` 1440p·24–30fps），支持 HDR → Rec.709 色调映射，保留原片并可随时切回或单独清理副本。多块屏幕选择同一原片与同档预设时自动共用单次编码与同一份缓存文件。
3. **文件移动自愈与外置磁盘离线兜底**：使用 Bookmark 自动跟随同卷移动或重命名的视频；外置磁盘未挂载时若已有本地节能副本则自动降级暂播副本，磁盘挂载后自动恢复；支持一键重新定位丢失原片。
4. **轻量组织、多屏联动与明暗双片**：支持收藏与最近使用列表、本地文件夹或收藏自动轮播（顺序/随机、定时或唤醒切换、平滑交叉淡入淡出），支持**「各屏独立 / 联动同切 / 多屏同片」**三种多屏模式，并支持为单屏绑定浅色/深色外观双视频随系统主题自动切换。
5. **免权限遮挡暂停与零位图睡眠休眠**：基于窗口几何扫描线检测全屏/最大化/分屏遮挡，逐屏暂停并在延迟后卸载解码器与 `IOSurface` 池；系统睡眠、锁屏或全屏 Space 不可见时不抓取冻结位图，消除合盖瞬间的解码读盘峰值。
6. **快捷指令、Siri 与专注模式过滤条件**：内置 `AppIntents` 与 `SetFocusFilterIntent`，可在 macOS「快捷指令」或「系统设置 → 专注模式」中配置进入工作/游戏/演示模式时自动暂停壁纸或优先使用节能副本，离开专注模式自动恢复。
7. **可选调度中心静帧对齐**：默认关闭；开启后会备份原系统壁纸并将视频首帧设为系统静态壁纸以对齐 Mission Control 桌面缩略图（非动态锁屏），关闭开关或恢复单屏壁纸时立即还原原系统静态壁纸。

## 多屏操作与诊断

连接两块及以上显示器时，面板顶部自动展示等比排列图（带白线者为主屏）：
- 点击「识别」在各屏短暂显示编号；点击「诊断浮层」在各屏左上角实时叠显分辨率、硬件绑定键、播放模式（原片/副本/离线兜底）、编码与实测渲染帧率、暂停/休眠状态与首帧/唤醒耗时。
- 拖拽缩略图到另一屏即可原子交换壁纸（视频、明暗绑定与副本跟随移动，缩放与手动暂停留在原屏）。
- 菜单栏图标支持一键下一张、全局/分屏暂停继续、分屏切换节能副本、以及可选的 `SMAppService` 登录时后台静默自启。

## 构建、测试与标准化性能横评

使用 Xcode 26.2 或兼容的新版本。已在 macOS 26.6.2（Xcode 26.2）和 macOS 27.0.1（Xcode 27.3）上验证 Release 打包。脚本不修改全局 `xcode-select` 设置。

```sh
# 打包 Release 应用并启动校验（自动提取打包 Metadata.appintents）
./script/build_and_run.sh --verify
# 仅构建打包 dist/MistWall.app
./script/build_and_run.sh --build
# 运行全量自动化单元测试
source script/toolchain.sh
xcrun swift test
```

同机性能测量与跨产品横评（支持覆盖层对照 `mistwall` / `lively` / `muralume` / `wallflow` 及系统壁纸管线对照 `phosphene`，自动合并统计 `VTDecoderXPCService`、`WindowServer` 与系统管线 `WallpaperAgent` 进程组）：

```sh
python3 script/benchmark_peers.py mistwall --duration 60 --interval 10
```

详见 [优化演进路线](docs/roadmap.zh-CN.md)、[五屏实测与重连验证](docs/multi-display.zh-CN.md) 和 [单屏与模拟四路基线](docs/performance.zh-CN.md)。

## 致谢与开源参考

岚映自身代码以 Swift 6 从零独立编写（MIT 许可证，见 [LICENSE](LICENSE)，不含 GPL 代码），并引入唯一一个同为 MIT 的第三方依赖：

- [Kubai Icons](https://github.com/kubai087/kubai-icons)（以 [`KubaiIcons` Swift 包](https://github.com/kubai087/kubai-icons-swift)引入）：控制面板的图标集，1400+ 枚线性图标支持悬停与状态变化时的原生动效。岚映只使用其中由 SwiftUI 原生绘制的 line 风格，不会加载该包为分层图标准备的 JavaScriptCore 动效路径。图标与 Swift 包均为 MIT（上游 `licenses/LICENSE-ICONS`）；同仓库内用于绘制图标的 agent skill 为 source-available 许可，本项目未使用。

在产品特性与工程取舍上，感谢以下同赛道 **MIT** 开源项目的探索与启发：

- [Lively](https://github.com/harshabala/lively)：Bookmark 文件移动追踪、丢失素材重定位交互与浅色/深色外观双片绑定思路。
- [Muralume](https://github.com/MisakiHCL/Muralume)：素材元数据池与分屏分配解耦、切片交叉淡入淡出与共享/独立播放队列思路。
- [WallFlow](https://github.com/ritulsingh/WallFlow)：分档帧率控制、`AppIntents` 快捷指令 / Siri 自动化与可选静帧同步思路。
- [CineWall](https://github.com/svkrvavilla/CineWall)：零复制引用下的外置存储挂载/卸载恢复体验。
- [SakuraWallpaper](https://github.com/yueseqaz/SakuraWallpaper)：「各屏独立 vs 多屏成组联动」轮播模式划分。
- [OpenWallpaperMac](https://github.com/MozeeB/OpenWallpaperMac)：导入素材的播放开销分级提示与同源缓存复用思路。
- [Phosphene](https://github.com/kageroumado/phosphene) 与 [Driftwood](https://github.com/iamEvanYT/driftwood)：作为系统壁纸扩展管线方向的独立参照，启发横评脚本合并统计 `WallpaperAgent` 与对应扩展进程组。
