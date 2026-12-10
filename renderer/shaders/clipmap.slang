import constants;
import common;
import materials;

struct Clipmap
{
  let geomClipmap: Sampler2D<float>[CLIPMAP_LEVEL_COUNT];
  let normalClipmap: Sampler2D<float3>[CLIPMAP_LEVEL_COUNT];
  let albedoClipmap: Sampler2D<float4>[CLIPMAP_LEVEL_COUNT];
  let matdataClipmap: Sampler2D<float3>[CLIPMAP_LEVEL_COUNT];

  func sampleGeom(tc: float2) -> float
  {
    // @TODO
  }

  func sampleGbuf(tc: float2, tc_ddx: float2, tc_ddy: float2) -> Gbuf
  {
    // @TODO
  }
}
