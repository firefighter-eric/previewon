import Foundation
import PreviewOnKernel

enum DocumentError: LocalizedError {
    case invalid(String)
    case locked
    case readOnly
    case empty
    case invalidPage
    case imageSize
    case tooLarge, original, verification, unsupported, cannotRender, noText

    var errorDescription: String? {
        switch self {
        case .invalid(let name): "无法读取“\(name)”。请检查格式或文件是否完整。"
        case .locked: "此 PDF 需要密码。当前版本不支持解锁，请使用系统预览打开。"
        case .readOnly: "这份文件含受保护内容或交互表单，本次仅允许查看。请单独打开。"
        case .empty: "请打开至少一份 PDF 或图片。"
        case .invalidPage: "无法找到对应页面。"
        case .imageSize: "请检查宽度、高度和分辨率，图片最多可有 4800 万像素。"
        case .tooLarge: "文件超出此版本的安全处理范围。请分批打开或使用尺寸较小的图片。"
        case .original: "请另选位置或名称。PreviewOn 不会覆盖来源文件。"
        case .verification: "导出的副本未通过重新打开检查，没有写入目标文件。"
        case .unsupported: "请打开 PDF、JPEG、PNG、HEIC、WebP、TIFF、GIF、BMP 或其他受支持的图片。"
        case .cannotRender: "无法生成这一页的图像。"
        case .noText: "本页未识别到文字，请尝试更清晰的页面。"
        }
    }
}

func message(for error: Error) -> String {
    if let e = error as? KernelError {
        return switch e.code {
        case -4: "已到页面或标注上限，请分批处理。"
        case -6: "至少保留一页。"
        case -7: "没有可撤销或重做的操作。"
        case -8: "选区超出页面，请重新选择。"
        case -9: "当前文档仅供查看。"
        case -11: "保存期间文件已更改。请再次导出。"
        default: "无法完成页面操作（\(e.code)）。"
        }
    }
    return error.localizedDescription
}
