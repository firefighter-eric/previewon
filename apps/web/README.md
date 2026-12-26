# PreviewOn Web

[功能对照](../../docs/product/mac-preview-comparison.md) · [界面基准](../../docs/product/web-design.md) · [架构](../../docs/architecture/README.md)

## 本机使用

已有 `dist/PreviewOn-Web/index.html` 时，仅需 Node 即可从仓库根目录运行 `make web-serve`，访问 [本机预览](http://127.0.0.1:4177/)。默认只监听 IPv4 回环地址。`PORT` 可更改端口。请用 HTTP 加载，直接打开文件会影响模块、Worker 和 WebAssembly。

服务只响应构建目录内的 GET 和 HEAD，请求根路径返回 `index.html`。PDF、图片和表单值均在浏览器内处理。页面没有 CDN、第三方统计、远端字体、外部模型或用户文件上传接口。名称、历史、签名字迹与文件引用不会跨刷新保存。

## 离线构建

先确认本机已有 Rust 2024 工具链和 `wasm32-unknown-unknown` 标准库、Node（本机验证 25.8.2，测试需要原生 TypeScript 擦除支持），以及 [package.json](package.json) 中的模块及传递依赖。构建脚本不会下载、全局安装或调用 npm。查找顺序如下。

1. `apps/web/node_modules` 和仓库根目录的 `node_modules`。
2. 环境变量 `NODE_PATH` 指定的已有模块目录，使用当前系统的路径分隔符。
3. 本机可选的 `.cache/web-modules.json`，内容是已有 node_modules 绝对路径的 JSON 数组。该文件受 Git 忽略，不能依赖它在其他机器存在。

`make web-build` 用 Cargo 的 `--locked --offline` 选项生成 Release Wasm，随后 esbuild 打包。本机复用的模块版本需与清单一致。`make web-check` 还会运行严格类型检查和 Node 测试。TypeScript 与 React 类型包仅在检查时需要。没有通过包管理器重新安装或生成新的 npm 锁文件，跨机器复现还需验证传递依赖。

`dist/PreviewOn-Web` 是静态产物。包含 PDF.js Worker、字库、CMap、解码模块和依赖许可汇总。更换版本时请重新核查完整许可与字体分发条件。当前开发目录不作为发行包。

有现成的 `zip` 命令时，`make web-preview` 会按当前构建清单导出 `dist/PreviewOn-Web.zip`。在另一台电脑上解压后进入 `PreviewOn-Web`，用已有 Node 运行 `node start.mjs`。也可以让自己的静态服务器指向其中的 `www`，需要正确提供 JavaScript 模块与 Wasm 的 MIME 类型。静态预览不包含 QA 入口。

## 测试

```sh
make web-check
make web-qa
```

单独的 `make web-bench` 测量 Release Wasm 的编辑快照与图像操作，包括宿主和 Wasm 之间的数据转换。

`make web-qa` 在 `.build/web-qa` 中构建独立测试入口并监听 4178。用已有 Chrome 会话打开[浏览器测试](http://127.0.0.1:4178/browser.html)。等待最后的通过计数，失败项在原地给出原因。还可手工检查[表单](http://127.0.0.1:4178/demo.html#表单)、[多尺寸长文档](http://127.0.0.1:4178/demo.html#长文档)和[图片](http://127.0.0.1:4178/demo.html#图片)。这些入口只出现在 QA 目录。测试在浏览器中构造 File 并回读输出，无须上传真实文件。

## 交互边界

- 桌面端可从文件名、显示、共享、右键和标记栏进入操作。窄屏使用抽屉、更多菜单和横向标记栏。操作系统或浏览器可能优先截获快捷键。
- 用 PDF.js 打开、搜索和绘制。普通可编辑 PDF 通过 pdf-lib 按需组页，导出后核验页数、可见区域、旋转和注解数量。普通表单使用单独的填写模式，保留原结构并检查变化的字段。文档含附件、签名、特殊权限或复杂表单时限制编辑。
- 打开图片取决于浏览器解码能力，动画和多帧内容只取浏览器解码出的静态帧。导出 PNG、JPEG 和 WebP 的能力由 Canvas 编码器决定。编辑后重新编码可能移除色彩配置与拍摄信息。
- 关闭确认依赖浏览器的页面离开事件。浏览器无法可靠通知下载是否写完，只有用户确认整份 PDF 已保存后才清理该版本的修改提示。图片、选页和编校副本不清理提示。
