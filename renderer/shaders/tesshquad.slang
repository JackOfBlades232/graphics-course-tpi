import constants;
import common;

struct VsOutput
{
  var pos:                     float4 : SV_Position;
  nointerpolation var chunkId: uint   : CHUNKID;
}

uniform let bboxes: StructuredBuffer<BBox>;
uniform let markedInstances: StructuredBuffer<DrawableInstance>;
uniform let constants: ConstantBuffer<Constants>;

// @TODO: make this generic somehow -- these are all just constants
[[vk::push_constant]]
uniform let pushData: ConstantBuffer<TesshquadPushData>;

[shader("vertex")]
func tesshquad_vs(
  vid: uint   : SV_VertexID,
  iid: uint   : SV_VulkanInstanceID,
  ibase: uint : SV_StartInstanceLocation) -> VsOutput
{
  var vOut: VsOutput = {};

  let inst = markedInstances[iid];
  let bbox = bboxes[inst.instId];

  let vs: float3[4] = {
    float3(bbox.min.x, 0.f, bbox.min.z),
    float3(bbox.min.x, 0.f, bbox.max.z),
    float3(bbox.max.x, 0.f, bbox.max.z),
    float3(bbox.max.x, 0.f, bbox.min.z)};

  let offset = float3(constants.toroidalUpdatePlayerWorldPos.x, 0.f, constants.toroidalUpdatePlayerWorldPos.y);
  let wPos = vs[vid] + offset;

  vOut.pos = float4(wPos, 1.f);
  vOut.chunkId = inst.instId - ibase;
  return vOut;
}

func chunk_is_on_top_edge(chunk_id: uint, params: TesshquadPushData) -> bool
{
  if (chunk_id < params.firstLevelChunks)
  {
    return chunk_id < params.chunksLevelDim;
  }
  else
  {
    let relId = (chunk_id - params.firstLevelChunks) % params.otherLevelsChunks;
    return relId < params.chunksLevelDim;
  }
}

func chunk_is_on_bottom_edge(chunk_id: uint, params: TesshquadPushData) -> bool
{
  if (chunk_id < params.firstLevelChunks)
  {
    return chunk_id >= params.firstLevelChunks - params.chunksLevelDim;
  }
  else
  {
    let relId = (chunk_id - params.firstLevelChunks) % params.otherLevelsChunks;
    return relId >= params.otherLevelsChunks - params.chunksLevelDim;
  }
}

func chunk_is_on_left_edge(chunk_id: uint, params: TesshquadPushData) -> bool
{
  if (chunk_id < params.firstLevelChunks)
  {
    return chunk_id % params.chunksLevelDim == 0;
  }
  else
  {
    let relId = (chunk_id - params.firstLevelChunks) % params.otherLevelsChunks;
    if (relId < params.chunksLevelDim || relId >= params.otherLevelsChunks - params.chunksLevelDim)
      return relId % params.chunksLevelDim == 0;
    else
      return relId % 2 == 1;
  }
}

func chunk_is_on_right_edge(chunk_id: uint, params: TesshquadPushData) -> bool
{
  if (chunk_id < params.firstLevelChunks)
  {
    return chunk_id % params.chunksLevelDim == params.chunksLevelDim - 1;
  }
  else
  {
    let relId = (chunk_id - params.firstLevelChunks) % params.otherLevelsChunks;
    if (relId < params.chunksLevelDim || relId >= params.otherLevelsChunks - params.chunksLevelDim)
      return relId % params.chunksLevelDim == params.chunksLevelDim - 1;
    else
      return relId % 2 == 0;
  }
}

[shader("hull")]
[domain("quad")]
[partitioning("fractional_even")]
[outputtopology("triangle_ccw")]
[outputcontrolpoints(4)]
[patchconstantfunc("tesshquad_patchconstants")]
func tesshquad_hull(
  patch: InputPatch<VsOutput, 4>,
  id: uint : SV_OutputControlPointID) -> VsOutput
{
  return patch[id];
}

struct PatchConstants
{
  var edgeTess:   float[4] : SV_TessFactor;
  var insideTess: float[2] : SV_InsideTessFactor;
}

func tesshquad_patchconstants(patch: InputPatch<VsOutput, 4>) -> PatchConstants
{
  var pcOut: PatchConstants = {};

  let chunkId = patch[0].chunkId;

  let isLastLevel =
    chunkId >= pushData.firstLevelChunks &&
    (chunkId - pushData.firstLevelChunks) / pushData.otherLevelsChunks + 1 >=
      (pushData.levelCount - 1);

  if (isLastLevel)
  {
    pcOut.edgeTess[0] = float(pushData.chunkTessellationFactor);
    pcOut.edgeTess[1] = float(pushData.chunkTessellationFactor);
    pcOut.edgeTess[2] = float(pushData.chunkTessellationFactor);
    pcOut.edgeTess[3] = float(pushData.chunkTessellationFactor);
    pcOut.insideTess[0] = float(pushData.chunkTessellationFactor);
    pcOut.insideTess[1] = float(pushData.chunkTessellationFactor);
  }
  else
  {
    // @TODO: might be good to try larger space for outer tris
    pcOut.edgeTess[0] =
      chunk_is_on_left_edge(chunkId, pushData) ?
      float(pushData.chunkTessellationFactor / 2) :
      float(pushData.chunkTessellationFactor);
    pcOut.edgeTess[1] =
      chunk_is_on_top_edge(chunkId, pushData) ?
      float(pushData.chunkTessellationFactor / 2) :
      float(pushData.chunkTessellationFactor);
    pcOut.edgeTess[2] =
      chunk_is_on_right_edge(chunkId, pushData) ?
      float(pushData.chunkTessellationFactor / 2) :
      float(pushData.chunkTessellationFactor);
    pcOut.edgeTess[3] =
      chunk_is_on_bottom_edge(chunkId, pushData) ?
      float(pushData.chunkTessellationFactor / 2) :
      float(pushData.chunkTessellationFactor);

    pcOut.insideTess[0] = pushData.chunkTessellationFactor;
    pcOut.insideTess[1] = pushData.chunkTessellationFactor;
  }

  return pcOut;
}
