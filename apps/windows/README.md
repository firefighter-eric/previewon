# PreviewOn for Windows

Windows 原生开发版使用 C#、WinUI 3、Windows App SDK 和共享 Rust 内核。界面为简体中文。所有 PDF、图片和识别任务都在本机处理。无需启动浏览器或服务器。

## 选择下载文件

| 产物 | 用法 |
| --- | --- |
| `PreviewOn-Windows-x64.exe` | 常见 Intel、AMD 电脑。双击启动，免安装 |
| `PreviewOn-Windows-arm64.exe` | Windows on Arm。按 ARM64 交叉编译，尚待实机验收 |
| `PreviewOn-Windows-<架构>-Setup.exe` | 可选的当前用户安装包，创建开始菜单快捷方式、注册“打开方式”和卸载入口，保留默认应用 |
| `PreviewOn-Windows-<架构>.sha256` | 同一架构两个 EXE 的 SHA-256 校验值 |

程序面向 Windows 10 build 19041 及以上，实测 Windows 11 x64。发布采用自包含模式，.NET、WinUI、Rust 和 PDFium 一起打包。只复制免安装 EXE 即可。首次启动会在用户临时目录展开依赖，需保留可写空间。当前为未签名开发构建，Windows 可能显示未知发布者提示。

## 文件格式与空格预览

| 用途 | 支持格式 |
| --- | --- |
| 打开、插入、空格预览 | PDF (`.pdf`)、PNG (`.png`)、JPEG (`.jpg`、`.jpeg`)、WebP (`.webp`)、BMP (`.bmp`)、GIF (`.gif`)、TIFF (`.tif`、`.tiff`)、HEIC (`.heic`)、AVIF (`.avif`) |
| 导出整份或选页 | PDF |
| 导出当前页 | PNG、JPEG |

图片由 Windows 系统解码，WebP、HEIC、AVIF 等格式可能需要安装对应扩展。GIF、多页 TIFF 等只显示首帧。[三端格式对照](../../README.md#支持的文件格式)列出了 macOS 和 Web 的差异。

1. 启动 PreviewOn，在资源管理器或桌面选中支持的文件。短按空格打开只读预览，再按一次空格或 `Esc` 关闭。按住空格约 300 毫秒或更久，松手即关闭。两种方式都会在按下时开始预览。按 `Enter` 在新窗口打开该文件。密码文件需要在完整窗口输入密码。
2. 用鼠标滚轮、上下键或 Page Up / Page Down 翻页。多选文件时用左右键切换文件，最多检查所选的前 128 项。
3. 在「更多操作」中可以关闭「资源管理器空格预览」，也可以开启「关闭窗口后保留空格预览」。该选项默认关闭。左键托盘图标打开主窗口，右键可退出快速预览。安装版另有「PreviewOn 空格预览」开始菜单快捷方式。免安装版可使用 `--tray` 只启动托盘。

空格预览只在程序运行时有效，不写入开机启动项。程序通过 Windows Shell 读取当前文件列表的选择，不使用剪贴板。其他应用如已占用相同的快捷键，预览可能无法触发。

## 使用

- 直接启动会打开四页示例《北境手记》。按 `Ctrl+O` 多选文件，或把 PDF 和图片一起拖到正文。资源管理器也可以把文件拖到 EXE 上。
- 把文件拖入缩略图边栏，或按 `Ctrl+I` 插入到所选页之后。`Ctrl+V` 插入剪贴板图片。`Ctrl+N` 新建独立窗口。
- 点缩放比例切换连续、单页、双页、适合宽度或适合窗口。按 `F11` 全屏，`F5` 放映，`Esc` 退出。按住 Ctrl 滚动可缩放。
- `Ctrl+F` 搜索，回车与 Shift+回车切换结果。点搜索框内放大镜选择匹配选项。拖选文字后 `Ctrl+C` 复制。`Ctrl+Shift+T` 在当前页提取文字或调用已安装的 Windows OCR 语言包。
- 按住 Ctrl 或 Shift 选择多页，拖动重排。`Ctrl+L` 和 `Ctrl+R` 左右旋转，`Ctrl+D` 复制页，Delete 删除，`Ctrl+Z` 和 `Ctrl+Y` 撤销和重做。`Ctrl+B` 切换书签。
- `Ctrl+Shift+A` 展开标记栏，选择裁剪、文字、图形、笔迹或手写签名。“移动 / 缩放”允许拖动新增标记，拖右下角调整尺寸。签名的多笔一起操作。
- 图片页可以调色、翻转、调整去背容差，预览后点应用。`Ctrl+J` 查看来源和尺寸。
- `Ctrl+Shift+E` 查看实际 PDF 文件大小、裁剪和重复来源。`Ctrl+S` 导出 PDF 副本，`Ctrl+Shift+S` 导出选页。“导出”还支持当前页 PNG、JPEG 和系统打印机。只有完整 PDF 成功写入后才清除已编辑状态。

## 构建

开发机需要 .NET 10 SDK、Windows SDK、MSVC C++ 链接工具、Rust 1.85+ MSVC 工具链和 PowerShell。验证版本为 .NET SDK 10.0.405 和 Rust 1.93.1。可选安装包需将 NSIS 3 的 `makensis.exe` 放入 PATH。开发工具无需随应用分发。

从仓库根目录运行以下命令。首次构建会从 NuGet 恢复锁定的依赖并下载带校验值的 PDFium 声明归档。再次离线构建可用 `-NoRestore` 复用同一 SDK 和缓存。Rust 编译始终使用仓库锁文件和离线模式。

```powershell
./script/windows.ps1 -Arch x64 -SelfTest
./script/windows.ps1 -Arch x64 -Installer -SelfTest
rustup target add aarch64-pc-windows-msvc
./script/windows.ps1 -Arch arm64 -Installer
```

加入 `-Run` 可在构建后启动本机版。可打开 [PreviewOn.sln](PreviewOn.sln) 阅读工程。单独构建解决方案时，先执行 `cargo build --release --offline --locked -p previewon-ffi` 供 x64 项目使用。跨架构编译需要目标对应的 MSVC 库和 Windows SDK。构建脚本核对 EXE、Rust、WinUI 和 PDFium 的 PE 架构，只在架构匹配时执行运行测试。

[Windows desktop 工作流](../../.github/workflows/windows.yml) 由维护者手动触发，默认只提供构建产物。在已有的标签上勾选 draft 才会创建 GitHub Release 草稿。发布前应完成签名、分发许可及安装卸载验收。

## 验证与边界

- [集成测试](PreviewOn.Tests/Program.cs) 回放 [15 步编辑序列](../../tests/contracts/page-edits.tsv)，检查四种方向、中文查找、扫描图片、PDF 重开、13 种标记、多笔签名、内部链接、书签、密码权限、文件保护及错误路径。测试程序的 `--ocr` 选项要求本机具备 OCR 语言包。
- `-SelfTest` 以 `--self-test` 启动最终 EXE。应用使用内置示例，验证实际窗口、缩略图数据、搜索、高亮、多选、撤销、书签写回、显示方式切换、插入空白页、短按保留预览和长按松开关闭。成功的退出码为 0，10–20 对应 [SelfTest.cs](PreviewOn/SelfTest.cs) 里的阶段。此项需可用的 Windows 桌面会话。
- PDFium 负责解析、绘制、文本定位和组页。PDFsharp 6.2.4 为重组结果补写普通目录、书签和页内目标。无修改的单份 PDF 直接复制原字节。重组可能改变目录层次、精确跳转位置、复杂链接、图层、附件和元数据。新增文字保留 Unicode 内容及矢量外观。普通裁剪、图形遮盖和手写签名均不提供安全脱敏或数字签名保证。
- 受保护、含交互表单或数字签名的 PDF 按只读处理，表单外观可能不完整。尚未支持表单字段写回、证书验证、复杂既有注解编辑和持久会话恢复。
- WIC 解码静态图片或首帧，HEIC 和 AVIF 等格式取决于系统编解码器。图像长边最多 32767 像素，总像素上限 4800 万。限制大图内存和面向超长文档的性能仍需进一步实测。
- 输出前保护本次会话打开过的来源路径，并核对同一应用进程各窗口的文件身份。通过同目录临时文件写入并替换副本。手动打开的多个独立进程不共享路径集合。
