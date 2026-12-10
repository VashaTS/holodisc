/**
 * Read a macOS `.holodisc` package far enough to encode its first picture or
 * mesh on Windows. Layer stacks, curved text, relief and Core ML depth are
 * reported as gaps rather than silently dropped.
 */
import { readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { decodeHdb1, type Raster } from "./raster";
import type { Mesh } from "./multiview";

export interface HolodiscLayerSummary {
  name: string;
  kind: string;
  visible: boolean;
  bitmap?: string;
  mesh?: string;
}

export interface HolodiscProject {
  title: string;
  views: number;
  lightElevationDeg: number;
  layers: HolodiscLayerSummary[];
  /** What this port does not reproduce from the package. */
  gaps: string[];
  raster?: Raster;
  mesh?: Mesh;
}

interface LayerJson {
  name?: string;
  kind?: string;
  isVisible?: boolean;
  bitmap?: string;
  mesh?: string;
  text?: unknown;
}

function readMesh(data: Uint8Array, file: string): Mesh {
  if (data.length < 12 || String.fromCharCode(data[0], data[1], data[2], data[3]) !== "HDM1") {
    throw new Error(`${file} is not an HDM1 mesh`);
  }
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  const vertices = view.getUint32(4, true);
  const indices = view.getUint32(8, true);
  const promised = 12 + vertices * 24 + indices * 4;
  if (data.length !== promised) throw new Error(`${file} length does not match its header`);
  if (indices % 3 !== 0) throw new Error(`${file} indices are not triangles`);
  const positions = new Float32Array(vertices * 3);
  const index = new Uint32Array(indices);
  let offset = 12;
  for (let i = 0; i < vertices * 3; i++) {
    positions[i] = view.getFloat32(offset, true);
    offset += 4;
  }
  offset += vertices * 12;
  for (let i = 0; i < indices; i++) {
    index[i] = view.getUint32(offset, true);
    offset += 4;
    if (index[i] >= vertices) throw new Error(`${file} has an index past the last vertex`);
  }
  return { name: file, positions, indices: index };
}

export function readHolodiscProject(directory: string): HolodiscProject {
  const root = statSync(directory).isDirectory() ? directory : directory;
  const jsonPath = join(root, "project.json");
  const parsed = JSON.parse(readFileSync(jsonPath, "utf8").replace(/^\uFEFF/, "")) as {
    schemaVersion?: number;
    title?: string;
    views?: number;
    lightElevationDeg?: number;
    layers?: LayerJson[];
  };
  if (!parsed.title || !Array.isArray(parsed.layers)) throw new Error("project.json is missing title or layers");
  const layers = parsed.layers.map((layer) => ({
    name: layer.name ?? "Layer",
    kind: layer.kind ?? "unknown",
    visible: layer.isVisible !== false,
    bitmap: layer.bitmap,
    mesh: layer.mesh,
  }));
  const gaps = [
    "Core ML depth, Gemini, Meshy and ChatGPT are macOS-only. Supply a depth image if you want parallax.",
    "Curved text, relief displacement, layer stacks and Metal materials are not reproduced. The first visible bitmap or mesh is encoded.",
  ];
  if (layers.some((layer) => layer.kind === "curvedText3D")) gaps.push("This project contains curved text. Windows skips it.");
  if (layers.filter((layer) => layer.visible && (layer.bitmap || layer.mesh)).length > 1) {
    gaps.push("Several visible layers are present. Windows encodes only the first bitmap, or the first mesh if there is no bitmap.");
  }
  const bitmap = layers.find((layer) => layer.visible && layer.bitmap);
  const meshLayer = layers.find((layer) => layer.visible && layer.mesh);
  let raster: Raster | undefined;
  let mesh: Mesh | undefined;
  if (bitmap?.bitmap) raster = decodeHdb1(readFileSync(join(root, bitmap.bitmap)));
  else if (meshLayer?.mesh) mesh = readMesh(readFileSync(join(root, meshLayer.mesh)), meshLayer.mesh);
  else gaps.push("No HDB1 bitmap or HDM1 mesh was found to encode.");
  return {
    title: parsed.title,
    views: parsed.views ?? 16,
    lightElevationDeg: parsed.lightElevationDeg ?? 35,
    layers,
    gaps,
    raster,
    mesh,
  };
}
