import UIKit

final class KeyboardController: UIInputViewController {
    private let list = UIStackView()
    private let nextButton = UIButton(type: .system)
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        list.axis = .vertical
        list.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(list)
        nextButton.setTitle("🌐  切换键盘", for: .normal)
        nextButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        nextButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        view.addSubview(nextButton)
        let height = view.heightAnchor.constraint(equalToConstant: 252)
        height.priority = .defaultHigh
        NSLayoutConstraint.activate([
            height, scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            scroll.bottomAnchor.constraint(equalTo: nextButton.topAnchor),
            list.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            list.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            nextButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            nextButton.heightAnchor.constraint(equalToConstant: 44),
            nextButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        for row in list.arrangedSubviews { row.removeFromSuperview() }
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KeyboardGroup") as? String,
              let dir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group),
              let bytes = try? Data(contentsOf: dir.appendingPathComponent("Pinned.json")),
              let texts = try? JSONDecoder().decode([String].self, from: bytes), !texts.isEmpty else {
            let empty = UILabel()
            empty.text = "在 UClip 设置中开放置顶短文本后即可插入。"
            empty.numberOfLines = 0
            list.addArrangedSubview(empty)
            return
        }
        for text in texts {
            let button = UIButton(type: .system)
            button.setTitle(text, for: .normal)
            button.contentHorizontalAlignment = .leading
            button.titleLabel?.lineBreakMode = .byTruncatingTail
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
            button.addAction(UIAction { [weak self] _ in self?.textDocumentProxy.insertText(text) }, for: .touchUpInside)
            list.addArrangedSubview(button)
        }
    }
}
