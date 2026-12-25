import constants;
import common;
import lighting;
import postfx_vs;

struct ConvertOutput
{
  var color: float4 : SV_Target;
}

[shader("compute")]
[numthreads(WATER_WORKGROUP_DIM, WATER_WORKGROUP_DIM, 1)]
func clear(
  threadId: uint3 : SV_DispatchThreadID,
  accum: RWStructuredBuffer<uint>)
{
  let imCoord = int2(threadId.xy);
  
  if (imCoord.x >= WATER_CAUSTIC_MAP_RES || imCoord.y >= WATER_CAUSTIC_MAP_RES)
    return;
  
  accum[imCoord.x + WATER_CAUSTIC_MAP_RES * imCoord.y] = 0;
}

struct Cascade
{
  var disp: float3;
  var dydx: float;
  var dydz: float;
  var dxdx: float;
  var dzdz: float;
  var turbulence: float;
};

func sample_cascade(
  world_planar_pos: float2, cid: uint,
  displacement: Sampler2D<float3>[WATER_CASCADE_COUNT],
  derivatives: Sampler2D<float4>[WATER_CASCADE_COUNT],
  turbulence: Sampler2D<float>[WATER_CASCADE_COUNT],
  water: WaterSourceData) -> Cascade
{
  var l: float = 0.f;
  switch (cid)
  {
  case 0:  l = water.l0; break;
  case 1:  l = water.l1; break;
  case 2:  l = water.l2; break;
  default:                break;
  }

  let uv = world_planar_pos / l;

  var data: Cascade = {};
  data.disp = displacement[cid].SampleLevel(uv, 0);
  let derivatives = derivatives[cid].SampleLevel(uv, 0);
  data.dydx = derivatives.x;
  data.dydz = derivatives.y;
  data.dxdx = derivatives.z;
  data.dzdz = derivatives.w;
  data.turbulence = turbulence[cid].SampleLevel(uv, 0);

  return data;
}

[shader("compute")]
[numthreads(WATER_WORKGROUP_DIM, WATER_WORKGROUP_DIM, 1)]
func generate(
  threadId: uint3 : SV_DispatchThreadID,
  accum: RWStructuredBuffer<uint>,
  displacement: Sampler2D<float3>[WATER_CASCADE_COUNT],
  derivatives: Sampler2D<float4>[WATER_CASCADE_COUNT],
  turbulence: Sampler2D<float>[WATER_CASCADE_COUNT],
  water: ConstantBuffer<WaterSourceData>,
  constants: ConstantBuffer<Constants>,
  viewParams: ConstantBuffer<ViewParams>,
  viewData: StructuredBuffer<ViewData>,
  lights: ConstantBuffer<UniformLights>,
  lightMats: StructuredBuffer<LightMatrices>)
{
  let causticTexelWorldSize =
    float2(water.lightingCausticsTilelWorldSize / float(WATER_CAUSTIC_MAP_RES));

  let imCoord = int2(threadId.xy);
  let imOffset = imCoord - int2(WATER_CAUSTIC_MAP_RES / 2);

  if (imCoord.x >= WATER_CAUSTIC_MAP_RES || imCoord.y >= WATER_CAUSTIC_MAP_RES)
    return;

  var disp = float3(0.f);
  var dydx: float = 0.f;
  var dydz: float = 0.f;
  var dxdx: float = 0.f;
  var dzdz: float = 0.f;
  var turb: float = 0.f;

  var planarPos: float2 = constants.toroidalUpdatePlayerWorldPos.xy;
  planarPos += float2(imOffset) * causticTexelWorldSize;

  for (var cid: uint = 0; cid < WATER_CASCADE_COUNT; ++cid)
  {
    let data = sample_cascade(planarPos, cid, displacement, derivatives, turbulence, water);
    disp += data.disp;
    dydx += data.dydx;
    dydz += data.dydz;
    dxdx += data.dxdx;
    dzdz += data.dzdz;
    turb += data.turbulence;
  }

  var foamFactor: float = 0.f;
  if (water.hasFoam)
    foamFactor = smoothstep(0.f, 1.f, clamp(water.foamTurbulenceFadeout - turb, 0.f, 1.f));
  if (foamFactor >= 0.99f)
    return;

  if (disp.y < -water.lightingCausticsProjectionFloorDepth + 0.01f)
    disp.y = 2.f * (-water.lightingCausticsProjectionFloorDepth) + 0.02f - disp.y;

  // No water level involved -- caustics are in "centered" coords for simplicity
  let pos = float3(planarPos.x, 0.f, planarPos.y) + disp;
  let slope = float2(dydx / abs(1.f + dxdx), dydz / abs(1.f + dzdz));
  let normal = normalize(float3(-slope.x, 1.f, -slope.y));

  let viewPos = mul(float4(pos, 1.f), viewParams.mView).xyz;
  let csmd = get_cascade_data_for_view_pos(viewPos, viewParams);

  for (var i: uint = 0; i < lights.directionalLightsCount; ++i)
  {
    let ld = calculate_directional_light_data(i, pos, csmd, ShadowTechnique.SIMPLE, lights, constants, lightMats);
    // if (ld.shadow <= 0.01f)
    //   continue;
    if (dot(ld.direction, normal) <= 0.f)
      continue;

    let refractedVector = refract_vector(-ld.direction, normal, 1.333f);
    float t = (-water.lightingCausticsProjectionFloorDepth - pos.y) / refractedVector.y;
    if (t < 0.f)
      continue;

    let ray = refractedVector * t; 
    let intersection = pos + ray; 

    let intensity =
      luminance_bt601(ld.intensity) *
      //ld.shadow *
      (1.f - foamFactor) *
      clamp(water.lightingCausticsProjectionFloorDepth / t, 0.f, 1.f) *
      abs(refractedVector.y);

    let encoded = uint(intensity * 255.f);

    let destOffset = intersection.xz - constants.toroidalUpdatePlayerWorldPos.xy;
    let destCoord = int2(destOffset / causticTexelWorldSize) + int2(WATER_CAUSTIC_MAP_RES / 2);
    if (
      destCoord.x < 0 || destCoord.x >= WATER_CAUSTIC_MAP_RES ||
      destCoord.y < 0 || destCoord.y >= WATER_CAUSTIC_MAP_RES)
    {
      continue;
    }

    var prev: uint;
    InterlockedAdd(accum[destCoord.x + WATER_CAUSTIC_MAP_RES * destCoord.y], encoded, prev);
  }
}

[shader("fragment")]
func convert(
  texCoord: float2 : TEXCOORD,
  accum: StructuredBuffer<uint>) -> ConvertOutput
{
  static const float GAUSSIAN_R2[5] = {
    0.05448868f, 0.24420134f, 0.40261995f, 0.24420134f, 0.05448868f};

  let imCoord = int2(texCoord * float(WATER_CAUSTIC_MAP_RES));
  var total: float = 0.f;
  var tw: float = 0.f;
  for (var y: int = -2; y <= 2; ++y)
    for (var x: int = -2; x <= 2; ++x)
    {
      let w = GAUSSIAN_R2[x + 2] * GAUSSIAN_R2[y + 2];
      let rc = clamp(imCoord + int2(x, y), int2(0), int2(WATER_CAUSTIC_MAP_RES - 1));
      let val = float(accum[rc.x + WATER_CAUSTIC_MAP_RES * rc.y]) / 255.f;
      total += val * w;
      tw += w;
    }
  let colorgrade = total / tw;
  return ConvertOutput(float4(colorgrade, colorgrade, colorgrade, 1.f));
}
