// App/MyProfileViewController.swift
import UIKit
import Combine
import PhotosUI
import IMKit

final class MyProfileViewController: UIViewController {
    private let viewModel: MyProfileViewModel
    private let imageUploading: ImageUploading
    private var cancellables = Set<AnyCancellable>()

    private let avatarImageView = AvatarImageView(loader: AvatarLoader.shared)

    init(viewModel: MyProfileViewModel, imageUploading: ImageUploading) {
        self.viewModel = viewModel
        self.imageUploading = imageUploading
        super.init(nibName: nil, bundle: nil)
        title = "我的资料"
        hidesBottomBarWhenPushed = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        let stack = SettingsLayout.installStack(in: view)
        let profile = SettingsLayout.card()
        let changeAvatar = UILabel()
        changeAvatar.text = "更换头像"
        SettingsLayout.addRow(SettingsLayout.avatarRow("更换头像", avatar: avatarImageView, label: changeAvatar) { [weak self] in
            self?.changeAvatarTapped()
        }, to: profile)
        stack.addArrangedSubview(profile)

        let options = SettingsLayout.card()
        stack.addArrangedSubview(options)
        let nickname = UILabel()
        nickname.font = .roundedPreferred(forTextStyle: .body)
        nickname.adjustsFontForContentSizeCategory = true
        nickname.textColor = Theme.textSecondary
        nickname.textAlignment = .right
        nickname.lineBreakMode = .byTruncatingTail
        nickname.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detail = UIStackView(arrangedSubviews: [nickname, SettingsLayout.chevron()])
        detail.alignment = .center
        detail.spacing = 8
        let nameRow = SettingsLayout.row("昵称", icon: "person", color: Theme.accent, accessory: detail) { [weak self] in
            self?.editDisplayNameTapped()
        }
        SettingsLayout.addRow(nameRow, to: options)
        SettingsLayout.addRow(SettingsLayout.navigationRow("我的二维码", icon: "qrcode", color: Theme.orange) { [weak self] in
            guard let self else { return }
            self.navigationController?.pushViewController(MyQRCodeViewController(uid: self.viewModel.myUid), animated: true)
        }, to: options)

        viewModel.$displayName
            .combineLatest(viewModel.$avatarURL)
            .sink { [weak self, weak nameRow] name, url in
                self?.avatarImageView.setAvatar(urlString: url, displayName: name)
                nickname.text = name
                nameRow?.accessibilityValue = name
            }
            .store(in: &cancellables)
    }

    private func changeAvatarTapped() {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = self
        present(picker, animated: true)
    }

    private func handlePickedAvatar(_ image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.9) else { return }
        imageUploading.uploadImage(data) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case .success(let url):
                    self?.viewModel.updatePortrait(url) { result in
                        if case .failure = result {
                            self?.presentResultAlert(title: "修改失败", message: "请稍后重试")
                        }
                    }
                case .failure:
                    self?.presentResultAlert(title: "上传失败", message: "请稍后重试")
                }
            }
        }
    }

    private func editDisplayNameTapped() {
        let alert = AppDialog(title: "修改昵称", message: nil)
        alert.addTextField(required: true) { [weak self] textField in
            textField.text = self?.viewModel.displayName
            textField.placeholder = "昵称"
        }
        alert.addAction(title: "取消", style: .cancel)
        alert.addAction(title: "保存", style: .default) { [weak self] text in
            let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            self?.viewModel.updateDisplayName(name) { result in
                if case .failure = result {
                    self?.presentResultAlert(title: "修改失败", message: "请稍后重试")
                }
            }
        }
        present(alert, animated: true)
    }

    private func presentResultAlert(title: String, message: String) {
        let alert = AppDialog(title: title, message: message)
        alert.addAction(title: "好", style: .default)
        present(alert, animated: true)
    }
}

extension MyProfileViewController: PHPickerViewControllerDelegate {
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
        provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
            guard let image = object as? UIImage else { return }
            DispatchQueue.main.async { self?.handlePickedAvatar(image) }
        }
    }
}
