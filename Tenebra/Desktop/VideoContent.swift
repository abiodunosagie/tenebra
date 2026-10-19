import AppKit
import os
import WebKit

// A looping video on one screen, played by WebKit (it plays the WebM loops from Commons, which
// AVFoundation can't open, as well as MP4 and MOV). Muted. While it plays, macOS keeps the Mac
// from idle sleep (an audio assertion WebKit holds even for muted video), but never the display;
// when the display sleeps, the pause releases it. The view stays clear until the video is
// actually playing, then fades in over the poster on the real desktop; a new video fades the
// old one out first.
@MainActor
final class VideoContent: NSObject, MovingContent, WKNavigationDelegate {
  static let fadeIn = 1.4
  static let fadeOut = 0.5
  static let pageFile = "loop.html"

  private let stage: DesktopStage
  private let web: WKWebView
  private(set) var url: URL?
  // The video whose page is loaded; a "playing" message from any other is stale.
  private var loaded: URL?
  private var paused = false

  init(stage: DesktopStage) {
    self.stage = stage
    let configuration = WKWebViewConfiguration()
    configuration.mediaTypesRequiringUserActionForPlayback = []
    // The page tells Tenebra when the video starts playing; a weak hop avoids WebKit keeping
    // this object alive.
    let relay = PlayingRelay()
    configuration.userContentController.add(relay, name: PlayingRelay.name)
    web = WKWebView(frame: stage.container.bounds, configuration: configuration)
    super.init()
    relay.content = self
    web.navigationDelegate = self
    // Clear until the video draws, so the poster underneath shows meanwhile. (A private
    // setting with no public equivalent on macOS; checked first so a change can't crash.)
    if web.responds(to: NSSelectorFromString("setDrawsBackground:")) {
      web.setValue(false, forKey: "drawsBackground")
    }
    web.alphaValue = 0
    web.autoresizingMask = [.width, .height]
    stage.container.addSubview(web)
  }

  func show(_ url: URL?) {
    guard url != self.url else { return }
    self.url = url
    loaded = nil
    // The old video fades to the new poster on the desktop, then the new one loads.
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fadeOut
      web.animator().alphaValue = 0
    } completionHandler: { [weak self] in
      MainActor.assumeIsolated {
        guard let self, self.url == url else { return }
        guard let url else {
          self.web.loadHTMLString("", baseURL: nil)
          return
        }
        self.load(url)
      }
    }
  }

  func setPaused(_ paused: Bool) {
    guard paused != self.paused else { return }
    self.paused = paused
    run(paused ? Command.pause : Command.play)
  }

  // The page fills the window and the video covers it, so a new size needs nothing.
  func redraw() {}

  func dismiss() {
    url = nil
    loaded = nil
    web.configuration.userContentController.removeScriptMessageHandler(forName: PlayingRelay.name)
    let web = web
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fadeOut
      web.animator().alphaValue = 0
    } completionHandler: {
      web.loadHTMLString("", baseURL: nil)
      web.removeFromSuperview()
    }
  }

  private enum Command {
    static let pause = "document.getElementById('v')?.pause()"
    static let play = "document.getElementById('v')?.play()"
  }

  private func run(_ command: String) {
    web.evaluateJavaScript(command) { _, error in
      if let error { Logger.app.error("Video command failed: \(error.localizedDescription, privacy: .public)") }
    }
  }

  private func load(_ video: URL) {
    let folder = video.deletingLastPathComponent()
    let page = folder.appending(path: Self.pageFile)
    do {
      try VideoContentPage.html(for: video.lastPathComponent).write(to: page, atomically: true, encoding: .utf8)
    } catch {
      // The poster stays on the desktop; the next change tries again.
      Logger.app.error("Writing the video page failed: \(error.localizedDescription, privacy: .public)")
      url = nil
      return
    }
    loaded = video
    // WebKit reads only this wallpaper's own folder.
    web.loadFileURL(page, allowingReadAccessTo: folder)
  }

  fileprivate func videoStartedPlaying() {
    guard loaded != nil, loaded == url else { return }
    // Paused before it started (the screen is covered, or the Mac is on battery): hold still
    // on the first frame.
    if paused { run(Command.pause) }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Self.fadeIn
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      web.animator().alphaValue = 1
    }
  }

  // WebKit's player stopped (under memory pressure, say): start the same video again.
  nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    MainActor.assumeIsolated {
      Logger.app.error("The video player stopped; starting it again")
      web.alphaValue = 0
      if let url, loaded == url { load(url) }
    }
  }

  nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    MainActor.assumeIsolated { failed(error) }
  }

  nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    MainActor.assumeIsolated { failed(error) }
  }

  // The poster stays on the desktop; the next change tries again.
  private func failed(_ error: Error) {
    Logger.app.error("The video page didn't load: \(error.localizedDescription, privacy: .public)")
    url = nil
    loaded = nil
  }
}

enum VideoContentPage {
  // The page: the video filling the window, cropped from the centre as macOS draws a picture.
  // `file` is one of Tenebra's own names (OwnVideo.videoFiles, enforced when the library
  // loads), never a remote one; anything else gets an empty page.
  static func html(for file: String) -> String {
    let source = OwnVideo.videoFiles.contains(file) ? file : ""
    return """
    <!doctype html>
    <html><head><meta charset="utf-8"><style>
    html, body { margin: 0; height: 100%; background: transparent; overflow: hidden; }
    video { position: fixed; inset: 0; width: 100%; height: 100%; object-fit: cover; }
    </style></head><body>
    <video id="v" src="\(source)" autoplay loop muted playsinline></video>
    <script>
    document.getElementById("v").addEventListener("playing", function () {
      window.webkit.messageHandlers.\(PlayingRelay.name).postMessage("playing");
    }, { once: true });
    </script>
    </body></html>
    """
  }
}

private final class PlayingRelay: NSObject, WKScriptMessageHandler {
  static let name = "tenebra"
  weak var content: VideoContent?

  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
    MainActor.assumeIsolated { content?.videoStartedPlaying() }
  }
}
