import Foundation

enum IosXMediaItemDiagnostics {
  static let source = #"""
  const tracedItems = new WeakSet();
  const traceItemChildren = (item, field, index) => {
    Object.entries(item).slice(0, 12).forEach(([key, value]) => {
      diagnostic('media_item_child', {field, index, name: structuralKey(key), ...describe(value)});
    });
  };
  const traceMediaItem = (item, field, index) => {
    if (item && typeof item === 'object') {
      if (tracedItems.has(item)) return;
      tracedItems.add(item);
    }
    const mediaType = ['photo', 'video', 'animated_gif'].includes(item?.type)
      ? item.type : item?.type == null ? 'missing' : 'unknown';
    diagnostic('media_item', {field, index, mediaType, ...describe(item)});
    if (!item || typeof item !== 'object') return;
    traceItemChildren(item, field, index);
    diagnostic('media_item_field', {field, index, name: 'videoInfo', ...describe(item.videoInfo)});
    diagnostic('media_item_variants', {
      field, index, ...describe(item.video_info?.variants)
    });
  };
  const traceFieldItems = (field, items) => {
    if (!Array.isArray(items)) return;
    items.slice(0, 8).forEach((item, index) => traceMediaItem(item, field, index));
    if (items.length > 8) {
      diagnostic('media_items_truncated', {field, count: items.length, logged: 8});
    }
  };
  """#
}
