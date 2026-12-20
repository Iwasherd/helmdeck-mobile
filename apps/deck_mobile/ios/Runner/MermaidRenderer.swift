import Flutter
import PDFKit
import UIKit
import WebKit

// Render privately in a non-persistent WebKit view. PDF capture preserves the
// complete SVG (including HTML labels), unlike an offscreen viewport snapshot.
// The same renderer also snapshots chat widgets: a self-contained HTML page whose
// CSP blocks network access.
@available(iOS 14.0, *)
final class MermaidRenderer: NSObject, WKNavigationDelegate {
  private static var active: [UUID: MermaidRenderer] = [:]
  private let id = UUID()
  private let source: String
  private let dark: Bool
  // nil: Mermaid source; a width: a widget page rendered at this width in points.
  private let pageWidth: Double?
  private var result: FlutterResult?
  private var webView: WKWebView?
  private var timeout: DispatchWorkItem?

  private init(source: String, dark: Bool, pageWidth: Double?, result: @escaping FlutterResult) {
    self.source = source
    self.dark = dark
    self.pageWidth = pageWidth
    self.result = result
  }

  static func render(source: String, dark: Bool, result: @escaping FlutterResult) {
    let renderer = MermaidRenderer(source: source, dark: dark, pageWidth: nil, result: result)
    active[renderer.id] = renderer
    renderer.start()
  }

  static func renderPage(html: String, width: Double, dark: Bool, result: @escaping FlutterResult) {
    let renderer = MermaidRenderer(source: html, dark: dark, pageWidth: width, result: result)
    active[renderer.id] = renderer
    renderer.start()
  }

  private func start() {
    if let width = pageWidth {
      let configuration = WKWebViewConfiguration()
      configuration.websiteDataStore = .nonPersistent()
      let view = WKWebView(frame: CGRect(x: 0, y: 0, width: width, height: 200), configuration: configuration)
      view.navigationDelegate = self
      view.isOpaque = false
      webView = view
      let deadline = DispatchWorkItem { [weak self] in self?.fail("Widget rendering timed out.") }
      timeout = deadline
      DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: deadline)
      view.loadHTMLString(source, baseURL: nil)
      return
    }
    let key = FlutterDartProject.lookupKey(forAsset: "assets/mermaid/index.html")
    guard let page = Bundle.main.url(forResource: key, withExtension: nil) else {
      fail("The bundled diagram renderer is missing.")
      return
    }
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
    view.navigationDelegate = self
    webView = view
    let deadline = DispatchWorkItem { [weak self] in self?.fail("Diagram rendering timed out.") }
    timeout = deadline
    DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: deadline)
    view.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if let width = pageWidth {
      // Give the widget's own scripts a moment to draw their first state, then measure it.
      webView.callAsyncJavaScript(
        "await new Promise(r => setTimeout(r, 350)); const e = document.documentElement; return {height: Math.ceil(Math.max(e.scrollHeight, document.body.scrollHeight))};",
        arguments: [:], in: nil, in: .page
      ) { [weak self] response in
        guard let self = self, self.result != nil else { return }
        guard case .success(let value) = response,
              let size = value as? [String: Double], let height = size["height"],
              height.isFinite, height > 0, height <= 20000 else {
          self.fail("This widget is too large to display.")
          return
        }
        self.capture(width: width, height: height)
      }
      return
    }
    webView.callAsyncJavaScript(
      "return await window.drawDiagram(source, dark);",
      arguments: ["source": source, "dark": dark], in: nil, in: .page
    ) { [weak self] response in
      guard let self = self, self.result != nil else { return }
      switch response {
      case .success(let value):
        guard let size = value as? [String: Double],
              let width = size["width"], let height = size["height"],
              width.isFinite, height.isFinite, width > 0, height > 0,
              width <= 20000, height <= 20000 else {
          self.fail("This diagram is too large to display.")
          return
        }
        self.capture(width: width, height: height)
      case .failure:
        self.fail("The diagram has invalid or unsupported Mermaid syntax.")
      }
    }
  }

  private func capture(width: Double, height: Double) {
    guard let view = webView else { return }
    view.frame.size = CGSize(width: width, height: height)
    view.layoutIfNeeded()
    let configuration = WKPDFConfiguration()
    configuration.rect = CGRect(x: 0, y: 0, width: width, height: height)
    view.createPDF(configuration: configuration) { [weak self] response in
      guard let self = self, self.result != nil else { return }
      guard case .success(let data) = response,
            let page = PDFDocument(data: data)?.page(at: 0) else {
        self.fail("Could not capture this diagram.")
        return
      }
      // Crisp zoomable images, without allocating unbounded bitmaps for a graph.
      let scale = min(2, 4096 / max(width, height), sqrt(8_000_000 / (width * height)))
      let size = CGSize(width: ceil(width * scale), height: ceil(height * scale))
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      format.opaque = true
      let png = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
        (self.dark ? UIColor(red: 32/255, green: 37/255, blue: 34/255, alpha: 1) : .white).setFill()
        context.fill(CGRect(origin: .zero, size: size))
        context.cgContext.translateBy(x: 0, y: size.height)
        context.cgContext.scaleBy(x: scale, y: -scale)
        page.draw(with: .mediaBox, to: context.cgContext)
      }
      self.finish(FlutterStandardTypedData(bytes: png))
    }
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    fail("Could not load the diagram renderer.")
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    fail("Could not load the diagram renderer.")
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    fail("The diagram renderer stopped. Reopen this message to retry.")
  }

  private func fail(_ message: String) {
    finish(FlutterError(code: "diagram_failed", message: message, details: nil))
  }

  private func finish(_ value: Any) {
    guard let callback = result else { return }
    result = nil
    timeout?.cancel()
    webView?.stopLoading()
    webView?.navigationDelegate = nil
    webView = nil
    MermaidRenderer.active.removeValue(forKey: id)
    callback(value)
  }
}
