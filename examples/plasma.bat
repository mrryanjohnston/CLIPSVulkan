; examples/plasma.bat -- waves of color that a fragment shader computes for
; each pixel. The draw is 1 triangle that covers the window, with no vertex
; buffer. The program gives the shader the time, the size of the window and
; the position of the pointer as push constants. The frames come from
; rules: the time, the pointer, the keys and the events of the window are
; facts.
;
;   the pointer   the waves bend around it
;   Up, Down      change the speed of the colors
;   space         stop the time, or start it again
;   Escape        end the example
;
; The example needs a Vulkan driver, and a program that holds CLIPSVulkan
; and a window library: CLIPSX11 for an X display, or CLIPSWayland for a
; Wayland compositor. Run it from the root of the library:
;   vendor/clips/clips -f2 examples/plasma.bat

; A test gives the number of frames in this global. 0 is for no limit.
(if (not (member$ frame-limit (get-defglobal-list))) then (build "(defglobal ?*frame-limit* = 0)"))

; The window comes from the window library that the program holds.
(load* (if (member$ wayland-connect (get-function-list))
  then "examples/window-wayland.clp" else "examples/window-x11.clp"))
(load* "examples/window.clp")

(defglobal ?*layout* = nil ?*pipeline* = nil ?*scene* = nil)

;;; ------------------------------------------------------------------------
;;; The rules. The example has no loop: each frame is a sequence of rules.
;;; The program has 1 control fact at a time, a phase fact or an event fact.
;;; A rule takes the control fact away and asserts the next one:
;;;
;;;   (phase read)    takes 1 event of the window; with no event, the frame draws
;;;   (event ...)     1 rule for each kind of event; then the program reads again
;;;   (phase draw)    moves the time and draws the waves
;;;   (phase drawn)   the next frame starts, or the example ends
;;; ------------------------------------------------------------------------

(deffacts keys "the action of each key"
  (key "Up" tempo 0.25)
  (key "Down" tempo -0.25)
  (key "space" pause)
  (key "Escape" quit))

(deffacts scene "the values that the shader gets"
  (pointer 320 240)
  (seconds 0.0)
  (tempo 1.0)
  (moving TRUE))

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

(defrule move-pointer
  ?e <- (event motion ?x ?y)
  ?m <- (pointer ? ?)
  =>
  (retract ?e ?m)
  (assert (pointer ?x ?y) (phase read)))

(defrule change-tempo "Up and Down change the speed of the colors"
  ?e <- (event key-press ?code)
  (key ?code tempo ?change)
  ?t <- (tempo ?tempo)
  =>
  (retract ?e ?t)
  (assert (tempo (max 0.0 (+ ?tempo ?change))) (phase read)))

(defrule pause "stops the time, or starts it again"
  ?e <- (event key-press ?code)
  (key ?code pause)
  ?m <- (moving ?moving)
  =>
  (retract ?e ?m)
  (assert (moving (not ?moving)) (phase read)))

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
  ?e <- (event ~motion&~key-press&~close $?)
  =>
  (retract ?e)
  (assert (phase read)))

(deffunction draw-waves (?pointer-x ?pointer-y ?seconds ?tempo)
  (bind ?commands (window-begin-frame 0.0 0.0 0.0))
  (if (eq ?commands FALSE) then (return FALSE))
  ; The block has the 6 floats of the push constants of the fragment shader.
  (vulkan-memory-write ?*scene* 0 float ?*width* ?*height* ?pointer-x ?pointer-y ?seconds ?tempo)
  (vulkan-cmd-bind-pipeline ?commands VK_PIPELINE_BIND_POINT_GRAPHICS ?*pipeline*)
  (vulkan-cmd-push-constants ?commands ?*layout* VK_SHADER_STAGE_FRAGMENT_BIT 0 ?*scene*)
  (vulkan-cmd-draw ?commands 3 1 0 0)
  (window-end-frame))

(defrule draw "moves the time by the time of 1 frame, and draws the waves"
  ?p <- (phase draw)
  ?c <- (clock ?last)
  (moving ?moving)
  (pointer ?pointer-x ?pointer-y)
  (tempo ?tempo)
  ?s <- (seconds ?seconds)
  =>
  (retract ?p ?c ?s)
  (bind ?now (time))
  ; A test gets the same time for each frame.
  (bind ?passed (if (> ?*frame-limit* 0) then (/ 1.0 60.0) else (- ?now ?last)))
  (bind ?new (if ?moving then (+ ?seconds ?passed) else ?seconds))
  (draw-waves ?pointer-x ?pointer-y ?new ?tempo)
  (assert (clock ?now) (seconds ?new) (phase drawn)))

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
  (window-close)
  (println "plasma: done"))

;;; ------------------------------------------------------------------------
;;; The start
;;; ------------------------------------------------------------------------

(deffunction start ()
  (window-open "CLIPSVulkan plasma" 640 480 FALSE)
  (bind ?*scene* (vulkan-memory 24))
  (bind ?*layout* (vulkan-create-pipeline-layout ?*device*
    (vulkan-new VkPipelineLayoutCreateInfo
      pPushConstantRanges (vulkan-new VkPushConstantRange stageFlags VK_SHADER_STAGE_FRAGMENT_BIT offset 0 size 24))))
  (bind ?*pipeline* (gpu-pipeline "examples/shaders/plasma.vert.spv" "examples/shaders/plasma.frag.spv" ?*layout*
    (create$) (create$)))
  (assert (clock (time)))
  (assert (phase start))
  (println "plasma: the window is on the screen"))

(reset)
(start)
(run)
(exit)
