
include(${PROJECT_SOURCE_DIR}/cmake/common.cmake)

add_executable(renderer
  main.cpp
  App.cpp
  Renderer.cpp
  WorldRenderer.cpp
)

target_link_libraries(renderer
  PRIVATE glfw etna glm::glm wsi gui scene render_utils render_components)

target_add_shaders_slang(renderer
  SHADER shaders/ssao.slang postfx_vertex_main ssao_generate
  SHADER shaders/ssao.slang postfx_vertex_main ssao_blur
  SHADER shaders/fog.slang fog_noise_pregen
  SHADER shaders/fog.slang fog_apply
  SHADER shaders/fog.slang fog_generate
  SHADER shaders/lighting.slang transfer_light_matrix
  SHADER shaders/gbuffer.slang postfx_vertex_main resolve
  SHADER shaders/mesh.slang main_vs main_fs
  SHADER shaders/mesh.slang depth_vs
  SHADER shaders/clipmap_gen.slang clipmap_gen
  SHADER shaders/clipmap_gen.slang reset_chunk_height_bounds
  SHADER shaders/clipmap_gen.slang generate_chunk_height_bounds
  SHADER shaders/clipmap_gen.slang transfer_chunk_height_bounds
  SHADER shaders/terrain.slang tesshquad_vs tesshquad_hull terrain_domain terrain_fs
  SHADER shaders/terrain.slang tesshquad_vs tesshquad_hull terrain_domain_depth
  SHADER shaders/grass_gen.slang clear_chunks
  SHADER shaders/grass_gen.slang cull_chunks
  SHADER shaders/grass_gen.slang sort_chunks
  SHADER shaders/grass_gen.slang prepare_inst_command
  SHADER shaders/grass_gen.slang gen_instances
  SHADER shaders/grass.slang main_vs main_fs
  SHADER shaders/grass.slang main_vs no_prepass_fs
  SHADER shaders/grass.slang depth_vs depth_fs
  SHADER shaders/water_gen.slang indep_spectra_gen
  SHADER shaders/water_gen.slang indep_spectra_conjugate
  SHADER shaders/water_gen.slang spectra_gen
  SHADER shaders/water_gen.slang double_fft
  SHADER shaders/water_gen.slang extract_geodata
  SHADER shaders/caustics.slang clear
  SHADER shaders/caustics.slang generate
  SHADER shaders/caustics.slang postfx_vertex_main convert
  SHADER shaders/water.slang tesshquad_vs tesshquad_hull water_domain water_fs
)
