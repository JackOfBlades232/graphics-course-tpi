import constants;
import common;
import materials;

static const float OFFSET_FOR_NORMAL_EVAL = 0.01f;

func get_level_info(w_rel_point: float2) -> uint
{
  let relOffs =
    max(abs(w_rel_point.x), abs(w_rel_point.y)) / CLIPMAP_EXTENT_STEP;
  let levelExact = log2(relOffs);
  return min(uint(ceil(levelExact + 0.01f)), CLIPMAP_LEVEL_COUNT - 1);
}

struct ClipmapMipInfo
{
  var baseLevel: uint;
  var nextLevel: uint;
  var coeff: float;
}

func get_mip_info(
  float2 w_rel_point, float2 wrp_ddx, float2 wrp_ddy) -> ClipmapMipInfo
{
  let minLevel = get_level_info(w_rel_point);

  let dx = wrp_ddx * CLIPMAP_L0_TEXELS_PER_WORLD_UNIT;
  let dy = wrp_ddy * CLIPMAP_L0_TEXELS_PER_WORLD_UNIT;
  let lod = log2(max(length(dx), length(dy)));
  let rawBase = floor(lod);
  
  return ClipmapMipInfo(
    uint(clamp(rawBase    , minLevel, CLIPMAP_LEVEL_COUNT - 1)),
    uint(clamp(rawBase + 1, minLevel, CLIPMAP_LEVEL_COUNT - 1)),
    frac(lod));
}

func get_toroidal_uv(w_rel_point: float2, level: uint, w_center: float2) -> float2
{
  let extent = float(1 << level) * float2(CLIPMAP_EXTENT_STEP);
  let size = 2.f * extent;

  var wRel = w_rel_point;
  if (level == CLIPMAP_LEVEL_COUNT - 1)
    wRel = clamp(wRel, -extent * 0.99f, extent * 0.99f);

  let uvToCenter = wRel / size;
  let uvFlat = uvToCenter + 0.5f;
  let uvClamped = clamp(frac(uvFlat), 0.0001f, 0.9999f);

  let toroidalScrolloff = fract(w_center / size) - 0.5f;

  return frac(uvClamped + toroidalScrolloff);
}

func sample_clipmap_level<T: ITexelElement>(
  slices: Sampler2D<T>[CLIPMAP_LEVEL_COUNT],
  w_rel_point: float2, level: uint,
  w_center: float2) -> T
{
  let uv = get_toroidal_uv(w_rel_point, level, w_center);
  return slices[level].SampleLevel(uv, 0);
}

func sample_clipmap_exact<T: ITexelElement>(
  slices: Sampler2D<T>[CLIPMAP_LEVEL_COUNT],
  w_rel_point: float2, w_center: float2) -> T
{
  return sample_clipmap_level(slices, w_rel_point, get_level_info(w_rel_point), w_center);
}

func sample_clipmap<T: ITexelElement & IFloat>(
  slices: Sampler2D<T>[CLIPMAP_LEVEL_COUNT],
  w_rel_point: float2, wrp_ddx: float2, wrp_ddy: float2, w_center: float2) -> T
{
  let mipInfo = get_mip_info(w_rel_point, wrp_ddx, wrp_ddy);
  var val: T = sample_clipmap_level(slices, w_rel_point, mipInfo.baseLevel, w_center);
  if (mipInfo.nextLevel != mipInfo.baseLevel)
  {
    let nextSample = sample_clipmap_level(slices, w_rel_point, mipInfo.nextLevel, w_center);
    val = T(1.f - mipInfo.coeff) * val + T(mipInfo.coeff) * nextSample;
  }
  return val;
}

func load_clipmap_level<T: ITexelElement>(
  slices: Sampler2D<T>[CLIPMAP_LEVEL_COUNT],
  w_rel_point: float2, level: uint,
  w_center: float2) -> T
{
  let uv = int2(get_toroidal_uv(w_rel_point, level, w_center) * slices[level].getSize());
  return slices[level].Load(int3(uv, 0));
}

func load_clipmap_exact<T: ITexelElement>(
  slices: Sampler2D<T>[CLIPMAP_LEVEL_COUNT],
  w_rel_point: float2, w_center: float2) -> T
{
  return load_clipmap_level(slices, w_rel_point, get_level_info(w_rel_point), w_center);
}

struct Clipmap
{
  let geomClipmap: Sampler2D<float>[CLIPMAP_LEVEL_COUNT];
  let normalClipmap: Sampler2D<float3>[CLIPMAP_LEVEL_COUNT];
  let albedoClipmap: Sampler2D<float4>[CLIPMAP_LEVEL_COUNT];
  let matdataClipmap: Sampler2D<float4>[CLIPMAP_LEVEL_COUNT];

  func sampleGeom(tc: float2, center: float2) -> float
  {
    return sample_clipmap_exact(geomClipmap, tc, center);
  }

  func sampleNormal(tc: float2, center: float2) -> float3
  {
    return sample_clipmap_exact(normalClipmap, tc, center);
  }

  func sampleGbuf(tc: float2, tc_ddx: float2, tc_ddy: float2, center: float2) -> Gbuf
  {
    var gbuf: Gbuf = {};
    gbuf.albedo = sample_clipmap(albedoClipmap, tc, tc_ddx, tc_ddy, center);
    gbuf.matdata = sample_clipmap(matdataClipmap, tc, tc_ddx, tc_ddy, center).xyz;
    gbuf.normal = normalize(sample_clipmap(normalClipmap, tc, tc_ddx, tc_ddy, center));
    gbuf.transmission = float4(1.f, 1.f, 1.f, 0.f);
    return gbuf;
  }

  func loadDetailMask(tc: float2, center: float2) -> uint
  {
    return asuint(load_clipmap_exact(matdataClipmap, tc, center).w);
  }
}
