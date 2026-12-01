import constants;
import common;
import materials;

struct VsOutput
{
  var pos:                   float4     : SV_Position;
  var wPos:                  float3     : POS;
  var norm:                  float3     : NORM;
  var tangent:               float4     : TANGENT;
  var tc:                    float2     : TC;
  nointerpolation var matid: MaterialId : MATID;
}

struct DepthVsOutput
{
  var pos: float4 : SV_Position;
}

struct FsOutput
{
  var gbuf:   Gbuf;
  var motion: float3;
}

uniform let instanceMatrices: StructuredBuffer<float4x4>;
uniform let markedInstances: StructuredBuffer<DrawableInstance>;
uniform let constants: ConstantBuffer<Constants>;
uniform let viewParams: ConstantBuffer<ViewParams>;
uniform let viewData: StructuredBuffer<ViewData>;

[shader("vertex")]
func depth_vs(
  posNorm: float4   : POSITION,
  tcAndTang: float4 : TEXCOORD,
  iid: uint         : SV_InstanceID) -> DepthVsOutput
{
  // let inst = markedInstances[iid];
  // let modelMatrix = instanceMatrices[inst.instId];
  // let wPos = mul(float4(posNorm.xyz, 1.f), modelMatrix).xyz;
  // return DepthVsOutput(mul(float4(wPos, 1.f), adjust_viewproj_mat(viewParams, viewData[0])));
  return DepthVsOutput();
}

[shader("vertex")]
func main_vs(
  posNorm: float4   : POSITION,
  tcAndTang: float4 : TEXCOORD,
  iid: uint         : SV_InstanceID) -> VsOutput
{
  var vOut: VsOutput = {};

  // let inst = markedInstances[iid];
  // let modelMatrix = instanceMatrices[inst.instId];
  // let matId = inst.materialId;
  //
  // let wNorm = float4(dequantize3fnorm(asint(posNorm.w)), 0.f);
  // let wTang = dequantize3f1snorm(asint(tcAndTang.z));
  // let nspaceTransform = float3x3(transpose(inverse4x4(modelMatrix)));
  //
  // vOut.wPos      = mul(float4(posNorm.xyz, 1.f), modelMatrix).xyz;
  // vOut.norm      = normalize(mul(wNorm.xyz, nspaceTransform));
  // vOut.tangent   = float4(normalize(mul(wTang.xyz, nspaceTransform)), wTang.w);
  // vOut.tc        = tcAndTang.xy;
  // vOut.matid     = matId;
  // vOut.pos       = mul(float4(vOut.wPos, 1.f), adjust_viewproj_mat(viewParams, viewData[0]));

  return vOut;
}

[shader("fragment")]
func main_fs(
  vOut: VsOutput, 
  materialData: ParameterBlock<MaterialData>) -> FsOutput
{
  var output: FsOutput = {};
  // let tc = unjitter_surface_texcoord(vOut.tc, viewParams);

  // output.gbuf = materialData.get(vOut.matid).getGbuf(tc, vOut.norm, vOut.tangent);

  // let prevNdc = mul(float4(vOut.wPos, 1.f), adjust_prev_viewproj_mat(viewParams, viewData[0]));
  // let prevNdcXy = prevNdc.xy / prevNdc.w;
  // output.motion = calc_motion_vector(
  //   vOut.pos.xy,
  //   constants.mainTargetResolution,
  //   prevNdcXy,
  //   get_subpixel_uv_jitter(viewParams),
  //   viewParams.prevSubpixelUvJitter,
  //   constants.taaEmaCoeff);

  return output;
}
