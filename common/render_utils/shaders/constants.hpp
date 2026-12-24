#pragma once

#ifdef __cplusplus
#include <glm/glm.hpp>
#define int2 glm::ivec2
#define int3 glm::ivec3
#define uint glm::uint
#define uint2 glm::uvec2
#define uint3 glm::uvec3
#define float float
#define float2 glm::vec2
#define float3 glm::vec3
#define float4 glm::vec4
#define float4x3 glm::mat4x3
#define float4x4 glm::mat4x4
#define bool glm::uint
#define
#endif

// @TODO: reuse, reorg fields, drop everything here, optional namespaces

// Materials
//

enum class MaterialType : uint
{
  PBR = 1,
  DIFFUSE = 2,
};

enum class TexId : uint16_t
{
  INVALID = uint16_t(-1)
};

enum class SmpId : uint16_t
{
  INVALID = uint16_t(-1)
};

enum class TexSmpIdPair : uint
{
  INVALID = uint(-1)
};

struct TexSmpIdPairUnpacked
{
  TexId tid;
  SmpId sid;
};

enum class MaterialId : uint
{
  INVALID = uint(-1)
};

enum class MaterialColor : uint
{
};

// @TODO add emission and occlusion
// @TODO pack at least somehow
struct Material
{
  MaterialType mat;

  // Common
  TexSmpIdPair normalTexSmp;

  // PBR
  MaterialColor baseColorFactor;
  float metalnessFactor;
  float roughnessFactor;
  TexSmpIdPair baseColorTexSmp;
  TexSmpIdPair metalnessRoughnessTexSmp;

  // Diffuse @NOTE: can be aliased w/ PBR
  MaterialColor diffuseColorFactor;
  MaterialColor specularFactor;
  float glossinessFactor;
  TexSmpIdPair diffuseTexSmp;
  TexSmpIdPair specularGlossinessTexSmp;

  // Diffuse transmission
  float diffuseTransmissionFactor;
  MaterialColor diffuseTransmissionColorFactor;
  TexSmpIdPair diffuseTransmissionTexSmp;
  TexSmpIdPair diffuseTransmissionColorTexSmp;

  TexSmpIdPair heightDisplacementTexSmp;
  float displacementCoeff;
};

// Lights
//

static const uint POINT_LIGHT_BUF_SIZE = 256;
static const uint SPOT_LIGHT_BUF_SIZE = 64;
static const uint DIRECTIONAL_LIGHT_BUF_SIZE = 1;

static const uint CSM_CASCADE_COUNT = 4;
static const uint CSM_CASCADE_RESOLUTION = 2048;
static const uint POINT_SM_RESOLUTION = 1024;
static const uint SPOT_SM_RESOLUTION = 1024;

static const float CSM_CORRIDOR_SIZE = 100.f;

// @TODO: make static_assert(CSM_CASCADE_COUNT <= 8); work

struct CascadeData
{
  TexSmpIdPair map;
  float minX, maxX, minY, maxY, minZ, maxZ; // View plane space
  uint pad1_;
};

struct PointLight
{
  float3 position;
  float range;
  float3 color;
  float intensity;
  TexSmpIdPair shadowmap;
  float pad0_, pad1_, pad2_;
};

struct SpotLight
{
  float3 position;
  TexSmpIdPair shadowmap;
  float3 direction;
  float range;
  float3 color;
  float intensity;
  float innerConeAngle;
  float outerConeAngle;
  float2 pad1;
};

struct DirectionalLight
{
  float3 direction;
  float pad0;
  float3 color;
  float intensity;
  CascadeData shadowmapCascades[CSM_CASCADE_COUNT];
};

struct UniformLights
{
  PointLight pointLights[POINT_LIGHT_BUF_SIZE];
  SpotLight spotLights[SPOT_LIGHT_BUF_SIZE];
  DirectionalLight directionalLights[DIRECTIONAL_LIGHT_BUF_SIZE];
  uint pointLightsCount;
  uint spotLightsCount;
  uint directionalLightsCount;
  uint pad_;
};

struct LightMatrices
{
  float4x4 pointLightMats[POINT_LIGHT_BUF_SIZE][6];
  float4x4 spotLightMats[SPOT_LIGHT_BUF_SIZE];
  float4x4 directionalLightMats[DIRECTIONAL_LIGHT_BUF_SIZE][CSM_CASCADE_COUNT];
};

enum class ShadowTechnique : uint
{
  SIMPLE = 0,
  PCF3X3,
  PCF5X5,
  PCF7X7,
  PCF9X9,

  // @TODO: VSM

  COUNT
};

// Scene
//

enum class ViewType : uint
{
  PERSPECTIVE = 0,
  ORTHO = 1
};

enum class CullingMode : uint
{
  PER_VERTEX = 0,
  SAT = 1
};

struct BBox
{
  float4 min;
  float4 max;
};

struct OBBox
{
  float3 center;
  float3 extents;
  float3 xAxis;
  float3 yAxis;
  float3 zAxis;
};

struct ViewFrustum
{
  float nearX;
  float nearY;
  float nearZ;
  float farZ;
};

struct ViewParams
{
  float4x4 mProjView;
  float4x4 mInverseProjView;
  float4x4 mView;
  float4x4 mInverseView;
  float4x4 mProj;
  float4x4 mPrevProjView;
  float4x4 mPrevView;
  float4x4 mPrevProj;
  ViewFrustum viewFrustum;
  ViewFrustum prevViewFrustum;
  float3 viewPos;
  float subpixelUvJitterX;
  float3 prevViewPos;
  float subpixelUvJitterY;
  float4 csmFrustumSplits[2];
  ViewType type;
  bool needDepthBounds;
  bool needReverseZ;
  uint pad2_;
  float2 prevSubpixelUvJitter;
  float2 pad3_;
  float3 viewDir;
  uint pad4_;
};

// Calculated on the GPU
struct ViewData
{
  uint minViewZOrderedUint;
  uint maxViewZOrderedUint;
  uint prevMinViewZOrderedUint;
  uint prevMaxViewZOrderedUint;
};

static const uint CALC_DEPTH_BOUNDS_ELEMS_PER_THREAD = 32;

// Draw
//

enum class InstanceFlags : uint
{
  TERRAIN_CHUNK = 0x1,
  VEGETATION = 0x2,
  WATER_CHUNK = 0x4
};

struct IndirectCommand
{
  uint indexCount;
  uint instanceCount;
  uint firstIndex;
  int vertexOffset;
  uint firstInstance;
};

struct IndirectDispatchCommand
{
  uint wgX;
  uint wgY;
  uint wgZ;
};

struct CullableInstance
{
  uint instId;
  MaterialId materialId;
  uint commandId;
  uint flags;
};

struct DrawableInstance
{
  uint instId;
  MaterialId materialId;
  uint commandId;
  uint flags;
  float minViewZ;
  float maxViewZ;
  uint pad1_, pad2_;
};

// SSAO
//

static const int SSAO_KERNEL_MAX_SIZE = 128;
static const int SSAO_BLUR_KERNEL_SIZE = 5;
static const int SSAO_BLUR_KERNEL_HS = (SSAO_BLUR_KERNEL_SIZE / 2);
static const int SSAO_BLUR_KERNEL_TSIZE = (SSAO_BLUR_KERNEL_SIZE * SSAO_BLUR_KERNEL_SIZE);
static const int SSAO_BLUR_KERNEL_TSIZE_V4 =
  ((SSAO_BLUR_KERNEL_TSIZE + (SSAO_BLUR_KERNEL_TSIZE & 1)) / 2);

struct SsaoConstData
{
  float4 ssaoKernel[SSAO_KERNEL_MAX_SIZE];
  float4 ssaoKernelRotations[SSAO_BLUR_KERNEL_TSIZE_V4];
};

// Weather
//

struct WeatherSourceData
{
  float2 windDirection;
  float windStrength;
  float fogRho0;
  float fogHBase;
  float fogHC;
  float fogShapeRngMin;
  float fogShapeRngMax;
  float fogShapeScale;
  float fogShapeWindInfluence;
  float fogShapeFadeoutStart;
  float fogShapeFadeoutSize;
  float fogInscatterC;
  float pad1_, pad2_, pad3_;
};

// Sky
//

struct SkyboxSourceData
{
  TexSmpIdPair cubemapTexSmp;
  uint pad1_, pad2_, pad3_;
};

// Fog
//

struct FogSourceData
{
  float3 color;
  float constantTransmittance;
};

// Tesshquad common data
//

struct TesshquadPushData
{
  uint firstLevelChunks;
  uint otherLevelsChunks;
  uint chunksLevelDim;
  uint chunkTessellationFactor;
  uint levelCount;
};

// Terrain
//

static const uint TERRAIN_MAX_DETAILS = 4;
static const uint TERRAIN_MAX_VEGETATION_TYPES = 4;

static const uint TERRAIN_DETAIL_USE_MASK_FLAG = 1;
static const uint TERRAIN_DETAIL_USE_RH_RANGE_FLAG = 1 << 1;

struct TerrainDetailRule
{
  float2 uvScale;
  float2 heightRange;
  uint splattingCompId;
  MaterialId matId;
  uint vegetationId;
  uint flags;
};

struct TerrainVegetationRule
{
  float height;
  float radius;
  float sparsenessRadius;
  uint templateBufferOffset;
  uint templateBufferSize;
  MaterialId matId;
  uint pad1_;
  uint pad2_;
};

struct TerrainSourceData
{
  TexSmpIdPair heightmapTexSmp;
  TexSmpIdPair splattingMaskTexSmp;

  uint noiseSeed;

  uint continentType;

  float3 rangeMin;
  uint detailCount;

  float3 rangeMax;
  uint vegetationTypeCount;

  float2 continentCircleCenter;
  float2 continentCircleInnerOuterRad;

  float continentOceanBottom;

  float pad1_, pad2_, pad3_;

  TerrainDetailRule details[TERRAIN_MAX_DETAILS];
  TerrainVegetationRule vegetationTypes[TERRAIN_MAX_VEGETATION_TYPES];
};

static const uint CLIPMAP_WORK_GROUP_SIZE = 128;

static const uint CLIPMAP_LEVEL_COUNT = 8;

static const uint CLIPMAP_RESOLUTION = 2048;
static const uint CLIPMAP_HALF_RESOLUTION = CLIPMAP_RESOLUTION / 2;
static const float CLIPMAP_EXTENT_STEP = 10.f;

#define CLIPMAP_LEVEL_WSIZE(level_) (CLIPMAP_EXTENT_STEP * float(1u << (level_)) * 2.f)
static const float CLIPMAP_L0_TEXELS_PER_WORLD_UNIT =
  float(CLIPMAP_RESOLUTION) / CLIPMAP_LEVEL_WSIZE(0);

static const uint TERRAIN_CHUNKS_LEVEL_DIM = 4;
static const uint TERRAIN_FIRST_LEVEL_CHUNKS = TERRAIN_CHUNKS_LEVEL_DIM * TERRAIN_CHUNKS_LEVEL_DIM;
static const uint TERRAIN_OTHER_LEVELS_CHUNKS =
  TERRAIN_FIRST_LEVEL_CHUNKS - (TERRAIN_FIRST_LEVEL_CHUNKS / 4);
static const uint TERRAIN_TOTAL_CHUNK_COUNT =
  TERRAIN_FIRST_LEVEL_CHUNKS + (CLIPMAP_LEVEL_COUNT - 1) * TERRAIN_OTHER_LEVELS_CHUNKS;

static const uint TERRAIN_CHUNK_TESSELLATION_FACTOR = 64;

static const uint TERRAIN_CHUNK_HBOUNDS_WORK_GROUP_DIM = 8;

static const float TERRAIN_DETAIL_LEVEL_FALLOFF = 0.1f;

static const uint TERRAIN_NO_SPLATTING_COMP = uint(-1);

static const float CLIMPAP_UPDATE_GRID_SIZE = CLIPMAP_LEVEL_WSIZE(CLIPMAP_LEVEL_COUNT - 1) /
  (TERRAIN_CHUNK_TESSELLATION_FACTOR * TERRAIN_CHUNKS_LEVEL_DIM);

static const float VEGETATION_CHUNK_SIZE = 5.f;
static const uint VEGETATION_GRID_EXTENT = 40;
static const uint VEGETATION_CHUNK_CULL_GROUP_DIM = 8;

static const uint VEGETATION_CHUNK_SORT_GROUP_DIM = 256;
static const uint VEGETATION_CHUNK_SORT_ELEMS_PER_GROUP = 8;
static const uint VEGETATION_CHUNK_SORT_MAX_COUNT =
  VEGETATION_CHUNK_SORT_GROUP_DIM * VEGETATION_CHUNK_SORT_ELEMS_PER_GROUP;

struct HeightBounds
{
  uint minZOrdUint;
  uint maxZOrdUint;
  uint pad1_, pad2_;
};

struct ChunkHeightBoundsData
{
  HeightBounds firstLevel[TERRAIN_FIRST_LEVEL_CHUNKS];
  HeightBounds otherLevels[CLIPMAP_LEVEL_COUNT - 1][TERRAIN_OTHER_LEVELS_CHUNKS];
};

// Water
//

static const uint WATER_CASCADE_COUNT = 3;
static const uint WATER_CASCADE_RES_POW = 8;
static const uint WATER_CASCADE_RES = (1 << WATER_CASCADE_RES_POW);

// 2 buffers per cascade -- (x, y, z, dXZ), (dYX, dYZ, dXX, dZZ)
static const uint WATER_FFT_BUFFER_COUNT = (2 * WATER_CASCADE_COUNT);

static const uint WATER_TESSHQUAD_LEVEL_COUNT = 8;
static const float WATER_TESSHQUAD_EXTENT_STEP = 10.f;

static const uint WATER_TESSHQUAD_CHUNKS_LEVEL_DIM = 4;
static const uint WATER_TESSHQUAD_FIRST_LEVEL_CHUNKS =
  (WATER_TESSHQUAD_CHUNKS_LEVEL_DIM * WATER_TESSHQUAD_CHUNKS_LEVEL_DIM);
static const uint WATER_TESSHQUAD_OTHER_LEVELS_CHUNKS =
  (WATER_TESSHQUAD_FIRST_LEVEL_CHUNKS - (WATER_TESSHQUAD_FIRST_LEVEL_CHUNKS / 4));
static const uint WATER_TESSHQUAD_TOTAL_CHUNK_COUNT =
  (WATER_TESSHQUAD_FIRST_LEVEL_CHUNKS +
   (WATER_CASCADE_COUNT - 1) * WATER_TESSHQUAD_OTHER_LEVELS_CHUNKS);

static const uint WATER_TESSHQUAD_CHUNK_TESSELLATION_FACTOR = 64;

static const uint WATER_CAUSTIC_MAP_RES = 1024;

static const uint WATER_WORKGROUP_DIM = 16;

struct WaterSourceData
{
  float waterLevel;
  float l0;
  float l1;
  float l2;

  float spectrumShallowCutoff;
  float spectrumDepth;
  float spectrumFetch;
  float spectrumScale;
  float spectrumGamma;
  float spectrumCascadeCutoffScale;

  float lightingRefractionDepth;
  float lightingRefractionScreen;

  float lightingCausticsProjectionFloorDepth;
  float lightingCausticsTilelWorldSize;
  float lightingCausticsTileApronUvSize;
  float lightingCausticsLightScale;
  float lightingCausticsRenderDistance;
  float lightingCausticsRenderFadeout;

  float shoreDepth;
  float shoreShallowPow;
  float shoreSteepMaxCoeff;
  float shoreSteepWeight;
  float shorePermanentFoamWeight;
  float shorePermanentFoamDepth;
  float shorePermanentFoamF;
  float shoreCyclicFoamWeight;
  float shoreCyclicFoamDepth;
  float shoreCyclicFoamF;
  float shoreCyclicFoamSpeed;

  float foamRoughness;
  float foamTurbulenceBaseline;
  float foamTurbulenceFadeout;

  float3 lightingSurfaceColor;

  bool hasShore;

  float3 lightingRefractionColor;

  bool hasRefraction;

  float3 lightingFoamColor;

  bool hasFoam;

  bool hasCaustics;

  uint pad0_, pad1_, pad2_;
};

struct WaterFFTPushConstants
{
  bool vert;
  bool invert; // for debuge
  bool scale;
  bool permute;
};

// Vegetation
//

static const uint GRASS_ID_BITS = 3;
static const uint GRASS_SF_BITS = (32 - GRASS_ID_BITS);
static const uint GRASS_ID_MASK = (((1 << GRASS_ID_BITS) - 1) << GRASS_SF_BITS);
static const uint GRASS_SF_MASK = ((1 << GRASS_SF_BITS) - 1);

static const float GRASS_SANK_PORTION = 0.15f;

struct GrassInstance
{
  float3 pos;
  uint idAndSf;
  float3 windOffset;
  uint dirQuantized;
  float3 prevWindOffset;
  uint pad0_;
};

// All global params
//

struct Constants
{
  float3 playerWorldPos;
  CullingMode cullingMode;

  float2 toroidalOffset;
  float2 toroidalUpdatePlayerWorldPos;

  float terrainNoiseRelHeightAmp;
  float terrainNoisePeriod;

  float vegetationRenderingDistance;
  float vegetationRenderingDropoffDistance;

  uint terrainFirstInstance;

  bool drawTerrainSplattedDetail;

  bool useSkybox;

  bool useTonemapping;
  bool useSharedMemForTonemapping;

  bool usePointLightShadows;
  bool useSpotLightShadows;
  bool useDirectionalLightShadows;

  ShadowTechnique pointLightShadowsTechnique;
  ShadowTechnique spotLightShadowsTechnique;
  ShadowTechnique directionalLightShadowsTechnique;

  bool drawCascadesInSolidColor;

  // @TODO: try getting exposure from histogram instead
  float acesExposure;

  float csmSplitLambda;
  float csmBlendingBeltSize;

  float padx_;

  float time;
  float dt;

  float pady_, padz_;

  float3 ambientLightCoeff;

  // HERE

  bool useSsao;
  bool useSkyboxForAmbient;

  uint ssaoLimitSamples;
  float ssaoRadius;
  float ssaoBias;

  float ssaoPower;

  float ssaoEmaCoeff;
  float ssaoDepthRejectionThreshold;

  bool ssaoConservativeTemporalCaching;

  bool ssaoDoTemporalAccum;

  uint ssaoTemporalAccumBacklog;
  bool ssaoForceDropHistory;

  uint frameNo;

  float2 mainTargetResolution;
  float2 mainTargetInverseResolution;

  bool gammaEncodeInTonemapping;
  bool fxaaAntialiasInSrgb;

  float taaEmaCoeff;

  bool waterEnabled;

  TexSmpIdPair blueNoiseTexSmp;

  int fogRaymarchSteps;
  int fogDistantSteps;
  float fogMaxStepSize;
  float fogSceneLightsScatterCoeff;

  float pad0_, pad1_, pad2_;

  WeatherSourceData weatherData;

  SsaoConstData ssaoData;
};

#ifdef __cplusplus
#undef int2
#undef int3
#undef uint
#undef uint2
#undef uint3
#undef float
#undef float2
#undef float3
#undef float4
#undef float4x3
#undef float4x4
#undef bool
#endif
