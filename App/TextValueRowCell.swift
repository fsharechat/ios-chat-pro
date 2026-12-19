// App/TextValueRowCell.swift
import UIKit

final class TextValueRowCell: ThemedPressTableViewCell {
    static let reuseIdentifier = "TextValueRowCell"

    private let titleLabel = UILabel()
    private let valueLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        accessoryType = .disclosureIndicator
        titleLabel.font = .rounded(ofSize: 16)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.font = .rounded(ofSize: 14)
        valueLabel.textColor = Theme.textSecondary
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(titleLabel)
        contentView.addSubview(valueLabel)
        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 15),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            valueLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
            valueLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String, value: String?) {
        titleLabel.text = title
        valueLabel.text = value ?? ""
    }
}
