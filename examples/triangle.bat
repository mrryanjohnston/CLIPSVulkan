; examples/triangle.bat -- a triangle in a window. This example shows each
; step of a Vulkan program with no helper file: the window, the instance,
; the surface, the device, the swapchain, the render pass, the pipeline,
; the vertex buffer and the rules that draw each frame. The example ends
; when you press Escape or close the window. It makes a new swapchain when
; the size of the window changes.
;
; The example has no loop for the frames. Each frame is a sequence of
; rules, and the events of the window are facts. Refer to the rules at the
; end of this file.
;
; The example needs an X display, a Vulkan driver and a program that holds
; CLIPSVulkan and CLIPSX11. Run it from the root of the library:
;   vendor/clips/clips -f2 examples/triangle.bat
;
; The names of the Vulkan structures, of their members and of the enum
; entries are those of the Vulkan specification. The name of a command is
; the name of the specification in lower case with the prefix vulkan-:
; vkCreateInstance is vulkan-create-instance. A call gives the output of the
; command, or FALSE on an error.

; A test gives the number of frames in this global. 0 is for no limit.
(if (not (member$ frame-limit (get-defglobal-list))) then (build "(defglobal ?*frame-limit* = 0)"))

(defglobal
  ?*display* = nil ?*window* = nil
  ?*width* = 640 ?*height* = 480
  ?*instance* = nil ?*surface* = nil ?*physical* = nil ?*family* = 0
  ?*device* = nil ?*queue* = nil
  ?*format* = nil ?*swapchain* = nil ?*views* = (create$) ?*framebuffers* = (create$)
  ?*pass* = nil ?*layout* = nil ?*pipeline* = nil
  ?*vertices* = nil ?*vertex-memory* = nil
  ?*pool* = nil ?*commands* = nil
  ?*image-ready* = nil ?*frame-ready* = nil ?*frame-done* = nil)

;;; ------------------------------------------------------------------------
;;; The window. CLIPSX11 makes it. Vulkan gets the display and the window.
;;; ------------------------------------------------------------------------

(deffunction open-window (?title)
  "makes the window and asks for its key, size and close events"
  (bind ?*display* (x-open-display))
  (if (not ?*display*) then (println "triangle: no X display; set DISPLAY") (exit 1))
  (bind ?*window* (x-create-simple-window ?*display* (default-root-window ?*display*) 0 0 ?*width* ?*height* 0 0 0))
  (x-select-input ?*display* ?*window* StructureNotifyMask KeyPressMask)
  ; The window manager sends a ClientMessage event when the user closes the window.
  (x-change-property ?*display* ?*window* "WM_PROTOCOLS" "ATOM" 32 Replace
    (create$ (x-intern-atom ?*display* "WM_DELETE_WINDOW")))
  (x-store-name ?*display* ?*window* ?title)
  (x-map-window ?*display* ?*window*)
  (x-sync ?*display* FALSE))

(deffunction next-event ()
  "takes 1 event that waits and gives it in a short form: (key ?code), (close), (size ?width ?height),
   (other) for an event that the example does not use, or (none) when no event waits"
  (if (= 0 (x-pending ?*display*)) then (return (create$ none)))
  (bind ?event (x-next-event ?*display*))
  (switch (nth$ 2 ?event)
    ; The key code is the value before the last value of the event.
    (case KeyPress then (return (create$ key (nth$ (- (length$ ?event) 1) ?event))))
    ; The window manager sends this event when the user closes the window.
    (case ClientMessage then (return (create$ close)))
    (case ConfigureNotify then (return (create$ size (nth$ 10 ?event) (nth$ 11 ?event)))))
  (create$ other))

;;; ------------------------------------------------------------------------
;;; The instance, the surface and the device
;;; ------------------------------------------------------------------------

(deffunction make-vulkan-instance ()
  "makes the instance with the 2 extensions that a window of X needs"
  (bind ?*instance* (vulkan-create-instance
    (vulkan-new VkInstanceCreateInfo
      pApplicationInfo (vulkan-new VkApplicationInfo
        pApplicationName "triangle"
        apiVersion (vulkan-api-version 1 0))
      ppEnabledExtensionNames (create$ "VK_KHR_surface" "VK_KHR_xlib_surface"))))
  (if (not ?*instance*) then (println "triangle: no instance: " (vulkan-result)) (exit 1))
  ; The member dpy takes the external address that x-open-display gives.
  (bind ?*surface* (vulkan-create-xlib-surface-khr ?*instance*
    (vulkan-new VkXlibSurfaceCreateInfoKHR dpy ?*display* window ?*window*))))

(deffunction graphics-family (?physical)
  "the index of the first queue family that draws and shows pictures on the surface, or FALSE"
  (bind ?index 0)
  (foreach ?family (vulkan-get-physical-device-queue-family-properties ?physical)
    (if (and (member$ VK_QUEUE_GRAPHICS_BIT (vulkan-get ?family queueFlags))
             (vulkan-get-physical-device-surface-support-khr ?physical ?index ?*surface*))
     then (return ?index))
    (bind ?index (+ ?index 1)))
  FALSE)

(deffunction make-device ()
  "selects the first physical device that can show pictures on the surface, and makes the device"
  (foreach ?physical (vulkan-enumerate-physical-devices ?*instance*)
    (bind ?family (graphics-family ?physical))
    (if (and (eq ?*physical* nil) (neq ?family FALSE)) then
      (bind ?*physical* ?physical)
      (bind ?*family* ?family)))
  (if (eq ?*physical* nil) then (println "triangle: no device can draw in the window") (exit 1))
  (bind ?*device* (vulkan-create-device ?*physical*
    (vulkan-new VkDeviceCreateInfo
      pQueueCreateInfos (vulkan-new VkDeviceQueueCreateInfo
        queueFamilyIndex ?*family*
        pQueuePriorities (create$ 1.0))
      ppEnabledExtensionNames (create$ "VK_KHR_swapchain"))))
  (bind ?*queue* (vulkan-get-device-queue ?*device* ?*family* 0)))

;;; ------------------------------------------------------------------------
;;; The swapchain: the pictures that the window shows
;;; ------------------------------------------------------------------------

(deffunction surface-format ()
  "the first format of the surface with 8 bits for each color, or the first format"
  (bind ?formats (vulkan-get-physical-device-surface-formats-khr ?*physical* ?*surface*))
  (foreach ?format ?formats
    (if (eq (vulkan-get ?format format) VK_FORMAT_B8G8R8A8_UNORM) then (return ?format)))
  (nth$ 1 ?formats))

(deffunction make-render-pass ()
  "1 color attachment: the pass clears it, draws in it, and makes it ready for the window"
  (bind ?*pass* (vulkan-create-render-pass ?*device*
    (vulkan-new VkRenderPassCreateInfo
      pAttachments (vulkan-new VkAttachmentDescription
        format (vulkan-get ?*format* format)
        samples VK_SAMPLE_COUNT_1_BIT
        loadOp VK_ATTACHMENT_LOAD_OP_CLEAR
        storeOp VK_ATTACHMENT_STORE_OP_STORE
        stencilLoadOp VK_ATTACHMENT_LOAD_OP_DONT_CARE
        stencilStoreOp VK_ATTACHMENT_STORE_OP_DONT_CARE
        initialLayout VK_IMAGE_LAYOUT_UNDEFINED
        finalLayout VK_IMAGE_LAYOUT_PRESENT_SRC_KHR)
      pSubpasses (vulkan-new VkSubpassDescription
        pipelineBindPoint VK_PIPELINE_BIND_POINT_GRAPHICS
        pColorAttachments (vulkan-new VkAttachmentReference
          attachment 0
          layout VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL))
      pDependencies (vulkan-new VkSubpassDependency
        srcSubpass VK_SUBPASS_EXTERNAL
        dstSubpass 0
        srcStageMask VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
        dstStageMask VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT
        dstAccessMask VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT)))))

(deffunction make-swapchain ()
  "makes the swapchain for the size of the window, with 1 view and 1 framebuffer for each picture"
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
  (if (not ?*swapchain*) then (println "triangle: no swapchain: " (vulkan-result)) (exit 1))
  (bind ?*views* (create$))
  (bind ?*framebuffers* (create$))
  (foreach ?image (vulkan-get-swapchain-images-khr ?*device* ?*swapchain*)
    (bind ?view (vulkan-create-image-view ?*device*
      (vulkan-new VkImageViewCreateInfo
        image ?image
        viewType VK_IMAGE_VIEW_TYPE_2D
        format (vulkan-get ?*format* format)
        subresourceRange (vulkan-new VkImageSubresourceRange
          aspectMask VK_IMAGE_ASPECT_COLOR_BIT
          levelCount 1
          layerCount 1))))
    (bind ?*views* (create$ ?*views* ?view))
    (bind ?*framebuffers* (create$ ?*framebuffers*
      (vulkan-create-framebuffer ?*device*
        (vulkan-new VkFramebufferCreateInfo
          renderPass ?*pass*
          pAttachments (create$ ?view)
          width ?*width*
          height ?*height*
          layers 1)))))
  TRUE)

(deffunction destroy-swapchain-views ()
  "destroys the framebuffers and the views of the swapchain"
  (foreach ?framebuffer ?*framebuffers* (vulkan-destroy-framebuffer ?*device* ?framebuffer))
  (foreach ?view ?*views* (vulkan-destroy-image-view ?*device* ?view))
  (bind ?*framebuffers* (create$))
  (bind ?*views* (create$)))

(deffunction resize ()
  "makes the swapchain again after a change of the size of the window"
  (vulkan-device-wait-idle ?*device*)
  (destroy-swapchain-views)
  (make-swapchain))

;;; ------------------------------------------------------------------------
;;; The pipeline: the shaders and the state of the draw
;;; ------------------------------------------------------------------------

(deffunction shader (?path)
  "a shader module from a SPIR-V file. The member pCode takes the block of memory, and the library sets codeSize"
  (bind ?code (vulkan-memory-file ?path))
  (if (not ?code) then (println "triangle: " ?path " does not open; run the example from the root of the library") (exit 1))
  (vulkan-create-shader-module ?*device* (vulkan-new VkShaderModuleCreateInfo pCode ?code)))

(deffunction make-pipeline ()
  "the pipeline of the triangle. The viewport and the scissor are dynamic. Thus a new size of the window needs no new pipeline"
  (bind ?vertex (shader "examples/shaders/triangle.vert.spv"))
  (bind ?fragment (shader "examples/shaders/triangle.frag.spv"))
  (bind ?*layout* (vulkan-create-pipeline-layout ?*device* (vulkan-new VkPipelineLayoutCreateInfo)))
  (bind ?*pipeline* (nth$ 1 (vulkan-create-graphics-pipelines ?*device* nil
    (vulkan-new VkGraphicsPipelineCreateInfo
      pStages (create$
        (vulkan-new VkPipelineShaderStageCreateInfo stage VK_SHADER_STAGE_VERTEX_BIT module ?vertex pName "main")
        (vulkan-new VkPipelineShaderStageCreateInfo stage VK_SHADER_STAGE_FRAGMENT_BIT module ?fragment pName "main"))
      ; 1 vertex is 5 floats: the position x y, and the color r g b.
      pVertexInputState (vulkan-new VkPipelineVertexInputStateCreateInfo
        pVertexBindingDescriptions (vulkan-new VkVertexInputBindingDescription
          binding 0 stride 20 inputRate VK_VERTEX_INPUT_RATE_VERTEX)
        pVertexAttributeDescriptions (create$
          (vulkan-new VkVertexInputAttributeDescription location 0 binding 0 format VK_FORMAT_R32G32_SFLOAT offset 0)
          (vulkan-new VkVertexInputAttributeDescription location 1 binding 0 format VK_FORMAT_R32G32B32_SFLOAT offset 8)))
      pInputAssemblyState (vulkan-new VkPipelineInputAssemblyStateCreateInfo
        topology VK_PRIMITIVE_TOPOLOGY_TRIANGLE_LIST)
      pViewportState (vulkan-new VkPipelineViewportStateCreateInfo viewportCount 1 scissorCount 1)
      pRasterizationState (vulkan-new VkPipelineRasterizationStateCreateInfo
        polygonMode VK_POLYGON_MODE_FILL
        cullMode VK_CULL_MODE_NONE
        frontFace VK_FRONT_FACE_CLOCKWISE
        lineWidth 1.0)
      pMultisampleState (vulkan-new VkPipelineMultisampleStateCreateInfo
        rasterizationSamples VK_SAMPLE_COUNT_1_BIT)
      pColorBlendState (vulkan-new VkPipelineColorBlendStateCreateInfo
        pAttachments (vulkan-new VkPipelineColorBlendAttachmentState
          colorWriteMask (create$ VK_COLOR_COMPONENT_R_BIT VK_COLOR_COMPONENT_G_BIT
                                  VK_COLOR_COMPONENT_B_BIT VK_COLOR_COMPONENT_A_BIT)))
      pDynamicState (vulkan-new VkPipelineDynamicStateCreateInfo
        pDynamicStates (create$ VK_DYNAMIC_STATE_VIEWPORT VK_DYNAMIC_STATE_SCISSOR))
      layout ?*layout*
      renderPass ?*pass*
      subpass 0))))
  ; The pipeline holds the code of the shaders. The modules are not necessary after this.
  (vulkan-destroy-shader-module ?*device* ?vertex)
  (vulkan-destroy-shader-module ?*device* ?fragment))

;;; ------------------------------------------------------------------------
;;; The vertex buffer
;;; ------------------------------------------------------------------------

(deffunction bit-set (?mask ?bit)
  "TRUE when a bit of an integer is 1"
  (= 1 (mod (div ?mask (integer (** 2 ?bit))) 2)))

(deffunction memory-type (?bits $?flags)
  "the index of the first memory type that the bits permit and that has each flag"
  (bind ?types (vulkan-get (vulkan-get-physical-device-memory-properties ?*physical*) memoryTypes))
  (loop-for-count (?i 0 (- (length$ ?types) 1))
    (if (and (bit-set ?bits ?i) (subsetp ?flags (vulkan-get (nth$ (+ ?i 1) ?types) propertyFlags)))
     then (return ?i)))
  FALSE)

(deffunction make-vertices ()
  "a buffer with the 3 corners, in memory that the program can write"
  (bind ?*vertices* (vulkan-create-buffer ?*device*
    (vulkan-new VkBufferCreateInfo
      size 60
      usage VK_BUFFER_USAGE_VERTEX_BUFFER_BIT
      sharingMode VK_SHARING_MODE_EXCLUSIVE)))
  (bind ?needs (vulkan-get-buffer-memory-requirements ?*device* ?*vertices*))
  (bind ?*vertex-memory* (vulkan-allocate-memory ?*device*
    (vulkan-new VkMemoryAllocateInfo
      allocationSize (vulkan-get ?needs size)
      memoryTypeIndex (memory-type (vulkan-get ?needs memoryTypeBits)
                        VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))))
  (vulkan-bind-buffer-memory ?*device* ?*vertices* ?*vertex-memory* 0)
  ; vulkan-map-memory gives a block of memory. vulkan-memory-write puts the floats in it.
  (bind ?memory (vulkan-map-memory ?*device* ?*vertex-memory* 0 60 0))
  (vulkan-memory-write ?memory 0 float
     0.0 -0.7   1.0 0.2 0.2
     0.7  0.7   0.2 1.0 0.2
    -0.7  0.7   0.2 0.2 1.0)
  (vulkan-unmap-memory ?*device* ?*vertex-memory*))

;;; ------------------------------------------------------------------------
;;; The commands and the frame
;;; ------------------------------------------------------------------------

(deffunction make-commands ()
  "1 command buffer, 2 semaphores and 1 fence for the frame"
  (bind ?*pool* (vulkan-create-command-pool ?*device*
    (vulkan-new VkCommandPoolCreateInfo
      flags VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT
      queueFamilyIndex ?*family*)))
  (bind ?*commands* (nth$ 1 (vulkan-allocate-command-buffers ?*device*
    (vulkan-new VkCommandBufferAllocateInfo
      commandPool ?*pool*
      level VK_COMMAND_BUFFER_LEVEL_PRIMARY
      commandBufferCount 1))))
  (bind ?*image-ready* (vulkan-create-semaphore ?*device* (vulkan-new VkSemaphoreCreateInfo)))
  (bind ?*frame-ready* (vulkan-create-semaphore ?*device* (vulkan-new VkSemaphoreCreateInfo)))
  (bind ?*frame-done* (vulkan-create-fence ?*device*
    (vulkan-new VkFenceCreateInfo flags VK_FENCE_CREATE_SIGNALED_BIT))))

(deffunction record (?index)
  "writes the commands of 1 frame for 1 picture of the swapchain"
  (bind ?area (vulkan-new VkRect2D extent (vulkan-new VkExtent2D width ?*width* height ?*height*)))
  (vulkan-reset-command-buffer ?*commands* 0)
  (vulkan-begin-command-buffer ?*commands* (vulkan-new VkCommandBufferBeginInfo))
  (vulkan-cmd-begin-render-pass ?*commands*
    (vulkan-new VkRenderPassBeginInfo
      renderPass ?*pass*
      framebuffer (nth$ (+ ?index 1) ?*framebuffers*)
      renderArea ?area
      pClearValues (vulkan-new VkClearValue
        color (vulkan-new VkClearColorValue float32 (create$ 0.05 0.05 0.08 1.0))))
    VK_SUBPASS_CONTENTS_INLINE)
  (vulkan-cmd-bind-pipeline ?*commands* VK_PIPELINE_BIND_POINT_GRAPHICS ?*pipeline*)
  (vulkan-cmd-set-viewport ?*commands* 0
    (vulkan-new VkViewport width (float ?*width*) height (float ?*height*) maxDepth 1.0))
  (vulkan-cmd-set-scissor ?*commands* 0 ?area)
  ; The library counts the buffers: the command has no argument for bindingCount.
  (vulkan-cmd-bind-vertex-buffers ?*commands* 0 (create$ ?*vertices*) (create$ 0))
  (vulkan-cmd-draw ?*commands* 3 1 0 0)
  (vulkan-cmd-end-render-pass ?*commands*)
  (vulkan-end-command-buffer ?*commands*))

(deffunction draw-frame ()
  "draws 1 frame and shows it. Returns FALSE when the swapchain is too old for the window"
  (vulkan-wait-for-fences ?*device* (create$ ?*frame-done*) TRUE VK_WHOLE_SIZE)
  ; The call gives the index of the picture. An error gives FALSE, and vulkan-result gives its name.
  (bind ?index (vulkan-acquire-next-image-khr ?*device* ?*swapchain* VK_WHOLE_SIZE ?*image-ready* nil))
  (if (eq ?index FALSE) then (return FALSE))
  (vulkan-reset-fences ?*device* (create$ ?*frame-done*))
  (record ?index)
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
      pImageIndices (create$ ?index))))
  (and (neq ?shown FALSE) (neq ?shown VK_SUBOPTIMAL_KHR)))

(deffunction close-all ()
  "destroys each object of Vulkan in the sequence opposite to that of its creation, and the window"
  (vulkan-device-wait-idle ?*device*)
  (vulkan-destroy-fence ?*device* ?*frame-done*)
  (vulkan-destroy-semaphore ?*device* ?*frame-ready*)
  (vulkan-destroy-semaphore ?*device* ?*image-ready*)
  (vulkan-destroy-command-pool ?*device* ?*pool*)
  (vulkan-destroy-buffer ?*device* ?*vertices*)
  (vulkan-free-memory ?*device* ?*vertex-memory*)
  (vulkan-destroy-pipeline ?*device* ?*pipeline*)
  (vulkan-destroy-pipeline-layout ?*device* ?*layout*)
  (destroy-swapchain-views)
  (vulkan-destroy-render-pass ?*device* ?*pass*)
  (vulkan-destroy-swapchain-khr ?*device* ?*swapchain*)
  (vulkan-destroy-device ?*device*)
  (vulkan-destroy-surface-khr ?*instance* ?*surface*)
  ; The window closes before the instance goes away. Some drivers keep data
  ; for the display, and the instance releases the driver.
  (x-destroy-window ?*display* ?*window*)
  (x-close-display ?*display*)
  (vulkan-destroy-instance ?*instance*))

;;; ------------------------------------------------------------------------
;;; The rules. The program has 1 control fact at a time, a phase fact or an
;;; event fact. A rule takes the control fact away and asserts the next one:
;;;
;;;   (phase read)    takes 1 event of the window and asserts its event fact
;;;   (event ...)     1 rule for each kind of event; then the program reads
;;;                   again. With (event none), the frame draws
;;;   (phase draw)    makes a new swapchain if the old one is too old, and draws
;;;   (phase drawn)   the next frame starts, or the example ends
;;;
;;; These facts hold the state:
;;;
;;;   (escape ?code)            the code of the Escape key
;;;   (swapchain new|old)       old: the size of the window changed after the swapchain
;;;   (frames ?count)           the number of frames that the window showed
;;; ------------------------------------------------------------------------

(defrule read-event
  ?p <- (phase read)
  =>
  (retract ?p)
  (assert (event (next-event))))

(defrule no-event "no event waits: the frame draws"
  ?e <- (event none)
  =>
  (retract ?e)
  (assert (phase draw)))

(defrule escape-key
  ?e <- (event key ?code)
  (escape ?code)
  =>
  (retract ?e)
  (assert (phase quit)))

(defrule other-key
  ?e <- (event key ?code)
  (not (escape ?code))
  =>
  (retract ?e)
  (assert (phase read)))

(defrule close-event "the user closed the window"
  ?e <- (event close)
  =>
  (retract ?e)
  (assert (phase quit)))

(defrule new-size "the window has a new size: the swapchain is too old"
  ?e <- (event size ?width ?height)
  (test (or (<> ?width ?*width*) (<> ?height ?*height*)))
  ?s <- (swapchain ?)
  =>
  (retract ?e ?s)
  (bind ?*width* ?width)
  (bind ?*height* ?height)
  (assert (swapchain old) (phase read)))

(defrule same-size
  ?e <- (event size ?width ?height)
  (test (and (= ?width ?*width*) (= ?height ?*height*)))
  =>
  (retract ?e)
  (assert (phase read)))

(defrule other-event "an event that the example does not use"
  ?e <- (event other)
  =>
  (retract ?e)
  (assert (phase read)))

(defrule new-swapchain "makes the swapchain again before the draw"
  (phase draw)
  ?s <- (swapchain old)
  =>
  (retract ?s)
  (resize)
  (assert (swapchain new)))

(defrule draw "draws 1 frame. A window with no area gets no frame"
  ?p <- (phase draw)
  ?s <- (swapchain new)
  ?f <- (frames ?count)
  =>
  (retract ?p ?f)
  (if (and (> ?*width* 0) (> ?*height* 0)) then
    (if (draw-frame)
     then (bind ?count (+ ?count 1))
     else (retract ?s) (assert (swapchain old))))
  (assert (frames ?count) (phase drawn)))

(defrule next-frame
  ?p <- (phase drawn)
  (frames ?count)
  (test (or (= ?*frame-limit* 0) (< ?count ?*frame-limit*)))
  =>
  (retract ?p)
  (assert (phase read)))

(defrule frame-limit-reached "a test gave a number of frames, and the window showed that number"
  ?p <- (phase drawn)
  (frames ?count)
  (test (and (> ?*frame-limit* 0) (>= ?count ?*frame-limit*)))
  =>
  (retract ?p)
  (assert (phase quit)))

(defrule quit "destroys each object. No control fact stays, and thus no more rule fires"
  ?p <- (phase quit)
  =>
  (retract ?p)
  (close-all)
  (println "triangle: done"))

;;; ------------------------------------------------------------------------
;;; The start
;;; ------------------------------------------------------------------------

(deffunction start ()
  (open-window "CLIPSVulkan triangle")
  (make-vulkan-instance)
  (make-device)
  (bind ?*format* (surface-format))
  (make-render-pass)
  (make-swapchain)
  (make-pipeline)
  (make-vertices)
  (make-commands)
  (assert (escape (x-keysym-to-keycode ?*display* (x-string-to-keysym "Escape"))))
  (assert (swapchain new))
  (assert (frames 0))
  (assert (phase read))
  (println "triangle: the window is on the screen"))

(reset)
(start)
(run)
(exit)
