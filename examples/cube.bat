; examples/cube.bat -- a cube that turns, with a depth buffer, an index
; buffer and a uniform buffer. The program writes 2 matrices to the uniform
; buffer for each frame. The shaders read them through a descriptor set.
; The frames come from rules: the angles, the speeds, the keys and the
; events of the window are facts.
;
;   Left, Right   change the speed of the turn about the vertical axis
;   Up, Down      change the speed of the turn about the horizontal axis
;   space         stop the turn, or start it again
;   Escape        end the example
;
; The example needs a Vulkan driver, and a program that holds CLIPSVulkan
; and a window library: CLIPSX11 for an X display, or CLIPSWayland for a
; Wayland compositor. Run it from the root of the library:
;   vendor/clips/clips -f2 examples/cube.bat

; A test gives the number of frames in this global. 0 is for no limit.
(if (not (member$ frame-limit (get-defglobal-list))) then (build "(defglobal ?*frame-limit* = 0)"))

; The window comes from the window library that the program holds.
(load* (if (member$ wayland-connect (get-function-list))
  then "examples/window-wayland.clp" else "examples/window-x11.clp"))
(load* "examples/window.clp")
(load* "examples/matrix.clp")

(defglobal
  ?*vertices* = (create$) ?*indices* = (create$) ?*uniforms* = (create$)
  ?*set-layout* = nil ?*layout* = nil ?*pipeline* = nil
  ?*descriptors* = nil ?*set* = nil)

;;; ------------------------------------------------------------------------
;;; The cube: 6 faces, 4 corners for each face, 2 triangles for each face
;;; ------------------------------------------------------------------------

(deffunction face (?normal ?across ?up ?color)
  "the 4 corners of 1 face. A corner is 9 floats: the position, the normal and the color.
   ?across and ?up are the 2 directions in the face"
  (bind ?values (create$))
  (bind ?signs (create$ -1 -1  1 -1  1 1  -1 1))
  (loop-for-count (?corner 0 3)
    (bind ?a (nth$ (+ (* ?corner 2) 1) ?signs))
    (bind ?b (nth$ (+ (* ?corner 2) 2) ?signs))
    (loop-for-count (?axis 1 3)
      (bind ?values (create$ ?values
        (* 0.5 (+ (nth$ ?axis ?normal) (* ?a (nth$ ?axis ?across)) (* ?b (nth$ ?axis ?up)))))))
    (bind ?values (create$ ?values ?normal ?color)))
  ?values)

(deffunction make-cube ()
  "the vertex buffer with 24 corners, and the index buffer with 36 indices"
  (bind ?corners (create$
    (face (create$  0  0  1) (create$  1 0  0) (create$ 0 1  0) (create$ 0.90 0.25 0.25))
    (face (create$  0  0 -1) (create$ -1 0  0) (create$ 0 1  0) (create$ 0.25 0.80 0.35))
    (face (create$  1  0  0) (create$  0 0 -1) (create$ 0 1  0) (create$ 0.25 0.45 0.95))
    (face (create$ -1  0  0) (create$  0 0  1) (create$ 0 1  0) (create$ 0.95 0.80 0.20))
    (face (create$  0  1  0) (create$  1 0  0) (create$ 0 0 -1) (create$ 0.80 0.30 0.85))
    (face (create$  0 -1  0) (create$  1 0  0) (create$ 0 0  1) (create$ 0.20 0.80 0.85))))
  (bind ?*vertices* (gpu-buffer (* 4 (length$ ?corners)) VK_BUFFER_USAGE_VERTEX_BUFFER_BIT))
  (vulkan-memory-write (nth$ 3 ?*vertices*) 0 float ?corners)
  (bind ?order (create$))
  (loop-for-count (?face 0 5)
    (bind ?first (* ?face 4))
    (bind ?order (create$ ?order ?first (+ ?first 1) (+ ?first 2) ?first (+ ?first 2) (+ ?first 3))))
  (bind ?*indices* (gpu-buffer (* 2 (length$ ?order)) VK_BUFFER_USAGE_INDEX_BUFFER_BIT))
  (vulkan-memory-write (nth$ 3 ?*indices*) 0 uint16 ?order))

;;; ------------------------------------------------------------------------
;;; The uniform buffer and its descriptor set
;;; ------------------------------------------------------------------------

(deffunction make-uniforms ()
  "a buffer for 2 matrices, and the descriptor set that gives it to the vertex shader at binding 0"
  (bind ?*uniforms* (gpu-buffer 128 VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT))
  (bind ?*set-layout* (vulkan-create-descriptor-set-layout ?*device*
    (vulkan-new VkDescriptorSetLayoutCreateInfo
      pBindings (vulkan-new VkDescriptorSetLayoutBinding
        binding 0
        descriptorType VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER
        descriptorCount 1
        stageFlags VK_SHADER_STAGE_VERTEX_BIT))))
  (bind ?*descriptors* (vulkan-create-descriptor-pool ?*device*
    (vulkan-new VkDescriptorPoolCreateInfo
      maxSets 1
      pPoolSizes (vulkan-new VkDescriptorPoolSize type VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER descriptorCount 1))))
  (bind ?*set* (nth$ 1 (vulkan-allocate-descriptor-sets ?*device*
    (vulkan-new VkDescriptorSetAllocateInfo
      descriptorPool ?*descriptors*
      pSetLayouts (create$ ?*set-layout*)))))
  ; The command takes 2 arrays: the writes and the copies. This call has no copy.
  (vulkan-update-descriptor-sets ?*device*
    (vulkan-new VkWriteDescriptorSet
      dstSet ?*set*
      dstBinding 0
      descriptorType VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER
      pBufferInfo (vulkan-new VkDescriptorBufferInfo buffer (nth$ 1 ?*uniforms*) offset 0 range 128))
    nil))

(deffunction make-cube-pipeline ()
  (bind ?*layout* (vulkan-create-pipeline-layout ?*device*
    (vulkan-new VkPipelineLayoutCreateInfo pSetLayouts (create$ ?*set-layout*))))
  (bind ?*pipeline* (gpu-pipeline "examples/shaders/cube.vert.spv" "examples/shaders/cube.frag.spv" ?*layout*
    (create$ (vulkan-new VkVertexInputBindingDescription binding 0 stride 36 inputRate VK_VERTEX_INPUT_RATE_VERTEX))
    (create$
      (vulkan-new VkVertexInputAttributeDescription location 0 binding 0 format VK_FORMAT_R32G32B32_SFLOAT offset 0)
      (vulkan-new VkVertexInputAttributeDescription location 1 binding 0 format VK_FORMAT_R32G32B32_SFLOAT offset 12)
      (vulkan-new VkVertexInputAttributeDescription location 2 binding 0 format VK_FORMAT_R32G32B32_SFLOAT offset 24)))))

;;; ------------------------------------------------------------------------
;;; The rules. The example has no loop: each frame is a sequence of rules.
;;; The program has 1 control fact at a time, a phase fact or an event fact.
;;; A rule takes the control fact away and asserts the next one:
;;;
;;;   (phase read)    takes 1 event of the window; with no event, the frame draws
;;;   (event ...)     1 rule for each kind of event; then the program reads again
;;;   (phase draw)    turns the cube for the time of 1 frame, and draws it
;;;   (phase drawn)   the next frame starts, or the example ends
;;; ------------------------------------------------------------------------

(deffacts keys "the action of each key"
  (key "Left" speed y -0.3)
  (key "Right" speed y 0.3)
  (key "Up" speed x -0.3)
  (key "Down" speed x 0.3)
  (key "space" pause)
  (key "Escape" quit))

(deffacts turn "the angle about each axis, and its change in 1 second"
  (angle x 0.5)
  (angle y 0.0)
  (speed x 0.0)
  (speed y 0.9)
  (turning TRUE))

(defrule find-key "gives each key fact the code that the key events have"
  (phase start)
  ?k <- (key ?name&:(stringp ?name) $?action)
  =>
  (retract ?k)
  (assert (key (window-keycode ?name) ?action)))

(defrule started
  ?p <- (phase start)
  (not (key ?name&:(stringp ?name) $?))
  =>
  (retract ?p)
  (assert (phase read)))

(defrule read-event "takes 1 event that waits. The rule fires again after the rule of the event"
  ?p <- (phase read)
  =>
  (retract ?p)
  (bind ?event (window-event))
  (if (> (length$ ?event) 0) then (assert (event ?event)) else (assert (phase draw))))

(defrule change-speed "an arrow key changes the speed of the turn about 1 axis"
  ?e <- (event key-press ?code)
  (key ?code speed ?axis ?change)
  ?s <- (speed ?axis ?speed)
  =>
  (retract ?e ?s)
  (assert (speed ?axis (+ ?speed ?change)) (phase read)))

(defrule pause "stops the turn, or starts it again"
  ?e <- (event key-press ?code)
  (key ?code pause)
  ?t <- (turning ?turning)
  =>
  (retract ?e ?t)
  (assert (turning (not ?turning)) (phase read)))

(defrule quit-key
  ?e <- (event key-press ?code)
  (key ?code quit)
  =>
  (retract ?e)
  (assert (phase quit)))

(defrule close-event "the user closed the window"
  ?e <- (event close)
  =>
  (retract ?e)
  (assert (phase quit)))

(defrule other-key "a key with no action"
  ?e <- (event key-press ?code)
  (not (key ?code $?))
  =>
  (retract ?e)
  (assert (phase read)))

(defrule other-event "an event that the example does not use"
  ?e <- (event ~key-press&~close $?)
  =>
  (retract ?e)
  (assert (phase read)))

(deffunction draw-cube (?angle-x ?angle-y)
  "writes the matrices and draws 1 frame"
  (bind ?commands (window-begin-frame 0.06 0.07 0.10))
  (if (eq ?commands FALSE) then (return FALSE))
  ; The camera is 3.5 units in front of the cube.
  (vulkan-memory-write (nth$ 3 ?*uniforms*) 0 float
    (matrix-multiply (matrix-perspective 0.9 (/ ?*width* ?*height*) 0.1 20.0) (matrix-translate 0 0 -3.5))
    (matrix-multiply (matrix-rotate-x ?angle-x) (matrix-rotate-y ?angle-y)))
  (vulkan-cmd-bind-pipeline ?commands VK_PIPELINE_BIND_POINT_GRAPHICS ?*pipeline*)
  (vulkan-cmd-bind-descriptor-sets ?commands VK_PIPELINE_BIND_POINT_GRAPHICS ?*layout* 0 (create$ ?*set*) (create$))
  (vulkan-cmd-bind-vertex-buffers ?commands 0 (create$ (nth$ 1 ?*vertices*)) (create$ 0))
  (vulkan-cmd-bind-index-buffer ?commands (nth$ 1 ?*indices*) 0 VK_INDEX_TYPE_UINT16)
  (vulkan-cmd-draw-indexed ?commands 36 1 0 0 0)
  (window-end-frame))

(defrule draw "turns the cube for the time of 1 frame, and draws it"
  ?p <- (phase draw)
  ?c <- (clock ?last)
  (turning ?turning)
  (speed x ?speed-x)
  (speed y ?speed-y)
  ?x <- (angle x ?angle-x)
  ?y <- (angle y ?angle-y)
  =>
  (retract ?p ?c ?x ?y)
  (bind ?now (time))
  ; A test gets the same turn for each frame.
  (bind ?seconds (if (> ?*frame-limit* 0) then (/ 1.0 60.0) else (- ?now ?last)))
  (if (not ?turning) then (bind ?seconds 0.0))
  (bind ?new-x (+ ?angle-x (* ?speed-x ?seconds)))
  (bind ?new-y (+ ?angle-y (* ?speed-y ?seconds)))
  (draw-cube ?new-x ?new-y)
  (assert (clock ?now) (angle x ?new-x) (angle y ?new-y) (phase drawn)))

(defrule next-frame
  ?p <- (phase drawn)
  (test (not (window-limit-reached)))
  =>
  (retract ?p)
  (assert (phase read)))

(defrule frame-limit-reached
  ?p <- (phase drawn)
  (test (window-limit-reached))
  =>
  (retract ?p)
  (assert (phase quit)))

(defrule quit "destroys each object. No control fact stays, and thus no more rule fires"
  ?p <- (phase quit)
  =>
  (retract ?p)
  (vulkan-device-wait-idle ?*device*)
  (vulkan-destroy-pipeline ?*device* ?*pipeline*)
  (vulkan-destroy-pipeline-layout ?*device* ?*layout*)
  (vulkan-destroy-descriptor-pool ?*device* ?*descriptors*)
  (vulkan-destroy-descriptor-set-layout ?*device* ?*set-layout*)
  (gpu-destroy-buffer ?*uniforms*)
  (gpu-destroy-buffer ?*indices*)
  (gpu-destroy-buffer ?*vertices*)
  (window-close)
  (println "cube: done"))

;;; ------------------------------------------------------------------------
;;; The start
;;; ------------------------------------------------------------------------

(deffunction start ()
  (window-open "CLIPSVulkan cube" 640 480 TRUE)
  (make-cube)
  (make-uniforms)
  (make-cube-pipeline)
  (assert (clock (time)))
  (assert (phase start))
  (println "cube: the window is on the screen"))

(reset)
(start)
(run)
(exit)
