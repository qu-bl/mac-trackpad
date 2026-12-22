// All inputs are physical pixels; convert once when crossing the Web boundary.
// Fold status 1/2/3 = expanded / closed / half-open; 11...23 use two hinges.
export interface Box {
  x: number;
  y: number;
  width: number;
  height: number;
}
export interface Insets {
  top: number;
  right: number;
  bottom: number;
  left: number;
}
export function posture(foldable: boolean, status: number): string {
  if (!foldable) return 'none';
  if (status === 1 || status === 11) return 'flat';
  if (status === 3 || status === 12 || status === 13 || status === 21 ||
    status === 22 || status === 23) return 'half';
  return 'closed';
}

export function split(fold: string, rects: Box[], screenWidth: number,
  screenHeight: number, rotation: number, win: Box, density: number): Box | null {
  if (fold !== 'flat' && fold !== 'half') return null;
  if (!(density > 0 && win.width > 0 && win.height > 0)) return null;
  // Some phones report crease rectangles in natural orientation, others in the
  // current window rotation. Match the long edge to its display first.
  let candidate: Box | null = null;
  let bestError = 0.13;
  let fallbackVertical = win.width > win.height;
  let longest = 0;
  for (const rect of rects) {
    let vertical = rect.height > rect.width;
    let band = vertical ? rect.width : rect.height;
    const length = vertical ? rect.height : rect.width;
    if (!Number.isFinite(length) || !Number.isFinite(band) || length <= 0 || band < 0) continue;
    const direct = vertical ? screenHeight : screenWidth;
    const reverse = vertical ? screenWidth : screenHeight;
    let center = vertical ? rect.x + band / 2 : rect.y + band / 2;
    if ((rotation === 1 || rotation === 3) && Math.abs(length - reverse) < Math.abs(length - direct)) {
      vertical = !vertical;
      if (vertical && rotation === 1) center = screenWidth - center;
      if (!vertical && rotation === 3) center = screenHeight - center;
    }
    center -= vertical ? win.x : win.y;
    const size = vertical ? win.width : win.height;
    if (!Number.isFinite(center) || band >= size / 4 || center <= band / 2 || center >= size - band / 2) continue;
    // Multi-hinge displays may not have any crease near the midpoint. Keep
    // the axis of the longest valid crease in current display coordinates.
    if (length > longest) {
      fallbackVertical = vertical;
      longest = length;
    }
    const error = Math.abs(center / size - 0.5);
    if (error >= bestError) continue;
    bestError = error;
    // Exclude the physical hinge and leave any surplus from an off-centre
    // crease blank so neither panel gains usable space from the other.
    band += Math.abs(center - size / 2) * 2;
    const origin = (size - band) / (2 * density);
    if (vertical) {
      candidate = { x: origin, y: 0, width: band / density, height: win.height / density };
    } else {
      candidate = { x: 0, y: origin, width: win.width / density, height: band / density };
    }
  }
  if (candidate !== null) return candidate;
  // A dual-axis device can have two off-centre hinges. Give only half to the
  // keyboard and half to the pad rather than allocating a third touch surface.
  if (fallbackVertical) return { x: win.width / density / 2, y: 0, width: 0, height: win.height / density };
  return { x: 0, y: win.height / density / 2, width: win.width / density, height: 0 };
}
