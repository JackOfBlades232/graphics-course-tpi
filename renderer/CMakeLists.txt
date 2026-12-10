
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
  shaders/reset_terrain_chunk_height_bounds.comp
  shaders/generate_terrain_chunk_height_bounds.comp
  shaders/transfer_terrain_chunk_height_bounds.comp
  shaders/static_mesh.vert
  shaders/static_mesh.frag
  shaders/static_mesh_depth.vert
  shaders/tesshquad_mesh.vert
  shaders/tesshquad_mesh.tesc
  shaders/terrain_mesh.tese
  shaders/terrain_mesh.frag
  shaders/terrain_mesh_depth.tese
  shaders/water_mesh.tese
  shaders/water_mesh.frag
  shaders/grass_generate_clear_chunks.comp
  shaders/grass_generate_cull_chunks.comp
  shaders/grass_generate_sort_chunks.comp
  shaders/grass_generate_prepare_inst_command.comp
  shaders/grass_generate_instances.comp
  shaders/grass_mesh.vert
  shaders/grass_mesh.frag
  shaders/grass_mesh_no_prepass.frag
  shaders/grass_mesh_depth.vert
  shaders/grass_mesh_depth.frag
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
  SHADER shaders/terrain.slang tesshquad_vs tesshquad_hull terrain_domain terrain_fs
  SHADER shaders/terrain.slang tesshquad_vs tesshquad_hull terrain_domain_depth
)
