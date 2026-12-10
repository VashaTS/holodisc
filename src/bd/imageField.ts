/**
 * Wrap a luminance image onto the disc annulus. Columns run around the disc,
 * rows run from the inner data zone to the rim. An optional depth map shifts
 * each view sideways so the hologram has horizontal parallax without a
 * Core ML model.
 */
import { getMedia, type MediaId } from "./media";
import { sealField, type MultiviewField, type MultiviewOptions } from "./multiview";

export interface RasterFieldOptions extends MultiviewOptions {
  /** Same size as the luminance image, 0 = near, 255 = far. */
  depth?: Uint8Array;
  /** Fraction of the image width used as the peak left/right shift. */
  parallax?: number;
}

function sample(image: Uint8Array, width: number, height: number, x: number, y: number): number {
  const cx = Math.min(width - 1, Math.max(0, Math.round(x)));
  const cy = Math.min(height - 1, Math.max(0, Math.round(y)));
  return image[cy * width + cx] / 255;
}

export function projectRasterField(luminance: Uint8Array, width: number, height: number, options: RasterFieldOptions = { views: 1 }): MultiviewField {
  if (width < 1 || height < 1 || luminance.length < width * height) throw new RangeError("luminance image is empty");
  const views = Math.max(1, Math.round(options.views ?? 1));
  const profile = getMedia(options.media ?? "bd");
  const rMinMm = options.rMinMm ?? profile.innerRadiusMm;
  const rMaxMm = options.rMaxMm ?? profile.outerRadiusMm;
  if (!(rMaxMm > rMinMm)) throw new RangeError("rMax must exceed rMin");
  const radialBins = options.radialBins ?? Math.min(160, height);
  const binsPerView = Math.max(4, Math.round((options.angularBins ?? 360) / views));
  const angularBins = binsPerView * views;
  const brilliance = options.brilliance ?? 1;
  const parallax = options.parallax ?? 0.06;
  const field = new Float32Array(radialBins * angularBins);
  const viewOfBin = new Uint16Array(angularBins);
  let covered = 0;
  for (let v = 0; v < views; v++) {
    const shift = views === 1 ? 0 : (v / (views - 1) - 0.5) * parallax * width;
    for (let col = 0; col < binsPerView; col++) {
      const ai = v * binsPerView + col;
      viewOfBin[ai] = v;
      const angleT = (ai + 0.5) / angularBins;
      for (let row = 0; row < radialBins; row++) {
        const y = ((radialBins - 1 - row + 0.5) / radialBins) * (height - 1);
        const x0 = angleT * (width - 1);
        const depth = options.depth ? sample(options.depth, width, height, x0, y) - 0.5 : 0;
        const x = x0 + shift * depth * 2;
        const brightness = sample(luminance, width, height, x, y) * brilliance;
        field[row * angularBins + ai] = brightness;
        if (brightness > 0.05) covered++;
      }
    }
  }
  return sealField(field, viewOfBin, { ...options, media: (options.media ?? "bd") as MediaId }, {
    views,
    radialBins,
    angularBins,
    binsPerView,
    rMinMm,
    rMaxMm,
    coverage: covered / field.length,
    brilliance,
  });
}
