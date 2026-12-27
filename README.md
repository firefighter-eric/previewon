# PreviewOn

PreviewOn 是本地处理 PDF 和图片的跨平台应用。先用 Web 版对照 Mac 自带的“预览”打磨交互，再让原生客户端跟进。页面编辑、标记、图片调整和撤销历史共用一个 Rust 内核。

目前可运行 **Windows 原生版、macOS 原生开发版和 Web 版**。Linux 仍在规划中。开源许可证待确定。

| Windows 下载 | 安装版 | 免安装版 |
| --- | --- | --- |
| Intel 和 AMD 电脑 | [x64 安装包](https://github.com/firefighter-eric/previewon/releases/latest/download/PreviewOn-Windows-x64-Setup.exe) | [x64 免安装版](https://github.com/firefighter-eric/previewon/releases/latest/download/PreviewOn-Windows-x64.exe) |
| Windows on Arm | [ARM64 安装包](https://github.com/firefighter-eric/previewon/releases/latest/download/PreviewOn-Windows-arm64-Setup.exe) | [ARM64 免安装版](https://github.com/firefighter-eric/previewon/releases/latest/download/PreviewOn-Windows-arm64.exe) |

升级前请先保存修改，关闭所有窗口，并从系统托盘退出 PreviewOn。[查看更新说明和 SHA-256 校验文件](https://github.com/firefighter-eric/previewon/releases/latest)

## 支持的文件格式

| 平台 | 可打开和预览 | 可导出 |
| --- | --- | --- |
| Windows | PDF、PNG、JPEG、WebP、BMP、GIF、TIFF、HEIC、AVIF | PDF、PNG、JPEG |
| macOS | PDF、PNG、JPEG、WebP、BMP、GIF、TIFF、HEIC、HEIF、AVIF、JPEG 2000、ICO、ICNS | PDF、PNG、JPEG、HEIC、TIFF、BMP |
| Web | PDF、PNG、JPEG、WebP、BMP、GIF、TIFF、HEIC、HEIF、AVIF | PDF、PNG、JPEG、WebP |

- JPEG 包括 `.jpg` 和 `.jpeg`，TIFF 包括 `.tif` 和 `.tiff`。PDF 可导出整份或选页，图片导出当前页。可以把多张图片合并为一个 PDF。
- 上表列出各端文件选择器接受的格式。Windows 使用系统图片解码器，WebP、HEIC 和 AVIF 可能需要相应的扩展。macOS 的读写能力取决于系统编解码器。Web 依赖浏览器，尤其是 HEIC、HEIF 和 TIFF，选择文件后仍可能无法解码。
- Windows 和 Web 对多帧图片只显示静态首帧。macOS 将系统解码器识别的多帧图片按帧展开为多页，单个文件最多 256 帧。三端都不播放动画。
- Windows 对受保护、带数字签名或交互表单的 PDF 仅提供阅读。打开需要密码的 PDF 时要输入正确密码。

## 在 Windows 上运行原生应用

普通 Intel、AMD 电脑双击 `PreviewOn-Windows-x64.exe` 即可启动。免安装版内含运行库，首次启动会自动展开依赖。另提供按用户安装的 Setup 版本和 ARM64 交叉构建。当前开发包未签名。

**空格快速预览**　从开始菜单启动 PreviewOn 即可使用。文件资源管理器、Windows 11「图库」或桌面选中支持的文件后，按空格预览。切回时如果文件仍然选中，无需重新点选。大图按预览窗口大小显示，原文件保持不变。

- **短按**空格打开预览，松手后继续显示。再按一次空格或 `Esc` 关闭。
- **按住**空格临时查看，松手即关闭。预览从按下时开始显示。
- 用滚轮或上下键翻页，多选文件时用左右键切换文件。按 `Enter` 在完整窗口中打开当前文件。

默认关闭最后一个窗口后仍在托盘保留空格预览。在「更多操作」中可以取消「关闭窗口后保留空格预览」。已有设置会保留。右键托盘图标可退出快速预览。程序不会自行添加开机启动项。

首次打开显示示例《北境手记》。按 `Ctrl+O` 或把文件拖到正文、缩略图栏都可以打开 PDF 或图片。要插入当前文档，请按 `Ctrl+I`。按 `Ctrl+F` 搜索，`Ctrl+Shift+A` 标记，`Ctrl+Shift+T` 提取文字或调用本机 OCR，`Ctrl+Shift+E` 检查导出结果，`Ctrl+S` 保存 PDF 副本。

开发机从仓库根目录运行 `./script/windows.ps1 -Arch x64 -SelfTest`，输出到 `dist`。详见 [Windows 构建、快捷键和验证范围](apps/windows/README.md)。

## 先体验 Web 版

在本机已有构建的情况下，从仓库根目录运行 `make web-serve`，然后访问 [http://127.0.0.1:4177/](http://127.0.0.1:4177/)。已经启动服务时直接打开链接。需要重新构建并启动时用 `make web`。构建需要本机已有的 Rust Wasm 目标、Node 和 [指定版本的前端包](apps/web/package.json)，缺少时退出，详见 [Web 环境与测试](apps/web/README.md)。

1. 打开即显示四页示例《北境手记》。搜索“湖岸”，按回车在第 2、3、4 页之间切换。点左上角的显示按钮切换目录、缩图清单、双页或幻灯片。
2. 拖入 PDF 和图片可以一起打开。拖到可编辑文档的缩略图边栏可在所选页后插入。点文件名也能打开、插入、撤销和导出。
3. 按住 `⌘` 或 `Ctrl` 点选多页，按住 `Shift` 连选。可以一起旋转、拖动、复制和删除。选中文字后点高亮，点标记按钮添加形状、文字、手绘或签名。
4. 点击共享图标做导出前检查，查看重复来源页。选择整份 PDF、所选页面或当前页图片。下载完成并核对后，点“已保存”确认整份 PDF 副本。关闭或刷新之前请保留需要的文件。

### 带到另一台电脑

在本机用 `make web-preview` 生成 `dist/PreviewOn-Web.zip`。解压后进入 `PreviewOn-Web` 目录，使用已有 Node 运行 `node start.mjs`，再打开终端显示的本机地址。预览包包含示例文档和当前构建所需的静态资源，不包含用户文件。打包机器需要已有的 `zip` 命令。

## 在 Mac 上运行原生应用

本机需要已有的 Xcode（Swift 6、macOS SDK）、Rust 1.85 或更高版本和 Cargo。部署目标是 macOS 14。

```sh
make run
```

构建脚本离线编译 Rust 静态库和 Swift 应用，生成图标和示例，临时签名并打开 `dist/PreviewOn.app`。Codex 的 Run 操作也会启动 Mac 端。欢迎页点“打开示例文档”，`⇧⌘T` 提取文字或请求本机 OCR，`⇧⌘A` 显示标记工具栏，`⇧⌘E` 检查实际 PDF 大小，`⌘S` 导出副本。

| 命令 | 用途 |
| --- | --- |
| `make web-build` / `make web-serve` | 构建静态 Web 版 / 仅启动已构建的静态站点 |
| `make web-check` / `make web-qa` | 严格类型检查、生产构建及 Node 测试 / 单独启动 Chrome 回读测试页 |
| `make web-bench` / `make web-preview` | Wasm 编辑与图像性能测试 / 构建离线预览压缩包 |
| `make app` / `make run` | 只打包 Mac 版 / 打包并启动 |
| `make kernel` / `make check` | Rust 测试 / Rust、平台绑定、Mac 集成及可用时的 Wasm 冒烟测试 |
| `make bench` | Mac Release 性能测试 |

## 文件保护和当前边界

- 文件留在设备上。Web 服务仅提供静态资源，无上传接口。编辑历史仅在当前会话中保留。Mac 和 Windows 端写副本前检查已打开的来源路径，Web 端交给浏览器下载。
- 普通裁剪只改变可见范围。覆盖图形、裁剪和手写签名都不能提供安全删除或数字签名保证。Web 的编校副本把全部页面转为图片，只遮盖选中的矩形，适合核对效果，严肃脱敏场景需另行验证。
- 原样单份 PDF 可直接输出原字节。重组后可能改变复杂目录、链接、图层、标签和元数据。受保护的 PDF、复杂表单和附件有额外限制，详见[功能对照](docs/product/mac-preview-comparison.md)。
- Mac 和 Windows 端可以按页使用系统 OCR。Web 版搜索现有文本层。各端都没有接入外部推理服务。

## 项目入口

| 领域 | 入口 |
| --- | --- |
| 目标与取舍 | [功能对照与差距](docs/product/mac-preview-comparison.md) · [Web 设计基准](docs/product/web-design.md) · [阶段计划与待决策项](docs/product/roadmap.md) |
| 跨端实现 | [架构](docs/architecture/README.md) · [Rust](crates/kernel/src/lib.rs) · [C ABI](bindings/c/include/previewon.h) · [Swift](bindings/swift/Kernel.swift) · [Wasm](bindings/wasm/kernel.ts) |
| 客户端 | [Web](apps/web/README.md) · [macOS](apps/macos/Sources) · [Windows](apps/windows/README.md) · [Linux](apps/linux/README.md) |
| 验证 | [共同行为测试](tests/contracts/README.md) · [复现步骤、性能和限制](docs/verification.md) |
