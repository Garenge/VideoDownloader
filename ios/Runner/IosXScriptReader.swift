import Foundation

enum IosXScriptReader {
  // Observe changing script contents without executing any webpage source.
  static let source = #"""
  const scriptContents = new WeakMap();
  const recentScripts = new Set();
  const readScript = script => {
    const text = script.textContent || '';
    if (!text.includes(wanted) || scriptContents.get(script) === text) return;
    scriptContents.set(script, text);
    if (recentScripts.has(text)) return;
    recentScripts.add(text);
    if (recentScripts.size > 32) recentScripts.delete(recentScripts.values().next().value);
    diagnostic('script_received', {source: 'script', length: text.length});
    if (/^[\s]*[\[{]/.test(text)) {
      read(text, 'script');
      return;
    }
    const literals = text.match(/"(?:\\.|[^"\\])*"/g) || [];
    diagnostic('script_literals', {count: literals.length});
    for (const literal of literals) {
      if (!literal.includes(wanted)) continue;
      const decoded = parseJSON(literal, 'script', 'quoted_literal');
      if (decoded && typeof decoded.value === 'string' &&
          /^[\s]*[\[{]/.test(decoded.value)) read(decoded.value, 'script_literal');
    }
  };
  """#
}
