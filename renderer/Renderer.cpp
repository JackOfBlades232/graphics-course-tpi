#include "Renderer.hpp"

#include <etna/GlobalContext.hpp>
#include <etna/Etna.hpp>
#include <etna/RenderTargetStates.hpp>
#include <etna/PipelineManager.hpp>
#include <etna/Profiling.hpp>
#include <imgui.h>


Renderer::Renderer(glm::uvec2 res, const Config& config)
  : gpuWorkCount{2}
  , resolution{res}
  , cfg{config}
{
}

void Renderer::initVulkan(const char* app_name, std::span<const char*> instance_extensions)
{
  std::vector<const char*> instanceExtensions;

  for (auto ext : instance_extensions)
    instanceExtensions.push_back(ext);

  std::vector<const char*> deviceExtensions;
  deviceExtensions.push_back(VK_KHR_SWAPCHAIN_EXTENSION_NAME);

  vk::PhysicalDeviceShaderDemoteToHelperInvocationFeatures featuresDemoteToHelper{
    .shaderDemoteToHelperInvocation = true};
  vk::PhysicalDeviceVulkan11Features featuresVulkan11{
    .pNext = &featuresDemoteToHelper, .shaderDrawParameters = true};

  vk::PhysicalDeviceExtendedDynamicState2FeaturesEXT featuresExtDynState2{
    .pNext = &featuresVulkan11, .extendedDynamicState2 = true};

  vk::PhysicalDeviceDescriptorIndexingFeatures featuresDescIndexing{
    .pNext = &featuresExtDynState2,
    .shaderSampledImageArrayNonUniformIndexing = true,
    .descriptorBindingPartiallyBound = true,
    .descriptorBindingVariableDescriptorCount = true,
    .runtimeDescriptorArray = true};

  etna::initialize(etna::InitParams{
    .applicationName = app_name,
    .applicationVersion = VK_MAKE_VERSION(0, 1, 0),
    .instanceExtensions = instanceExtensions,
    .deviceExtensions = deviceExtensions,
    .features =
      vk::PhysicalDeviceFeatures2{
        .pNext = &featuresDescIndexing,
        .features =
          {.geometryShader = true,
           .tessellationShader = true,
           .multiDrawIndirect = true,
           .drawIndirectFirstInstance = true,
           .depthBiasClamp = true,
           .fillModeNonSolid = true}},
    .physicalDeviceIndexOverride = {},
    .numFramesInFlight = (uint32_t)gpuWorkCount.multiBufferingCount(),
    .generateBarriersAutomatically = true});
}

void Renderer::initFrameDelivery(vk::UniqueSurfaceKHR a_surface, ResolutionProvider res_provider)
{
  resolutionProvider = std::move(res_provider);

  auto& ctx = etna::get_context();

  commandManager = ctx.createPerFrameCmdMgr();

  window = ctx.createWindow(etna::Window::CreateInfo{
    .surface = std::move(a_surface),
  });

  auto [w, h] = window->recreateSwapchain(etna::Window::DesiredProperties{
    .resolution = {resolution.x, resolution.y},
    .vsync = useVsync,
    .autoGamma = true,
    .numFramesInFlight = (uint32_t)gpuWorkCount.multiBufferingCount()});

  resolution = {w, h};

  worldRenderer = std::make_unique<WorldRenderer>(gpuWorkCount, cfg);

  worldRenderer->allocateResources(resolution);
  worldRenderer->loadShaders();
  worldRenderer->setupPipelines(window->getCurrentFormat());

  guiRenderer = std::make_unique<ImGuiRenderer>(window->getCurrentFormat());
}

void Renderer::loadScene(std::filesystem::path path)
{
  worldRenderer->loadScene(path);
}

void Renderer::debugInput(const Keyboard& kb, const Mouse& ms, bool mouse_captured)
{
  worldRenderer->debugInput(kb, ms, mouse_captured);

  if (kb[KeyboardKey::kB] == ButtonState::Falling)
  {
    const int retval = std::system("cd " GRAPHICS_COURSE_ROOT "/build"
                                   " && cmake --build . --target renderer_slang_shaders"
                                   " && cmake --build . --target render_utils_slang_shaders"
                                   " && cmake --build . --target render_components_slang_shaders");
    if (retval != 0)
      spdlog::warn("Shader recompilation returned a non-zero return code!");
    else
    {
      ETNA_CHECK_VK_RESULT(etna::get_context().getDevice().waitIdle());
      etna::reload_shaders();
      worldRenderer->onShadersReloaded();
      spdlog::info("Successfully reloaded shaders!");
    }
  }
}

void Renderer::update(const FramePacket& packet)
{
  worldRenderer->update(packet);
}

void Renderer::drawFrame()
{
  ZoneScoped;

  {
    ZoneScopedN("drawGui");
    guiRenderer->nextFrame();
    ImGui::NewFrame();
    worldRenderer->drawGui();
    ImGui::Render();
  }

  auto currentCmdBuf = commandManager->acquireNext();

  etna::begin_frame();

  auto nextSwapchainImage = window->acquireNext();

  if (nextSwapchainImage)
  {
    auto [image, view, availableSem, readyForPresentSem] = *nextSwapchainImage;

    ETNA_CHECK_VK_RESULT(currentCmdBuf.begin(vk::CommandBufferBeginInfo{}));
    {
      ETNA_PROFILE_GPU(currentCmdBuf, renderFrame);

      worldRenderer->renderWorld(currentCmdBuf, image, view);

      {
        ImDrawData* pDrawData = ImGui::GetDrawData();
        guiRenderer->render(
          currentCmdBuf, {{0, 0}, {resolution.x, resolution.y}}, image, view, pDrawData);
      }

      etna::set_state(
        currentCmdBuf,
        image,
        vk::PipelineStageFlagBits2::eColorAttachmentOutput,
        {},
        vk::ImageLayout::ePresentSrcKHR,
        vk::ImageAspectFlagBits::eColor);

      etna::flush_barriers(currentCmdBuf);

      ETNA_READ_BACK_GPU_PROFILING(currentCmdBuf);
    }
    ETNA_CHECK_VK_RESULT(currentCmdBuf.end());

    gpuWorkCount.submit();
    auto renderingDone = commandManager->submit(
      std::move(currentCmdBuf), std::move(availableSem), std::move(readyForPresentSem));

    const bool presented = window->present(std::move(renderingDone), view);

    if (!presented)
      nextSwapchainImage = std::nullopt;
  }

  etna::end_frame();

  if (!nextSwapchainImage && resolutionProvider() != glm::uvec2{0, 0})
  {
    auto newResolution = resolutionProvider();
    auto [w, h] = window->recreateSwapchain(etna::Window::DesiredProperties{
      .resolution = {newResolution.x, newResolution.y},
      .vsync = useVsync,
      .autoGamma = true,
      .numFramesInFlight = (uint32_t)gpuWorkCount.multiBufferingCount()});

    if (resolution != glm::uvec2{w, h})
    {
      ETNA_CHECK_VK_RESULT(etna::get_context().getDevice().waitIdle());
      resolution = {w, h};
      worldRenderer->allocateResources(resolution);
      worldRenderer->setupPipelines(window->getCurrentFormat()); // Recreate PostfxRenderers
    }

    spdlog::info("Swapchain was recreated with resolution ({}, {})", w, h);
  }
}

Renderer::~Renderer()
{
  ETNA_CHECK_VK_RESULT(etna::get_context().getDevice().waitIdle());
}
