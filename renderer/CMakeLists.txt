
include(${PROJECT_SOURCE_DIR}/cmake/common.cmake)

add_executable(renderer
  main.cpp
  App.cpp
  Renderer.cpp
  WorldRenderer.cpp
)

target_link_libraries(renderer
  PRIVATE glfw etna glm::glm wsi gui scene render_utils render_components)

target_add_shaders(renderer
  shaders/clipmap_gen.comp
  shaders/static_mesh.vert
  shaders/static_mesh.frag
  shaders/static_mesh_depth.vert
  shaders/tesshquad_mesh.vert
  shaders/tesshquad_mesh.tesc
  shaders/water_mesh.tese
  shaders/water_mesh.frag
  shaders/water_time_indep_spectra_gen.comp
  shaders/water_time_indep_spectra_conjugate.comp
  shaders/water_time_spectra_gen.comp
  shaders/water_double_fft.comp
  shaders/water_extract_geodata.comp
  shaders/water_generate_caustic_map.comp
  shaders/water_clear_caustic_map.comp
  shaders/water_caustics_convert.frag
  shaders/quad.vert
)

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
)
