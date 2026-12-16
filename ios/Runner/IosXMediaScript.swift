import Foundation

enum IosXMediaScript {
  // Observe responses produced by X's own webpage, using its existing login session.
  // Only extract media belonging to the requested tweet, never quoted/recommended tweets.
  // Combines GraphQL / hydration JSON interception with Koishi-style DOM whitelist fallback
  // and sensitive/age-gate detection.
  static func source(statusID: String) -> String {
    return """
    (() => {
      const wanted = '\(statusID)';
      const send = value => window.webkit.messageHandlers.xMedia.postMessage(value);
      const phase = (value, details = {}) => send({phase: value, ...details});
      let sentFromStructured = false;
      let sentGateHint = false;
      let domScanTimer = null;
      \(IosXMediaDiagnostics.source)
      \(IosXMediaItemDiagnostics.source)
      diagnostic('script_boot', {revision: '\(IosXMediaDiagnostics.revision)'});
      const sanitize = raw => String(raw || '').trim()
        .replace(/&amp;/g, '&')
        .replace(/\\\\u002F/g, '/')
        .replace(/\\\\\\//g, '/')
        .replace(/[),.;\\]]+$/g, '');
      const valid = (value, photo = false) => mediaAddressIssue(sanitize(value), photo) === null;
      const mediaKey = value => {
        try {
          const u = new URL(value);
          if (u.hostname === 'pbs.twimg.com' && u.pathname.startsWith('/media/')) {
            return (u.hostname + u.pathname.replace(/\\.(jpg|jpeg|png|webp|gif)$/i, '')).toLowerCase();
          }
          return (u.hostname + u.pathname).toLowerCase();
        } catch (_) { return value.toLowerCase(); }
      };
      const mediaItems = tweet => {
        const result = tweet.result || tweet;
        const legacy = result.legacy || result;
        const fields = [
          ['media_entities2', result.media_entities2],
          ['extended_entities.media', legacy.extended_entities?.media],
          ['entities.media', legacy.entities?.media], ['mediaDetails', result.mediaDetails]
        ];
        traceMediaFields(fields);
        return fields.map(([, value]) => value).filter(Array.isArray)
          .flat().filter(item => item && typeof item === 'object');
      };
      const mediaURL = item => {
        if (item.type === 'photo') {
          traceMediaAddress(item.media_url_https, true, 'photo_checked');
          return valid(item.media_url_https, true) ? item.media_url_https : null;
        }
        const variants = item.video_info?.variants;
        diagnostic('video_variants', describe(variants));
        if (!Array.isArray(variants)) return null;
        variants.forEach(traceVariant);
        return variants.filter(v => v && v.content_type === 'video/mp4' && valid(v.url))
          .sort((a, b) => (b.bitrate || 0) - (a.bitrate || 0))[0]?.url;
      };
      const mediaFrom = tweet => {
        const items = mediaItems(tweet);
        const attachments = new Map();
        for (const item of items) {
          const url = mediaURL(item);
          if (!url) continue;
          const key = item.media_key || item.id_str || item.media_url_https || url;
          if (!attachments.has(key)) {
            attachments.set(key, url);
            traceMediaAddress(url, item.type === 'photo', 'attachment_selected');
          } else {
            diagnostic('attachment_skipped', {reason: 'duplicate'});
          }
        }
        const urls = [...new Set(attachments.values())];
        phase('tweet_received', {mediaCount: items.length, downloadableCount: urls.length});
        return urls;
      };
      const inspect = (root, source = 'unknown') => {
        if (root == null) return;
        diagnostic('inspect_started', {source, ...describe(root)});
        const stack = [{value: root, depth: 0}];
        const found = new Set();
        const visited = new Set();
        const inspectedTweets = new Set();
        let count = 0;
        let matched = 0;
        while (stack.length && count++ < 50000) {
          const {value: node, depth} = stack.pop();
          if (typeof node === 'string' && /^[\\s]*[\\[{]/.test(node)) {
            const decoded = parseJSON(node, source, 'nested_string', depth);
            if (decoded) stack.push({value: decoded.value, depth: depth + 1});
            continue;
          }
          if (!node || typeof node !== 'object') continue;
          if (visited.has(node)) continue;
          visited.add(node);
          if (String(node.rest_id || node.id_str || node.legacy?.id_str || '') === wanted) {
            const tweet = node.result || node;
            if (!inspectedTweets.has(tweet)) {
              inspectedTweets.add(tweet);
              matched++;
              diagnostic('target_matched', {source, depth, ...describe(tweet)});
              mediaFrom(tweet).forEach(url => found.add(url));
            }
          }
          Object.values(node).forEach(value => {
            if (value && (typeof value === 'object' || typeof value === 'string')) {
              stack.push({value, depth: depth + 1});
            }
          });
        }
        diagnostic('inspect_completed', {
          source, visited: count, matched, downloadableCount: found.size, truncated: stack.length > 0
        });
        if (found.size) {
          sentFromStructured = true;
          send({phase: 'media_extracted', urls: [...found]});
        }
      };
      const read = (text, source) => {
        const decoded = parseJSON(text, source, 'response_text');
        if (decoded) inspect(decoded.value, source);
      };
      \(IosXScriptReader.source)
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
          phase('dom_media_found', {downloadableCount: deduped.size});
          send({phase: 'dom_media_found', urls: [...deduped.values()]});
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
        inspect(window.__INITIAL_STATE__, 'initial_state');
        inspect(window.__INITIAL_DATA__, 'initial_data');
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
                u.pathname.includes('/graphql/')) {
              traceResponse(u, 'fetch', response.status);
              response.clone().text().then(text => read(text, 'fetch'))
                .catch(() => diagnostic('response_failed', {source: 'fetch', reason: 'body_read_failed'}));
            }
          } catch (_) { diagnostic('response_failed', {source: 'fetch', reason: 'observer_failed'}); }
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
              traceResponse(u, 'xhr', this.status);
              if (this.responseType === 'json') inspect(this.response, 'xhr_json');
              else if (!this.responseType || this.responseType === 'text') read(this.responseText, 'xhr_text');
              else diagnostic('response_failed', {source: 'xhr', reason: 'unsupported_response_type'});
            }
          } catch (_) { diagnostic('response_failed', {source: 'xhr', reason: 'observer_failed'}); }
        });
        return originalOpen.apply(this, args);
      };
      document.addEventListener('DOMContentLoaded', scanPage);
      document.addEventListener('x-web:bootstrap-data', scanPage);
      phase('observer_ready', {revision: '\(IosXMediaDiagnostics.revision)'});
    })();
    """
  }
}
