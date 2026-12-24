
add_library(render_utils
  QuadRenderer.cpp
  BboxRenderer.cpp
  PostfxRenderer.cpp
  Common.cpp
)

target_include_directories(render_utils PUBLIC ..)

# Allows C++ code to inlcude C++-GLSL compat
target_include_directories(render_utils INTERFACE shaders)
# Allow GLSL code to include helper files and compat
target_shader_include_directories(render_utils INTERFACE shaders)

target_link_libraries(render_utils PUBLIC etna glm::glm utils)

target_add_shaders_slang(render_utils
  SHADER shaders/bbox.slang bbox_vs bbox_fs
  SHADER shaders/debug_quad.slang postfx_vertex_main debug_quad_fragment_main
)
