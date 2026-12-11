import Foundation

enum IosXMediaScript {
  // Observe responses produced by X's own webpage, using its existing login session.
  // Only extract media belonging to the requested tweet, never quoted/recommended tweets.
  static func source(statusID: String) -> String {
    return """
    (() => {
      const wanted = '\(statusID)';
      const send = value => window.webkit.messageHandlers.xMedia.postMessage(value);
      const phase = (value, details = {}) => send({phase: value, ...details});
      \(IosXMediaDiagnostics.source)
      \(IosXMediaItemDiagnostics.source)
      diagnostic('script_boot', {revision: '\(IosXMediaDiagnostics.revision)'});
      const valid = (value, photo = false) => mediaAddressIssue(value, photo) === null;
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
        if (found.size) send({phase: 'media_extracted', urls: [...found]});
      };
      const read = (text, source) => {
        const decoded = parseJSON(text, source, 'response_text');
        if (decoded) inspect(decoded.value, source);
      };
      \(IosXScriptReader.source)
      const scanPage = () => {
        inspect(window.__INITIAL_STATE__, 'initial_state');
        inspect(window.__INITIAL_DATA__, 'initial_data');
        if (document.querySelectorAll) document.querySelectorAll('script').forEach(readScript);
      };
      if (typeof MutationObserver !== 'undefined') {
        new MutationObserver(records => {
          for (const record of records) {
            for (const node of record.addedNodes) {
              if (node.nodeName === 'SCRIPT') readScript(node);
              else if (node.parentNode?.nodeName === 'SCRIPT') readScript(node.parentNode);
            }
          }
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
