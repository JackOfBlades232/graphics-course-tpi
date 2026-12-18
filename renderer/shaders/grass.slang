import constants;
import common;
import materials;

interface IVsOutput
{
  [mutating]
  func fill(
    pos: float3,
    prev_pos: float3,
    tc: float2,
    mat_id: MaterialId,
    view_params: ViewParams,
    view_data: ViewData);
}

struct VsOutput : IVsOutput
{
  var pos:                   float4     : SV_Position;
  var wPos:                  float3     : POS;
  var wPrevPos:              float3     : PREVPOS;
  var tc:                    float2     : TC;
  nointerpolation var matid: MaterialId : MATID;

  [mutating]
  func fill(
    pos: float3,
    prev_pos: float3,
    tc: float2,
    mat_id: MaterialId,
    view_params: ViewParams,
    view_data: ViewData)
  {
    this.wPos = pos;
    this.wPrevPos = prev_pos;
    this.tc = tc;
    this.matid = mat_id;
    this.pos = mul(float4(pos, 1.f), adjust_viewproj_mat(view_params, view_data));
  }
}

struct DepthVsOutput : IVsOutput
{
  var pos:                   float4     : SV_Position;
  var tc:                    float2     : TC;
  nointerpolation var matid: MaterialId : MATID;

  [mutating]
  func fill(
    pos: float3,
    prev_pos: float3,
    tc: float2,
    mat_id: MaterialId,
    view_params: ViewParams,
    view_data: ViewData)
  {
    this.tc = tc;
    this.matid = mat_id;
    this.pos = mul(float4(pos, 1.f), adjust_viewproj_mat(view_params, view_data));
  }
}

struct FsOutput
{
  var gbuf:   Gbuf;
  var motion: float3;
}

uniform let constants: ConstantBuffer<Constants>;
uniform let viewParams: ConstantBuffer<ViewParams>;
uniform let viewData: StructuredBuffer<ViewData>;

func rotate60(cs: float2) -> float2
{
  return float2(cs.x * 0.5f - cs.y * 0.866025f, cs.y * 0.5f + cs.x * 0.866025f);
}

func rotate120(cs: float2) -> float2
{
  return float2(-cs.x * 0.5f - cs.y * 0.866025f, -cs.y * 0.5f + cs.x * 0.866025f);
}

func grass_inst_get_id(inst: GrassInstance) -> uint
{
  return inst.idAndSf >> GRASS_SF_BITS;
}
func grass_inst_get_sf(inst: GrassInstance) -> float
{
  return asfloat((inst.idAndSf & GRASS_SF_MASK) << (GRASS_ID_BITS - 1));
}

func grass_vs_impl<T: IVsOutput>(
  vid: uint,
  iid: uint,
  culledInstances: StructuredBuffer<GrassInstance>,
  terrain: ConstantBuffer<TerrainSourceData>) -> T
{
  var output: T = {};

  let inst = culledInstances[iid];

  let vegTypeId = terrain.details[grass_inst_get_id(inst)].vegetationId;
  let rule = terrain.vegetationTypes[vegTypeId];

  let shrinkFactor = grass_inst_get_sf(inst);

  let dirq = uint2(inst.dirQuantized >> 16, inst.dirQuantized & 0xFFFF);
  var dir: float2 = (float2(dirq) / 65535.f) * 2.f - 1.f;

  var quadVId: uint = vid;
  if (vid >= 12)
  {
    dir = rotate120(dir);
    quadVId -= 12;
  }
  else if (vid >= 6)
  {
    dir = rotate60(dir);
    quadVId -= 6;
  }

  // quad winding order does not matter cuz we don't face cull
  let isBottomVertex = quadVId == 0 || quadVId == 1 || quadVId == 4;
  let isFarVertex = quadVId == 1 || quadVId == 4 || quadVId == 5;

  var pos: float3 = inst.pos + float3(dir.x, 0.f, dir.y) * rule.radius * shrinkFactor * (isFarVertex ? 1.f : -1.f);
  if (isBottomVertex)
    pos.y -= GRASS_SANK_PORTION * rule.height * shrinkFactor; 
  else
    pos.y += (1.f - GRASS_SANK_PORTION) * rule.height * shrinkFactor; 

  var prevPos: float3 = pos;
  if (!isBottomVertex)
  {
    pos += inst.windOffset;
    prevPos += inst.prevWindOffset;
  }

  let tc = float2(isFarVertex ? 1.f : 0.f, isBottomVertex ? 1.f : 0.f);

  output.fill(pos, prevPos, tc, rule.matId, viewParams, viewData[0]);
  return output;
}

[shader("vertex")]
func main_vs(
  vid: uint   : SV_VertexID,
  iid: uint   : SV_VulkanInstanceID,
  culledInstances: StructuredBuffer<GrassInstance>,
  terrain: ConstantBuffer<TerrainSourceData>) -> VsOutput
{
  return grass_vs_impl<VsOutput>(vid, iid, culledInstances, terrain);
}

[shader("vertex")]
func depth_vs(
  vid: uint   : SV_VertexID,
  iid: uint   : SV_VulkanInstanceID,
  culledInstances: StructuredBuffer<GrassInstance>,
  terrain: ConstantBuffer<TerrainSourceData>) -> DepthVsOutput
{
  return grass_vs_impl<DepthVsOutput>(vid, iid, culledInstances, terrain);
}

func alpha_clip(tc: float2, mat_id: MaterialId, materials: MaterialData)
{
  let alpha = materials.get(mat_id).getAlbedo(tc).w;
  if (alpha < 0.2f)
    discard;
}

func grass_fs_impl<let PREPASS: bool>(vOut: VsOutput, materials: MaterialData) -> FsOutput
{
  var output: FsOutput = {};
  let tc = unjitter_surface_texcoord(vOut.tc, viewParams);

  if (PREPASS)
    alpha_clip(tc, vOut.matid, materials);

  let norm = float3(0.f, 1.f, 0.f);
  let tang = float4(1.f, 0.f, 0.f, 1.f);

  output.gbuf = materials.get(vOut.matid).getGbuf(tc, norm, tang);

  let normalViewDependency = 0.5f;
  let viewPos = vOut.wPos - viewParams.viewPos;
  output.gbuf.normal =
    normalize(output.gbuf.normal - normalize(viewPos) * normalViewDependency);

  // @TODO: factor out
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

[shader("fragment")]
func main_fs(
  vOut: VsOutput, 
  materialData: ParameterBlock<MaterialData>) -> FsOutput
{
  return grass_fs_impl<true>(vOut, materialData);
}

[shader("fragment")]
func no_prepass_fs(
  vOut: VsOutput, 
  materialData: ParameterBlock<MaterialData>) -> FsOutput
{
  return grass_fs_impl<false>(vOut, materialData);
}

[shader("fragment")]
func depth_fs(
  vOut: DepthVsOutput, 
  materialData: ParameterBlock<MaterialData>)
{
  alpha_clip(unjitter_surface_texcoord(vOut.tc, viewParams), vOut.matid, materialData);
}
