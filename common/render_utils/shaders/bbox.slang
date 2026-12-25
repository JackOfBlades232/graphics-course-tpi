import constants;
import common;
import instancing;

struct VsOutput
{
  var pos: float4 : SV_Position;
}

struct FsOutput
{
  var color: float4;
}

uniform let instanceMatrices: StructuredBuffer<float4x4>;
uniform let allInstances: StructuredBuffer<CullableInstance>;
uniform let bboxes: StructuredBuffer<BBox>;
uniform let constants: ConstantBuffer<Constants>;
uniform let viewParams: ConstantBuffer<ViewParams>;

static const uint2 EDGES[] = {
  uint2(0, 1), uint2(1, 2), uint2(2, 3), uint2(0, 3),
  uint2(4, 5), uint2(5, 6), uint2(6, 7), uint2(4, 7),
  uint2(0, 4), uint2(1, 5), uint2(2, 6), uint2(3, 7)};

[shader("vertex")]
func bbox_vs(
  vid: uint : SV_VertexID,
  iid: uint : SV_VulkanInstanceID) -> VsOutput
{
  var output: VsOutput = {};

  let inst = allInstances[iid];
  let instMat = get_inst_matrix(inst, instanceMatrices, constants);
  let bbox = get_inst_bbox(inst, bboxes);

  let unjitteredProjView = mul(
    viewParams.mProjView,
    translation4x4(-2.f * float3(viewParams.subpixelUvJitterX, viewParams.subpixelUvJitterY, 0.f)));

  let vs: float4[8] = {
    bbox.min,
    float4(bbox.max.x, bbox.min.y, bbox.min.z, 1.f),
    float4(bbox.max.x, bbox.max.y, bbox.min.z, 1.f),
    float4(bbox.min.x, bbox.max.y, bbox.min.z, 1.f),
    float4(bbox.min.x, bbox.min.y, bbox.max.z, 1.f),
    float4(bbox.max.x, bbox.min.y, bbox.max.z, 1.f),
    bbox.max,
    float4(bbox.min.x, bbox.max.y, bbox.max.z, 1.f)};

  let edge = EDGES[vid / 2];
  let finalVid = (vid % 2 == 1) ? edge.y : edge.x;

  output.pos = mul(mul(vs[finalVid], instMat), unjitteredProjView);
  // @TEST
  if (flagset(inst.flags, InstanceFlags.WATER_CHUNK))
    output.pos = float4(-999.f, -999.f, -999.f, 1.f);

  return output;
}

[shader("fragment")]
func bbox_fs() -> FsOutput
{
  return FsOutput(float4(0.f, 1.f, 0.2f, 1.f));
}
