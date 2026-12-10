/**
 * Small image readers for the CLI and the Windows studio: HoloDisc HDB1
 * bitmaps, binary PGM, and non-interlaced 8-bit PNG (greyscale, RGB, RGBA).
 */
import { inflateSync } from "node:zlib";

export interface Raster {
  width: number;
  height: number;
  /** 0–255 luminance, row-major, top to bottom. */
  luminance: Uint8Array;
}

export function decodeHdb1(data: Uint8Array): Raster {
  if (data.length < 12 || String.fromCharCode(data[0], data[1], data[2], data[3]) !== "HDB1") {
    throw new Error("not an HDB1 bitmap");
  }
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  const width = view.getUint32(4, true);
  const height = view.getUint32(8, true);
  if (width < 1 || height < 1 || width > 16384 || height > 16384) throw new Error("HDB1 size is out of range");
  const pixels = width * height;
  if (data.length !== 12 + pixels * 2) throw new Error("HDB1 length does not match its header");
  return { width, height, luminance: data.slice(12, 12 + pixels) };
}

export function encodeHdb1(raster: Raster): Uint8Array {
  const pixels = raster.width * raster.height;
  const out = new Uint8Array(12 + pixels * 2);
  out.set([0x48, 0x44, 0x42, 0x31]);
  const view = new DataView(out.buffer);
  view.setUint32(4, raster.width, true);
  view.setUint32(8, raster.height, true);
  out.set(raster.luminance.subarray(0, pixels), 12);
  out.fill(255, 12 + pixels);
  return out;
}

function decodePgm(data: Uint8Array): Raster {
  const text = new TextDecoder().decode(data.subarray(0, Math.min(data.length, 256)));
  if (!text.startsWith("P5")) throw new Error("not a binary PGM");
  let i = 2;
  const tokens: string[] = [];
  while (tokens.length < 3 && i < data.length) {
    const c = data[i];
    if (c === 35) {
      while (i < data.length && data[i] !== 10) i++;
    } else if (c === 32 || c === 9 || c === 10 || c === 13) i++;
    else {
      const start = i;
      while (i < data.length && data[i] > 32) i++;
      tokens.push(new TextDecoder().decode(data.subarray(start, i)));
    }
  }
  const width = Number(tokens[0]);
  const height = Number(tokens[1]);
  const max = Number(tokens[2]);
  if (!Number.isInteger(width) || !Number.isInteger(height) || max !== 255) throw new Error("PGM must be 8-bit");
  // PGM allows exactly one whitespace byte after maxval; the raster may itself start with 0x0A.
  if (i < data.length && (data[i] === 32 || data[i] === 9 || data[i] === 10 || data[i] === 13)) i++;
  const luminance = data.slice(i, i + width * height);
  if (luminance.length !== width * height) throw new Error("PGM is truncated");
  return { width, height, luminance };
}

function paeth(a: number, b: number, c: number): number {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  return pb <= pc ? b : c;
}

function decodePng(data: Uint8Array): Raster {
  const sig = [137, 80, 78, 71, 13, 10, 26, 10];
  if (data.length < 8 || sig.some((b, i) => data[i] !== b)) throw new Error("not a PNG");
  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = 0;
  let interlace = 0;
  const idat: Uint8Array[] = [];
  let offset = 8;
  while (offset + 8 <= data.length) {
    const length = new DataView(data.buffer, data.byteOffset + offset, 4).getUint32(0);
    const type = String.fromCharCode(data[offset + 4], data[offset + 5], data[offset + 6], data[offset + 7]);
    const chunk = data.subarray(offset + 8, offset + 8 + length);
    if (type === "IHDR") {
      const view = new DataView(chunk.buffer, chunk.byteOffset, chunk.byteLength);
      width = view.getUint32(0);
      height = view.getUint32(4);
      bitDepth = chunk[8];
      colorType = chunk[9];
      interlace = chunk[12];
    } else if (type === "IDAT") idat.push(chunk);
    else if (type === "IEND") break;
    offset += 12 + length;
  }
  if (bitDepth !== 8 || interlace !== 0 || ![0, 2, 6].includes(colorType)) {
    throw new Error("PNG must be non-interlaced 8-bit greyscale, RGB or RGBA");
  }
  const channels = colorType === 0 ? 1 : colorType === 2 ? 3 : 4;
  const stride = width * channels;
  const raw = inflateSync(Buffer.concat(idat.map((part) => Buffer.from(part))));
  const luminance = new Uint8Array(width * height);
  let previous = new Uint8Array(stride);
  let cursor = 0;
  for (let y = 0; y < height; y++) {
    const filter = raw[cursor++];
    const row = new Uint8Array(stride);
    for (let x = 0; x < stride; x++) {
      const value = raw[cursor++];
      const left = x >= channels ? row[x - channels] : 0;
      const up = previous[x];
      const ul = x >= channels ? previous[x - channels] : 0;
      let sample = value;
      if (filter === 1) sample = (value + left) & 255;
      else if (filter === 2) sample = (value + up) & 255;
      else if (filter === 3) sample = (value + Math.floor((left + up) / 2)) & 255;
      else if (filter === 4) sample = (value + paeth(left, up, ul)) & 255;
      else if (filter !== 0) throw new Error(`unsupported PNG filter ${filter}`);
      row[x] = sample;
    }
    for (let x = 0; x < width; x++) {
      const i = x * channels;
      const luma = channels === 1 ? row[i] : Math.round(0.2126 * row[i] + 0.7152 * row[i + 1] + 0.0722 * row[i + 2]);
      const alpha = channels === 4 ? row[i + 3] / 255 : 1;
      luminance[y * width + x] = Math.round(luma * alpha);
    }
    previous = row;
  }
  return { width, height, luminance };
}

export function decodeRaster(data: Uint8Array): Raster {
  if (data.length >= 4 && String.fromCharCode(data[0], data[1], data[2], data[3]) === "HDB1") return decodeHdb1(data);
  if (data.length >= 8 && data[0] === 137 && data[1] === 80) return decodePng(data);
  if (data.length >= 2 && data[0] === 0x50 && data[1] === 0x35) return decodePgm(data);
  throw new Error("image must be PNG, binary PGM (P5) or HoloDisc HDB1");
}
