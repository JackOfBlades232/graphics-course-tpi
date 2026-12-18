import constants;
import common;
import culling;
import clipmap;

[shader("compute")]
[numthreads(64, 1, 1)]
func clear_chunks(
  threadId: uint3 : SV_DispatchThreadID,
  count: RWStructuredBuffer<uint>)
{
  if (threadId.x == 0)
    count[0] = 0;
}

[shader("compute")]
[numthreads(8, 8, 1)]
func cull_chunks(
  threadId: uint3 : SV_DispatchThreadID,
  origins: RWStructuredBuffer<float2>,
  count: RWStructuredBuffer<uint>,
  constants: ConstantBuffer<Constants>,
  viewParams: ConstantBuffer<ViewParams>)
{
  if (threadId.x >= VEGETATION_GRID_EXTENT || threadId.y >= VEGETATION_GRID_EXTENT)
    return;

  let chunkId = int2(threadId.xy) - int(VEGETATION_GRID_EXTENT) / 2;
  let chunkPos = constants.toroidalUpdatePlayerWorldPos + float2(chunkId) * VEGETATION_CHUNK_SIZE;

  let instMat = translation4x4(float3(chunkPos.x, 0.f, chunkPos.y));
  let bbox = BBox(
    float4(0.f, -10000.f, 0.f, 1.f),
    float4(VEGETATION_CHUNK_SIZE, 10000.f, VEGETATION_CHUNK_SIZE, 1.f));

  var payload: InstanceViewRelatedData = {};

  if (instance_is_in_view(bbox, instMat, constants.cullingMode, viewParams, payload))
  {
    var destId: uint;
    InterlockedAdd(count[0], 1, destId);
    origins[destId] = chunkPos;
  }
}

groupshared var sharedCache: float2[VEGETATION_CHUNK_SORT_MAX_COUNT];

func sort_key(p: float2, viewParams: ViewParams) -> float
{
  return length(p - viewParams.viewPos.xz);
}

func compare_and_swap(i: uint, j: uint, asc: bool, viewParams: ViewParams)
{
  let ki = sort_key(sharedCache[i], viewParams);
  let kj = sort_key(sharedCache[j], viewParams);
  if (asc ? (ki > kj) : (ki < kj))
  {
    let tmp = sharedCache[i];
    sharedCache[i] = sharedCache[j];
    sharedCache[j] = tmp;
  }
}

[shader("compute")]
[numthreads(256, 1, 1)]
func sort_chunks(
  localId: uint3 : SV_GroupThreadID,
  origins: RWStructuredBuffer<float2>,
  count: StructuredBuffer<uint>,
  viewParams: ConstantBuffer<ViewParams>)
{
  let tid = localId.x;
  let chunkCount = count[0];
  var closestPot: uint = VEGETATION_CHUNK_SORT_MAX_COUNT;

  if (chunkCount == 0)
    return;
  if (closestPot < chunkCount)
    return;

  while (closestPot / 2 >= chunkCount)
    closestPot >>= 1;
  
  for (var i: uint = 0; i < VEGETATION_CHUNK_SORT_ELEMS_PER_GROUP; ++i)
  {
    let idx = tid + i * VEGETATION_CHUNK_SORT_GROUP_DIM;
    sharedCache[idx] = idx < chunkCount ? origins[idx] : float2(1.f / 0.f);
  }

  GroupMemoryBarrierWithGroupSync();
  
  for (var k: uint = 2; k <= closestPot; k <<= 1)
  {
    for (var j: uint = k >> 1; j >= 1; j >>= 1)
    {
      for (var i: uint = 0; i < VEGETATION_CHUNK_SORT_ELEMS_PER_GROUP; ++i)
      {
        let idx = tid + i * VEGETATION_CHUNK_SORT_GROUP_DIM;
        let ixj = idx ^ j;
        if (ixj > idx)
        {
          let asc = (idx & k) == 0;
          compare_and_swap(idx, ixj, asc, viewParams);
        }
      }
      GroupMemoryBarrierWithGroupSync();
    }
  }
  
  for (var i: uint = 0; i < VEGETATION_CHUNK_SORT_ELEMS_PER_GROUP; ++i)
  {
    let idx = tid + i * VEGETATION_CHUNK_SORT_GROUP_DIM;
    if (idx < chunkCount)
      origins[idx] = sharedCache[idx];
  }
}

[shader("compute")]
[numthreads(64, 1, 1)]
func prepare_inst_command(
  threadId: uint3 : SV_DispatchThreadID,
  chunkCount: StructuredBuffer<uint>,
  commands: RWStructuredBuffer<IndirectDispatchCommand>,
  terrain: ConstantBuffer<TerrainSourceData>)
{
  let iidx = threadId.x;
  if (iidx < commands.getElementCount())
  {
    let vegTypeId = terrain.details[iidx].vegetationId;
    if (vegTypeId == uint(-1) || chunkCount[0] == 0)
    {
      commands[iidx].wgX = 0;
      commands[iidx].wgY = 0;
      commands[iidx].wgZ = 0;
    }
    else
    {
      let rule = terrain.vegetationTypes[vegTypeId];
      commands[iidx].wgX = (chunkCount[0] * rule.templateBufferSize - 1) / 64 + 1;
      commands[iidx].wgY = 1;
      commands[iidx].wgZ = 1;
    }
  }
}

func fast_quad_sine_fake(x: float) -> float
{
  var xx: float = fdmod(x, 2.f * PI);
  let s = xx > PI ? -1.f : 1.f;
  xx = fdmod(xx, PI);
  let t = xx / PI;
  return s * 4.f * t * (1.f - t);
}

func wind_oscillator(time: float, world_pos: float2) -> float
{
  let phase = dot(world_pos, float2(0.3f, 0.7f));
  var w: float = 0.f;
  w += 0.5f * fast_quad_sine_fake(time * 1.f + phase);
  w += 0.25f * fast_quad_sine_fake(time * 2.7183f + phase * 1.7f);
  w += 0.1f * fast_quad_sine_fake(time * 7.3891f + phase * 2.3f);
  return w;
}

func random_dir_notrig(seed: float2) -> float2
{
  let x = basic_noise(seed);
  let y = basic_noise(float2(x, seed.x));
  return normalize(2.f * float2(x, y) - 1.f);
}

func calc_wind_pos_offset(
  t: float, relAmp: float, strengthPeriod: float, grassPos: float3,
  strengthFalloff: float, wvn: float2, shrinkFactor: float,
  strScale: float, strPow: float, constants: Constants) -> float3
{
  let strengthOscillation = relAmp * wind_oscillator(strengthPeriod * t, grassPos.xz);
  let strengthBase = pow(constants.weatherData.windStrength * strScale, strPow);

  let windInfluenceAmt = strengthBase * (1.f + strengthOscillation) * strengthFalloff;
  let windInfluence = wvn * windInfluenceAmt;
  return shrinkFactor * float3(windInfluence.x, -0.5f * (windInfluenceAmt * windInfluenceAmt), windInfluence.y);
}

[shader("compute")]
[numthreads(64, 1, 1)]
func gen_instances(
  threadId: uint3 : SV_DispatchThreadID,
  chunkOrigins: StructuredBuffer<float2>,
  chunkCount: StructuredBuffer<uint>,
  templatePositions: StructuredBuffer<float2>,
  command: RWStructuredBuffer<IndirectCommand>,
  culledInstances: RWStructuredBuffer<GrassInstance>,
  terrain: ConstantBuffer<TerrainSourceData>,
  constants: ConstantBuffer<Constants>,
  viewParams: ConstantBuffer<ViewParams>,
  uniform clipmap: Clipmap,
  uniform detailId: uint)
{
  let vegTypeId = terrain.details[detailId].vegetationId;
  let rule = terrain.vegetationTypes[vegTypeId];

  let chunkId = threadId.x / rule.templateBufferSize;
  if (chunkId >= chunkCount[0])
    return;

  let chunkPosPlanar = chunkOrigins[chunkId];
  let templateId = rule.templateBufferOffset + (threadId.x - chunkId * rule.templateBufferSize);
  var templatePos: float2 = templatePositions[templateId];

  let oriId = basic_noise_int(chunkPosPlanar, 0, 3);
  if ((oriId & 1) != 0)
    templatePos.x = VEGETATION_CHUNK_SIZE - templatePos.x;
  if ((oriId & 2) != 0)
    templatePos.y = VEGETATION_CHUNK_SIZE - templatePos.y;

  let grassPosPlanar = chunkPosPlanar + templatePos;
  let grassPosPlanarRelToClipmap = grassPosPlanar - constants.toroidalUpdatePlayerWorldPos;

  let detailMask = clipmap.loadDetailMask(grassPosPlanarRelToClipmap, constants.toroidalUpdatePlayerWorldPos);
  if ((detailMask & (1 << detailId)) == 0)
    return;
  let otherDetailsMask = (detailMask & ~(1 << detailId));
  if (otherDetailsMask != 0)
  {
    let conflictingCount = countbits(otherDetailsMask);
    if (basic_noise_int(grassPosPlanar, 0, int(terrain.detailCount)) < conflictingCount)
      return;
  }

  let height = clipmap.sampleGeom(grassPosPlanarRelToClipmap, constants.toroidalUpdatePlayerWorldPos);
  let grassPos = float3(grassPosPlanar.x, height, grassPosPlanar.y);

  let instDist = length(viewParams.viewPos - grassPos);
  if (instDist > constants.vegetationRenderingDistance)
    return;

  let instMat = translation4x4(grassPos);
  let r = rule.radius * 1.5f; // for wind
  let bbox = BBox(
    float4(-r, -rule.height * GRASS_SANK_PORTION        , -r, 1.f),
    float4( r,  rule.height * (1.f - GRASS_SANK_PORTION),  r, 1.f));
  var payload: InstanceViewRelatedData = {};

  if (instance_is_in_view(bbox, instMat, constants.cullingMode, viewParams, payload))
  {
    let shrinkFactor = min(
      (instDist - constants.vegetationRenderingDistance) /
      (constants.vegetationRenderingDropoffDistance - constants.vegetationRenderingDistance),
      1.f);

    let rotDir = random_dir_notrig(grassPos.xz);
    let rotDirQ = uint2((rotDir * 0.5f + 0.5f) * 65535.f);

    var instId: uint;
    InterlockedAdd(command[0].instanceCount, 1, instId);
    culledInstances[instId].pos = grassPos;
    culledInstances[instId].idAndSf = (vegTypeId << GRASS_SF_BITS) | (asuint(shrinkFactor) >> (GRASS_ID_BITS - 1));
    culledInstances[instId].windOffset = float3(0.f);
    culledInstances[instId].prevWindOffset = float3(0.f);
    culledInstances[instId].dirQuantized = ((rotDirQ.x & 0xFFFF) << 16) | (rotDirQ.y & 0xFFFF);

    if (constants.weatherData.windStrength >= 0.001f)
    {
      let wvn = constants.weatherData.windDirection;
      let tAlongDir = dot(wvn, grassPos.xz);
      let dist = 5.f + fast_quad_sine_fake(130.f * tAlongDir);

      let lambda = 0.5f;
      let plambda = 0.5f;
      let pscale = 5.f;
      let relAmp = 0.4f;
      let strScale = 0.02f;
      let strPow = 0.3f;

      let strengthFalloff = lambda + (1.f - lambda) / (1.f + dist);
      let strengthPeriod = pscale * (plambda + (1.f - plambda) / (1.f + dist));

      culledInstances[instId].windOffset = calc_wind_pos_offset(
        constants.time, relAmp, strengthPeriod, grassPos, strengthFalloff, wvn, shrinkFactor, strScale, strPow, constants);
      culledInstances[instId].prevWindOffset = calc_wind_pos_offset(
        constants.time - constants.dt, relAmp, strengthPeriod, grassPos, strengthFalloff, wvn, shrinkFactor, strScale, strPow, constants);
    }
  }
}
