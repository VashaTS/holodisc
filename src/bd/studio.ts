/**
 * Shared by the Electron main process: turn a studio request into a field,
 * a preview and an ISO. No Electron imports, so the encoder tests cover it.
 */
import { openSync, closeSync, writeSync } from "node:fs";
import { readHolodiscProject } from "./holodiscProject";
import { projectRasterField } from "./imageField";
import { fullDiscClusters, mediaQuality, type MediaId } from "./media";
import { modelMesh, projectMultiviewField, type ModelId, type MultiviewField } from "./multiview";
import { renderDiscPreview, type DiscPreview } from "./preview";
import { generateIsoClusters, planIso, type IsoPlan } from "./isoWriter";

export interface StudioImage {
  width: number;
  height: number;
  luminance: Uint8Array;
  depth?: Uint8Array;
}

export interface StudioRequest {
  media: MediaId;
  views: number;
  elevation: number;
  clusters: number;
  model?: ModelId;
  image?: StudioImage;
  projectPath?: string;
}

export interface BuiltStudio {
  field: MultiviewField;
  source: string;
  gaps: string[];
  plan: IsoPlan;
}

export function buildStudio(request: StudioRequest): BuiltStudio {
  const views = Math.max(1, Math.min(48, Math.round(request.views) || 1));
  const elevation = Number.isFinite(request.elevation) ? request.elevation : 35;
  const clusters = request.clusters > 0 ? Math.floor(request.clusters) : 64;
  const gaps: string[] = [];
  let source: string = request.model ?? "star";
  let field: MultiviewField;
  if (request.projectPath) {
    const project = readHolodiscProject(request.projectPath);
    gaps.push(...project.gaps);
    source = project.title;
    if (project.raster) {
      field = projectRasterField(project.raster.luminance, project.raster.width, project.raster.height, {
        views: project.views || views,
        media: request.media,
        lightElevationDeg: project.lightElevationDeg || elevation,
      });
    } else if (project.mesh) {
      field = projectMultiviewField(project.mesh, {
        views: project.views || views,
        media: request.media,
        lightElevationDeg: project.lightElevationDeg || elevation,
      });
    } else {
      throw new Error("that .holodisc package has no HDB1 bitmap or HDM1 mesh");
    }
  } else if (request.image) {
    const image = request.image;
    if (image.depth && image.depth.length !== image.luminance.length) throw new Error("depth map must match the image size");
    field = projectRasterField(image.luminance, image.width, image.height, {
      views,
      media: request.media,
      depth: image.depth,
      lightElevationDeg: elevation,
    });
    source = "image";
  } else {
    const mesh = modelMesh(request.model ?? "star");
    field = projectMultiviewField(mesh, { views, media: request.media, lightElevationDeg: elevation });
    source = mesh.name;
  }
  const maxClusters = fullDiscClusters(request.media);
  if (clusters > maxClusters) throw new Error(`${clusters} clusters do not fit on ${mediaQuality(request.media).profile.label}`);
  const plan = planIso({ mode: "hologram", clusters, optical: request.media });
  return { field, source, gaps, plan };
}

export function previewStudio(request: StudioRequest, size = 360): { built: BuiltStudio; preview: DiscPreview } {
  const built = buildStudio(request);
  return { built, preview: renderDiscPreview(built.field, request.media, size, request.elevation) };
}

export function writeStudioIso(request: StudioRequest, outPath: string): { bytes: number; built: BuiltStudio } {
  const built = buildStudio(request);
  const fd = openSync(outPath, "w");
  let bytes = 0;
  try {
    for (const chunk of generateIsoClusters({
      mode: "hologram",
      clusters: built.plan.clusters,
      field: built.field,
      optical: request.media,
    })) {
      writeSync(fd, chunk.bytes);
      bytes += chunk.bytes.length;
    }
  } finally {
    closeSync(fd);
  }
  return { bytes, built };
}
