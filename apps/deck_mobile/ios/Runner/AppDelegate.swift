import Flutter
import UIKit
import QuickLook
import SafariServices
import AVFoundation
import WebKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var contentBridge: DeckContentBridge?
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "DeckContentBridge") {
      contentBridge = DeckContentBridge(messenger: registrar.messenger())
    }
  }
}

// Use iOS's document/browser viewers, including PDF and movie playback.
final class DeckContentBridge: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
  private var channel: FlutterMethodChannel!
  private var previewURL: URL?
  private var previewDirectory: URL?

  init(messenger: FlutterBinaryMessenger, channelName: String = "deck_mobile/content") {
    super.init()
    channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      DispatchQueue.main.async { self.handle(call, result: result) }
    }
  }

  private func presenter() -> UIViewController? {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    var controller = windows.first(where: { $0.isKeyWindow })?.rootViewController
    while let presented = controller?.presentedViewController { controller = presented }
    return controller
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "renderMermaid":
      if #available(iOS 14.0, *) {
        guard let source = args["source"] as? String,
              !source.isEmpty, source.utf8.count <= 100000 else {
          result(FlutterError(code: "invalid_diagram", message: "This diagram is empty or too large.", details: nil))
          return
        }
        MermaidRenderer.render(source: source, dark: args["dark"] as? Bool ?? false, result: result)
      } else {
        result(FlutterError(code: "unavailable", message: "Diagrams require iOS 14 or later.", details: nil))
      }
    case "renderWidget":
      if #available(iOS 14.0, *) {
        guard let html = args["html"] as? String,
              !html.isEmpty, html.utf8.count <= 512 * 1024 else {
          result(FlutterError(code: "invalid_widget", message: "This widget is empty or too large.", details: nil))
          return
        }
        let width = min(max(args["width"] as? Double ?? 380, 200), 1200)
        MermaidRenderer.renderPage(html: html, width: width, dark: args["dark"] as? Bool ?? false, result: result)
      } else {
        result(FlutterError(code: "unavailable", message: "Widgets require iOS 14 or later.", details: nil))
      }
    case "openUrl":
      guard let text = args["url"] as? String, let url = URL(string: text),
            let scheme = url.scheme?.lowercased(),
            ["http", "https", "mailto", "tel"].contains(scheme) else {
        result(FlutterError(code: "invalid_url", message: "This link cannot be opened.", details: nil))
        return
      }
      if scheme == "http" || scheme == "https" {
        guard url.host != nil, let host = presenter() else {
          result(FlutterError(code: "unavailable", message: "The browser is unavailable.", details: nil))
          return
        }
        host.present(SFSafariViewController(url: url), animated: true) { result(nil) }
      } else {
        UIApplication.shared.open(url, options: [:]) { opened in
          result(opened ? nil : FlutterError(code: "unavailable", message: "No app can open this link.", details: nil))
        }
      }
    case "previewHtml":
      guard let html = args["html"] as? String, !html.isEmpty, html.utf8.count <= 20 * 1024 * 1024,
            let host = presenter() else {
        result(FlutterError(code: "invalid_html", message: "Could not open the page preview.", details: nil))
        return
      }
      let name = ((args["name"] as? String ?? "Page") as NSString).lastPathComponent
      let navigation = UINavigationController(rootViewController: HtmlPreviewController(title: name, html: html))
      navigation.modalPresentationStyle = .fullScreen
      host.present(navigation, animated: true) { result(nil) }
    case "previewPdf", "previewVideo":
      let video = call.method == "previewVideo"
      let errorCode = video ? "invalid_video" : "invalid_pdf"
      guard let data = args["bytes"] as? FlutterStandardTypedData,
            !data.data.isEmpty, data.data.count <= 8 * 1024 * 1024,
            let host = presenter(), previewURL == nil else {
        result(FlutterError(code: errorCode, message: "Could not open the file preview.", details: nil))
        return
      }
      let name = ((args["name"] as? String ?? "Document.pdf") as NSString).lastPathComponent
      let fileExtension = (name as NSString).pathExtension.lowercased()
      guard video
          ? ["mp4", "m4v", "mov"].contains(fileExtension)
          : String(data: data.data.prefix(5), encoding: .ascii) == "%PDF-" else {
        result(FlutterError(code: errorCode, message: "This file format cannot be previewed.", details: nil))
        return
      }
      let directory = FileManager.default.temporaryDirectory.appendingPathComponent("deck-preview-" + UUID().uuidString, isDirectory: true)
      let url = directory.appendingPathComponent(video || fileExtension == "pdf" ? name : "Document.pdf")
      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.data.write(to: url, options: .atomic)
        previewDirectory = directory
        previewURL = url
        if video {
          // A movie extension alone does not prove the codec is playable on iOS.
          let asset = AVURLAsset(url: url)
          asset.loadValuesAsynchronously(forKeys: ["playable", "tracks"]) {
            DispatchQueue.main.async {
              guard asset.statusOfValue(forKey: "playable", error: nil) == .loaded,
                    asset.statusOfValue(forKey: "tracks", error: nil) == .loaded,
                    asset.isPlayable, !asset.tracks(withMediaType: .video).isEmpty,
                    QLPreviewController.canPreview(url as NSURL) else {
                self.clearPreview()
                result(FlutterError(code: "invalid_video", message: "iPhone cannot play this video. Use an MP4 with H.264 video and AAC audio.", details: nil))
                return
              }
              self.presentPreview(from: host, result: result)
            }
          }
        } else {
          presentPreview(from: host, result: result)
        }
      } catch {
        try? FileManager.default.removeItem(at: directory)
        clearPreview()
        result(FlutterError(code: "preview_failed", message: "Could not prepare the file preview.", details: nil))
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { previewURL == nil ? 0 : 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    return previewURL! as NSURL
  }

  func previewControllerDidDismiss(_ controller: QLPreviewController) {
    clearPreview()
  }

  private func presentPreview(from host: UIViewController, result: @escaping FlutterResult) {
    let preview = QLPreviewController()
    preview.dataSource = self
    preview.delegate = self
    host.present(preview, animated: true) { result(nil) }
  }

  private func clearPreview() {
    if let directory = previewDirectory { try? FileManager.default.removeItem(at: directory) }
    previewDirectory = nil
    previewURL = nil
  }
}

// Shows an agent-made HTML page with its CSS and JavaScript. A non-persistent data store keeps
// the page away from cookies and storage of the app and of other pages.
final class HtmlPreviewController: UIViewController {
  private let html: String

  init(title: String, html: String) {
    self.html = html
    super.init(nibName: nil, bundle: nil)
    self.title = title
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let webView = WKWebView(frame: view.bounds, configuration: configuration)
    webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    webView.allowsBackForwardNavigationGestures = true
    view.addSubview(webView)
    navigationItem.rightBarButtonItem = UIBarButtonItem(barButtonSystemItem: .done, target: self, action: #selector(close))
    webView.loadHTMLString(html, baseURL: nil)
  }

  @objc private func close() { dismiss(animated: true) }
}
