import constants;
import common;
import tesshquad;
import clipmap;

struct TeOutput
{
  var pos:  float4 : SV_Position;
  var wPos: float3 : POS;
  var tc:   float2 : TC;
}

struct DepthTeOutput
{
  var pos:  float4 : SV_Position;
}

struct FsOutput
{
  var gbuf:   Gbuf;
  var motion: float3;
}

uniform let clipmap: Clipmap;

uniform let constants: ConstantBuffer<Constants>;
uniform let viewParams: ConstantBuffer<ViewParams>;
uniform let viewData: StructuredBuffer<ViewData>;

[shader("domain")]
[domain("quad")]
func terrain_domain(
  pc: PatchConstants,
  uv: float2 : SV_DomainLocation,
  patch: OutputPatch<VsOutput, 4>) -> TeOutput
{
  var teOut: TeOutput = {};

  let baseXZ = patch[0].pos.xz;
  let extentXZ = patch[2].pos.xz - baseXZ;

  let pointXZ = baseXZ + uv.xy * extentXZ;

  let wOffsetFromClipmapCenter = pointXZ - constants.toroidalUpdatePlayerWorldPos;

  teOut.wPos = float3(pointXZ.x, sample_geom_clipmap_exact(wOffsetFromClipmapCenter), pointXZ.y);
  teOut.tc = wOffsetFromClipmapCenter; // Special for clipmap sampling
  teOut.pos = mul(adjust_viewproj_mat(viewParams, viewData), float4(teOut.wPos, 1.f));

  return teOut;
}

[shader("domain")]
[domain("quad")]
func terrain_domain_depth(
  pc: PatchConstants,
  uv: float2 : SV_DomainLocation,
  patch: OutputPatch<VsOutput, 4>) -> DepthTeOutput
{
  // @TODO: should not be duplicated
  let baseXZ = patch[0].pos.xz;
  let extentXZ = patch[2].pos.xz - baseXZ;
  let pointXZ = baseXZ + uv.xy * extentXZ;
  let wOffsetFromClipmapCenter = pointXZ - constants.toroidalUpdatePlayerWorldPos;
  let wPos = float3(pointXZ.x, clipmap.sampleGeom(wOffsetFromClipmapCenter), pointXZ.y);
  return DepthTeOutput(mul(adjust_viewproj_mat(viewParams, viewData[0]), float4(wPos, 1.f)));
}

[shader("fragment")
func terrain_fs(teOut: TeOutput) -> FsOutput
{
  var output: FsOutput = {};
  let tc = unjitter_surface_texcoord(vOut.tc, viewParams);
  let tcDdx = ddx(tc);
  let tcDdy = ddy(tc);
  
  output.gbuf = clipmap.sampleGbuf(tc, tcDdx, tcDdy);

  // @TODO: pull out
  let prevNdc = mul(float4(vOut.wPos, 1.f), adjust_prev_viewproj_mat(viewParams, viewData[0]));
  let prevNdcXy = prevNdc.xy / prevNdc.w;
  output.motion = calc_motion_vector(
    vOut.pos.xy,
    constants.mainTargetResolution,
    prevNdcXy,
    get_subpixel_uv_jitter(viewParams),
    viewParams.prevSubpixelUvJitter,
    constants.taaEmaCoeff);

  return output;
}

