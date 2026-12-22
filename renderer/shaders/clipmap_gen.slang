import constants;
import common;
import materials;

struct Clipmap
{
  let geomClipmap: RWTexture2D<float>[CLIPMAP_LEVEL_COUNT];
  let normalClipmap: RWTexture2D<float3>[CLIPMAP_LEVEL_COUNT];
  let albedoClipmap: RWTexture2D<float4>[CLIPMAP_LEVEL_COUNT];
  let matdataClipmap: RWTexture2D<float4>[CLIPMAP_LEVEL_COUNT];
}

func clipmap_level_wsize(level: uint) -> float
{
  return CLIPMAP_EXTENT_STEP * float(1u << level) * 2.f;
}

// @TODO: now offset should be snapped, remove redundant calculations
func calculate_toroidal_dims(w_offset: float2, level: uint) -> int2
{
  let worldSize = clipmap_level_wsize(level);
  let imageSize = float(CLIPMAP_RESOLUTION);
  let levelUvOffset = clamp(w_offset / worldSize, -1.f, 1.f);
  let pixelOffsetRaw = int2(levelUvOffset * imageSize);
  return -clamp(
    pixelOffsetRaw,
    -int2(CLIPMAP_RESOLUTION, CLIPMAP_RESOLUTION),
    int2(CLIPMAP_RESOLUTION, CLIPMAP_RESOLUTION));
}

func sstep(x: float) -> float
{
  let x2 = x * x;
  let x3 = x2 * x;
  return 3 * x2 - 2 * x3;
}

func slstep(x: float) -> float
{
  return (sstep(x) + x) * 0.5f;
}

struct ContinentHeightAdjustment
{
  var relHeightContractionCoeff: float;
  var relHeightDisplacement: float;
}

func get_height_adjustment_from_continent(world_pos: float2, terrain: TerrainSourceData) -> ContinentHeightAdjustment
{
  var adj: ContinentHeightAdjustment = {};
  adj.relHeightContractionCoeff = 1.f;
  adj.relHeightDisplacement = 0.f;
  if (terrain.continentType == 1) // Circle, couldn't be fucked with an enum
  {
    let d = length(world_pos - terrain.continentCircleCenter);
    let tbase =
      (d - terrain.continentCircleInnerOuterRad.x) /
      (terrain.continentCircleInnerOuterRad.y - terrain.continentCircleInnerOuterRad.x);
    let t = clamp(tbase, 0.f, 1.f);
    let st = slstep(t);
    adj.relHeightDisplacement +=
      st * (terrain.continentOceanBottom - terrain.rangeMin.y) /
      (terrain.rangeMax.y - terrain.rangeMin.y);
    adj.relHeightContractionCoeff -= st;
    adj.relHeightContractionCoeff *= adj.relHeightContractionCoeff;
    adj.relHeightContractionCoeff = 0.15f + 0.85f * adj.relHeightContractionCoeff;
  }
  return adj;
}

func to_abs_height(h: float, terrain: TerrainSourceData) -> float
{
  return terrain.rangeMin.y + h * (terrain.rangeMax.y - terrain.rangeMin.y);
}

func wc_to_uv(world_coord: float2, terrain: TerrainSourceData) -> float2
{
  let terrainExtent = terrain.rangeMax - terrain.rangeMin;
  return (world_coord - terrain.rangeMin.xz) / terrainExtent.xz;
}

func uv_to_wc(uv: float2, terrain: TerrainSourceData) -> float2
{
  let terrainExtent = terrain.rangeMax - terrain.rangeMin;
  return uv * terrainExtent.xz + terrain.rangeMin.xz;
}

func sample_rel_height_uv(
  uv: float2, world_uv: float2,
  terrain: TerrainSourceData, constants: Constants) -> float
{
  var relHeight: float = 0.f;
  if (terrain.heightmapTexSmp != TexSmpIdPair.INVALID)
  {
    relHeight = sample_tex_catmull_rom_9tap(
      BindlessSampler2D<float4>(terrain.heightmapTexSmp), uv).x;
  }

  relHeight *= 1.f - 2.f * constants.terrainNoiseRelHeightAmp;
  relHeight += constants.terrainNoiseRelHeightAmp;

  relHeight +=
    simplex_noise(world_uv * constants.terrainNoisePeriod) *
    constants.terrainNoiseRelHeightAmp;

  return relHeight;
}

func sample_height_uv(
  uv: float2, world_uv: float2, world_coord: float2,
  terrain: TerrainSourceData, constants: Constants) -> float
{
  let continentAdj = get_height_adjustment_from_continent(world_coord, terrain);
  var h: float = sample_rel_height_uv(uv, world_uv, terrain, constants);
  h *= continentAdj.relHeightContractionCoeff;
  h += continentAdj.relHeightDisplacement;
  h = to_abs_height(h, terrain);
  return h;
}

func sample_rel_height(
  world_coord: float2,
  terrain: TerrainSourceData, constants: Constants) -> float
{
  let terrainExtent = terrain.rangeMax - terrain.rangeMin;
  let uv = wc_to_uv(world_coord, terrain);
  let continentAdj = get_height_adjustment_from_continent(world_coord, terrain);
  var h: float = sample_rel_height_uv(uv, uv * terrainExtent.xz, terrain, constants);
  h *= continentAdj.relHeightContractionCoeff;
  h += continentAdj.relHeightDisplacement;
  return h;
}

func sample_splatmask(worldCoord: float2, terrain: TerrainSourceData) -> float4
{
  var splatmask = float4(0.f);
  if (terrain.splattingMaskTexSmp != TexSmpIdPair.INVALID)
  {
    splatmask = sample_tex_catmull_rom_9tap(
      BindlessSampler2D<float4>(terrain.splattingMaskTexSmp), wc_to_uv(worldCoord, terrain));
  }
  return splatmask;
}

func generate_normal(
  world_coord: float2,
  terrain: TerrainSourceData, constants: Constants) -> float3
{
  let wjitter = 1.f; // dx and dy

  let terrainExtent = terrain.rangeMax - terrain.rangeMin;
  let uv = (world_coord - terrain.rangeMin.xz) / terrainExtent.xz;
  let jitter = float2(wjitter) / terrainExtent.xz;

  let xl2 = world_coord - float2(wjitter, 0.f);
  let xg2 = world_coord + float2(wjitter, 0.f);
  let zl2 = world_coord - float2(0.f, wjitter);
  let zg2 = world_coord + float2(0.f, wjitter);

  let xluv = uv - float2(jitter.x, 0.f);
  let xguv = uv + float2(jitter.x, 0.f);
  let zluv = uv - float2(0.f, jitter.y);
  let zguv = uv + float2(0.f, jitter.y);

  let xl = sample_height_uv(xluv, xluv * terrainExtent.xz, xl2, terrain, constants);
  let xg = sample_height_uv(xguv, xguv * terrainExtent.xz, xg2, terrain, constants);
  let zl = sample_height_uv(zluv, zluv * terrainExtent.xz, zl2, terrain, constants);
  let zg = sample_height_uv(zguv, zguv * terrainExtent.xz, zg2, terrain, constants);

  // central numeric differentiation
  return normalize(float3(2.f * (xl - xg), 4.f, 2.f * (zl - zg)));
}

struct SampledDetail
{
  var h: float;
  var w: float;
  var n: float3;
  var color: float3;
  var matData: float3; // Ok to interpolate, cuz mat type is verified to be the same
}

[shader("compute")]
[numthreads(CLIPMAP_WORK_GROUP_SIZE, 1, 1)]
func clipmap_gen(
  threadId: uint3 : SV_DispatchThreadID,
  uniform clipmap: Clipmap,
  terrain: ConstantBuffer<TerrainSourceData>,
  constants: ConstantBuffer<Constants>,
  materialData: ParameterBlock<MaterialData>,
  uniform level: uint)
{
  let pix = threadId.x;

  let worldOffset = constants.toroidalOffset;
  let worldPos = constants.toroidalUpdatePlayerWorldPos;

  var dims: int2 = calculate_toroidal_dims(worldOffset, level);

  var minx: uint = 0;
  var miny: uint = 0;
  if (dims.x < 0)
  {
    dims.x = -dims.x;
    minx = CLIPMAP_RESOLUTION - dims.x;
  }
  if (dims.y < 0)
  {
    dims.y = -dims.y;
    miny = CLIPMAP_RESOLUTION - dims.y;
  }

  let horizontalPatchSize = CLIPMAP_RESOLUTION * dims.y;
  let verticalPatchSize = (CLIPMAP_RESOLUTION - dims.y) * dims.x;

  var flatImgCoord = int2(0);
  if (pix < horizontalPatchSize)
  {
    flatImgCoord = int2(
      pix % CLIPMAP_RESOLUTION,
      miny + (pix / CLIPMAP_RESOLUTION));
  }
  else if (pix < horizontalPatchSize + verticalPatchSize)
  {
    let ppix = pix - horizontalPatchSize;  
    flatImgCoord = int2(minx + (ppix % dims.x), ppix / dims.x);
    if (miny == 0) flatImgCoord.y += dims.y;
  }
  else
  {
    return;
  }

  let flatUv = float2(flatImgCoord) / float(CLIPMAP_RESOLUTION);

  let clipmapWorldExtent = float(1 << level) * CLIPMAP_EXTENT_STEP;
  let clipmapWorldSize = clipmapWorldExtent * 2.f;

  let worldCoord = worldPos + (flatUv - 0.5f) * clipmapWorldSize;

  let toroidalScrolloff = 
    int2((frac(worldPos / clipmapWorldSize) - 0.5f) * CLIPMAP_RESOLUTION);

  let destImageCoord = 
    (flatImgCoord + toroidalScrolloff + CLIPMAP_RESOLUTION) % CLIPMAP_RESOLUTION;

  var details: SampledDetail[TERRAIN_MAX_DETAILS] = {};
  for (var i: uint = 0; i < terrain.detailCount; ++i)
  {
    details[i].h = 0.f;
    details[i].w = 0.f;
    details[i].n = float3(0.f);
    details[i].color = float3(0.f);
    details[i].matData = float3(0.f);
  }

  var detailMask: uint = 0;
  var h: float = 0.f;
  var n = float3(0.f);
  var color = float3(0.f);
  var matData = float3(0.f);

  let rh = sample_rel_height(worldCoord, terrain, constants);
  let splatmask = sample_splatmask(worldCoord, terrain);

  // @TODO: on one hand, displacement should participate in normal gen.
  // On the other hand, it means doing the detail loop for each of the 4
  // pixels. Either way, rn disp looks like shit
  let baseN = generate_normal(worldCoord, terrain, constants);

  // U gradient is vec2(1, 0) => take tang as the projection of vec(1,0)
  // onto the orthogonal plane to the normal
  let grad = float3(1.f, 0.f, 0.f);
  let gnproj = baseN * dot(grad, baseN);
  let tang = float4(normalize(grad - gnproj), 1.f); // @TODO: is this correct?

  var maxw: float = -10000.f;

  for (var i: uint = 0; i < terrain.detailCount; ++i)
  {
    let scale = terrain.details[i].uvScale; 
    let uv = worldCoord / scale; 

    var splatW: float = 1.f; 
    var rangeW: float = 1.f; 
    if (flagset(terrain.details[i].flags, TERRAIN_DETAIL_USE_MASK_FLAG))
    {
      splatW = get_v4_component(splatmask, terrain.details[i].splattingCompId);
    }
    if (flagset(terrain.details[i].flags, TERRAIN_DETAIL_USE_RH_RANGE_FLAG))
    {
      let hForRange = rh + 0.05f * (basic_noise(float(i) * (worldCoord + uv)) - 0.5f);
      let ld = max(terrain.details[i].heightRange.x - hForRange, 0.f);
      let hd = max(hForRange - terrain.details[i].heightRange.y, 0.f);

      // @TODO: correct when there can be another source of w (splatting)
      let lw = 1.f - min(ld / TERRAIN_DETAIL_LEVEL_FALLOFF, 1.f);
      let hw = 1.f - min(hd / TERRAIN_DETAIL_LEVEL_FALLOFF, 1.f);

      rangeW = sstep(min(lw, hw));
    }

    var w: float = min(splatW * rangeW, 1.f);

    if (w > EPSILON)
    {
      let ddxy = float2(clipmap_level_wsize(level)) / scale;
      let lod = log2(max(ddxy.x, ddxy.y));

      let gbuf = materialData.get(terrain.details[i].matId).getOpaqueGbufLod(uv, lod, baseN, tang);

      var h: float = 0.f;
      let matId = terrain.details[i].matId;
      if (matId != MaterialId.INVALID)
      {
        let mat = materialData.get(matId);
        let dispTexId = mat.heightDisplacementTexSmp;
        let dispCoeff = mat.displacementCoeff;

        if (dispTexId != TexSmpIdPair.INVALID && abs(dispCoeff) > EPSILON)
          h = BindlessSampler2D<float>(dispTexId).sampleLevel(uv, float(level)) * dispCoeff;
      }

      w += h;

      details[i].h = h;
      details[i].w = w;
      details[i].n = gbuf.normal;
      details[i].color = gbuf.albedo;
      details[i].matData = gbuf.matdata;

      if (w > maxw)
      {
        maxw = w;
      }
    }
  }

  if (!constants.drawTerrainSplattedDetail)
  {
    color = float3(0.2, 0.8, 0.5);
    matData = float3(float(MaterialType.DIFFUSE), 0.f, 0.f);
    n = baseN;
  }
  else
  {
    let depth = 0.2;
    maxw -= depth;

    var totw: float = 0.f;
    var disp: float = 0.f;

    for (var i: uint = 0; i < terrain.detailCount; ++i)
    {
      details[i].w = max(details[i].w - maxw, 0.f);
      disp += details[i].h * details[i].w;
      n += details[i].n * details[i].w;
      color += details[i].color * details[i].w;
      matData += details[i].matData * details[i].w;
      totw += details[i].w;
    }

    for (var i: uint = 0; i < terrain.detailCount; ++i)
    {
      if (details[i].w / totw > 0.95)
        detailMask |= (1 << i);
    }
    
    //rh += disp / totw;
    color /= totw;
    matData /= totw;
    n = normalize(n / totw);
  }

  h = to_abs_height(rh, terrain);

  clipmap.geomClipmap[level][destImageCoord] = h;
  clipmap.normalClipmap[level][destImageCoord] = n;
  clipmap.albedoClipmap[level][destImageCoord] = float4(color, 1.f);
  clipmap.matdataClipmap[level][destImageCoord] = float4(matData, asfloat(detailMask));
}

func reset_bounds(out HeightBounds entry)
{
  entry.minZOrdUint = UINT_MAX;
  entry.maxZOrdUint = 0;
}

[shader("compute")]
[numthreads(64, 1, 1)]
func reset_chunk_height_bounds(
  threadId: uint3 : SV_DispatchThreadID,
  bounds: RWStructuredBuffer<ChunkHeightBoundsData>)
{
  let id = threadId.x;
  if (id < TERRAIN_FIRST_LEVEL_CHUNKS)
  {
    reset_bounds(bounds[0].firstLevel[id]);
  }
  else if (id < TERRAIN_TOTAL_CHUNK_COUNT)
  {
    let iid = id - TERRAIN_FIRST_LEVEL_CHUNKS;
    let lid = iid / TERRAIN_OTHER_LEVELS_CHUNKS;
    let cid = iid - TERRAIN_OTHER_LEVELS_CHUNKS * lid;
    reset_bounds(bounds[0].otherLevels[lid][cid]);
  }
}

[shader("compute")]
[numthreads(8, 8, 1)]
func generate_chunk_height_bounds(
  threadId: uint3 : SV_DispatchThreadID,
  geomClipmap: Texture2D<float>[CLIPMAP_LEVEL_COUNT],
  bounds: RWStructuredBuffer<ChunkHeightBoundsData>,
  constants: ConstantBuffer<Constants>,
  uniform level: uint)
{
  let pixCoord = threadId.xy;
  if (pixCoord.x >= CLIPMAP_RESOLUTION || pixCoord.y >= CLIPMAP_RESOLUTION)
    return;

  let worldPos = constants.toroidalUpdatePlayerWorldPos;

  let clipmapWorldExtent = float(1 << level) * CLIPMAP_EXTENT_STEP;
  let clipmapWorldSize = clipmapWorldExtent * 2.f;

  let flatUv = float2(pixCoord) / float(CLIPMAP_RESOLUTION);
  let toroidalUvScrolloff = frac(worldPos / clipmapWorldSize) - 0.5f;

  let adjustedUv = frac(flatUv - toroidalUvScrolloff);

  let h = geomClipmap[level][int2(pixCoord)];
  let hOrdUint = float_to_ordered_uint(h);

  // @SPEED may be here shader memory trick should be done first. However,
  // for that we'd need to lign up work groups to chunks.
  let chunkCoord = int2(floor(adjustedUv * float(TERRAIN_CHUNKS_LEVEL_DIM)));
  var prev: uint;
  if (level == 0)
  {
    let chunkLinearCoord = chunkCoord.y * TERRAIN_CHUNKS_LEVEL_DIM + chunkCoord.x;
    InterlockedMin(bounds[0].firstLevel[chunkLinearCoord].minZOrdUint, hOrdUint, prev);
    InterlockedMax(bounds[0].firstLevel[chunkLinearCoord].maxZOrdUint, hOrdUint, prev);
  } // @NOTE: this only works for one-wide trim
  else if (
    chunkCoord.x == 0 || chunkCoord.x == TERRAIN_CHUNKS_LEVEL_DIM - 1 ||
    chunkCoord.y == 0 || chunkCoord.y == TERRAIN_CHUNKS_LEVEL_DIM - 1)
  {
    let chunkLinearCoord =
      chunkCoord.y == 0 ? chunkCoord.x :
      chunkCoord.y == TERRAIN_CHUNKS_LEVEL_DIM - 1 ? chunkCoord.x + TERRAIN_CHUNKS_LEVEL_DIM + 2 * (TERRAIN_CHUNKS_LEVEL_DIM - 2) :
      TERRAIN_CHUNKS_LEVEL_DIM + 2 * (chunkCoord.y - 1) + (chunkCoord.x == 0 ? 1 : 0);
    InterlockedMin(bounds[0].otherLevels[level - 1][chunkLinearCoord].minZOrdUint, hOrdUint, prev);
    InterlockedMax(bounds[0].otherLevels[level - 1][chunkLinearCoord].maxZOrdUint, hOrdUint, prev);
  }
}

func transfer_bounds(hb: HeightBounds, inout BBox box)
{
  box.min.y = ordered_uint_to_float(hb.minZOrdUint);
  box.max.y = ordered_uint_to_float(hb.maxZOrdUint);
}

[shader("compute")]
[numthreads(64, 1, 1)]
func transfer_chunk_height_bounds(
  threadId: uint3 : SV_DispatchThreadID,
  bboxes: RWStructuredBuffer<BBox>,
  bounds: StructuredBuffer<ChunkHeightBoundsData>,
  constants: ConstantBuffer<Constants>)
{
  let id = threadId.x;
  let bid = id + constants.terrainFirstInstance;
  if (id < TERRAIN_FIRST_LEVEL_CHUNKS)
  {
    transfer_bounds(bounds[0].firstLevel[id], bboxes[bid]);
  }
  else if (id < TERRAIN_TOTAL_CHUNK_COUNT)
  {
    let iid = id - TERRAIN_FIRST_LEVEL_CHUNKS;
    let lid = iid / TERRAIN_OTHER_LEVELS_CHUNKS;
    let cid = iid - TERRAIN_OTHER_LEVELS_CHUNKS * lid;
    transfer_bounds(bounds[0].otherLevels[lid][cid], bboxes[bid]);
  }
}
