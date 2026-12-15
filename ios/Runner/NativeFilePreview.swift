import AVKit
import Flutter
import QuickLook
import UIKit
import WebKit

/// Shows remote files and shares original bytes only on explicit user action.
final class NativeFilePreview: NSObject, QLPreviewControllerDataSource, WKNavigationDelegate {
  private var completion: FlutterResult?
  private var imageURL: URL?
  private var player: AVPlayer?
  private var initialHTMLNavigation = false
  private weak var htmlPage: HTMLPreviewPageController?

  static func register(with registrar: FlutterPluginRegistrar) {
    let bridge = NativeFilePreview()
    let channel = FlutterMethodChannel(
      name: "zcode/file_preview", binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      DispatchQueue.main.async { bridge.handle(call, result: result) }
    }
  }

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "shareSymbol" {
      result(PreviewIcons.sharePNG().map { FlutterStandardTypedData(bytes: $0) })
      return
    }
    guard ["openHtml", "openMedia", "shareFile"].contains(call.method) else {
      result(FlutterMethodNotImplemented)
      return
    }
    guard completion == nil else {
      result(FlutterError(code: "busy", message: "已有文件正在预览", details: nil))
      return
    }
    guard let args = call.arguments as? [String: Any] else {
      result(FlutterError(code: "invalid", message: "预览参数无效", details: nil))
      return
    }
    completion = result
    let file = (args["path"] as? String).flatMap(previewURL)
    if call.method == "shareFile" {
      guard let file, let presenter = presenter() else {
        fail("文件暂不可分享")
        return
      }
      showShare(file, from: presenter, anchor: nil) { [weak self] in self?.finish("closed") }
      return
    }
    if call.method == "openHtml" {
      let html = args["html"] as? String
      guard file != nil || html?.isEmpty == false else {
        fail("没有可预览的网页内容")
        return
      }
      openHTML(html, file: file)
      return
    }

    guard let url = file, let image = args["image"] as? Bool else {
      fail("预览文件不可用")
      return
    }
    if image {
      guard QLPreviewController.canPreview(url as NSURL) else {
        fail("系统不支持预览这种图片")
        return
      }
      imageURL = url
      let preview = QLPreviewController()
      preview.dataSource = self
      show(preview, file: url)
    } else {
      openMedia(url)
    }
  }

  private func previewURL(_ path: String) -> URL? {
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    let directory = url.deletingLastPathComponent()
    let temp = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
    guard directory.deletingLastPathComponent().path == temp.path,
          directory.lastPathComponent.hasPrefix("zcode-preview-"),
          let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
          values.isRegularFile == true,
          FileManager.default.isReadableFile(atPath: url.path) else { return nil }
    return url
  }

  private func openHTML(_ html: String?, file: URL?) {
    // Keep preview documents inert. Opt in only to same-document links.
    let rules = OfflineHTMLPreviewPolicy.contentRules
    guard let store = WKContentRuleListStore.default() else {
      fail("无法启动安全的网页预览")
      return
    }
    store.compileContentRuleList(
      forIdentifier: "zcode-offline-preview-v3", encodedContentRuleList: rules
    ) { [weak self] ruleList, _ in
      DispatchQueue.main.async {
        guard let self else { return }
        guard let ruleList else {
          self.fail("无法启动安全的网页预览")
          return
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.userContentController.add(ruleList)
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        let bytes: Data?
        if let file {
          guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
                !data.isEmpty, data.count <= 32 * 1024 * 1024 else {
            self.fail("无法读取完整网页，或文件超过 32 MB")
            return
          }
          bytes = data
        } else {
          bytes = nil
        }
        self.showHTMLPreview(web, file: file)
        guard self.completion != nil else { return }
        self.initialHTMLNavigation = true
        if let bytes {
          web.load(bytes, mimeType: "text/html", characterEncodingName: "UTF-8",
                   baseURL: URL(string: "about:blank")!)
        } else if let html {
          web.loadHTMLString(html, baseURL: nil)
        }
      }
    }
  }

  private func openMedia(_ url: URL) {
    let asset = AVURLAsset(url: url, options: [
      AVURLAssetReferenceRestrictionsKey:
        NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
    ])
    Task { @MainActor [weak self] in
      guard let self else { return }
      guard (try? await asset.load(.isPlayable)) == true else {
        self.fail("系统不支持此媒体格式，或文件已损坏")
        return
      }
      let controller = AVPlayerViewController()
      let player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
      controller.player = player
      controller.title = "媒体预览"
      self.player = player
      self.show(controller, file: url)
    }
  }

  private func presenter() -> UIViewController? {
    let foreground = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
    guard var top = foreground.flatMap({ $0.windows })
      .first(where: { $0.isKeyWindow })?.rootViewController else { return nil }
    while let presented = top.presentedViewController { top = presented }
    return top.viewIfLoaded?.window != nil && !top.isBeingDismissed ? top : nil
  }

  private func show(_ controller: UIViewController, file: URL?) {
    guard let presenter = presenter() else {
      fail("预览窗口暂不可用")
      return
    }
    let nav = UINavigationController(rootViewController: controller)
    nav.modalPresentationStyle = .fullScreen
    controller.navigationItem.leftBarButtonItem = UIBarButtonItem(
      systemItem: .done, primaryAction: UIAction { [weak self, weak nav] _ in
        self?.close(nav, action: "closed")
      }
    )
    let share = UIBarButtonItem(systemItem: .action)
    share.accessibilityLabel = "分享"
    share.primaryAction = UIAction { [weak self, weak nav, weak share] _ in
      guard let self, let nav, let file, nav.presentedViewController == nil else { return }
      self.showShare(file, from: nav, anchor: share)
    }
    controller.navigationItem.rightBarButtonItem = share
    presenter.present(nav, animated: true)
  }

  private func showHTMLPreview(_ web: WKWebView, file: URL?) {
    guard let presenter = presenter() else {
      fail("预览窗口暂不可用")
      return
    }
    let page = HTMLPreviewPageController(web: web)
    htmlPage = page
    page.modalPresentationStyle = .fullScreen
    page.onBack = { [weak self, weak page] in self?.close(page, action: "back") }
    page.onSource = { [weak self, weak page] in self?.close(page, action: "source") }
    page.onShare = { [weak self, weak page] item in
      guard let self, let page, page.presentedViewController == nil else { return }
      guard let file else {
        let alert = UIAlertController(
          title: "暂时无法分享", message: "桌面端未提供原文件。", preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "好", style: .default))
        page.present(alert, animated: true)
        return
      }
      self.showShare(file, from: page, anchor: item)
    }
    presenter.present(page, animated: true)
  }

  private func showShare(
    _ file: URL, from presenter: UIViewController, anchor: UIBarButtonItem?,
    finished: (() -> Void)? = nil
  ) {
    let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
    if let popover = sheet.popoverPresentationController {
      if let anchor { popover.barButtonItem = anchor }
      else {
        popover.sourceView = presenter.view
        let bounds = presenter.view.bounds
        popover.sourceRect = CGRect(x: bounds.midX, y: bounds.midY, width: 1, height: 1)
        popover.permittedArrowDirections = []
      }
    }
    sheet.completionWithItemsHandler = { _, _, _, _ in finished?() }
    presenter.present(sheet, animated: true)
  }

  private func close(_ controller: UIViewController?, action: String) {
    player?.pause()
    if let controller {
      controller.dismiss(animated: true) { [weak self] in self?.finish(action) }
    } else {
      finish(action)
    }
  }

  private func fail(_ message: String) {
    finish(FlutterError(code: "preview", message: message, details: nil))
  }

  private func finish(_ value: Any?) {
    let result = completion
    completion = nil
    imageURL = nil
    htmlPage = nil
    player = nil
    initialHTMLNavigation = false
    result?(value)
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
    imageURL == nil ? 0 : 1
  }

  func previewController(
    _ controller: QLPreviewController, previewItemAt index: Int
  ) -> QLPreviewItem {
    (imageURL ?? URL(fileURLWithPath: "/dev/null")) as NSURL
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    htmlPage?.matchPageBackground()
  }

  func webView(
    _ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    if initialHTMLNavigation,
       navigationAction.targetFrame?.isMainFrame == true,
       navigationAction.request.url?.absoluteString == "about:blank" {
      initialHTMLNavigation = false
      decisionHandler(.allow)
    } else if OfflineHTMLPreviewPolicy.canFollowAnchor(navigationAction, current: webView.url) {
      decisionHandler(.allow)
    } else {
      decisionHandler(.cancel)
    }
  }
}

/// Same-document jumps do not turn a local preview into a browser. Keep page
/// JavaScript, embedded navigation, other documents and network I/O disabled.
enum OfflineHTMLPreviewPolicy {
  static let contentRules = """
    [
      {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
      {"trigger":{"url-filter":"^about:blank$"},"action":{"type":"ignore-previous-rules"}},
      {"trigger":{"url-filter":"^about:blank#"},"action":{"type":"ignore-previous-rules"}},
      {"trigger":{"url-filter":"^data:"},"action":{"type":"ignore-previous-rules"}}
    ]
    """

  static func canFollowAnchor(_ action: WKNavigationAction, current: URL?) -> Bool {
    guard action.navigationType == .linkActivated,
          action.sourceFrame.isMainFrame,
          action.targetFrame?.isMainFrame == true,
          let current,
          current.absoluteString == "about:blank" || current.absoluteString.hasPrefix("about:blank#"),
          let destination = action.request.url else { return false }
    return destination.absoluteString.hasPrefix("about:blank#")
  }
}


/// System pixels for the Flutter fallback file bar, without requiring the
/// optional CupertinoIcons font to be bundled or loaded.
enum PreviewIcons {
  static func sharePNG() -> Data? {
    let configuration = UIImage.SymbolConfiguration(pointSize: 19, weight: .regular)
    guard let image = UIImage(systemName: "square.and.arrow.up", withConfiguration: configuration)?
      .withTintColor(.black, renderingMode: .alwaysOriginal) else { return nil }
    let side: CGFloat = 23
    let format = UIGraphicsImageRendererFormat()
    format.scale = 3
    format.opaque = false
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
    return renderer.pngData { _ in
      image.draw(at: CGPoint(x: (side-image.size.width)/2, y: (side-image.size.height)/2))
    }
  }
}

/// Leave the space between the system button groups interactive as webpage.
final class PreviewFloatingToolbar: UIToolbar {
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    guard let hit = super.hitTest(point, with: event) else { return nil }
    var candidate: UIView? = hit
    while let view = candidate, view !== self {
      if view is UIControl || view.accessibilityTraits.contains(.button) { return hit }
      candidate = view.superview
    }
    return nil
  }
}

final class HTMLPreviewPageController: UIViewController, UIGestureRecognizerDelegate {
  let web: WKWebView
  let toolbar = PreviewFloatingToolbar()
  var onBack: (() -> Void)?
  var onSource: (() -> Void)?
  var onShare: ((UIBarButtonItem) -> Void)?

  private let preferenceKey = "zcode.preview.toolbarDock"
  private var topDock: NSLayoutConstraint!
  private var bottomDock: NSLayoutConstraint!
  private var isTopDocked = false
  private var dragOrigin: CGFloat?
  private var pageStatusStyle: UIStatusBarStyle = .default

  override var preferredStatusBarStyle: UIStatusBarStyle { pageStatusStyle }

  init(web: WKWebView) {
    self.web = web
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) { return nil }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    toolbar.translatesAutoresizingMaskIntoConstraints = false
    web.translatesAutoresizingMaskIntoConstraints = false
    web.scrollView.contentInsetAdjustmentBehavior = .never
    view.addSubview(web)
    view.addSubview(toolbar)

    let safe = view.safeAreaLayoutGuide
    topDock = toolbar.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4)
    bottomDock = toolbar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -4)
    NSLayoutConstraint.activate([
      toolbar.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
      toolbar.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
      toolbar.heightAnchor.constraint(equalToConstant: 44),
      web.topAnchor.constraint(equalTo: safe.topAnchor),
      web.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
      web.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
      // Render behind the toolbar all the way to the bottom of the window.
      web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
    ])
    updateDock(UserDefaults.standard.string(forKey: preferenceKey) == "top", save: false, animated: false)

    let back = UIBarButtonItem(
      image: UIImage(systemName: "chevron.backward"),
      primaryAction: UIAction { [weak self] _ in self?.onBack?() }
    )
    back.accessibilityLabel = "返回"
    back.accessibilityIdentifier = "html-preview.back"
    let source = UIBarButtonItem(
      image: UIImage(systemName: "chevron.left.forwardslash.chevron.right"),
      primaryAction: UIAction { [weak self] _ in self?.onSource?() }
    )
    source.accessibilityLabel = "查看源码"
    source.accessibilityIdentifier = "html-preview.source"

    let share = UIBarButtonItem(systemItem: .action)
    share.accessibilityLabel = "分享"
    share.accessibilityIdentifier = "html-preview.share"
    share.primaryAction = UIAction { [weak self, weak share] _ in
      if let share { self?.onShare?(share) }
    }
    share.accessibilityCustomActions = [
      UIAccessibilityCustomAction(name: "切换工具栏位置") { [weak self] _ in
        guard let self else { return false }
        self.updateDock(!self.isTopDocked, save: true, animated: true)
        return true
      }
    ]
    toolbar.setItems([back, .flexibleSpace(), source, share], animated: false)

    let move = UILongPressGestureRecognizer(target: self, action: #selector(moveToolbar(_:)))
    move.minimumPressDuration = 0.4
    toolbar.addGestureRecognizer(move)

    let edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeBack(_:)))
    edge.edges = view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
    edge.cancelsTouchesInView = false
    edge.delegate = self
    view.addGestureRecognizer(edge)
  }

  override func viewSafeAreaInsetsDidChange() {
    super.viewSafeAreaInsetsDidChange()
    if isViewLoaded { updateScrollInsets() }
  }

  override func accessibilityPerformEscape() -> Bool {
    onBack?()
    return true
  }

  func matchPageBackground() {
    applyPageBackground(web.themeColor ?? web.underPageBackgroundColor)
    // WebKit's inferred under-page color can initially be white for a dark
    // file. Read only the computed backdrop in an isolated native world,
    // without enabling the document's own JavaScript.
    let inspect = """
      (() => {
        for (const element of [document.body, document.documentElement]) {
          if (!element) continue;
          const css = getComputedStyle(element).backgroundColor;
          if (!/^rgba?\\(/.test(css)) continue;
          const values = css.match(/(?:[0-9]*\\.)?[0-9]+/g)?.map(Number) || [];
          if (values.length === 3 || (values.length === 4 && values[3] >= 0.95))
            return values.slice(0, 3);
        }
        return null;
      })()
      """
    web.evaluateJavaScript(inspect, in: nil, in: .defaultClient) { [weak self] result in
      guard let self, case let .success(value) = result,
            let channels = value as? [NSNumber], channels.count == 3,
            channels.allSatisfy({ $0.doubleValue >= 0 && $0.doubleValue <= 255 }) else { return }
      self.applyPageBackground(UIColor(red: channels[0].doubleValue / 255,
                                       green: channels[1].doubleValue / 255,
                                       blue: channels[2].doubleValue / 255, alpha: 1))
    }
  }

  private func applyPageBackground(_ color: UIColor) {
    let candidate = color.resolvedColor(with: traitCollection)
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
    if candidate.getRed(&r, green: &g, blue: &b, alpha: &alpha), alpha >= 0.95 {
      view.backgroundColor = candidate
      web.underPageBackgroundColor = candidate
      pageStatusStyle = (0.2126*r + 0.7152*g + 0.0722*b) < 0.48 ? .lightContent : .darkContent
    } else {
      view.backgroundColor = .systemBackground
      pageStatusStyle = .default
    }
    setNeedsStatusBarAppearanceUpdate()
  }

  @objc private func edgeBack(_ gesture: UIScreenEdgePanGestureRecognizer) {
    guard gesture.state == .ended else { return }
    let sign: CGFloat = gesture.edges == .right ? -1 : 1
    let delta = gesture.translation(in: view)
    let velocity = gesture.velocity(in: view)
    if delta.x * sign > 24 && abs(delta.x) > abs(delta.y) * 1.25 &&
       (delta.x * sign > min(100, view.bounds.width * 0.25) || velocity.x * sign > 500) {
      onBack?()
    }
  }

  func gestureRecognizer(_ gesture: UIGestureRecognizer,
                            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
    gesture is UIScreenEdgePanGestureRecognizer
  }

  @objc private func moveToolbar(_ gesture: UILongPressGestureRecognizer) {
    let y = gesture.location(in: view).y
    switch gesture.state {
    case .began:
      dragOrigin = y
      if !UIAccessibility.isReduceMotionEnabled {
        UISelectionFeedbackGenerator().selectionChanged()
      }
    case .changed:
      guard let dragOrigin else { return }
      let safe = view.safeAreaLayoutGuide.layoutFrame
      let center = isTopDocked ? safe.minY + 26 : safe.maxY - 26
      let lower = safe.minY + 26 - center
      let upper = safe.maxY - 26 - center
      toolbar.transform = CGAffineTransform(translationX: 0, y: min(max(y-dragOrigin, lower), upper))
    case .ended:
      let travel = dragOrigin.map { abs(y-$0) } ?? 0
      dragOrigin = nil
      updateDock(travel > 24 ? y < view.safeAreaLayoutGuide.layoutFrame.midY : isTopDocked,
                 save: true, animated: true)
    case .cancelled, .failed:
      dragOrigin = nil
      updateDock(isTopDocked, save: false, animated: true)
    default: break
    }
  }

  func updateDock(_ top: Bool, save: Bool, animated: Bool) {
    view.layoutIfNeeded()
    isTopDocked = top
    NSLayoutConstraint.deactivate([topDock, bottomDock])
    (top ? topDock! : bottomDock!).isActive = true
    if save { UserDefaults.standard.set(top ? "top" : "bottom", forKey: preferenceKey) }
    let animations = {
      self.toolbar.transform = .identity
      self.updateScrollInsets()
      self.view.layoutIfNeeded()
    }
    if animated && !UIAccessibility.isReduceMotionEnabled {
      UIView.animate(withDuration: 0.2, animations: animations)
    } else { animations() }
  }

  private func updateScrollInsets() {
    let scroll = web.scrollView
    let oldTop = scroll.contentInset.top
    let atTop = scroll.contentOffset.y <= -oldTop + 1
    let top: CGFloat = isTopDocked ? 48 : 0
    let bottom = view.safeAreaInsets.bottom + (isTopDocked ? 0 : 48)
    let insets = UIEdgeInsets(top: top, left: 0, bottom: bottom, right: 0)
    guard scroll.contentInset != insets else { return }
    scroll.contentInset = insets
    scroll.verticalScrollIndicatorInsets = insets
    if atTop && oldTop != top { scroll.contentOffset.y = -top }
  }
}
