# AshKit

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<img src="assets/AppIcon.png" width="160" alt="AshKit 图标">

Rust 与 Swift 编写的 macOS 菜单栏小工具箱。原生 AppKit 界面、单进程、没有 WebView，空闲时通过系统事件响应变化。指针缓存使用无损 PNG，重新应用或恢复时才解码；后台状态变化只刷新图标，菜单打开前更新内容。

## 工具

| 工具 | 功能 |
| --- | --- |
| 菜单栏组合图标 | Wi-Fi 与电量共用一个圆形外轮廓，蓝牙连接时中心圆点变蓝；充电显示绿色圆弧和嵌入外圈的闪电；点击查看网络与电源信息 |
| 系统监控 | CPU、GPU、内存使用率及主网络接口的上下行速率，支持趋势图与独立菜单栏显示选项 |
| 菜单栏整理 | macOS 27 起支持按应用分组、原地收放和收纳面板，支持全局快捷键 ⌥⌘B |
| 指针样式 | 柔光 / 黑色 / 白色整套主题，覆盖文本、链接、拖动、缩放和忙碌等状态；支持 PNG / .cape 导入 |
| 保持屏幕唤醒 | 开关控制，防止闲置熄屏，关闭或退出时释放，重启应用默认关闭 |

指针尺寸有 **更小 / 小 / 中 / 大** 四档，画布分别为 **28 / 35 / 45.5 / 56 点**。相对上一版的 32 / 40 / 52 / 64 点，四档统一缩小 12.5%；已有设置自动迁移一次，图片热点同步缩放。实际图形小于画布，自定义 `.cape` 保留主题原有尺寸。

屏幕唤醒使用 macOS 的 `PreventUserIdleDisplaySleep` 电源请求，不修改全局休眠配置，也不启动 `caffeinate` 子进程。它防止闲置熄屏；合盖、手动睡眠和锁屏仍由系统处理。

## 下载与使用

下载 [Apple Silicon 安装包](https://github.com/ashlikesky/Ashmactool/releases/latest/download/AshKit-macOS-arm64.zip)，解压后将 `AshKit.app` 放入 `/Applications` 后打开。点击菜单栏的组合图标进入面板，右键可访问命令菜单。已有 Ashmactool 用户继续使用原来的本地设置和指针备份。

当前发布包针对 Apple Silicon。最低构建目标是 macOS 14，实际运行验证环境见 [VALIDATION.md](VALIDATION.md)。本地包为 ad hoc 签名，尚未使用 Developer ID 签名和公证；若系统提示无法验证开发者，使用系统设置 → 隐私与安全性中的“仍要打开”。

退出应用会恢复本工具保存的原始指针并释放屏幕唤醒请求。登录启动需要将应用放入固定位置，再使用菜单中的“登录时启动”。

## 系统监控

首页的 **系统监控** 开关控制采样和常驻读数；关闭后保留各项勾选，开启后恢复。点击同一行的标题打开详情。页面每 2 秒采样一次，显示最近最多 30 次采样。底部可分别勾选 CPU、GPU、内存和网速，所选指标合并在一个菜单栏项目中，点击可直接打开详情。顶栏依次用芯片、屏幕、叠层表示 CPU、GPU、内存；这三项上方显示图标、下方显示百分比；网速共用一列，上排 ↑ 上传、下排 ↓ 下载，使用 B/K/M/G 简写，悬停显示完整名称及每秒速率。默认关闭常驻显示；网络速率区默认遮住本机 IP 的后半部分。点眼睛临时显示，或点复制按钮直接复制完整地址。退出监控页后只继续采集已勾选的项目，全部关闭时停止采样。

CPU 使用率取各核心合计的忙碌时间占比。GPU 取驱动报告的设备利用率，多 GPU 显示最繁忙设备。内存统计不可清除的匿名页、压缩器和有线内存，占比以物理内存为分母。上下行网速取当前主接口的 64 位字节计数差值，使用十进制 KB/s、MB/s；首个采样间隔、接口切换和计数器重置时显示「—」。

## 菜单栏整理
在组合图标的面板中打开 **菜单栏收纳 → 管理应用分组**，按提示授予辅助功能权限，再点“刷新”。列表来自系统设置的“允许在菜单栏显示”。首次读取或系统设置切到其他页面后，Ashmactool 会打开菜单栏设置页。分组操作会变更 macOS 的对应开关，写入后逐项回读。同一应用的多个状态图标会一起变化。

- **跟随系统**是默认选项。首次加入分组时记录原开关状态，选回“跟随系统”可恢复该应用，窗口底部可一次恢复全部。
- **常显**打开系统开关，**按需展开**随箭头或全局快捷键 ⌥⌘B 收放，**长期隐藏**在普通展开时也保持关闭。退出工具后，系统保留当前开关，可直接在系统设置中调整。
- **收纳面板**列出按需展开的应用。点击应用可调用其无障碍菜单项，多个图标会提供选择。在管理窗口拖动已分组的应用可调整面板顺序。应用未运行或不支持菜单动作时，可用“在菜单栏展开”。
- 可开启悬停展开，或设置原地展开后 5、10、15、30 秒自动收起。系统图标仍由 macOS 管理。屏幕录制权限与此功能无关。

此功能在 Ashmactool 进程内运行，分组保存在本机的 `menu-bar.plist`。系统设置中途关闭或权限被撤回时，可以通过“继续上次未完成的更改”重试。旧版 macOS 仍可使用原有工具。

## Wi-Fi / 电量 / 蓝牙组合图标

菜单栏使用 22 点矢量图标：Wi-Fi 最外层信号弧和电量弧共用同一个圆心、半径与线宽，外圈半径收至 8 点，Wi-Fi 弧展开得更宽，内层弧与圆点比例增大，两侧分段间距略微拉宽。Wi-Fi 内层弧和圆点保留在圆内；满信号时最外层弧构成外圆的上部，电量进度构成其余部分。

- 电量从左侧沿外圆向下、向右增长，底色轨道保留完整轮廓。
- 充电时进度与闪电为绿色，放大并顺时针旋转 15° 的闪电嵌在外圈正下方；接电但未充电时仍显示闪电，闪电与电量弧使用普通前景色；仅正在充电时变绿。
- 使用电池且电量不超过 20% 时显示红色；电源信息未知时只显示连续的淡色底弧。
- 无内置电池的 Mac 使用固定满进度，菜单注明“无内置电池”。UPS 等外置电源不作为内置电池。
- 菜单中的“显示电量百分比”开关默认关闭，开启后在图标右侧显示等宽百分比数字，并记住选择；电量未知显示 `—`，无内置电池时不显示数字。
- 有蓝牙设备连接时中心圆点显示为蓝色，与 Wi-Fi 状态独立；未连接或蓝牙状态不可用时保留普通圆点。
- Wi-Fi 关闭或硬件不可用时，外层上弧断为两瓣，中间弧保持完整，不使用斜线；打开但未连接时，弧线保持完整并变淡。
- Wi-Fi、蓝牙和电量状态都有文字提示与无障碍描述。

点击 Wi-Fi 可选择真实网络。第一次在选网页面点击“允许查看附近网络”后，由 macOS 请求定位授权，用于读取附近网络名称。扫描和连接通过 CoreWLAN 在后台执行。选中受保护的个人网络时，面板可接收密码；已知网络可按系统权限使用已存密码。开放网络可直接加入。企业账号网络支持用户名和密码，证书或描述文件网络可从 Wi-Fi 设置进入系统配置。仅在回读当前连接与目标网络一致后显示勾选。应用不保存或上传网络密码。

Wi-Fi 的连接速率、信号强度、噪声和信道位于“连接详情”。电池卡片内可开关菜单栏百分比；蓝牙卡片可直达系统蓝牙设置。首页直接控制防止屏幕自动熄灭。

蓝牙状态使用 IOBluetooth 的连接信息，并补充 IOKit 中已挂载的蓝牙 HID 设备，覆盖常见键鼠等低功耗外设；不发起扫描、配对或连接，不读取键鼠输入，也不记录设备名称或地址。专用应用建立的非 HID BLE 连接可能不出现在这些系统接口中。系统不提供信息时显示“状态暂不可用”，不会假装已断开。

更新使用 CoreWLAN 的 Wi-Fi 事件、IOKit 电源通知、IOBluetooth 连接/断开通知及 HID 服务增删通知，不使用定时轮询。菜单每次打开都会重新读取状态；展开期间保留正在跟踪的菜单项，下一次打开更新完整内容。图标随状态与外观变化刷新。

本工具使用自己的菜单栏位置，不能通过公开接口修改系统 Wi-Fi 菜单项或复用控制中心的私有面板。若希望菜单栏只保留组合图标，可在 macOS 的菜单栏/控制中心设置中手动隐藏原有 Wi-Fi、电池图标；应用不会修改这些系统开关。

[查看浅色、深色及充电等状态预览](previews/status/menu-bar.png)。左侧小图为实际 22 点尺寸，旁边为放大细节；预览使用模拟状态，图形与实际菜单栏共用绘制代码。

## 系统指针覆盖

在当前 macOS 27.0 上，三套主题均注册了 **53 项系统指针定义**，其中包含同一状态的系统别名。运行时枚举系统名称和 CoreCursor ID，并初始化新版 AppKit 的行、列和窗口边角缩放指针。

覆盖箭头、横向/纵向文字插入、链接指示、抓取/抓握、复制/链接拖动、禁止操作、移动、十字线、单元格、截图相机、帮助、放大/缩小、水平/垂直调整、窗口四边和四角调整、上下计数、背景忙碌、系统沙滩球及消失操作。

保留各状态原本的形状、内部细节、热点和动画周期，统一黑白配色和柔光效果。隐藏指针保持隐藏。PNG 导入用于自定义箭头；整套主题和 `.cape` 可以覆盖多种状态。部分应用自行绘制或临时创建的指针可能不使用系统定义。

普通箭头保持原大小。文本插入、链接手形、张手/抓握和水平调整采用极简几何轮廓，覆盖竖排文本及单向/双向水平调整；细线通过反色边缘保持明暗背景可读。其他状态按实际可见轮廓统一视觉尺寸，动画各帧共用比例，热点同步变换。

[查看极简几何造型](previews/cursor-minimal-direction.png)。[查看尺寸修复前后对比](previews/cursor-size-comparison.png)。[查看三套主题的状态预览](previews/states.png)。预览展示首帧，实际忙碌和计数状态仍有动画。

## 主题与恢复

- `.cape` 支持 1–24 帧纵向动画条带、最多 4 份分辨率表示、逻辑尺寸不超过 64×64 点。
- 导入前验证完整文件；无法安全备份的系统指针名称保留原状。
- 修改前将原始指针保存到磁盘；恢复只处理本工具保存的名称。
- 系统沙滩球原生为 30 帧，注册接口最多接受 24 帧。主题与恢复均保留动画总时长；恢复原生外观时均匀选取 24 帧，不能逐帧还原 30 帧。完整原始数据单独保留在 `native-original.cape`，不会覆盖已有完整备份。
- 部分应用自行绘制指针，会覆盖系统主题。

设置、导入图片和恢复快照位于：

```text
~/Library/Application Support/Ashmactool/
```

应用异常退出后，下次启动会尝试恢复快照。也可以在关闭应用后执行：

```sh
/Applications/AshKit.app/Contents/MacOS/ashmactool --restore
```

## 构建与验证

需要 macOS、带有 Swift 编译器的 Xcode Command Line Tools，以及 Rust 1.85 或更新版本。

```sh
git clone https://github.com/ashlikesky/Ashmactool.git
cd Ashmactool
cargo build --release --locked
cargo test --locked
swiftc src/organizer/Controls.swift tests/MenuOrganizerCheck.swift -o /tmp/ashmactool-group-check
/tmp/ashmactool-group-check
cargo clippy --all-targets --locked -- -D warnings
cargo run --locked -- --status-doctor
cargo run --locked -- --status-icon-test
cargo run --locked -- --status-preview /tmp/ashmactool-status
cargo run --locked -- --doctor
cargo run --locked -- --preview-all /tmp/ashmactool-previews
cargo run --locked -- --power-self-test
cargo run --locked -- --self-test
cargo run --locked -- --ui-smoke-test
./scripts/package.sh
```

`--status-doctor`、`--status-icon-test`、`--status-preview DIRECTORY`、`--doctor`、`--inspect FILE.cape`、`--preview DIRECTORY`、`--preview-all DIRECTORY` 不替换当前系统指针。`--self-test` 短暂注册样式，回读并立即恢复，检查保存的原始像素（沙滩球使用上文说明的 24 帧恢复形式）。`--power-self-test` 创建电源请求，回读后立即释放。`--ui-smoke-test` 通过 AppKit 动作分发验证菜单，结束时恢复配置；不启用登录启动。指针测试需要先退出正在运行的本应用。

打包默认输出到项目的 `dist/` 目录；可设置 `ASHMACTOOL_OUTPUT_DIR`。支持 `CARGO_TARGET_DIR`，无需将编译缓存放在源码目录。包内嵌入完整 `AppIcon.icns`；图标设计见 [assets/ICON.md](assets/ICON.md)。

## 代码结构

- `src/panel/`：SwiftUI 状态面板、定位授权和 CoreWLAN 真实选网连接。
- `app.rs`：原生菜单、工具状态、导入和登录启动。
- `status_icon.rs`：同圆的 Wi-Fi / 电量图标、外观适配和状态预览。
- `system_status.rs`：只读系统快照、Wi-Fi 事件和电源通知订阅。
- `bluetooth.rs`：蓝牙连接元数据及连接/断开、HID 服务通知。
- `cursor.rs` / `graphics.rs` / `geometric_paths.rs`：指针注册、压缩缓存、备份恢复和原生几何图形。
- `power.rs`：进程持有的 IOKit 电源请求，创建、回读和释放。
- `native.rs`：原生对象和 plist 文件操作。

## 参考与许可

参考 [Mousecape-swiftUI](https://github.com/sdmj76/Mousecape-swiftUI) 与原始 [Mousecape](https://github.com/alexzielenski/Mousecape) 的光标注册思路，Rust 实现独立编写，未打包上游 SwiftUI 代码、辅助程序或示例主题。参考版本和完整许可说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

本项目独立编写的 Rust 实现自 v0.3.1 起采用 [MIT 许可证](LICENSE)，允许使用、修改、再分发和商业使用，需保留版权及许可声明。第三方依赖与材料遵循各自许可；MIT 不重新授权上游 Mousecape 的代码。CGSInternal 接口声明的来源及许可已保留。欢迎通过 [Issues](https://github.com/ashlikesky/Ashmactool/issues) 反馈问题或提交 Pull Request，参与方式见 [CONTRIBUTING.md](CONTRIBUTING.md)。

指针替换依赖 Apple 私有接口，系统升级后可能需要兼容性更新。屏幕唤醒使用 Apple 的公开 [IOPMAssertionCreateWithName](https://developer.apple.com/documentation/iokit/1557134-iopmassertioncreatewithname) 接口。
