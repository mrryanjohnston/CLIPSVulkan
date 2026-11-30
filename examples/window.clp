; examples/window.clp -- the steps that each window example has in common:
; the window, the instance, the device, the swapchain, the render pass and
; the 2 halves of a frame. examples/triangle.bat shows the same steps with
; no helper file.
;
; CLIPSVulkan draws in the window. An other library makes it, and 1 of 2
; files has the steps of that library:
;
;   examples/window-x11.clp       CLIPSX11 makes the window on an X display
;   examples/window-wayland.clp   CLIPSWayland makes it on a Wayland compositor
;
; An example loads the file of the window library that its program holds,
; and then this file:
;
;   (load* (if (member$ wayland-connect (get-function-list))
;     then "examples/window-wayland.clp" else "examples/window-x11.clp"))
;   (load* "examples/window.clp")
;
; Each of the 2 files has the globals ?*display*, ?*window*, ?*width*,
; ?*height* and ?*resized*, and these functions:
;
;   (window-make ?title ?width ?height)          makes the window
;   (window-keycode ?name)                       the code that a key event has for a key
;   (window-event)                               the next event, or an empty multifield
;   (window-surface-extension)                   the name of the surface extension of Vulkan
;   (window-surface ?instance)                   makes the surface of the window
;   (window-destroy)                             closes the window and the connection
;
; This file has the steps of Vulkan:
;
;   (window-open ?title ?width ?height ?depth)   makes each object; ?depth is TRUE for a depth buffer
;   (window-begin-frame ?red ?green ?blue)       starts a frame; gives the command buffer, or FALSE
;   (window-end-frame)                           ends the frame and shows it
;   (window-close)                               destroys each object
;
; The files have no loop for the frames or for the events. The rules of an
; example call (window-event), (window-begin-frame) and (window-end-frame).
;
; An example makes its own pipelines and buffers with the gpu- functions
; at the end of this file, and it destroys them before (window-close).

(defglobal
  ?*frames* = 0
  ?*instance* = nil ?*surface* = nil ?*physical* = nil ?*family* = 0
  ?*device* = nil ?*queue* = nil
  ?*format* = nil ?*depth-format* = nil
  ?*depth-image* = nil ?*depth-memory* = nil ?*depth-view* = nil
  ?*swapchain* = nil ?*views* = (create$) ?*framebuffers* = (create$)
  ?*pass* = nil ?*pool* = nil ?*commands* = nil
  ?*image-ready* = nil ?*frame-ready* = nil ?*frame-done* = nil
  ?*image-index* = 0)

;;; ------------------------------------------------------------------------
;;; The instance, the surface and the device
;;; ------------------------------------------------------------------------

(deffunction window-family (?physical)
  "the index of the first queue family that draws and shows pictures on the surface, or FALSE"
  (bind ?index 0)
  (foreach ?family (vulkan-get-physical-device-queue-family-properties ?physical)
    (if (and (member$ VK_QUEUE_GRAPHICS_BIT (vulkan-get ?family queueFlags))
             (vulkan-get-physical-device-surface-support-khr ?physical ?index ?*surface*))
     then (return ?index))
    (bind ?index (+ ?index 1)))
  FALSE)

(deffunction window-device (?title)
  "makes the instance, the surface of the window, and the device with its queue"
  (bind ?*instance* (vulkan-create-instance
    (vulkan-new VkInstanceCreateInfo
      pApplicationInfo (vulkan-new VkApplicationInfo pApplicationName ?title apiVersion (vulkan-api-version 1 0))
      ppEnabledExtensionNames (create$ "VK_KHR_surface" (window-surface-extension)))))
  (if (not ?*instance*) then (window-fail (str-cat "no instance: " (vulkan-result))))
  (bind ?*surface* (window-surface ?*instance*))
  (if (not ?*surface*) then (window-fail (str-cat "no surface: " (vulkan-result))))
  (foreach ?physical (vulkan-enumerate-physical-devices ?*instance*)
    (bind ?family (window-family ?physical))
    (if (and (eq ?*physical* nil) (neq ?family FALSE)) then
      (bind ?*physical* ?physical)
      (bind ?*family* ?family)))
  (if (eq ?*physical* nil) then (window-fail "no device can draw in the window"))
  (bind ?*device* (vulkan-create-device ?*physical*
    (vulkan-new VkDeviceCreateInfo
      pQueueCreateInfos (vulkan-new VkDeviceQueueCreateInfo queueFamilyIndex ?*family* pQueuePriorities (create$ 1.0))
      ppEnabledExtensionNames (create$ "VK_KHR_swapchain"))))
  (bind ?*queue* (vulkan-get-device-queue ?*device* ?*family* 0)))

(deffunction window-formats (?depth)
  "selects the format of the pictures, and the format of the depth buffer when the example has one"
  (bind ?formats (vulkan-get-physical-device-surface-formats-khr ?*physical* ?*surface*))
  (bind ?*format* (nth$ 1 ?formats))
  (foreach ?format ?formats
    (if (eq (vulkan-get ?format format) VK_FORMAT_B8G8R8A8_UNORM) then (bind ?*format* ?format)))
  (bind ?*depth-format* nil)
  (if ?depth then
    (foreach ?format (create$ VK_FORMAT_D32_SFLOAT VK_FORMAT_D16_UNORM)
      (if (and (eq ?*depth-format* nil)
               (member$ VK_FORMAT_FEATURE_DEPTH_STENCIL_ATTACHMENT_BIT
                 (vulkan-get (vulkan-get-physical-device-format-properties ?*physical* ?format) optimalTilingFeatures)))
       then (bind ?*depth-format* ?format)))))

;;; ------------------------------------------------------------------------
;;; The render pass and the swapchain
;;; ------------------------------------------------------------------------

(deffunction window-render-pass ()
  "a pass with 1 color attachment, and 1 depth attachment when the example has a depth buffer"
  (bind ?attachments (create$
    (vulkan-new VkAttachmentDescription
      format (vulkan-get ?*format* format)
      samples VK_SAMPLE_COUNT_1_BIT
      loadOp VK_ATTACHMENT_LOAD_OP_CLEAR
      storeOp VK_ATTACHMENT_STORE_OP_STORE
      stencilLoadOp VK_ATTACHMENT_LOAD_OP_DONT_CARE
      stencilStoreOp VK_ATTACHMENT_STORE_OP_DONT_CARE
      initialLayout VK_IMAGE_LAYOUT_UNDEFINED
      finalLayout VK_IMAGE_LAYOUT_PRESENT_SRC_KHR)))
  (bind ?subpass (vulkan-new VkSubpassDescription
    pipelineBindPoint VK_PIPELINE_BIND_POINT_GRAPHICS
    pColorAttachments (vulkan-new VkAttachmentReference attachment 0 layout VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)))
  (bind ?stages (create$ VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT))
  (bind ?access (create$ VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT))
  (if (neq ?*depth-format* nil) then
    (bind ?attachments (create$ ?attachments
      (vulkan-new VkAttachmentDescription
        format ?*depth-format*
        samples VK_SAMPLE_COUNT_1_BIT
        loadOp VK_ATTACHMENT_LOAD_OP_CLEAR
        storeOp VK_ATTACHMENT_STORE_OP_DONT_CARE
        stencilLoadOp VK_ATTACHMENT_LOAD_OP_DONT_CARE
        stencilStoreOp VK_ATTACHMENT_STORE_OP_DONT_CARE
        initialLayout VK_IMAGE_LAYOUT_UNDEFINED
        finalLayout VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL)))
    (vulkan-set ?subpass pDepthStencilAttachment
      (vulkan-new VkAttachmentReference attachment 1 layout VK_IMAGE_LAYOUT_DEPTH_STENCIL_ATTACHMENT_OPTIMAL))
    (bind ?stages (create$ ?stages VK_PIPELINE_STAGE_EARLY_FRAGMENT_TESTS_BIT))
    (bind ?access (create$ ?access VK_ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT)))
  (bind ?*pass* (vulkan-create-render-pass ?*device*
    (vulkan-new VkRenderPassCreateInfo
      pAttachments ?attachments
      pSubpasses ?subpass
      pDependencies (vulkan-new VkSubpassDependency
        srcSubpass VK_SUBPASS_EXTERNAL
        dstSubpass 0
        srcStageMask ?stages
        dstStageMask ?stages
        dstAccessMask ?access)))))

(deffunction gpu-memory-type (?bits $?flags)
  "the index of the first memory type that the bits permit and that has each flag, or FALSE"
  (bind ?types (vulkan-get (vulkan-get-physical-device-memory-properties ?*physical*) memoryTypes))
  (loop-for-count (?i 0 (- (length$ ?types) 1))
    (if (and (= 1 (mod (div ?bits (integer (** 2 ?i))) 2))
             (subsetp ?flags (vulkan-get (nth$ (+ ?i 1) ?types) propertyFlags)))
     then (return ?i)))
  FALSE)

(deffunction window-depth-buffer ()
  "makes the image, the memory and the view of the depth buffer for the size of the window"
  (bind ?*depth-image* (vulkan-create-image ?*device*
    (vulkan-new VkImageCreateInfo
      imageType VK_IMAGE_TYPE_2D
      format ?*depth-format*
      extent (vulkan-new VkExtent3D width ?*width* height ?*height* depth 1)
      mipLevels 1
      arrayLayers 1
      samples VK_SAMPLE_COUNT_1_BIT
      tiling VK_IMAGE_TILING_OPTIMAL
      usage VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT
      sharingMode VK_SHARING_MODE_EXCLUSIVE
      initialLayout VK_IMAGE_LAYOUT_UNDEFINED)))
  (bind ?needs (vulkan-get-image-memory-requirements ?*device* ?*depth-image*))
  (bind ?*depth-memory* (vulkan-allocate-memory ?*device*
    (vulkan-new VkMemoryAllocateInfo
      allocationSize (vulkan-get ?needs size)
      memoryTypeIndex (gpu-memory-type (vulkan-get ?needs memoryTypeBits) VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT))))
  (vulkan-bind-image-memory ?*device* ?*depth-image* ?*depth-memory* 0)
  (bind ?*depth-view* (vulkan-create-image-view ?*device*
    (vulkan-new VkImageViewCreateInfo
      image ?*depth-image*
      viewType VK_IMAGE_VIEW_TYPE_2D
      format ?*depth-format*
      subresourceRange (vulkan-new VkImageSubresourceRange
        aspectMask VK_IMAGE_ASPECT_DEPTH_BIT levelCount 1 layerCount 1)))))

(deffunction window-swapchain ()
  "makes the swapchain for the size of the window, with 1 view and 1 framebuffer for each picture.
   Returns FALSE when the window has no area"
  (bind ?capabilities (vulkan-get-physical-device-surface-capabilities-khr ?*physical* ?*surface*))
  (bind ?extent (vulkan-get ?capabilities currentExtent))
  ; A surface with no size of its own has the width 0xFFFFFFFF. The size of the window is then the size.
  (if (= (vulkan-get ?extent width) 4294967295) then
    (bind ?extent (vulkan-new VkExtent2D width ?*width* height ?*height*)))
  (bind ?*width* (vulkan-get ?extent width))
  (bind ?*height* (vulkan-get ?extent height))
  (if (or (= ?*width* 0) (= ?*height* 0)) then (return FALSE))
  (bind ?count (+ 1 (vulkan-get ?capabilities minImageCount)))
  (bind ?maximum (vulkan-get ?capabilities maxImageCount))
  (if (and (> ?maximum 0) (> ?count ?maximum)) then (bind ?count ?maximum))
  (bind ?old ?*swapchain*)
  (bind ?*swapchain* (vulkan-create-swapchain-khr ?*device*
    (vulkan-new VkSwapchainCreateInfoKHR
      surface ?*surface*
      minImageCount ?count
      imageFormat (vulkan-get ?*format* format)
      imageColorSpace (vulkan-get ?*format* colorSpace)
      imageExtent ?extent
      imageArrayLayers 1
      imageUsage VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT
      imageSharingMode VK_SHARING_MODE_EXCLUSIVE
      preTransform (vulkan-get ?capabilities currentTransform)
      compositeAlpha VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR
      presentMode VK_PRESENT_MODE_FIFO_KHR
      clipped TRUE
      oldSwapchain ?old)))
  (if (neq ?old nil) then (vulkan-destroy-swapchain-khr ?*device* ?old))
  (if (not ?*swapchain*) then (window-fail (str-cat "no swapchain: " (vulkan-result))))
  (if (neq ?*depth-format* nil) then (window-depth-buffer))
  (bind ?*views* (create$))
  (bind ?*framebuffers* (create$))
  (foreach ?image (vulkan-get-swapchain-images-khr ?*device* ?*swapchain*)
    (bind ?view (vulkan-create-image-view ?*device*
      (vulkan-new VkImageViewCreateInfo
        image ?image
        viewType VK_IMAGE_VIEW_TYPE_2D
        format (vulkan-get ?*format* format)
        subresourceRange (vulkan-new VkImageSubresourceRange
          aspectMask VK_IMAGE_ASPECT_COLOR_BIT levelCount 1 layerCount 1))))
    (bind ?*views* (create$ ?*views* ?view))
    (bind ?attachments (create$ ?view))
    (if (neq ?*depth-format* nil) then (bind ?attachments (create$ ?view ?*depth-view*)))
    (bind ?*framebuffers* (create$ ?*framebuffers*
      (vulkan-create-framebuffer ?*device*
        (vulkan-new VkFramebufferCreateInfo
          renderPass ?*pass* pAttachments ?attachments width ?*width* height ?*height* layers 1)))))
  TRUE)

(deffunction window-destroy-views ()
  "destroys the framebuffers, the views and the depth buffer of the swapchain"
  (foreach ?framebuffer ?*framebuffers* (vulkan-destroy-framebuffer ?*device* ?framebuffer))
  (foreach ?view ?*views* (vulkan-destroy-image-view ?*device* ?view))
  (bind ?*framebuffers* (create$))
  (bind ?*views* (create$))
  (if (neq ?*depth-view* nil) then
    (vulkan-destroy-image-view ?*device* ?*depth-view*)
    (vulkan-destroy-image ?*device* ?*depth-image*)
    (vulkan-free-memory ?*device* ?*depth-memory*)
    (bind ?*depth-view* nil)))

(deffunction window-resize ()
  "makes the swapchain again after a change of the size of the window"
  (vulkan-device-wait-idle ?*device*)
  (window-destroy-views)
  (window-swapchain)
  (bind ?*resized* FALSE))

;;; ------------------------------------------------------------------------
;;; The frame
;;; ------------------------------------------------------------------------

(deffunction window-commands ()
  "1 command buffer, 2 semaphores and 1 fence for the frame"
  (bind ?*pool* (vulkan-create-command-pool ?*device*
    (vulkan-new VkCommandPoolCreateInfo
      flags VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT
      queueFamilyIndex ?*family*)))
  (bind ?*commands* (nth$ 1 (vulkan-allocate-command-buffers ?*device*
    (vulkan-new VkCommandBufferAllocateInfo
      commandPool ?*pool* level VK_COMMAND_BUFFER_LEVEL_PRIMARY commandBufferCount 1))))
  (bind ?*image-ready* (vulkan-create-semaphore ?*device* (vulkan-new VkSemaphoreCreateInfo)))
  (bind ?*frame-ready* (vulkan-create-semaphore ?*device* (vulkan-new VkSemaphoreCreateInfo)))
  (bind ?*frame-done* (vulkan-create-fence ?*device*
    (vulkan-new VkFenceCreateInfo flags VK_FENCE_CREATE_SIGNALED_BIT))))

(deffunction window-open (?title ?width ?height ?depth)
  "makes the window and each object of Vulkan that a frame needs"
  (window-make ?title ?width ?height)
  (window-device ?title)
  (window-formats ?depth)
  (window-render-pass)
  (window-swapchain)
  (window-commands))

(deffunction window-begin-frame (?red ?green ?blue)
  "starts a frame: waits for the last frame, gets a picture, and starts the render pass with a clear
   color, a viewport and a scissor for the full window. Returns the command buffer. Returns FALSE
   when the frame has no picture, for example after a change of the size of the window"
  (if ?*resized* then (window-resize))
  (if (or (= ?*width* 0) (= ?*height* 0)) then (return FALSE))
  (vulkan-wait-for-fences ?*device* (create$ ?*frame-done*) TRUE VK_WHOLE_SIZE)
  (bind ?*image-index* (vulkan-acquire-next-image-khr ?*device* ?*swapchain* VK_WHOLE_SIZE ?*image-ready* nil))
  (if (eq ?*image-index* FALSE) then
    (bind ?*resized* TRUE)
    (return FALSE))
  (vulkan-reset-fences ?*device* (create$ ?*frame-done*))
  (bind ?area (vulkan-new VkRect2D extent (vulkan-new VkExtent2D width ?*width* height ?*height*)))
  (bind ?clear (create$
    (vulkan-new VkClearValue color (vulkan-new VkClearColorValue float32 (create$ ?red ?green ?blue 1.0)))))
  (if (neq ?*depth-format* nil) then
    (bind ?clear (create$ ?clear
      (vulkan-new VkClearValue depthStencil (vulkan-new VkClearDepthStencilValue depth 1.0)))))
  (vulkan-reset-command-buffer ?*commands* 0)
  (vulkan-begin-command-buffer ?*commands* (vulkan-new VkCommandBufferBeginInfo))
  (vulkan-cmd-begin-render-pass ?*commands*
    (vulkan-new VkRenderPassBeginInfo
      renderPass ?*pass*
      framebuffer (nth$ (+ ?*image-index* 1) ?*framebuffers*)
      renderArea ?area
      pClearValues ?clear)
    VK_SUBPASS_CONTENTS_INLINE)
  (vulkan-cmd-set-viewport ?*commands* 0
    (vulkan-new VkViewport width (float ?*width*) height (float ?*height*) maxDepth 1.0))
  (vulkan-cmd-set-scissor ?*commands* 0 ?area)
  ?*commands*)

(deffunction window-end-frame ()
  "ends the render pass, gives the commands to the queue, and shows the picture"
  (vulkan-cmd-end-render-pass ?*commands*)
  (vulkan-end-command-buffer ?*commands*)
  (vulkan-queue-submit ?*queue*
    (vulkan-new VkSubmitInfo
      pWaitSemaphores (create$ ?*image-ready*)
      pWaitDstStageMask (create$ VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT)
      pCommandBuffers (create$ ?*commands*)
      pSignalSemaphores (create$ ?*frame-ready*))
    ?*frame-done*)
  (bind ?shown (vulkan-queue-present-khr ?*queue*
    (vulkan-new VkPresentInfoKHR
      pWaitSemaphores (create$ ?*frame-ready*)
      pSwapchains (create$ ?*swapchain*)
      pImageIndices (create$ ?*image-index*))))
  (if (or (eq ?shown FALSE) (eq ?shown VK_SUBOPTIMAL_KHR)) then (bind ?*resized* TRUE))
  (bind ?*frames* (+ ?*frames* 1)))

(deffunction window-limit-reached ()
  "TRUE when a test gave a number of frames in ?*frame-limit* and the window showed that number"
  (and (> ?*frame-limit* 0) (>= ?*frames* ?*frame-limit*)))

(deffunction window-close ()
  "destroys each object that window-open made. The window closes before the instance goes away:
   some drivers keep data for the display, and the instance releases the driver"
  (vulkan-device-wait-idle ?*device*)
  (vulkan-destroy-fence ?*device* ?*frame-done*)
  (vulkan-destroy-semaphore ?*device* ?*frame-ready*)
  (vulkan-destroy-semaphore ?*device* ?*image-ready*)
  (vulkan-destroy-command-pool ?*device* ?*pool*)
  (window-destroy-views)
  (vulkan-destroy-render-pass ?*device* ?*pass*)
  (vulkan-destroy-swapchain-khr ?*device* ?*swapchain*)
  (vulkan-destroy-device ?*device*)
  (vulkan-destroy-surface-khr ?*instance* ?*surface*)
  (window-destroy)
  (vulkan-destroy-instance ?*instance*))

;;; ------------------------------------------------------------------------
;;; Pipelines and buffers
;;; ------------------------------------------------------------------------

(deffunction gpu-shader (?path)
  "a shader module from a SPIR-V file"
  (bind ?code (vulkan-memory-file ?path))
  (if (not ?code) then (window-fail (str-cat ?path " does not open; run the example from the root of the library")))
  (vulkan-create-shader-module ?*device* (vulkan-new VkShaderModuleCreateInfo pCode ?code)))

(deffunction gpu-pipeline (?vertex-path ?fragment-path ?layout ?bindings ?attributes)
  "a pipeline that draws triangles in the render pass of the window. ?bindings and ?attributes are
   multifields of VkVertexInputBindingDescription and VkVertexInputAttributeDescription. The viewport
   and the scissor are dynamic. The pipeline tests the depth when the window has a depth buffer"
  (bind ?vertex (gpu-shader ?vertex-path))
  (bind ?fragment (gpu-shader ?fragment-path))
  (bind ?info (vulkan-new VkGraphicsPipelineCreateInfo
    pStages (create$
      (vulkan-new VkPipelineShaderStageCreateInfo stage VK_SHADER_STAGE_VERTEX_BIT module ?vertex pName "main")
      (vulkan-new VkPipelineShaderStageCreateInfo stage VK_SHADER_STAGE_FRAGMENT_BIT module ?fragment pName "main"))
    pVertexInputState (vulkan-new VkPipelineVertexInputStateCreateInfo
      pVertexBindingDescriptions ?bindings
      pVertexAttributeDescriptions ?attributes)
    pInputAssemblyState (vulkan-new VkPipelineInputAssemblyStateCreateInfo
      topology VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST)
    pViewportState (vulkan-new VkPipelineViewportStateCreateInfo viewportCount 1 scissorCount 1)
    pRasterizationState (vulkan-new VkPipelineRasterizationStateCreateInfo
      polygonMode VK_POLYGON_MODE_FILL
      cullMode VK_CULL_MODE_NONE
      frontFace VK_FRONT_FACE_COUNTER_CLOCKWISE
      lineWidth 1.0)
    pMultisampleState (vulkan-new VkPipelineMultisampleStateCreateInfo rasterizationSamples VK_SAMPLE_COUNT_1_BIT)
    pColorBlendState (vulkan-new VkPipelineColorBlendStateCreateInfo
      pAttachments (vulkan-new VkPipelineColorBlendAttachmentState
        colorWriteMask (create$ VK_COLOR_COMPONENT_R_BIT VK_COLOR_COMPONENT_G_BIT
                                VK_COLOR_COMPONENT_B_BIT VK_COLOR_COMPONENT_A_BIT)))
    pDynamicState (vulkan-new VkPipelineDynamicStateCreateInfo
      pDynamicStates (create$ VK_DYNAMIC_STATE_VIEWPORT VK_DYNAMIC_STATE_SCISSOR))
    layout ?layout
    renderPass ?*pass*
    subpass 0))
  (if (neq ?*depth-format* nil) then
    (vulkan-set ?info pDepthStencilState (vulkan-new VkPipelineDepthStencilStateCreateInfo
      depthTestEnable TRUE
      depthWriteEnable TRUE
      depthCompareOp VK_COMPARE_OP_LESS)))
  (bind ?pipeline (nth$ 1 (vulkan-create-graphics-pipelines ?*device* nil ?info)))
  ; The pipeline holds the code of the shaders. The modules are not necessary after this.
  (vulkan-destroy-shader-module ?*device* ?vertex)
  (vulkan-destroy-shader-module ?*device* ?fragment)
  (if (not ?pipeline) then (window-fail (str-cat "no pipeline: " (vulkan-result))))
  ?pipeline)

(deffunction gpu-buffer (?size $?usage)
  "a buffer in memory that the program can write. Returns the buffer, its device memory, and the
   block of memory that the program writes with vulkan-memory-write"
  (bind ?buffer (vulkan-create-buffer ?*device*
    (vulkan-new VkBufferCreateInfo size ?size usage ?usage sharingMode VK_SHARING_MODE_EXCLUSIVE)))
  (bind ?needs (vulkan-get-buffer-memory-requirements ?*device* ?buffer))
  (bind ?memory (vulkan-allocate-memory ?*device*
    (vulkan-new VkMemoryAllocateInfo
      allocationSize (vulkan-get ?needs size)
      memoryTypeIndex (gpu-memory-type (vulkan-get ?needs memoryTypeBits)
                        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))))
  (vulkan-bind-buffer-memory ?*device* ?buffer ?memory 0)
  (create$ ?buffer ?memory (vulkan-map-memory ?*device* ?memory 0 ?size 0)))

(deffunction gpu-destroy-buffer (?buffer)
  "destroys a buffer that gpu-buffer made. ?buffer is the multifield that gpu-buffer gave"
  (vulkan-unmap-memory ?*device* (nth$ 2 ?buffer))
  (vulkan-destroy-buffer ?*device* (nth$ 1 ?buffer))
  (vulkan-free-memory ?*device* (nth$ 2 ?buffer)))
