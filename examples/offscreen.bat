; examples/offscreen.bat -- draws a triangle with no window. The picture is
; an image of 48 by 24 pixels in the memory of the device. The program
; copies the image to a buffer, reads the pixels, and prints 1 character
; for each pixel. The example needs a Vulkan driver. It needs no display.
; Run it from the root of the library:
;   vendor/clips/clips -f2 examples/offscreen.bat

(defglobal ?*width* = 48 ?*height* = 24)

(deffunction memory-type (?physical ?bits $?flags)
  "the index of the first memory type that the bits permit and that has each flag"
  (bind ?types (vulkan-get (vulkan-get-physical-device-memory-properties ?physical) memoryTypes))
  (loop-for-count (?i 0 (- (length$ ?types) 1))
    (if (and (= 1 (mod (div ?bits (integer (** 2 ?i))) 2))
             (subsetp ?flags (vulkan-get (nth$ (+ ?i 1) ?types) propertyFlags)))
     then (return ?i)))
  FALSE)

(deffunction graphics-family (?physical)
  "the index of the first queue family that draws"
  (bind ?index 0)
  (foreach ?family (vulkan-get-physical-device-queue-family-properties ?physical)
    (if (member$ VK_QUEUE_GRAPHICS_BIT (vulkan-get ?family queueFlags)) then (return ?index))
    (bind ?index (+ ?index 1)))
  FALSE)

(deffunction host-buffer (?physical ?device ?size ?usage)
  "a buffer in memory that the program can read and write: the buffer and its memory"
  (bind ?buffer (vulkan-create-buffer ?device
    (vulkan-new VkBufferCreateInfo size ?size usage ?usage sharingMode VK_SHARING_MODE_EXCLUSIVE)))
  (bind ?needs (vulkan-get-buffer-memory-requirements ?device ?buffer))
  (bind ?memory (vulkan-allocate-memory ?device
    (vulkan-new VkMemoryAllocateInfo
      allocationSize (vulkan-get ?needs size)
      memoryTypeIndex (memory-type ?physical (vulkan-get ?needs memoryTypeBits)
                        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))))
  (vulkan-bind-buffer-memory ?device ?buffer ?memory 0)
  (create$ ?buffer ?memory))

(deffunction show (?pixels)
  "prints the picture: # for a pixel of the triangle, and . for a pixel of the background"
  (loop-for-count (?y 0 (- ?*height* 1))
    (bind ?line "")
    ; A pixel is 4 bytes: red, green, blue and alpha. The background has no red and no green.
    (bind ?row (vulkan-memory-read ?pixels (* ?y ?*width* 4) uint8 (* ?*width* 4)))
    (loop-for-count (?x 0 (- ?*width* 1))
      (bind ?line (str-cat ?line
        (if (> (+ (nth$ (+ (* ?x 4) 1) ?row) (nth$ (+ (* ?x 4) 2) ?row)) 40) then "#" else "."))))
    (println ?line)))

(deffunction main ()
  (bind ?instance (vulkan-create-instance
    (vulkan-new VkInstanceCreateInfo
      pApplicationInfo (vulkan-new VkApplicationInfo pApplicationName "offscreen" apiVersion (vulkan-api-version 1 0)))))
  (if (not ?instance) then (println "offscreen: no instance: " (vulkan-result)) (return))
  (bind ?physical (nth$ 1 (vulkan-enumerate-physical-devices ?instance)))
  (bind ?family (graphics-family ?physical))
  (bind ?device (vulkan-create-device ?physical
    (vulkan-new VkDeviceCreateInfo
      pQueueCreateInfos (vulkan-new VkDeviceQueueCreateInfo queueFamilyIndex ?family pQueuePriorities (create$ 1.0)))))
  (bind ?queue (vulkan-get-device-queue ?device ?family 0))

  ; The image that the pass draws in, and that the program copies from.
  (bind ?extent (vulkan-new VkExtent3D width ?*width* height ?*height* depth 1))
  (bind ?image (vulkan-create-image ?device
    (vulkan-new VkImageCreateInfo
      imageType VK_IMAGE_TYPE_2D
      format VK_FORMAT_R8G8B8A8_UNORM
      extent ?extent
      mipLevels 1
      arrayLayers 1
      samples VK_SAMPLE_COUNT_1_BIT
      tiling VK_IMAGE_TILING_OPTIMAL
      usage (create$ VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT VK_IMAGE_USAGE_TRANSFER_SRC_BIT)
      sharingMode VK_SHARING_MODE_EXCLUSIVE
      initialLayout VK_IMAGE_LAYOUT_UNDEFINED)))
  (bind ?needs (vulkan-get-image-memory-requirements ?device ?image))
  (bind ?image-memory (vulkan-allocate-memory ?device
    (vulkan-new VkMemoryAllocateInfo
      allocationSize (vulkan-get ?needs size)
      memoryTypeIndex (memory-type ?physical (vulkan-get ?needs memoryTypeBits) VK_MEMORY_PROPERTY_DEVICE_LOCAL_BIT))))
  (vulkan-bind-image-memory ?device ?image ?image-memory 0)
  (bind ?view (vulkan-create-image-view ?device
    (vulkan-new VkImageViewCreateInfo
      image ?image
      viewType VK_IMAGE_VIEW_TYPE_2D
      format VK_FORMAT_R8G8B8A8_UNORM
      subresourceRange (vulkan-new VkImageSubresourceRange aspectMask VK_IMAGE_ASPECT_COLOR_BIT levelCount 1 layerCount 1))))

  ; The pass leaves the image ready for the copy.
  (bind ?pass (vulkan-create-render-pass ?device
    (vulkan-new VkRenderPassCreateInfo
      pAttachments (vulkan-new VkAttachmentDescription
        format VK_FORMAT_R8G8B8A8_UNORM
        samples VK_SAMPLE_COUNT_1_BIT
        loadOp VK_ATTACHMENT_LOAD_OP_CLEAR
        storeOp VK_ATTACHMENT_STORE_OP_STORE
        stencilLoadOp VK_ATTACHMENT_LOAD_OP_DONT_CARE
        stencilStoreOp VK_ATTACHMENT_STORE_OP_DONT_CARE
        initialLayout VK_IMAGE_LAYOUT_UNDEFINED
        finalLayout VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL)
      pSubpasses (vulkan-new VkSubpassDescription
        pipelineBindPoint VK_PIPELINE_BIND_POINT_GRAPHICS
        pColorAttachments (vulkan-new VkAttachmentReference attachment 0 layout VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL)))))
  (bind ?framebuffer (vulkan-create-framebuffer ?device
    (vulkan-new VkFramebufferCreateInfo
      renderPass ?pass pAttachments (create$ ?view) width ?*width* height ?*height* layers 1)))

  ; The pipeline.
  (bind ?vertex (vulkan-create-shader-module ?device
    (vulkan-new VkShaderModuleCreateInfo pCode (vulkan-memory-file "examples/shaders/triangle.vert.spv"))))
  (bind ?fragment (vulkan-create-shader-module ?device
    (vulkan-new VkShaderModuleCreateInfo pCode (vulkan-memory-file "examples/shaders/triangle.frag.spv"))))
  (bind ?layout (vulkan-create-pipeline-layout ?device (vulkan-new VkPipelineLayoutCreateInfo)))
  (bind ?area (vulkan-new VkRect2D extent (vulkan-new VkExtent2D width ?*width* height ?*height*)))
  (bind ?pipeline (nth$ 1 (vulkan-create-graphics-pipelines ?device nil
    (vulkan-new VkGraphicsPipelineCreateInfo
      pStages (create$
        (vulkan-new VkPipelineShaderStageCreateInfo stage VK_SHADER_STAGE_VERTEX_BIT module ?vertex pName "main")
        (vulkan-new VkPipelineShaderStageCreateInfo stage VK_SHADER_STAGE_FRAGMENT_BIT module ?fragment pName "main"))
      pVertexInputState (vulkan-new VkPipelineVertexInputStateCreateInfo
        pVertexBindingDescriptions (vulkan-new VkVertexInputBindingDescription
          binding 0 stride 20 inputRate VK_VERTEX_INPUT_RATE_VERTEX)
        pVertexAttributeDescriptions (create$
          (vulkan-new VkVertexInputAttributeDescription location 0 binding 0 format VK_FORMAT_R32G32_SFLOAT offset 0)
          (vulkan-new VkVertexInputAttributeDescription location 1 binding 0 format VK_FORMAT_R32G32B32_SFLOAT offset 8)))
      pInputAssemblyState (vulkan-new VkPipelineInputAssemblyStateCreateInfo topology VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST)
      pViewportState (vulkan-new VkPipelineViewportStateCreateInfo
        pViewports (vulkan-new VkViewport width (float ?*width*) height (float ?*height*) maxDepth 1.0)
        pScissors ?area)
      pRasterizationState (vulkan-new VkPipelineRasterizationStateCreateInfo
        polygonMode VK_POLYGON_MODE_FILL cullMode VK_CULL_MODE_NONE frontFace VK_FRONT_FACE_CLOCKWISE lineWidth 1.0)
      pMultisampleState (vulkan-new VkPipelineMultisampleStateCreateInfo rasterizationSamples VK_SAMPLE_COUNT_1_BIT)
      pColorBlendState (vulkan-new VkPipelineColorBlendStateCreateInfo
        pAttachments (vulkan-new VkPipelineColorBlendAttachmentState
          colorWriteMask (create$ VK_COLOR_COMPONENT_R_BIT VK_COLOR_COMPONENT_G_BIT
                                  VK_COLOR_COMPONENT_B_BIT VK_COLOR_COMPONENT_A_BIT)))
      layout ?layout
      renderPass ?pass
      subpass 0))))

  ; The 3 corners: the position x y, and the color r g b.
  (bind ?vertices (host-buffer ?physical ?device 60 VK_BUFFER_USAGE_VERTEX_BUFFER_BIT))
  (bind ?memory (vulkan-map-memory ?device (nth$ 2 ?vertices) 0 60 0))
  (vulkan-memory-write ?memory 0 float
     0.01 -0.87   1.0 0.2 0.2
     0.83  0.81   0.2 1.0 0.2
    -0.81  0.81   1.0 1.0 0.2)
  (vulkan-unmap-memory ?device (nth$ 2 ?vertices))
  (bind ?bytes (* ?*width* ?*height* 4))
  (bind ?copy (host-buffer ?physical ?device ?bytes VK_BUFFER_USAGE_TRANSFER_DST_BIT))

  ; The commands: draw, and then copy the image to the buffer.
  (bind ?pool (vulkan-create-command-pool ?device (vulkan-new VkCommandPoolCreateInfo queueFamilyIndex ?family)))
  (bind ?commands (nth$ 1 (vulkan-allocate-command-buffers ?device
    (vulkan-new VkCommandBufferAllocateInfo
      commandPool ?pool level VK_COMMAND_BUFFER_LEVEL_PRIMARY commandBufferCount 1))))
  (vulkan-begin-command-buffer ?commands (vulkan-new VkCommandBufferBeginInfo))
  (vulkan-cmd-begin-render-pass ?commands
    (vulkan-new VkRenderPassBeginInfo
      renderPass ?pass
      framebuffer ?framebuffer
      renderArea ?area
      pClearValues (vulkan-new VkClearValue color (vulkan-new VkClearColorValue float32 (create$ 0.0 0.0 0.3 1.0))))
    VK_SUBPASS_CONTENTS_INLINE)
  (vulkan-cmd-bind-pipeline ?commands VK_PIPELINE_BIND_POINT_GRAPHICS ?pipeline)
  (vulkan-cmd-bind-vertex-buffers ?commands 0 (create$ (nth$ 1 ?vertices)) (create$ 0))
  (vulkan-cmd-draw ?commands 3 1 0 0)
  (vulkan-cmd-end-render-pass ?commands)
  (vulkan-cmd-copy-image-to-buffer ?commands ?image VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL (nth$ 1 ?copy)
    (vulkan-new VkBufferImageCopy
      imageSubresource (vulkan-new VkImageSubresourceLayers aspectMask VK_IMAGE_ASPECT_COLOR_BIT layerCount 1)
      imageExtent ?extent))
  (vulkan-end-command-buffer ?commands)
  (vulkan-queue-submit ?queue (vulkan-new VkSubmitInfo pCommandBuffers (create$ ?commands)) nil)
  (vulkan-queue-wait-idle ?queue)

  (bind ?pixels (vulkan-map-memory ?device (nth$ 2 ?copy) 0 ?bytes 0))
  (show ?pixels)
  (println "offscreen: the first pixel is " (implode$ (vulkan-memory-read ?pixels 0 uint8 4)))
  (vulkan-unmap-memory ?device (nth$ 2 ?copy))

  (vulkan-destroy-command-pool ?device ?pool)
  (vulkan-destroy-buffer ?device (nth$ 1 ?copy))
  (vulkan-free-memory ?device (nth$ 2 ?copy))
  (vulkan-destroy-buffer ?device (nth$ 1 ?vertices))
  (vulkan-free-memory ?device (nth$ 2 ?vertices))
  (vulkan-destroy-pipeline ?device ?pipeline)
  (vulkan-destroy-pipeline-layout ?device ?layout)
  (vulkan-destroy-shader-module ?device ?fragment)
  (vulkan-destroy-shader-module ?device ?vertex)
  (vulkan-destroy-framebuffer ?device ?framebuffer)
  (vulkan-destroy-render-pass ?device ?pass)
  (vulkan-destroy-image-view ?device ?view)
  (vulkan-destroy-image ?device ?image)
  (vulkan-free-memory ?device ?image-memory)
  (vulkan-destroy-device ?device)
  (vulkan-destroy-instance ?instance)
  (println "offscreen: done"))

(main)
(exit)
