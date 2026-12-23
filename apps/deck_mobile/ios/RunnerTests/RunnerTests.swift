import Flutter
import UIKit
import XCTest
import PDFKit
import QuickLook
import SafariServices
import AVFoundation
import WebKit
@testable import Runner

class RunnerTests: XCTestCase {

  @MainActor
  func testMoviePreviewRejectsInvalidDataThenPlaysRealH264() throws {
    let (bridge, host) = try fixture()
    let rejected = expectation(description: "Invalid movie rejected")
    let invalid = try temporaryFile("not-a-movie.mp4", Data("not a movie".utf8))
    bridge.handle(FlutterMethodCall(methodName: "previewFile", arguments: ["path": invalid.path])) { result in
      XCTAssertEqual((result as? FlutterError)?.code, "invalid_video")
      XCTAssertNil(host.presentedViewController)
      rejected.fulfill()
    }
    wait(for: [rejected], timeout: 10)

    let movie = try makeMovie()
    let presented = expectation(description: "Movie presented")
    let movieFile = try temporaryFile("Exercise.MP4", movie)
    bridge.handle(FlutterMethodCall(methodName: "previewFile", arguments: ["path": movieFile.path])) { result in
      XCTAssertNil(result, (result as? FlutterError)?.message ?? "")
      presented.fulfill()
    }
    wait(for: [presented], timeout: 15)
    let preview = try XCTUnwrap(host.presentedViewController as? QLPreviewController)
    let item = bridge.previewController(preview, previewItemAt: 0)
    let url = try XCTUnwrap(item.previewItemURL)
    XCTAssertEqual(try Data(contentsOf: url), movie)
    XCTAssertTrue(QLPreviewController.canPreview(item))

    // Validate decoding and progressing playback from the very file given to
    // Quick Look, not just the extension or existence of a movie controller.
    let asset = AVURLAsset(url: url)
    XCTAssertFalse(asset.tracks(withMediaType: .video).isEmpty)
    let image = try AVAssetImageGenerator(asset: asset).copyCGImage(at: .zero, actualTime: nil)
    XCTAssertEqual(image.width, 160)
    XCTAssertEqual(image.height, 96)
    let player = AVPlayer(url: url)
    player.isMuted = true
    let playing = expectation(description: "Playback time advances")
    var advanced = false
    let token = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { time in
      if !advanced && CMTimeGetSeconds(time) > 0.2 {
        advanced = true
        playing.fulfill()
      }
    }
    player.play()
    wait(for: [playing], timeout: 10)
    XCTAssertNil(player.error)
    player.pause()
    player.removeTimeObserver(token)
    let dismissed = expectation(description: "Movie dismissed")
    host.dismiss(animated: false) { dismissed.fulfill() }
    wait(for: [dismissed], timeout: 5)
    bridge.previewControllerDidDismiss(preview)
    // Dart owns the file and can open it again.
    XCTAssertEqual(bridge.numberOfPreviewItems(in: preview), 0)
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
  }

  @MainActor
  func testPreviewRejectsEmptyMissingAndUnsupportedFiles() throws {
    let (bridge, host) = try fixture()
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
    for (url, code) in [
      (try temporaryFile("empty.mp4", Data()), "preview_failed"),
      (missing, "preview_failed"),
      (try temporaryFile("model.unknownformat", Data([0, 1, 2])), "unsupported_file")
    ] {
      bridge.handle(FlutterMethodCall(methodName: "previewFile", arguments: ["path": url.path])) { result in
        XCTAssertEqual((result as? FlutterError)?.code, code, url.lastPathComponent)
      }
    }
    XCTAssertNil(host.presentedViewController)
  }

  @MainActor
  func testLargeHTMLPageRendersAsUTF8() throws {
    let (bridge, host) = try fixture()
    // No charset tag and more than the former 8 MB limit. The heading is escaped Cyrillic text.
    let heading = "\u{041e}\u{0442}\u{0447}\u{0451}\u{0442}"
    let html = "<!doctype html><!--" + String(repeating: "x", count: 25 * 1024 * 1024) + "--><h1>\(heading)</h1>"
    let file = try temporaryFile("report.html", Data(html.utf8))
    let presented = expectation(description: "Page presented")
    bridge.handle(FlutterMethodCall(methodName: "previewFile", arguments: ["path": file.path])) { result in
      XCTAssertNil(result)
      presented.fulfill()
    }
    wait(for: [presented], timeout: 15)
    let navigation = try XCTUnwrap(host.presentedViewController as? UINavigationController)
    let webView = try XCTUnwrap(navigation.topViewController?.view.subviews.compactMap { $0 as? WKWebView }.first)
    let loaded = expectation(for: NSPredicate { _, _ in !webView.isLoading }, evaluatedWith: nil)
    wait(for: [loaded], timeout: 30)
    let read = expectation(description: "Heading read")
    webView.evaluateJavaScript("document.querySelector('h1').textContent") { value, _ in
      XCTAssertEqual(value as? String, heading)
      read.fulfill()
    }
    wait(for: [read], timeout: 10)
    let dismissed = expectation(description: "Page dismissed")
    host.dismiss(animated: false) { dismissed.fulfill() }
    wait(for: [dismissed], timeout: 5)
  }

  private func temporaryFile(_ name: String, _ data: Data) throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("deck-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent(name)
    try data.write(to: url)
    return url
  }

  @MainActor
  private func makeMovie() throws -> Data {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("deck-test-video-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("exercise.mp4")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: 160, AVVideoHeightKey: 96
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
      kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 96
    ])
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    let completed = expectation(description: "H.264 fixture written")
    var frame = 0
    var finishing = false
    input.requestMediaDataWhenReady(on: DispatchQueue(label: "deck-test-video")) {
      guard !finishing else { return }
      while input.isReadyForMoreMediaData && frame < 12 {
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(kCFAllocatorDefault, 160, 96, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard status == kCVReturnSuccess, let buffer = buffer else {
          XCTFail("Could not allocate a video frame")
          finishing = true
          writer.cancelWriting()
          completed.fulfill()
          return
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        let pixels = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
        let count = CVPixelBufferGetBytesPerRow(buffer) / 4 * 96
        let color: UInt32 = 0xff0030c0 | (UInt32(30 + frame * 15) << 16)
        for offset in 0..<count { pixels[offset] = color }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 6)) else {
          XCTFail(writer.error?.localizedDescription ?? "Could not encode a frame")
          finishing = true
          writer.cancelWriting()
          completed.fulfill()
          return
        }
        frame += 1
      }
      if frame == 12 {
        finishing = true
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 2, timescale: 1))
        writer.finishWriting { completed.fulfill() }
      }
    }
    wait(for: [completed], timeout: 15)
    XCTAssertEqual(writer.status, .completed, writer.error?.localizedDescription ?? "")
    return try Data(contentsOf: url)
  }

  @MainActor
  func testMermaidRendersCyrillicFlowchartAndSequenceDiagramOffline() throws {
    let (bridge, _) = try fixture()
    // Labels are escaped Cyrillic text, to verify non-Latin glyphs render offline.
    let flowchart = """
      flowchart LR
        A[\u{0421}\u{0442}\u{0430}\u{0440}\u{0442}<br>\u{043f}\u{0440}\u{043e}\u{0432}\u{0435}\u{0440}\u{043a}\u{0438}] --> B[\u{041f}\u{0440}\u{043e}\u{0432}\u{0435}\u{0440}\u{044f}\u{0435}\u{043c}<br>\u{0434}\u{0430}\u{043d}\u{043d}\u{044b}\u{0435}]
        B --> C[\u{0420}\u{0435}\u{0437}\u{0443}\u{043b}\u{044c}\u{0442}\u{0430}\u{0442}<br>\u{0434}\u{043b}\u{044f} \u{0432}\u{0430}\u{0441}]
        C --> D[\u{041a}\u{043e}\u{043d}\u{0435}\u{0446}<br>\u{043f}\u{043e}\u{0442}\u{043e}\u{043a}\u{0430}]
        D --> E[\u{0413}\u{043e}\u{0442}\u{043e}\u{0432}\u{043e}]
      """
    // Labels: "Phone", "Sync", "Events".
    let sequence = """
      sequenceDiagram
        participant Phone as \u{0422}\u{0435}\u{043b}\u{0435}\u{0444}\u{043e}\u{043d}
        participant Desk as Desktop
        Phone->>Desk: \u{0421}\u{0438}\u{043d}\u{0445}\u{0440}\u{043e}\u{043d}\u{0438}\u{0437}\u{0430}\u{0446}\u{0438}\u{044f}
        Desk-->>Phone: \u{0421}\u{043e}\u{0431}\u{044b}\u{0442}\u{0438}\u{044f}
      """
    for (index, source) in [flowchart, sequence].enumerated() {
      let rendered = expectation(description: "Diagram rendered \(index)")
      bridge.handle(FlutterMethodCall(methodName: "renderMermaid", arguments: [
        "source": source, "dark": index == 0
      ])) { result in
        guard let png = result as? FlutterStandardTypedData,
              let image = UIImage(data: png.data), let cg = image.cgImage else {
          XCTFail("No diagram image: \((result as? FlutterError)?.message ?? String(describing: result))")
          rendered.fulfill()
          return
        }
        XCTAssertGreaterThan(image.size.width, 400)
        XCTAssertGreaterThan(image.size.height, 100)
        XCTAssertGreaterThan(png.data.count, 3000)
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 4096)
        // Verify actual drawn pixels, not just a valid empty PNG container.
        if let data = cg.dataProvider?.data, let pixels = CFDataGetBytePtr(data) {
          var minChannel: UInt8 = 255
          var maxChannel: UInt8 = 0
          for offset in stride(from: 0, to: CFDataGetLength(data), by: max(4, cg.bitsPerPixel / 8)) {
            minChannel = min(minChannel, pixels[offset])
            maxChannel = max(maxChannel, pixels[offset])
          }
          XCTAssertGreaterThan(Int(maxChannel) - Int(minChannel), 60, "Diagram must not be blank")
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = index == 0 ? "Cyrillic flowchart" : "Sequence diagram"
        attachment.lifetime = .keepAlways
        self.add(attachment)
        rendered.fulfill()
      }
      wait(for: [rendered], timeout: 30)
    }
  }

  @MainActor
  func testMermaidRejectsInvalidSyntaxWithoutBreakingLaterRequests() throws {
    let (bridge, _) = try fixture()
    let rejected = expectation(description: "Broken diagram rejected")
    bridge.handle(FlutterMethodCall(methodName: "renderMermaid", arguments: ["source": "flowchart LR\nA[", "dark": true])) { result in
      XCTAssertEqual((result as? FlutterError)?.code, "diagram_failed")
      rejected.fulfill()
    }
    wait(for: [rejected], timeout: 30)
    let rendered = expectation(description: "Next diagram rendered")
    bridge.handle(FlutterMethodCall(methodName: "renderMermaid", arguments: ["source": "flowchart TD\nA --> B", "dark": false])) { result in
      XCTAssertTrue(result is FlutterStandardTypedData)
      rendered.fulfill()
    }
    wait(for: [rendered], timeout: 30)
  }

  @MainActor
  private func fixture() throws -> (DeckContentBridge, UIViewController) {
    let windows = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }.flatMap { $0.windows }
    let root = try XCTUnwrap(windows.first(where: { $0.isKeyWindow })?.rootViewController as? FlutterViewController)
    return (DeckContentBridge(messenger: root.binaryMessenger, channelName: "deck_mobile/content_test"), root)
  }

  @MainActor
  func testPDFPreviewUsesExactBytes() throws {
    let (bridge, host) = try fixture()
    let bytes = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 200, height: 200)).pdfData { context in
      context.beginPage()
      ("Helmdeck PDF preview" as NSString).draw(at: CGPoint(x: 20, y: 80), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
    }
    let presented = expectation(description: "PDF presented")
    let file = try temporaryFile("Report.pdf", bytes)
    bridge.handle(FlutterMethodCall(methodName: "previewFile", arguments: ["path": file.path])) { result in
      XCTAssertNil(result)
      presented.fulfill()
    }
    wait(for: [presented], timeout: 10)
    let preview = try XCTUnwrap(host.presentedViewController as? QLPreviewController)
    XCTAssertEqual(bridge.numberOfPreviewItems(in: preview), 1)
    let item = bridge.previewController(preview, previewItemAt: 0)
    XCTAssertTrue(QLPreviewController.canPreview(item))
    let url = try XCTUnwrap(item.previewItemURL)
    XCTAssertEqual(try Data(contentsOf: url), bytes)
    XCTAssertEqual(PDFDocument(url: url)?.pageCount, 1)
    let dismissed = expectation(description: "PDF dismissed")
    host.dismiss(animated: false) { dismissed.fulfill() }
    wait(for: [dismissed], timeout: 5)
    bridge.previewControllerDidDismiss(preview)
    // Dart owns the file and can open it again.
    XCTAssertEqual(bridge.numberOfPreviewItems(in: preview), 0)
    XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
  }

  @MainActor
  func testWebLinksPresentTheInAppBrowser() throws {
    let (bridge, host) = try fixture()
    let presented = expectation(description: "Browser presented")
    bridge.handle(FlutterMethodCall(methodName: "openUrl", arguments: ["url": "https://example.invalid/report?q=1#page=2"])) { result in
      XCTAssertNil(result)
      presented.fulfill()
    }
    wait(for: [presented], timeout: 10)
    XCTAssertTrue(host.presentedViewController is SFSafariViewController)
    let dismissed = expectation(description: "Browser dismissed")
    host.dismiss(animated: false) { dismissed.fulfill() }
    wait(for: [dismissed], timeout: 5)
  }

  @MainActor
  func testRejectsExecutableLinks() throws {
    let (bridge, _) = try fixture()
    bridge.handle(FlutterMethodCall(methodName: "openUrl", arguments: ["url": "javascript:alert(1)"])) { result in
      XCTAssertEqual((result as? FlutterError)?.code, "invalid_url")
    }
  }
}
