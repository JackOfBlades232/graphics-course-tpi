#include "BboxRenderer.hpp"

#include <etna/GlobalContext.hpp>
#include <etna/Etna.hpp>
#include <etna/RenderTargetStates.hpp>
#include <etna/PipelineManager.hpp>
#include <etna/DescriptorSet.hpp>


BboxRenderer::BboxRenderer(CreateInfo info)
{
  programId = etna::get_program_id("bbox_renderer");

  if (programId == etna::ShaderProgramId::Invalid)
    programId = etna::create_program(
      "bbox_renderer", RENDER_UTILS_SLANG_SHADERS_ROOT "bbox.slang-bbox_vs-bbox_fs.escb");

  auto& pipelineManager = etna::get_context().getPipelineManager();
  pipeline = pipelineManager.createGraphicsPipeline(
    "bbox_renderer",
    {
      .inputAssemblyConfig = {.topology = vk::PrimitiveTopology::eLineList},
      .rasterizationConfig =
        {
          .lineWidth = 1.f,
        },
      .fragmentShaderOutput =
        {
          .colorAttachmentFormats = {info.format},
        },
    });
}

void BboxRenderer::render(
  vk::CommandBuffer cmd_buf,
  etna::RenderTargetState::RenderPassInfo&& rpi,
  const etna::Buffer& matrices,
  const etna::Buffer& instances,
  const etna::Buffer& bboxes,
  const etna::Buffer& constants,
  const etna::Buffer& view_params,
  uint32_t instance_count)
{
  auto programInfo = etna::get_shader_program(programId);
  auto set = etna::create_descriptor_set(
    cmd_buf,
    programInfo.dsetBuilder()
      .setBuf("instanceMatrices", matrices.genBinding())
      .setBuf("allInstances", instances.genBinding())
      .setBuf("bboxes", bboxes.genBinding())
      .setCbuf("constants", constants.genBinding())
      .setCbuf("viewParams", view_params.genBinding())
      .build());

  etna::RenderTargetState renderTargets{cmd_buf, std::move(rpi)};

  cmd_buf.bindPipeline(vk::PipelineBindPoint::eGraphics, pipeline.getVkPipeline());
  cmd_buf.bindDescriptorSets(
    vk::PipelineBindPoint::eGraphics, pipeline.getVkPipelineLayout(), 0, {set.getVkSet()}, {});

  cmd_buf.draw(24, instance_count, 0, 0);
}
