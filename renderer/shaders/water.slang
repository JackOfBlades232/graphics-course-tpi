import constants;
import common;
import tesshquad;
import clipmap;
import skybox;
import brdf;
import lighting;

struct TeOutput
{
  var pos:             float4 : SV_Position;
  var wPos:            float3 : POS;
  var wInitPlanarPos:  float3 : INITPOS;
  var screenTc:        float2 : TC;
  var shoreFoamFactor: float2 : FOAM;
}

struct FsOutput
{
  var color: float4;
  var motion: float3;
}

uniform let water: ConstantBuffer<WaterSourceData>;
uniform let constants: ConstantBuffer<Constants>;
uniform let viewParams: ConstantBuffer<ViewParams>;
uniform let viewData: StructuredBuffer<ViewData>;
uniform let skybox: ConstantBuffer<SkyboxSourceData>;
uniform let lights: ConstantBuffer<UniformLights>;
uniform let lightMats: StructuredBuffer<LightMatrices>;

uniform let displacement: Sampler2D<float3>[WATER_CASCADE_COUNT];
uniform let derivatives: Sampler2D<float4>[WATER_CASCADE_COUNT];
uniform let turbulence: Sampler2D<float>[WATER_CASCADE_COUNT];

uniform let caustics: Sampler2D<float>;

uniform let opaqueColor: Sampler2D<float3>;
uniform let opaqueDepth: Sampler2D<float>;
uniform let opaqueNormal: Sampler2D<float3>;

uniform let clipmap: Clipmap;

func shore_foam(
  depth: float, terrain_normal: float3,
  foamWidth: float, foam_frequency: float, foam_speed: float) -> float
{
  let shallow = pow(1.f - clamp(depth / foamWidth, 0.f, 1.f), water.shoreShallowPow);
  let steep = smoothstep(0.f, water.shoreSteepMaxCoeff, 1.f - terrain_normal.y);
  let phase = depth * foam_frequency + (constants.time + 1000.f) * foam_speed;
  let wash  = 0.5f + 0.5f * sin(phase);
  return shallow * (1.f - water.shoreSteepWeight + water.shoreSteepWeight * steep) * wash;
}

func sample_cascade_disp(world_planar_pos: float2, cid: uint) -> float3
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
  return displacement[cid].SampleLevel(uv, 0).xyz;
}

struct Cascade
{
  var dydx:       float;
  var dydz:       float;
  var dxdx:       float;
  var dzdz:       float;
  var turbulence: float;
};

func sample_cascade_surf(world_planar_pos: float2, cid: uint) -> Cascade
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
  let derivatives = derivatives[cid].Sample(uv);

  return Cascade(
    derivatives.x,
    derivatives.y,
    derivatives.z,
    derivatives.w,
    turbulence[cid].Sample(uv));
}

[shader("domain")]
[domain("quad")]
[partitioning("fractional_even")]
func water_domain(
  pc: PatchConstants,
  uv: float2 : SV_DomainLocation,
  patch: OutputPatch<VsOutput, 4>) -> TeOutput
{
  var teOut: TeOutput = {};

  let baseXZ = patch[0].pos.xz;
  let extentXZ = patch[2].pos.xz - baseXZ;

  let pointXZ = baseXZ + uv.xy * extentXZ;

  var disp = float3(0.f);

  for (uint cid = 0; cid < WATER_CASCADE_COUNT; ++cid)
    disp += sample_cascade_disp(pointXZ, cid);

  var shoreFoam: float = 0.f;

  if (water.hasShore)
  {
    let relTc = pointXZ - constants.toroidalUpdatePlayerWorldPos;
    let terrainHeight = clipmap.sampleGeom(relTc, constants.toroidalUpdatePlayerWorldPos);
    let terrainNormal = clipmap.sampleNormal(relTc, constants.toroidalUpdatePlayerWorldPos);
    let depth = max(water.waterLevel + disp.y - terrainHeight, 0.f);
    disp *= min(sqrt(depth / water.shoreDepth), 1.f);

    if (water.hasFoam)
    {
      shoreFoam =
        water.shoreCyclicFoamWeight * shore_foam(depth, terrainNormal, water.shoreCyclicFoamDepth, water.shoreCyclicFoamF, water.shoreCyclicFoamSpeed) +
        water.shorePermanentFoamWeight * shore_foam(depth, terrainNormal, water.shorePermanentFoamDepth, water.shorePermanentFoamF, 0.f);
    }
  }

  teOut.wPos = float3(pointXZ.x, water.waterLevel, pointXZ.y) + disp;
  teOut.wInitPlanarPos = pointXZ;
  teOut.shoreFoamFactor = shoreFoam;

  teOut.pos = mul(float4(teOut.wPos, 1.f), adjust_viewproj_mat(viewParams, viewData));

  teOut.screenTc = 0.5f * teOut.pos.xy / teOut.pos.w + 0.5f;

  return teOut;
}

[shader("fragment")]
func water_fs(teOut: TeOutput) -> FsOutput
{
  var output: FsOutput = {};

  var dydx: float = 0.f;
  var dydz: float = 0.f;
  var dxdx: float = 0.f;
  var dzdz: float = 0.f;
  var turbulence: float = 0.f;

  for (var cid: uint = 0; cid < WATER_CASCADE_COUNT; ++cid)
  {
    let data = sample_cascade_surf(teOut.wInitPlanarPos, cid);
    dydx += data.dydx;
    dydz += data.dydz;
    dxdx += data.dxdx;
    dzdz += data.dzdz;
    turbulence += data.turbulence;
  }

  let slope = float2(dydx / abs(1.f + dxdx), dydz / abs(1.f + dzdz));
  let wNormal = normalize(float3(-slope.x, 1.f, -slope.y));

  let viewVec = normalize(viewParams.viewPos - teOut.wPos);
  let viewPos = mul(float4(teOut.wPos, 1.f), viewParams.mView).xyz;

  let d = opaqueDepth.SampleLevel(teOut.screenTc, 0);
  let reconstructedPos = depth_and_tc_to_pos(max(d, 0.f), teOut.screenTc, viewParams.mInverseProjView);

  var waterRefractedLight: float3 = water.lightingSurfaceColor;
  
  if (water.hasRefraction)
  {
    waterRefractedLight = water.lightingRefractionColor;
    if (d > 0.f)
    {
      let refractedVector = refract_vector(-viewVec, wNormal, 1.333f);
      
      let linz = dot(teOut.wPos - viewParams.viewPos, viewParams.viewDir);
      let screenZ = linz + water.lightingRefractionScreen;

      let t = (screenZ - linz) / dot(refractedVector, viewParams.viewDir);
      let intersection = teOut.wPos + t * refractedVector;
      let instersectionNdc = adjust_viewproj_mat(viewParams, viewData) * float4(intersection, 1.f);
      let intersectionUv = (instersectionNdc.xy / instersectionNdc.w) * 0.5f + 0.5f;

      let distortedTc = clamp(intersectionUv, 0.f, 1.f);
      let dd = opaqueDepth.SampleLevel(distortedTc, 0);
      let distortedPos = depth_and_tc_to_pos(max(dd, 0.f), distortedTc, viewParams.mInverseProjView);
      let refractionTc = distortedPos.y < teOut.wPos.y ? distortedTc : teOut.screenTc;

      let refractionPos = distortedPos.y < teOut.wPos.y ? distortedPos : teOut.wPos;

      let rd = opaqueDepth.SampleLevel(refractionTc, 0);
      let rp = depth_and_tc_to_pos(max(rd, 0.f), refractionTc, viewParams.mInverseProjView);

      let depthDiff = teOut.wPos.y - rp.y; 
      let dist = length(viewParams.viewPos - rp);

      var rc: float3 = opaqueColor.SampleLevel(refractionTc, 0);

      if (water.hasCaustics)
      {
        var causticFadeout: float =
          smoothstep(0.f, 1.f,
            clamp(
              (water.lightingCausticsRenderDistance - dist) / water.lightingCausticsRenderFadeout,
              0.f, 1.f));

        let bgNormal = opaqueNormal.SampleLevel(refractionTc, 0);
        let slopeCoeff = bgNormal.y;
        causticFadeout *= smoothstep(0.f, 1.f, clamp((slopeCoeff - 0.1f) * 2.f, 0.f, 1.f));

        if (lights.directionalLightsCount > 0 && causticFadeout > 0.f)
        {
          let causticTexelWorldSize =
            float2(water.lightingCausticsTilelWorldSize / float(WATER_CAUSTIC_MAP_RES));
          let causticBody = 1.f - 2.f * water.lightingCausticsTileApronUvSize;
          let planarTOff = rp.xz - constants.toroidalUpdatePlayerWorldPos.xy;
          let cuv = frac(float2(0.5f) + (1.f / causticBody) * (planarTOff / causticTexelWorldSize / float2(WATER_CAUSTIC_MAP_RES)));
          let caustic = caustics.Sample(float2(water.lightingCausticsTileApronUvSize) + cuv * causticBody);
          rc = lerp(
            rc,
            lights.directionalLights[0].color *
              lights.directionalLights[0].intensity *
              water.lightingCausticsLightScale *
              rc,
            caustic * causticFadeout);
        }
      }

      waterRefractedLight = mix(
        rc,
        water.lightingRefractionColor,
        smoothstep(0.f, 1.f, clamp(depthDiff / water.lightingRefractionDepth, 0.f, 1.f)));
    }
  }

  // @NOTE: considered moving to scene, but nah, not really something to tweak
  let waterRoughness = 0.1f;

  var albedo: float3 = water.lightingSurfaceColor;
  var roughness: float = waterRoughness;
  var foamFactor: float = 0.f;

  if (water.hasFoam)
  {
    turbulence -= water.foamTurbulenceBaseline;
    turbulence -= teOut.shoreFoamFactor;
    foamFactor = smoothstep(0.f, 1.f, clamp(water.foamTurbulenceFadeout - turbulence, 0.f, 1.f));

    albedo = lerp(water.lightingSurfaceColor, water.lightingFoamColor, foamFactor);
    roughness = lerp(waterRoughness, water.foamRoughness, foamFactor);
  }

  var normal: float3 = wNormal;
  let enviDir = 2.f * normal * dot(viewVec, normal) - viewVec;

  let csmd = get_cascade_data_for_view_pos(viewPos, viewParams);

  var totSpec = float3(0.f);
  var totDiff = float3(0.f);

  var fresnel: float3;

  {
    var spec = float3(0.f);

    // @TODO: pull out
    let n = normal;
    let l = enviDir;
    let v = viewVec;

    let nn = normalize(n);
    let ll = normalize(l);
    let vv = normalize(v);
    let hh = normalize(ll + vv);
    let nv = max(dot(nn, vv), 0.f);
    let hv = max(dot(hh, vv), 0.f);

    let nlu = dot(nn, ll);
    let nl = max(nlu, 0.f);

    fresnel = conductor_frensel_shlick(float3(0.0615636836452032f), hv);
    spec = water.lightingSurfaceColor * fresnel;

    let enviColor = sample_skybox(enviDir, skybox, constants);
    totSpec += (1.f - foamFactor) * spec * enviColor;
  }

  let ambient = lerp(
    (1.f - fresnel) * waterRefractedLight,
    constants.ambientLightCoeff * get_envi_ambient_from_skybox(skybox, constants) * albedo,
    foamFactor);

  // @TODO: pull out
  for (var i: int = 0; i < lights.directionalLightsCount; ++i)
  {
    let ld = calculate_directional_light_data(
      i, teOut.wPos, csmd, constants.directionalLightShadowsTechnique,
      lights, constants, lightMats);
    var spec = float3(0.f);

    // @TODO: pull out
    let n = normal;
    let l = ld.direction;
    let v = viewVec;

    let nn = normalize(n);
    let ll = normalize(l);
    let vv = normalize(v);
    let hh = normalize(ll + vv);
    let nv = max(dot(nn, vv), 0.f);
    let hl = max(dot(hh, ll), 0.f);
    let hv = max(dot(hh, vv), 0.f);
    let nh = max(dot(nn, hh), 0.f);

    let nlu = dot(nn, ll);
    let nl = max(nlu, 0.f);

    if (nv < EPSILON || nl < EPSILON)
    {
      continue;
    }

    let a = roughness * roughness;
    let a2 = a * a;
    let f = conductor_frensel_shlick(vec3(0.0615636836452032f), hv);
    let spec_bsdf = float3(nl * specular_brdf(nl, nv, hl, hv, nh, a2));

    spec = f * spec_bsdf;

    totSpec += spec * ld.shadow * ld.intensity;

    if (foamFactor > 0.5f)
    {
      let diff_bsdf = float3(nl * diffuse_brdf());
      totDiff += 2.f * (foamFactor - 0.5f) * (1.f - f) * diff_bsdf * water.lightingFoamColor * ld.shadow * ld.intensity;
    }
  }

  // @TODO: point and spot lights?

  let debugMultiplier = get_csm_cascade_debug_multiplier(csmd, constants);

  let color = ambient + totSpec + totDiff;
  output.color = float4(debugMultiplier.xyz * color, 1.f);

  // @TODO: pull out
  let prevNdc = mul(float4(teOut.wPos, 1.f), adjust_prev_viewproj_mat(viewParams, viewData[0]));
  let prevNdcXy = prevNdc.xy / prevNdc.w;
  output.motion = calc_motion_vector(
    teOut.pos.xy,
    constants.mainTargetResolution,
    prevNdcXy,
    get_subpixel_uv_jitter(viewParams),
    viewParams.prevSubpixelUvJitter,
    constants.taaEmaCoeff);
  output.motion.z = 0.5f; // reactive mask

  return output;
}
