import Cocoa
import FlutterMacOS
import WebKit

final class XLoginWindowController: NSObject, NSWindowDelegate, WKHTTPCookieStoreObserver,
  WKNavigationDelegate
{
  private static let accountHandleKey = "videodownloader.xAccountHandle"
  private static let displayNameKey = "videodownloader.xDisplayName"
  private let dataStore = WKWebsiteDataStore.default()
  private var window: NSWindow?
  private var webView: WKWebView?
  private let likesController = XLikesController()
  private var loginCompletions: [(Bool) -> Void] = []
  private var isClosingAfterLogin = false
  private var loginSessionID = UUID()
  private var activeMediaResolver: MacXMediaSessionResolver?

  func openLogin(completion: @escaping (Bool) -> Void) {
    loginCompletions.append(completion)
    if let window {
      window.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
      return
    }

    isClosingAfterLogin = false
    loginSessionID = UUID()
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = dataStore
    dataStore.httpCookieStore.add(self)
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = self
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 900, height: 680),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.isReleasedWhenClosed = false
    window.title = "登录 X"
    window.contentView = webView
    window.delegate = self
    self.webView = webView
    self.window = window
    webView.load(URLRequest(url: URL(string: "https://x.com/i/flow/login")!))
    window.center()
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func exportCookies(completion: @escaping (String) -> Void) {
    dataStore.httpCookieStore.getAllCookies { cookies in
      let lines = cookies
        .filter { Self.isXCookie($0) }
        .map(Self.netscapeLine)
      completion(([
        "# Netscape HTTP Cookie File",
        "# Generated temporarily by VideoDownloader",
      ] + lines).joined(separator: "\n") + "\n")
    }
  }

  func fetchLikes(cursor: String?, completion: @escaping (String) -> Void) {
    likesController.fetch(cursor: cursor, completion: completion)
  }

  func cancelLikes() {
    likesController.cancel()
  }

  func isAuthenticated(completion: @escaping (Bool) -> Void) {
    dataStore.httpCookieStore.getAllCookies { cookies in
      completion(cookies.contains { $0.name == "auth_token" && Self.isXCookie($0) })
    }
  }

  func accountStatus(completion: @escaping ([String: Any]) -> Void) {
    dataStore.httpCookieStore.getAllCookies { cookies in
      let authenticated = cookies.contains {
        $0.name == "auth_token" && Self.isXCookie($0)
      }
      completion([
        "authenticated": authenticated,
        "handle": authenticated
          ? (UserDefaults.standard.string(forKey: Self.accountHandleKey) as Any? ?? NSNull())
          : NSNull(),
        "displayName": authenticated
          ? (UserDefaults.standard.string(forKey: Self.displayNameKey) as Any? ?? NSNull())
          : NSNull(),
      ])
    }
  }

  func logout(completion: @escaping () -> Void) {
    likesController.cancel()
    let store = dataStore
    let group = DispatchGroup()
    store.httpCookieStore.getAllCookies { cookies in
      for cookie in cookies where Self.isXCookie(cookie) {
        group.enter()
        store.httpCookieStore.delete(cookie) { group.leave() }
      }
      group.enter()
      store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
        let xRecords = records.filter {
          Self.isXDomain($0.displayName)
        }
        store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: xRecords) {
          group.leave()
        }
      }
      group.notify(queue: .main) {
        UserDefaults.standard.removeObject(forKey: Self.accountHandleKey)
        UserDefaults.standard.removeObject(forKey: Self.displayNameKey)
        completion()
      }
    }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard webView === self.webView else { return }
    captureAccountDetails(from: webView, closeWhenDone: false)
  }

  func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
    let sessionID = loginSessionID
    cookieStore.getAllCookies { [weak self] cookies in
      guard let self, self.loginSessionID == sessionID,
        cookies.contains(where: { $0.name == "auth_token" && Self.isXCookie($0) })
      else { return }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.loginSessionID == sessionID,
          self.window != nil, !self.isClosingAfterLogin else { return }
        self.isClosingAfterLogin = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
          guard let self, self.loginSessionID == sessionID,
            let webView = self.webView else { return }
          self.captureAccountDetails(from: webView, closeWhenDone: true)
        }
      }
    }
  }

  private func captureAccountDetails(from webView: WKWebView, closeWhenDone: Bool) {
    let script = """
      (() => {
        const link = document.querySelector('a[data-testid="AppTabBar_Profile_Link"]');
        if (!link) return null;
        const parts = (link.getAttribute('href') || '').split('/').filter(Boolean);
        const handle = parts.length ? '@' + parts[parts.length - 1] : null;
        const text = (link.innerText || '').split('\\n').map(value => value.trim()).filter(Boolean);
        return { handle, displayName: text.length > 1 ? text[0] : null };
      })()
      """
    webView.evaluateJavaScript(script) { [weak self, weak webView] result, _ in
      guard let self, let webView, webView === self.webView else { return }
      if let account = result as? [String: Any] {
        if let handle = account["handle"] as? String, !handle.isEmpty {
          UserDefaults.standard.set(handle, forKey: Self.accountHandleKey)
        }
        if let displayName = account["displayName"] as? String, !displayName.isEmpty {
          UserDefaults.standard.set(displayName, forKey: Self.displayNameKey)
        }
      }
      if closeWhenDone {
        DispatchQueue.main.async { [weak self, weak webView] in
          guard let self, let webView, webView === self.webView else { return }
          self.window?.close()
        }
      }
    }
  }

  func windowWillClose(_ notification: Notification) {
    guard let closingWindow = notification.object as? NSWindow,
      closingWindow === window else { return }
    let completions = loginCompletions
    loginCompletions.removeAll()
    loginSessionID = UUID()
    dataStore.httpCookieStore.remove(self)
    webView?.navigationDelegate = nil
    webView?.stopLoading()
    window?.delegate = nil
    window = nil
    webView = nil
    isClosingAfterLogin = false
    completeLogin(completions)
  }

  private func completeLogin(_ completions: [(Bool) -> Void]) {
    dataStore.httpCookieStore.getAllCookies { cookies in
      let authenticated = cookies.contains {
        $0.name == "auth_token" && Self.isXCookie($0)
      }
      completions.forEach { $0(authenticated) }
    }
  }

  func resolveVideo(url: URL, statusID: String, completion: @escaping (Any) -> Void) {
    guard activeMediaResolver == nil else {
      completion(
        FlutterError(
          code: "busy",
          message: "正在读取 X 媒体，请等待当前操作完成",
          details: nil
        )
      )
      return
    }
    let resolver = MacXMediaSessionResolver(
      dataStore: dataStore,
      target: url,
      statusID: statusID
    ) { [weak self] value in
      self?.activeMediaResolver = nil
      completion(value)
    }
    activeMediaResolver = resolver
    resolver.start()
  }

  private static func isXCookie(_ cookie: HTTPCookie) -> Bool {
    isXDomain(cookie.domain)
  }

  private static func isXDomain(_ value: String) -> Bool {
    let domain = value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return domain == "x.com" || domain.hasSuffix(".x.com")
      || domain == "twitter.com" || domain.hasSuffix(".twitter.com")
  }

  private static func netscapeLine(_ cookie: HTTPCookie) -> String {
    let domain = cookie.isHTTPOnly ? "#HttpOnly_\(cookie.domain)" : cookie.domain
    let includeSubdomains = cookie.domain.hasPrefix(".") ? "TRUE" : "FALSE"
    let secure = cookie.isSecure ? "TRUE" : "FALSE"
    let expires = cookie.expiresDate.map { String(Int($0.timeIntervalSince1970)) } ?? "0"
    return [domain, includeSubdomains, cookie.path, secure, expires, cookie.name, cookie.value]
      .joined(separator: "\t")
  }
}

/// macOS 端后台 WKWebView 会话解析器：共享已登录 X Cookie，结合 GraphQL 拦截与 DOM 白名单提取媒体直链。
private final class MacXMediaSessionResolver: NSObject, WKNavigationDelegate,
  WKScriptMessageHandler
{
  private let dataStore: WKWebsiteDataStore
  private let target: URL
  private let statusID: String
  private var completion: ((Any) -> Void)?
  private var webView: WKWebView?
  private var timeout: Timer?
  private var receivedTweet = false
  private var hasMediaGate = false
  private var pageLoaded = false

  init(
    dataStore: WKWebsiteDataStore,
    target: URL,
    statusID: String,
    completion: @escaping (Any) -> Void
  ) {
    self.dataStore = dataStore
    self.target = target
    self.statusID = statusID
    self.completion = completion
    super.init()
  }

  func start() {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = dataStore
    config.userContentController.add(self, name: "xMedia")
    config.userContentController.addUserScript(
      WKUserScript(
        source: Self.extractionScript(statusID: statusID),
        injectionTime: .atDocumentStart,
        forMainFrameOnly: true
      )
    )
    let webView = WKWebView(
      frame: NSRect(x: 0, y: 0, width: 1280, height: 900),
      configuration: config
    )
    webView.navigationDelegate = self
    self.webView = webView
    webView.load(URLRequest(url: target, cachePolicy: .useProtocolCachePolicy))

    timeout = Timer.scheduledTimer(withTimeInterval: 25, repeats: false) { [weak self] _ in
      guard let self else { return }
      let message: String
      if self.hasMediaGate {
        message = "检测到该帖子可能存在年龄限制或敏感内容遮挡，未能提取可下载的图片或 MP4。"
      } else if self.receivedTweet {
        message = "已收到帖子数据，但未找到可下载的图片或 MP4；帖子可能限制访问或没有可用媒体。"
      } else if self.pageLoaded {
        message = "帖子网页已加载，但未收到目标媒体数据。"
      } else {
        message = "X 帖子网页加载超时，请检查网络或代理。"
      }
      self.finish(FlutterError(code: "x_media_unavailable", message: message, details: nil))
    }
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    let host = message.frameInfo.securityOrigin.host
    guard Self.isXDomain(host), let body = message.body as? [String: Any] else { return }
    if let phase = body["phase"] as? String {
      if phase == "tweet_received" {
        receivedTweet = true
      } else if phase == "media_gate" {
        hasMediaGate = true
      }
    }
    guard let urls = body["urls"] as? [String] else { return }
    var seen = Set<String>()
    let valid = urls.filter { Self.isMediaURL($0) && seen.insert($0).inserted }
    if !valid.isEmpty {
      finish(valid)
    }
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    pageLoaded = true
  }

  func webView(
    _ webView: WKWebView,
    didFailProvisionalNavigation navigation: WKNavigation!,
    withError error: Error
  ) {
    handleNavigationError(error)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
    handleNavigationError(error)
  }

  private func handleNavigationError(_ error: Error) {
    let failure = error as NSError
    if (failure.domain == NSURLErrorDomain && failure.code == NSURLErrorCancelled)
      || (failure.domain == "WebKitErrorDomain" && failure.code == 102)
    {
      return
    }
    finish(
      FlutterError(
        code: "x_network",
        message: "X 网页加载失败：\(failure.localizedDescription)",
        details: ["domain": failure.domain, "code": failure.code]
      )
    )
  }

  private func finish(_ value: Any) {
    guard let callback = completion else { return }
    completion = nil
    timeout?.invalidate()
    timeout = nil
    if let webView {
      webView.stopLoading()
      webView.navigationDelegate = nil
      webView.configuration.userContentController.removeScriptMessageHandler(forName: "xMedia")
    }
    webView = nil
    DispatchQueue.main.async {
      callback(value)
    }
  }

  private static func isXDomain(_ value: String) -> Bool {
    let domain = value.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return domain == "x.com" || domain.hasSuffix(".x.com")
      || domain == "twitter.com" || domain.hasSuffix(".twitter.com")
  }

  private static func isMediaURL(_ value: String) -> Bool {
    guard let url = URL(string: value), let host = url.host,
      url.scheme == "https", url.user == nil, url.password == nil
    else { return false }
    if host == "pbs.twimg.com" { return url.path.hasPrefix("/media/") }
    return (host == "video.twimg.com" || host.hasSuffix(".video.twimg.com"))
      && url.path.lowercased().hasSuffix(".mp4")
  }

  private static func extractionScript(statusID: String) -> String {
    return """
    (() => {
      const wanted = '\(statusID)';
      const send = value => window.webkit.messageHandlers.xMedia.postMessage(value);
      const phase = value => send({phase: value});
      let sentFromStructured = false;
      let sentGateHint = false;
      let domScanTimer = null;
      const sanitize = raw => String(raw || '').trim()
        .replace(/&amp;/g, '&')
        .replace(/\\\\u002F/g, '/')
        .replace(/\\\\\\//g, '/')
        .replace(/[),.;\\]]+$/g, '');
      const valid = (value, photo = false) => {
        try {
          const u = new URL(sanitize(value));
          return u.protocol === 'https:' && (photo
            ? u.hostname === 'pbs.twimg.com' && u.pathname.startsWith('/media/')
            : (u.hostname === 'video.twimg.com' || u.hostname.endsWith('.video.twimg.com')) &&
              u.pathname.toLowerCase().endsWith('.mp4'));
        } catch (_) { return false; }
      };
      const mediaKey = value => {
        try {
          const u = new URL(value);
          if (u.hostname === 'pbs.twimg.com' && u.pathname.startsWith('/media/')) {
            return (u.hostname + u.pathname.replace(/\\.(jpg|jpeg|png|webp|gif)$/i, '')).toLowerCase();
          }
          return (u.hostname + u.pathname).toLowerCase();
        } catch (_) { return value.toLowerCase(); }
      };
      const mediaFrom = tweet => {
        const result = tweet.result || tweet;
        const legacy = result.legacy || result;
        const media = legacy.extended_entities?.media || legacy.entities?.media ||
          result.mediaDetails || [];
        return media.map(item => {
          if (item.type === 'photo') {
            return valid(item.media_url_https, true) ? item.media_url_https : null;
          }
          const variants = (item.video_info?.variants || [])
            .filter(v => v.content_type === 'video/mp4' && valid(v.url))
            .sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0));
          return variants[0]?.url;
        }).filter(Boolean);
      };
      const inspect = root => {
        const stack = [root];
        const found = new Set();
        const visited = new Set();
        let count = 0;
        while (stack.length && count++ < 50000) {
          const node = stack.pop();
          if (typeof node === 'string' && /^[\\s]*[\\[{]/.test(node)) {
            try { stack.push(JSON.parse(node)); } catch (_) {}
            continue;
          }
          if (!node || typeof node !== 'object') continue;
          if (visited.has(node)) continue;
          visited.add(node);
          if (String(node.rest_id || node.id_str || node.legacy?.id_str || '') === wanted) {
            phase('tweet_received');
            mediaFrom(node).forEach(url => found.add(url));
          }
          Object.values(node).forEach(value => {
            if (value && (typeof value === 'object' || typeof value === 'string')) stack.push(value);
          });
        }
        if (found.size) {
          sentFromStructured = true;
          send({urls: [...found]});
        }
      };
      const read = text => { try { inspect(JSON.parse(text)); } catch (_) {} };
      const readScript = script => {
        const text = script.textContent || '';
        if (!text.includes(wanted)) return;
        read(text);
        const literals = text.match(/"(?:\\\\.|[^"\\\\])*"/g) || [];
        for (const literal of literals) {
          try {
            const value = JSON.parse(literal);
            if (typeof value === 'string' && /^[\\s]*[\\[{]/.test(value)) read(value);
          } catch (_) {}
        }
      };
      const hasGateText = text =>
        /(age-restricted|adult content|sensitive content|potentially sensitive|sign in to confirm|年龄|成人内容|敏感内容|可能包含敏感)/i
          .test(text || '');
      const scanDom = () => {
        if (sentFromStructured || !document.querySelectorAll) return;
        const articles = Array.from(document.querySelectorAll('article[data-testid="tweet"]') || []);
        let target = null;
        for (const item of articles) {
          if (!item || typeof item.querySelector !== 'function') continue;
          const text = item.textContent || '';
          if (/(promoted|推广|广告)/i.test(text)) continue;
          if (item.querySelector('a[href*="/status/' + wanted + '"]')) {
            target = item;
            break;
          }
        }
        const gateScope = (target?.textContent || '') + '\\n' + (document.body?.textContent || '');
        if (!sentGateHint && hasGateText(gateScope)) {
          sentGateHint = true;
          phase('media_gate');
        }
        if (!target) return;
        const candidates = [];
        const pushUrl = raw => {
          const cleaned = sanitize(raw);
          if (cleaned && !cleaned.startsWith('blob:') && !cleaned.startsWith('data:')) {
            candidates.push(cleaned);
          }
        };
        if (typeof target.querySelectorAll === 'function') {
          target.querySelectorAll('[data-testid="tweetPhoto"] img').forEach(img => {
            if (img.src) pushUrl(img.src);
            const rawSrc = img.getAttribute && img.getAttribute('src');
            if (rawSrc) pushUrl(rawSrc);
            const srcset = img.getAttribute && img.getAttribute('srcset');
            if (srcset) {
              srcset.split(',').forEach(part => pushUrl(part.trim().split(/\\s+/)[0]));
            }
          });
          target.querySelectorAll('video, [data-testid="videoPlayer"] video, [data-testid="gifPlayable"] video, source')
            .forEach(node => {
              if (node.src) pushUrl(node.src);
              const rawSrc = node.getAttribute && node.getAttribute('src');
              if (rawSrc) pushUrl(rawSrc);
            });
        }
        const html = sanitize(target.innerHTML || '');
        (html.match(/https:\\/\\/pbs\\.twimg\\.com\\/media\\/[^"'< >]+/g) || []).forEach(pushUrl);
        (html.match(/https:\\/\\/video\\.twimg\\.com\\/[^"'< >]+\\.mp4[^"'< >]*/gi) || []).forEach(pushUrl);

        const deduped = new Map();
        for (const url of candidates) {
          if (valid(url, true) || valid(url, false)) {
            const key = mediaKey(url);
            if (!deduped.has(key)) deduped.set(key, url);
          }
        }
        if (deduped.size) {
          phase('dom_media_found');
          send({urls: [...deduped.values()]});
        }
      };
      const scheduleDomScan = () => {
        if (sentFromStructured || typeof setTimeout !== 'function') return;
        if (domScanTimer !== null) return;
        domScanTimer = setTimeout(() => {
          domScanTimer = null;
          scanDom();
        }, 400);
      };
      const scanPage = () => {
        inspect(window.__INITIAL_STATE__);
        inspect(window.__INITIAL_DATA__);
        if (document.querySelectorAll) document.querySelectorAll('script').forEach(readScript);
        scanDom();
      };
      if (typeof MutationObserver !== 'undefined') {
        new MutationObserver(records => {
          for (const record of records) {
            for (const node of record.addedNodes) {
              if (node.nodeName === 'SCRIPT') readScript(node);
              else if (node.parentNode?.nodeName === 'SCRIPT') readScript(node.parentNode);
            }
          }
          scheduleDomScan();
        }).observe(document, {subtree: true, childList: true});
      }
      const originalFetch = window.fetch;
      window.fetch = function(...args) {
        return originalFetch.apply(this, args).then(response => {
          try {
            const u = new URL(response.url);
            if ((u.hostname === 'x.com' || u.hostname === 'api.x.com') &&
                u.pathname.includes('/graphql/')) response.clone().text().then(read).catch(() => {});
          } catch (_) {}
          return response;
        });
      };
      const originalOpen = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function(...args) {
        this.addEventListener('load', () => {
          try {
            const u = new URL(this.responseURL);
            if ((u.hostname === 'x.com' || u.hostname === 'api.x.com') &&
                u.pathname.includes('/graphql/')) {
              if (this.responseType === 'json') inspect(this.response);
              else if (!this.responseType || this.responseType === 'text') read(this.responseText);
            }
          } catch (_) {}
        });
        return originalOpen.apply(this, args);
      };
      document.addEventListener('DOMContentLoaded', scanPage);
      document.addEventListener('x-web:bootstrap-data', scanPage);
      phase('observer_ready');
    })();
    """
  }
}
