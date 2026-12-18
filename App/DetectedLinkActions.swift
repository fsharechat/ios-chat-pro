// App/DetectedLinkActions.swift
import UIKit
import IMKit

/// 消息里被点中的链接怎么处理：电话号码 / 长数字弹「呼叫 / 复制」，
/// 日期时间弹「复制」，其余（网址、邮箱）直接交给系统打开。
enum DetectedLinkActions {
    static func handle(_ url: URL, from presenter: UIViewController) {
        if let number = TextLinkDetector.phoneNumber(from: url) {
            let sheet = UIAlertController(title: number, message: nil, preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: "呼叫", style: .default) { _ in
                UIApplication.shared.open(url)
            })
            sheet.addAction(UIAlertAction(title: "复制", style: .default) { _ in
                UIPasteboard.general.string = number
            })
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, from: presenter)
        } else if let text = TextLinkDetector.dateText(from: url) {
            let sheet = UIAlertController(title: text, message: nil, preferredStyle: .actionSheet)
            sheet.addAction(UIAlertAction(title: "复制", style: .default) { _ in
                UIPasteboard.general.string = text
            })
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
            present(sheet, from: presenter)
        } else {
            UIApplication.shared.open(url)
        }
    }

    private static func present(_ sheet: UIAlertController, from presenter: UIViewController) {
        sheet.view.tintColor = Theme.orange
        // iPad 上 actionSheet 必须有锚点
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        presenter.present(sheet, animated: true)
    }
}
