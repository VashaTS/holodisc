/**
 * Honest disc preview. Brightness becomes the designed grating; the medium's
 * track pitch adds the radial diffraction veil a real disc throws back.
 * DVD and CD therefore look milkier and less colourful than BD-R.
 */
import { cie1931, wavelengthToHex, xyzToLinearSrgb } from "./optics";
import { mediaQuality, type MediaId } from "./media";
import { sampleField, type MultiviewField } from "./multiview";

export interface DiscPreview {
  width: number;
  height: number;
  rgba: Uint8ClampedArray;
  /** Mean luminance of pixels that the design wanted dark. Higher means more glare. */
  darkLuminance: number;
  /** Mean channel spread of pixels the design wanted bright. Higher means more colour. */
  brightSaturation: number;
}

function hexToRgb(hex: string): [number, number, number] {
  return [parseInt(hex.slice(1, 3), 16), parseInt(hex.slice(3, 5), 16), parseInt(hex.slice(5, 7), 16)];
}

/** Visible radial orders of the groove at `angleDeg`, weighted by 1/m². */
export function radialWash(trackPitchUm: number, angleDeg: number): [number, number, number] {
  const sin = Math.sin((angleDeg * Math.PI) / 180);
  const xyz: [number, number, number] = [0, 0, 0];
  let weight = 0;
  for (let order = 1; order <= 3; order++) {
    const lambda = (trackPitchUm * 1000 * sin) / order;
    if (lambda < 400 || lambda > 700) continue;
    const w = cie1931(lambda)[1] / (order * order);
    const [x, y, z] = cie1931(lambda);
    xyz[0] += x * w;
    xyz[1] += y * w;
    xyz[2] += z * w;
    weight += w;
  }
  if (weight === 0) return [0, 0, 0];
  const rgb = xyzToLinearSrgb(xyz.map((c) => c / Math.max(xyz[1], 1e-9)) as [number, number, number]);
  const max = Math.max(...rgb.map((c) => Math.max(c, 0)), 1e-9);
  return rgb.map((c) => Math.max(0, c) / max) as [number, number, number];
}

function encode(c: number): number {
  const v = Math.min(1, Math.max(0, c));
  return Math.round((v <= 0.0031308 ? 12.92 * v : 1.055 * v ** (1 / 2.4) - 0.055) * 255);
}

export function renderDiscPreview(field: MultiviewField, media: MediaId, size = 256, lightAngleDeg = 40): DiscPreview {
  const quality = mediaQuality(media);
  const rgba = new Uint8ClampedArray(size * size * 4);
  const carrier = hexToRgb(field.cell.carrier.hex === "#000000" ? wavelengthToHex(550) : field.cell.carrier.hex);
  const wash = radialWash(quality.profile.trackPitchUm, lightAngleDeg);
  const glare = quality.glareEscapingFraction;
  const cx = (size - 1) / 2;
  const rim = size * 0.48;
  const hub = size * 0.12;
  let darkSum = 0;
  let darkN = 0;
  let satSum = 0;
  let satN = 0;
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const dx = x - cx;
      const dy = y - cx;
      const pixel = Math.hypot(dx, dy);
      const o = (y * size + x) * 4;
      if (pixel > rim || pixel < hub) continue;
      const radiusMm = field.rMinMm + (pixel - hub) / (rim - hub) * (field.rMaxMm - field.rMinMm);
      const theta = Math.atan2(dy, dx);
      const brightness = sampleField(field, radiusMm, theta);
      const design = carrier.map((channel) => (channel / 255) * brightness) as [number, number, number];
      const mixed = design.map((channel, i) => channel * (1 - glare) + wash[i] * glare * (0.35 + 0.65 * brightness)) as [
        number,
        number,
        number,
      ];
      const rgb = mixed.map(encode) as [number, number, number];
      rgba[o] = rgb[0];
      rgba[o + 1] = rgb[1];
      rgba[o + 2] = rgb[2];
      rgba[o + 3] = 255;
      const luma = 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2];
      if (brightness < 0.08) {
        darkSum += luma;
        darkN++;
      }
      if (brightness > 0.7) {
        satSum += Math.max(...rgb) - Math.min(...rgb);
        satN++;
      }
    }
  }
  return {
    width: size,
    height: size,
    rgba,
    darkLuminance: darkN ? darkSum / darkN : 0,
    brightSaturation: satN ? satSum / satN : 0,
  };
}
