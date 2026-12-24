import constants;
import common;

uniform let water: ConstantBuffer<WaterSourceData>;
uniform let constants: ConstantBuffer<Constants>;

static const float G = 9.81f;

func comp_mult(a: float2, b: float2) -> float2
{
  return float2(a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x);
}

func bitrev_index(id: uint) -> uint
{
  let shift = 32 - WATER_CASCADE_RES_POW;
  return bitfield_reverse(id) >> shift;
}

func fetch_component(pack: float4, comp: uint) -> float2
{
  return comp == 0 ? pack.xy : pack.zw;
}

func comp_mult_double(a: float4, b: float4) -> float4
{
  return float4(
    a.x * b.x - a.y * b.y, a.x * b.y + a.y * b.x,
    a.z * b.z - a.w * b.w, a.z * b.w + a.w * b.z);
}

func comp_exp_double(theta: float) -> float4
{
  let single = float2(cos(theta), sin(theta));
  return float4(single, single);
}

func comp_conj_double(a: float4) -> float4
{
  return float4(a.x, -a.y, a.z, -a.w);
}

func get_blue_noise(uv: float2) -> float2
{
  return 2.f * BindlessSampler2D<float2>(constants.blueNoiseTexSmp).sampleLevel(uv, 0).xy - 1.f;
}

// Thanks to https://github.com/gasgiant/FFT-Ocean and his intellectual ancestors.

func dispersion(k: float, g: float, h: float) -> float
{
  return sqrt(g * k * tanh(min(k * h, water.spectrumShallowCutoff)));
}

func dispersion_ddk(k: float, g: float, h: float) -> float
{
  let th = tanh(min(k * h, water.spectrumShallowCutoff));
  let ch = cosh(k * h);
  return g * (h * k / ch / ch + th) / dispersion(k, g, h) / 2.f;
}

func tma(omega: float, g: float, h: float) -> float
{
  let omegaH = omega * sqrt(h / g);
  if (omegaH <= 1.f)
    return 0.5f * omegaH * omegaH;
  if (omegaH < 2.f)
    return 1.f - 0.5f * (2.f - omegaH) * (2.f - omegaH);
  return 1.f;
}

func jonswap_alpha(g: float, f: float, u: float) -> float
{
  return 0.076f * pow(g * f / u / u, -0.22f);
}

func jonswap_peak_omega(g: float, f: float, u: float) -> float
{
  return 22.f * pow(u * f / g / g, -0.33f);
}

func jonswap(omega: float, g: float, h: float, f: float, u: float, scale: float) -> float
{
  let peakOmega = jonswap_peak_omega(g, f, u);
  let alpha = jonswap_alpha(g, f, u);

  let sigma = omega <= peakOmega ? 0.07f : 0.09f;
  let r = exp(
    -(omega - peakOmega) * (omega - peakOmega) / 2.f / sigma / sigma / peakOmega / peakOmega);

  let oneOverOmega = 1.f / omega;
  let peakOmegaOverOmega = peakOmega / omega;
  return scale * tma(omega, g, h) * alpha * g * g * oneOverOmega *
    oneOverOmega * oneOverOmega * oneOverOmega * oneOverOmega *
    exp(-1.25f * peakOmegaOverOmega * peakOmegaOverOmega * peakOmegaOverOmega * peakOmegaOverOmega) *
    pow(abs(water.spectrumGamma), r);
}

func donlean_banner_beta_s(x: float) -> float
{
  if (x < 0.95f)
    return 2.61f * pow(abs(x), 1.3f);
  if (x < 1.6f)
    return 2.28f * pow(abs(x), -1.3f);
  let p = -0.4f + 0.8393f * exp(-0.567f * log(x * x));
  return pow(10.f, p);
}

func donlean_banner(theta: float, omega: float, g: float, f: float, u: float) -> float
{
  let peakOmega = jonswap_peak_omega(g, f, u);
  let betaS = donlean_banner_beta_s(omega / peakOmega);
  let sech = 1.f / cosh(betaS * theta);
  return betaS / 2.f / tanh(betaS * PI) * sech * sech;
}

[shader("compute")]
[numthreads(WATER_WORKGROUP_DIM, WATER_WORKGROUP_DIM, 1)]
func indep_spectra_gen(
  threadId: uint3 : SV_DispatchThreadID,
  wkTex: RWTexture2D<float4>[WATER_CASCADE_COUNT],
  spectraTex: RWTexture2D<float4>[WATER_CASCADE_COUNT])
{
  let cascade = threadId.z;
  if (cascade >= WATER_CASCADE_COUNT)
    return;

  let imSz = wkTex[cascade].getSize();
  let imCoord = int2(threadId.xy);
  let imUv = float2(imCoord) / float2(imSz);

  if (imCoord.x >= imSz.x || imCoord.y >= imSz.y)
    return;

  var l = 0.f;
  var minWavenumber = 0.0001f;
  var maxWavenumber = 9999.f;
  let l1b = water.spectrumCascadeCutoffScale * TWO_PI / water.l1;
  let l2b = water.spectrumCascadeCutoffScale * TWO_PI / water.l2;
  switch (cascade)
  {
  case 0:
    l = water.l0;
    maxWavenumber = l1b;
    break;
  case 1:
    l = water.l1;
    minWavenumber = l1b;
    maxWavenumber = l2b;
    break;
  case 2:
    l = water.l2;
    minWavenumber = l2b;
    break;
  default:
    break;
  }

  let offId = imCoord - (imSz / 2);
  let dk = TWO_PI / l;
  let k = dk * float2(offId);
  let wavenumber = length(k);
  let theta = atan2(k.y, k.x);

  let omega = dispersion(wavenumber, G, water.spectrumDepth);
  let ddkOmega = dispersion_ddk(wavenumber, G, water.spectrumDepth);

  let s =
    jonswap(omega, G, water.spectrumDepth, water.spectrumFetch, constants.weatherData.windStrength, water.spectrumScale) *
    donlean_banner(theta, omega, G, water.spectrumFetch, constants.weatherData.windStrength);

  let initialSpectrum = get_blue_noise(imUv) * sqrt(2.f * s * abs(ddkOmega) / wavenumber * dk * dk);

  if (wavenumber < minWavenumber || wavenumber > maxWavenumber)
  {
    wkTex[cascade][imCoord] = float4(k.x, 1.f, k.y, 0.f);
    spectraTex[cascade][imCoord] = float4(0.f);
  }
  else
  {
    wkTex[cascade][imCoord] = float4(k.x, 1.f / wavenumber, k.y, omega);
    spectraTex[cascade][imCoord] = float4(initialSpectrum, 0.f, 0.f);
  }
}

[shader("compute")]
[numthreads(WATER_WORKGROUP_DIM, WATER_WORKGROUP_DIM, 1)]
func indep_spectra_conjugate(
  threadId: uint3 : SV_DispatchThreadID,
  spectraTex: RWTexture2D<float4>[WATER_CASCADE_COUNT])
{
  let cascade = threadId.z;
  if (cascade >= WATER_CASCADE_COUNT)
    return;

  let imSz = spectraTex[cascade].getSize();
  let imCoord = int2(threadId.xy);

  if (imCoord.x >= imSz.x || imCoord.y >= imSz.y)
    return;

  let h0 = spectraTex[cascade][imCoord].xy;
  let h0minusK = spectraTex[cascade][min(imSz - imCoord, imSz - int2(1))].xy;

  spectraTex[cascade][imCoord] = float4(h0.x, h0.y, h0minusK.x, -h0minusK.y);
}

[shader("compute")]
[numthreads(WATER_WORKGROUP_DIM, WATER_WORKGROUP_DIM, 1)]
func spectra_gen(
  threadId: uint3 : SV_DispatchThreadID,
  dispDxzTex: RWTexture2D<float4>[WATER_CASCADE_COUNT],
  dYXdYZdXXdZZTex: RWTexture2D<float4>[WATER_CASCADE_COUNT],
  wkTex: Texture2D<float4>[WATER_CASCADE_COUNT],
  spectraTex: Texture2D<float4>[WATER_CASCADE_COUNT])
{
  let cascade = threadId.z;
  if (cascade >= WATER_CASCADE_COUNT)
    return;

  let imSz = wkTex[cascade].getSize();
  let imCoord = int2(threadId.xy);

  if (imCoord.x >= imSz.x || imCoord.y >= imSz.y)
    return;

  let wave = wkTex[cascade][imCoord];
  let phase = wave.w * (constants.time + 1000.f) * -sign(constants.weatherData.windDirection.x);
  let exponent = float2(cos(phase), sin(phase));
  let initSpectrum = spectraTex[cascade][imCoord];

  let h =
    comp_mult(initSpectrum.xy, exponent) +
    comp_mult(initSpectrum.zw, float2(exponent.x, -exponent.y));
  let ih = float2(-h.y, h.x);

  let displacementX = ih * wave.x * wave.y;
  let displacementY = h;
  let displacementZ = ih * wave.z * wave.y;

  let displacementXdX = -h * wave.x * wave.x * wave.y;
  let displacementYdX = ih * wave.x;
  let displacementZdX = -h * wave.x * wave.z * wave.y;

  let displacementYdZ = ih * wave.z;
  let displacementZdZ = -h * wave.z * wave.z * wave.y;

  dispDxzTex[cascade][imCoord] =
    float4(
      displacementX.x - displacementZ.y, displacementX.y + displacementZ.x,
      displacementY.x - displacementZdX.y, displacementY.y + displacementZdX.x);
  dYXdYZdXXdZZTex[cascade][imCoord] =
    float4(
      displacementYdX.x - displacementYdZ.y, displacementYdX.y + displacementYdZ.x,
      displacementXdX.x - displacementZdZ.y, displacementXdX.y + displacementZdZ.x);
}

groupshared float4 cache[2][WATER_CASCADE_RES];

[shader("compute")]
[numthreads(WATER_CASCADE_RES, 1, 1)]
func double_fft(
  groupId: uint3 : SV_GroupID,
  localId: uint3 : SV_GroupThreadID,
  buffers: RWTexture2D<float4>[WATER_FFT_BUFFER_COUNT],
  uniform params: WaterFFTPushConstants)
{
  let vert = params.vert;
  let inv = params.invert;
  let sclIn = params.scale && !inv;
  let prmIn = params.permute && !inv;
  let sclOut = params.scale && inv;
  let prmOut = params.permute && inv;

  // these all are same as global
  let lane = groupId.y;
  let bufferId = groupId.z;
  let kId = localId.x;

  if (bufferId >= WATER_FFT_BUFFER_COUNT || lane >= WATER_CASCADE_RES || kId >= WATER_CASCADE_RES)
    return;

  // Simple radix-2 cooley-tukey fully in shared mem/one wg.
  // We do 2 lanes in one go to avoid sync issues.

  let copyCursorBase = int2(lane, kId);
  let copyCursor = vert ? copyCursorBase : copyCursorBase.yx;

  // Read all elements to cache with bit-reverse index.
  var inp: float4 = buffers[bufferId][copyCursor];
  if (prmIn)
    inp *= ((lane + kId) % 2 == 0 ? 1.f : -1.f);
  if (sclIn)
    inp = inp / float(WATER_CASCADE_RES) / float(WATER_CASCADE_RES);
  cache[0][bitrev_index(kId)] = inp;

  GroupMemoryBarrierWithGroupSync();

  // Run FFT
  for (var shift: uint = 0; shift < WATER_CASCADE_RES_POW; ++shift)
  {
    let srcid = shift & 1;
    let dstid = ~shift & 1;

    let gsize = 2 << shift;
    let hsize = gsize / 2;
    let relid = kId % gsize;
    let basid = gsize * (kId / gsize);

    let lowid = basid + (relid % hsize);
    let uppid = lowid + hsize;

    // Conjugate cuz ifft
    let twiddleBase = comp_exp_double(-TWO_PI * float(relid) / float(gsize));
    let twiddle = inv ? comp_conj_double(twiddleBase) : twiddleBase;
    let res = cache[srcid][lowid] + comp_mult_double(twiddle, cache[srcid][uppid]);

    cache[dstid][kId] = res;

    GroupMemoryBarrierWithGroupSync();
  }

  // Store calculations back. No bit reversion needed.
  var result: float4 = cache[WATER_CASCADE_RES_POW & 1][kId];
  if (prmOut)
    result *= ((lane + kId) % 2 == 0 ? 1.f : -1.f);
  if (sclOut)
    result = result / float(WATER_CASCADE_RES) / float(WATER_CASCADE_RES);

  buffers[bufferId][copyCursor] = result;
}

[shader("compute")]
[numthreads(WATER_WORKGROUP_DIM, WATER_WORKGROUP_DIM, 1)]
func extract_geodata(
  threadId: uint3 : SV_DispatchThreadID,
  displacement: RWTexture2D<float3>[WATER_CASCADE_COUNT],
  derivatives: RWTexture2D<float4>[WATER_CASCADE_COUNT],
  turbulence: RWTexture2D<float>[WATER_CASCADE_COUNT],
  dispDxzTex: Texture2D<float4>[WATER_CASCADE_COUNT],
  dYXdYZdXXdZZTex: Texture2D<float4>[WATER_CASCADE_COUNT])
{
  let cascade = threadId.z;
  if (cascade >= WATER_CASCADE_COUNT)
    return;

  let imSz = dispDxzTex[cascade].getSize();
  let imCoord = int2(threadId.xy);

  if (imCoord.x >= imSz.x || imCoord.y >= imSz.y)
    return;

  let xzyDxz = dispDxzTex[cascade][imCoord];
  let dYXdYZdXXdZZ = dYXdYZdXXdZZTex[cascade][imCoord];

  let disp = float3(xzyDxz.x, xzyDxz.z, xzyDxz.y);
  let der = dYXdYZdXXdZZ;

  let j = (1.f + dYXdYZdXXdZZ.z) * (1.f + dYXdYZdXXdZZ.w) - xzyDxz.w * xzyDxz.w;
  let prevTurbulence = turbulence[cascade][imCoord];
  let integratedTurbulence = prevTurbulence + constants.dt * 0.5f / max(j, 0.5f);
  let newTurbulence = min(j, integratedTurbulence);

  displacement[cascade][imCoord] = disp;
  derivatives[cascade][imCoord] = der;
  turbulence[cascade][imCoord] = newTurbulence;
}
