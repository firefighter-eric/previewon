# PreviewOn 架构

[项目首页](../../README.md) · [产品路线图](../product/roadmap.md) · [验证记录](../verification.md)

## 1. 分层与落地状态

每个桌面客户端使用原生窗口、系统菜单、快捷键、辅助功能和打印服务。共享内核负责文档操作的确定性结果。文档解析、实际绘制、文件选择和模型运行放在适配层，以便逐平台验证和替换。

```text
macOS       AppKit + SwiftUI   → Swift binding   ┐
Windows     WinUI 3 + C#       → .NET binding    ├→ C ABI → previewon-kernel
Web         TypeScript + React → Wasm exports    ┘                ↑
Linux       GTK 4 + Rust       → Rust API ────────────────────────┘

输入文件 → 平台解析器 → 来源描述 → Rust 会话 → 不可变页面快照
    └──────── 只读来源数据 ─────────────────────┴→ 显示、检索、识别、导出
```

| 目录 | 职责与状态 |
| --- | --- |
| [crates/kernel](../../crates/kernel/src/lib.rs) | 已实现。纯 Rust 页面模型、批量操作、标记层、表单字段、坐标、历史、重复引用分析和像素处理。禁止 unsafe，使用标准库 |
| [bindings/c](../../bindings/c/include/previewon.h) | 已实现。C ABI v1，静态库供 Mac 链接，动态库和 Wasm 暴露同一组函数 |
| [bindings/swift](../../bindings/swift/Kernel.swift) | 已实现。持有句柄、转换错误和不可变快照 |
| [apps/macos](../../apps/macos/Sources) | 已实现首版。SwiftPM 编译，AppKit 管理应用和窗口，SwiftUI 管理侧栏，PDFKit 绘制文档 |
| [apps/windows](../../apps/windows/README.md) | 已实现原生开发版。C#、WinUI 3、Windows App SDK，通过 [LibraryImport 与 SafeHandle](../../bindings/dotnet/README.md) 管理本机 DLL |
| [apps/linux](../../apps/linux/README.md) | 预留。Rust、GTK 4、GIO、桌面文件选择门户，直接调用 Rust crate |
| [apps/web](../../apps/web/README.md) | 当前产品体验基准。React、Canvas、文本层、PDF.js、pdf-lib 和 [Wasm 绑定](../../bindings/wasm/kernel.ts)。独立 Worker 处理文档解析和图片效果 |
| [tests/contracts](../../tests/contracts/README.md) | 各客户端必须得到一致结果的编辑序列，当前由 Rust、Swift、Wasm 和 .NET 回放 |

仓库根目录维护 Cargo workspace，当前成员只有 kernel 和 C 绑定。SwiftPM 独立构建 Mac 客户端。增加平台包时，将该平台 SDK 和依赖留在对应客户端的构建边界里，保持内核能单独离线测试。

## 2. 页面与历史

1. 宿主读取文件，保存只读输入，并向 Rust 提交严格递增的来源编号和页数。一个窗口对应一个会话。来源编号与路径、文件名、内容是否相同无关。
2. 每页分配不可复用的 `id`，并保留 `source` 和从零开始的 `offset`。移动保留编号，复制生成新编号。使用最终位置指定移动目标，所有内部页码从零开始，界面显示时加一。
3. `turns` 表示基于来源方向的顺时针四分之一圈。裁剪和高亮使用原始、未旋转 CropBox 的归一化坐标，原点在左下。界面把顶端起算的选区转为左下坐标，再交给 [geometry.rs](../../crates/kernel/src/geometry.rs) 反算旋转和嵌套裁剪。
4. 命令先验证再提交，成功返回建议选中的页。历史保存局部逆操作，最多 100 步。多文件插入、多选旋转、非连续页重排和一次多行高亮各算一步。禁止删除最后一页。无变化的移动不增加版本。
5. 撤销恢复历史版本。撤销后另做编辑会丢弃重做分支，新版本号继续递增。Mac 写出完整 PDF 成功，或 Web 用户确认完整 PDF 已保存后，才调用 `mark_saved(revision)`。旧版本回调不能清除新修改。
6. 删除后仍可能撤销。宿主通过 `po_retains_source` 判断当前页、撤销栈和重做栈是否还需要原始数据。来源路径集合继续用于防覆盖。

跨语言调用方负责一个句柄的串行访问和唯一销毁。传入的数组只需在同步调用期间保持对齐、有效、互不重叠。固定宽度整数和 `repr(C)` 定义布局。负数为错误码，编辑成功可返回正的焦点页。大整数在 JavaScript 使用 `BigInt`。不要把裸指针、平台图形对象或文件路径写入共享模型。

### 标记、表单与图片

[批量操作](../../crates/kernel/src/batch.rs)接收严格递增的选中位置，移动目标是移除所选页后的插入位置。复制页获得新 ID。标记、笔画、文字、图片样式、书签和表单值保存在[可共享的页面层](../../crates/kernel/src/layer.rs)，通过版本号在快照之间复用。一个标记层的替换是一个可撤销动作。手写签名保留每笔的点序列，后续笔画带 `PO_SIGNATURE_CONTINUATION` 标志。Rust 要求整组修改，Wasm 绑定把多笔映射为一个标记，Web 导出为一条包含多条路径的 Ink 注解。表单会话只有一个来源，仅允许字段变化、撤销和重做。Rust 不解析外部 PDF，宿主负责确认允许修改的字段和权限。

[图片处理](../../crates/kernel/src/raster.rs)接收连续的非预乘 sRGB RGBA8 像素。去背先统计边界主色，再清理四邻域连通的相近颜色。曝光、亮度、对比度和色温在饱和度不变时使用查找表，锐化只保留两行暂存。原始像素不进入撤销栈。图像解码、方向、翻转、缩放、色彩空间转换和编码留在宿主。

## 3. Web 基准实现

[Workspace](../../apps/web/src/workspace.ts)管理文档、选择、导航和显式保存状态。轻量编辑同步调用同一份 Rust C ABI 的 Wasm 编译产物。绑定持有会话和可增长的对齐缓冲区，内存增长后重新取得视图。没有第二套 JavaScript 编辑历史，也不使用 JSON 传输整份页面或像素。Web 与本机执行相同的[编辑用例](../../tests/contracts/README.md)。

[文档适配器](../../apps/web/src/documents.ts)使用本地 PDF.js Worker 解析 PDF，用浏览器图像解码器处理图片。先取得首页与权限，超过 64 页时分批读尺寸，当前显示和导出的页面优先取真实尺寸。[阅读视图](../../apps/web/src/Viewer.tsx)和边栏只为可见区域附近创建画布。页面绘制可取消，过期图片预览在解码前跳过。PDF.js 文本层处理选择和搜索。普通页间跳转根据来源编号与页号定位。

[图片 Worker](../../apps/web/src/raster-worker.ts)持有单独的 Wasm 实例，使用 OffscreenCanvas 与可转移的 ImageBitmap。浏览器缺少这些能力时退回主线程。Rust 内核不访问 DOM、文件系统或网络。

[导出](../../apps/web/src/export.ts)按需加载 pdf-lib。原样单份 PDF 直接返回输入字节，其余按来源分组复制。内部链接在复制前拆开，复制后只恢复目标仍在的落页，重建目录与书签，添加[标准 PDF 注解和外观](../../apps/web/src/pdf-marks.ts)。结果回读核对页数、旋转、裁剪和注解数量。普通表单走[独立写回路径](../../apps/web/src/forms.ts)，用 PDF.js 更新字段后重新打开核对。导出前检查可缓存当前版本不超过 64 MiB 的成品。普通下载没有完成回调，需用户确认才清除完整 PDF 的修改标记。

## 4. Mac 原生实现

[AppDelegate](../../apps/macos/Sources/App/AppDelegate.swift) 支持 Finder 文件打开、系统面板和多窗口。[WorkspaceController](../../apps/macos/Sources/App/WorkspaceController.swift) 管理菜单、工具栏、关闭确认和导出。一次会话能合并多份来源，采用 `NSWindowController` 和显式副本导出。当前没有覆盖原件的自动保存路径。

[DocumentSource](../../apps/macos/Sources/Services/DocumentSource.swift) 使用 Core Graphics 检查 PDF，ImageIO 解码图片。JPEG 优先复用压缩流，按 EXIF 方向绘制为单页 PDF，方便与其他来源混排。[Book](../../apps/macos/Sources/Models/Book.swift) 把 Rust 快照投射到 PDFKit 页树，单份原样文档尽量保持惰性加载，变动只更新涉及的页面。平台视图不维护第二套编辑历史。

[Workspace](../../apps/macos/Sources/Models/Workspace.swift) 在主线程管理窗口和会话。后台任务使用不可变的 [Composition](../../apps/macos/Sources/Services/Composition.swift)，每个任务独自构造所需的 PDFKit 对象。切页取消过期的识别任务，查询变化取消先前的查找。缩略图由窗口自己的 actor 串行生成，缓存成本目标为 32 MiB。窗口关闭时释放任务及阅读视图。

[ExportReview](../../apps/macos/Sources/Services/ExportReview.swift) 先将原始字节一致的来源映射到同一组，再交由 Rust 找到首次使用和后续使用的页码。检测与来源页相关，裁剪或旋转不会消除对应关系。大小检查来自实际生成的 PDF。64 MiB 以内可直接保存已检查的字节。缓存同时绑定会话 UUID 和版本。超出缓存上限时导出会重新编码，最终字节数可能有变化。

[Exporter](../../apps/macos/Sources/Services/Exporter.swift) 对原样的单份 PDF 直接复制字节。其余情况重新组页，重新打开结果并核对页数、旋转、可见范围和注解数。开始导出时收集所有已打开窗口的来源路径。生成前与写入前分别检查路径和文件标识，防止符号链接或硬链接指向原件。写入使用原子替换。普通 PDF 裁剪仅改变 CropBox。当前没有安全涂黑、签名有效性验证、无损保留任意结构或进程隔离保证。

图片导出使用 [RasterGeometry](../../apps/macos/Sources/Services/RasterGeometry.swift) 同时驱动系统保存面板与编码器。根据可见范围、方向和用户指定的长边对短边取整。PNG 可以保留透明度，JPEG 使用白色背景。输出统一在 sRGB 下绘制，保存前检查实际像素尺寸，不承诺原样保留元数据或色彩配置。

## 5. Windows 原生实现

[主窗口](../../apps/windows/PreviewOn/MainWindow.xaml)采用 WinUI 3。窗口在 UI 线程持有独立的 [Book](../../apps/windows/PreviewOn.Core/Book.cs) 和 Rust 会话，向渲染和搜索任务分发页面快照。缩略图按可见项加载，阅读区仅为视口附近的页面创建图像。WIC 解码图片，Rust 调整非预乘 RGBA 像素，Windows OCR 在用户请求时处理当前页。

[Input](../../apps/windows/PreviewOn.Core/Input.cs) 保留 PDF 原始字节直至关闭 PDFium 句柄。PDFium 调用跨窗口串行执行。显示与导出共用归一化坐标及图形路径。[PdfExport](../../apps/windows/PreviewOn.Core/PdfExport.cs) 按来源批量导入页面、写入裁剪、旋转和注解，用 PDFsharp 在重组副本上添加目录、书签与普通页内链接，再交回 PDFium 验证。未改动的单份 PDF 直接复制。[CopyWriter](../../apps/windows/PreviewOn.Core/CopyWriter.cs) 核对来源路径和文件身份，先写同目录临时文件再替换副本。

Windows 以自包含单文件 EXE 分发，另用 NSIS 打包当前用户安装版。构建、版本和限制见 [Windows 说明](../../apps/windows/README.md)。

## 6. AI 能力与隐私

当前的 [TextRecognition](../../apps/macos/Sources/Services/TextRecognition.swift) 优先读取可见文本层，需要时使用系统 Vision 在本机按页 OCR。Vision 的识别框先通过 Rust 还原页面旋转，再映射到当前 CropBox。点选一行会在 PDFKit 页面叠加临时定位框，选择高亮才提交可撤销的命令。定位框不会出现在导出或打印中。应用不会自动索引文档库，也不调用外部推理服务。

后续模型接入由宿主管理。输入只包含用户选定的页、区域、文字或低分辨率预览。返回结果应附带来源页和选区，便于跳回原文。批量改动先生成可检查的建议，确认后走相同的内核编辑与撤销流程。模型无权直接写文件。用户未开启外部服务时，文档内容留在设备上。

## 7. 平台扩展

后续桌面端先回放编辑序列，再实现原生文档视图。Windows 仍需 ARM64 实机、安装卸载和签名验收。Linux 在真实桌面环境验收 Wayland、缩放与桌面门户。Web 已在本机 Chrome 验证核心流程，其他浏览器、读屏和大文件内存峰值仍需专门验收。

Mac 首版采用系统 PDFKit，避免先引入大型外部运行库。跨平台 PDF 后端仍需通过字体、透明度、文本坐标、复杂注解、表单、加密文件、授权和可再分发性评估。候选包括 PDFium 和平台原生方案。解析、渲染与写回独立验证，不能从阅读效果推断编辑保真度。
