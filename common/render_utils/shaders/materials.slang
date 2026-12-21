import constants;
import common;

struct Gbuf
{
  var albedo:       float4;
  var matdata:      float3;
  var normal:       float3;
  var transmission: float4;
}

struct OpaqueGbuf
{
  var albedo:       float3;
  var matdata:      float3;
  var normal:       float3;
}

interface IMaterial
{
  func getAlbedo(uv: float2) -> float4;
  func getMatdata(uv: float2) -> float3;
  func getNormal(uv: float2, n: float3, t: float4) -> float3;
  func getTransmission(uv: float2, albedo: float4) -> float4;

  func getAlbedoLod(uv: float2, lod: float) -> float4;
  func getMatdataLod(uv: float2, lod: float) -> float3;
  func getNormalLod(uv: float2, lod: float, n: float3, t: float4) -> float3;
  func getTransmissionLod(uv: float2, lod: float, albedo: float4) -> float4;

  func getGbuf(uv: float2, n: float3, t: float4) -> Gbuf;
}

func sample_mat_tex<T: ITexelElement, let EXP_LOD: bool = false>(tsmp: TexSmpIdPair, uv: float2, lod: float) -> T
{
  if (tsmp == TexSmpIdPair.INVALID)
    return T(T.Element(1.f));
  if (EXP_LOD)
    return BindlessSampler2D<T>(tsmp).sampleLevel(uv, lod);
  else
    return BindlessSampler2D<T>(tsmp).sample(uv);
}

func get_mat_albedo<let EXP_LOD: bool = false>(mat: Material, uv: float2, lod: float) -> float4
{
  var surfaceColor: float4 = {};
  if (mat.mat == MaterialType.PBR)
  {
    surfaceColor = dequantize4fcol(mat.baseColorFactor);
    surfaceColor *= sample_mat_tex<float4, EXP_LOD>(mat.baseColorTexSmp, uv, lod);
  }
  else if (mat.mat == MaterialType.DIFFUSE)
  {
    surfaceColor = dequantize4fcol(mat.diffuseColorFactor);
    surfaceColor *= sample_mat_tex<float4, EXP_LOD>(mat.diffuseTexSmp, uv, lod);
  }
  return surfaceColor;
}

func get_mat_matdata<let EXP_LOD: bool = false>(mat: Material, uv: float2, lod: float) -> float3
{
  var materialData: float3 = {};
  if (mat.mat == MaterialType.PBR)
  {
    var metalness: float = mat.metalnessFactor;
    var roughness: float = mat.roughnessFactor;

    let mr = sample_mat_tex<float2, EXP_LOD>(mat.metalnessRoughnessTexSmp, uv, lod);
    metalness *= mr.x;
    roughness *= mr.y;

    materialData = float3(float(MaterialType.PBR), metalness, roughness);
  }
  else if (mat.mat == MaterialType.DIFFUSE)
  {
    var specularColor: float3 = dequantize4fcol(mat.specularFactor).xyz;
    var glossiness: float = mat.glossinessFactor;

    let specGlossPacked = sample_mat_tex<float4, EXP_LOD>(mat.specularGlossinessTexSmp, uv, lod);
    specularColor *= specGlossPacked.xyz;
    glossiness *= specGlossPacked.w;

    materialData = float3(
      float(MaterialType.DIFFUSE),
      asfloat(quantize4fcol(float4(specularColor, 0.f))),
      glossiness);
  }
  return materialData;
}

func get_mat_normal<let EXP_LOD: bool = false>(mat: Material, n: float3, t: float4, uv: float2, lod: float) -> float3
{
  var normal: float3 = {};
  if (mat.normalTexSmp != TexSmpIdPair.INVALID)
  {
    let norm = normalize(n);
    let sampledNormal =
      2.f * sample_mat_tex<float3, EXP_LOD>(mat.normalTexSmp, uv, lod) - 1.f;

    let tang = t.xyz;
    let ptang = normalize(tang - norm * dot(tang, norm));
    let bitang = cross(norm, ptang) * t.w;

    normal = normalize(
      sampledNormal.x * ptang + sampledNormal.y * bitang + sampledNormal.z * norm);
  }
  else
  {
    normal = normalize(n);
  }
  return normal;
}

func get_mat_transmission<let EXP_LOD: bool = false>(mat: Material, uv: float2, lod: float) -> float4
{
  var transmissionParams = float4(1.f, 1.f, 1.f, 0.f);
  if (mat.diffuseTransmissionFactor > EPSILON)
  {
    var transFactor: float = mat.diffuseTransmissionFactor;
    var transColor: float3 = dequantize4fcol(mat.diffuseTransmissionColorFactor).xyz;
    transFactor *= sample_mat_tex<float, EXP_LOD>(mat.diffuseTransmissionTexSmp, uv, lod);
    transColor *= sample_mat_tex<float3, EXP_LOD>(mat.diffuseTransmissionColorTexSmp, uv, lod);
    transmissionParams = float4(transColor, transFactor);
  }
  return transmissionParams;
}

extension Material : IMaterial
{
  func getAlbedo(uv: float2) -> float4
  {
    return get_mat_albedo<false>(this, uv, 0.f);
  }

  func getMatdata(uv: float2) -> float3
  {
    return get_mat_matdata<false>(this, uv, 0.f);
  }

  func getNormal(uv: float2, n: float3, t: float4) -> float3
  {
    return get_mat_normal<false>(this, n, t, uv, 0.f);
  }

  func getTransmission(uv: float2, albedo: float4) -> float4
  {
    return get_mat_transmission<false>(this, uv, 0.f);
  }

  func getAlbedoLod(uv: float2, lod: float) -> float4
  {
    return get_mat_albedo<true>(this, uv, lod);
  }

  func getMatdataLod(uv: float2, lod: float) -> float3
  {
    return get_mat_matdata<true>(this, uv, lod);
  }

  func getNormalLod(uv: float2, lod: float, n: float3, t: float4) -> float3
  {
    return get_mat_normal<true>(this, n, t, uv, lod);
  }

  func getTransmissionLod(uv: float2, lod: float, albedo: float4) -> float4
  {
    return get_mat_transmission<true>(this, uv, lod);
  }

  func getGbuf(uv: float2, n: float3, t: float4) -> Gbuf
  {
    let albedo = getAlbedo(uv);
    return Gbuf(albedo, getMatdata(uv), getNormal(uv, n, t), getTransmission(uv, albedo));
  }

  func getGbufLod(uv: float2, lod: float, n: float3, t: float4) -> Gbuf
  {
    let albedo = getAlbedoLod(uv, lod);
    return Gbuf(albedo, getMatdataLod(uv, lod), getNormalLod(uv, lod, n, t), getTransmissionLod(uv, lod, albedo));
  }

  func getOpaqueGbuf(uv: float2, n: float3, t: float4) -> OpaqueGbuf
  {
    return OpaqueGbuf(getAlbedo(uv).xyz, getMatdata(uv), getNormal(uv, n, t));
  }

  func getOpaqueGbufLod(uv: float2, lod: float, n: float3, t: float4) -> OpaqueGbuf
  {
    return OpaqueGbuf(getAlbedoLod(uv, lod).xyz, getMatdataLod(uv, lod), getNormalLod(uv, lod, n, t));
  }
}

struct MaterialData
{
  StructuredBuffer<Material> mats;
  
  static const Material INVALID_MAT = Material(
    MaterialType(0),

    TexSmpIdPair.INVALID,
    MaterialColor(0xFF00FF),
    0.f,
    0.f,
    TexSmpIdPair.INVALID,
    TexSmpIdPair.INVALID,

    MaterialColor(0xFF00FF),
    MaterialColor(0),
    0.f,
    TexSmpIdPair.INVALID,
    TexSmpIdPair.INVALID,

    0.f,
    MaterialColor(0),
    TexSmpIdPair.INVALID,
    TexSmpIdPair.INVALID,

    TexSmpIdPair.INVALID,
    0.f);

  func get(id: MaterialId) -> Material
  {
    if (id >= mats.getElementCount())
      return INVALID_MAT;
    return mats[uint(id)];
  }
}
