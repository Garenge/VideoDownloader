import Foundation

enum IosXMediaDiagnostics {
  static let revision = "x-media-20261212-2"
  // Only structure is previewed: never copy response values, cookies or query strings.
  static let source = #"""
  let diagnosticCount = 0;
  const diagnostic = (event, details = {}) => {
    if (diagnosticCount > 160) return;
    if (diagnosticCount++ === 160) {
      send({diagnostic: {event: 'log_limit', limit: 160}});
      return;
    }
    send({diagnostic: JSON.parse(JSON.stringify({event, ...details}))});
  };
  const knownKeys = new Set([
    'data', 'result', 'tweet', 'tweetResult', 'tweet_results', 'rest_id', 'id_str',
    'legacy', 'entities', 'extended_entities', 'media', 'mediaDetails', 'video_info',
    'variants', 'content_type', 'url', 'media_url_https', 'type', '__typename',
    'instructions', 'entries', 'content', 'itemContent', 'value', 'errors',
    'videoInfo', 'media_key', 'bitrate', 'original_info', 'sizes', 'media_entities2'
  ]);
  const structuralKey = key => knownKeys.has(key) || /^_{0,2}[a-z][a-zA-Z0-9_]{0,47}$/.test(key)
    ? key : '<other>';
  const describe = value => ({
    type: value === null ? 'null' : Array.isArray(value) ? 'array' : typeof value,
    count: Array.isArray(value) ? value.length : undefined,
    length: typeof value === 'string' ? value.length : undefined,
    keys: value && typeof value === 'object' && !Array.isArray(value)
      ? [...new Set(Object.keys(value).map(structuralKey))].slice(0, 32)
      : undefined
  });
  const structuralPreview = text => text.slice(0, 240)
    .replace(/[^{}\[\]:,()"]/g, '.').replace(/\.+/g, '…').slice(0, 160);
  const parseJSON = (text, source, stage, depth = 0, reportSuccess = true) => {
    try {
      const value = JSON.parse(text);
      if (reportSuccess) {
        diagnostic('json_decoded', {source, stage, depth, length: text.length, ...describe(value)});
      }
      return {value};
    } catch (_) {
      diagnostic('json_failed', {
        source, stage, depth, length: text.length,
        reason: 'invalid_json', preview: structuralPreview(text)
      });
      return null;
    }
  };
  const mediaAddressIssue = (value, photo = false) => {
    try {
      if (typeof value !== 'string') return 'missing_url';
      const u = new URL(value);
      if (u.protocol !== 'https:') return 'insecure_scheme';
      if (u.username || u.password) return 'credentials_in_url';
      const trusted = photo ? u.hostname === 'pbs.twimg.com'
        : u.hostname === 'video.twimg.com' || u.hostname.endsWith('.video.twimg.com');
      if (!trusted) return 'untrusted_host';
      return (photo ? u.pathname.startsWith('/media/')
        : u.pathname.toLowerCase().endsWith('.mp4')) ? null : 'unsupported_path';
    } catch (_) { return 'invalid_url'; }
  };
  const traceMediaAddress = (value, photo, event, details = {}) => {
    const reason = mediaAddressIssue(value, photo);
    const address = {};
    if (!reason) {
      const u = new URL(value);
      address.host = u.hostname;
      address.path = u.pathname.split(/[?#]/)[0].slice(0, 160);
    }
    diagnostic(event, {...details, reason: reason || 'accepted', ...address});
  };
  const traceMediaFields = fields => {
    for (const [field, value] of fields) {
      diagnostic('media_field', {field, ...describe(value)});
      traceFieldItems(field, value);
    }
  };
  const traceVariant = variant => {
    if (!variant || typeof variant !== 'object') {
      diagnostic('variant_rejected', {reason: 'invalid_variant'});
    } else if (variant.content_type !== 'video/mp4') {
      diagnostic('variant_rejected', {reason: 'not_mp4'});
    } else {
      traceMediaAddress(variant.url, false, 'variant_checked', {
        bitrate: Number.isFinite(variant.bitrate) ? variant.bitrate : 0
      });
    }
  };
  const traceResponse = (url, source, status) => {
    diagnostic('response_received', {
      source, host: url.hostname, path: url.pathname.slice(0, 160),
      status: Number.isFinite(status) ? status : 0
    });
  };
  """#

  static func logBuild() {
    let info = Bundle.main.infoDictionary ?? [:]
    let version = info["CFBundleShortVersionString"] as? String ?? "unknown"
    let build = info["CFBundleVersion"] as? String ?? "unknown"
    print("ios/Runner/IosXMediaDiagnostics.swift#logBuild: nativeRevision=\(revision) appVersion=\(version) build=\(build)")
  }

  static func log(_ details: [String: Any], elapsedMs: Int) {
    guard let event = details["event"] as? String,
          event.range(of: "^[a-z_]{1,40}$", options: .regularExpression) != nil,
          JSONSerialization.isValidJSONObject(details),
          let data = try? JSONSerialization.data(withJSONObject: details, options: [.sortedKeys]),
          let json = String(data: data, encoding: .utf8)
    else {
      print("ios/Runner/IosXMediaDiagnostics.swift#log: diagnostic rejected reason=invalid_event_or_json")
      return
    }
    print("ios/Runner/IosXMediaDiagnostics.swift#log: elapsedMs=\(elapsedMs) \(json.prefix(1600))")
  }
}
