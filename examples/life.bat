; examples/life.bat -- the Game of Life of Conway, with rules. Each cell of
; the grid is a fact. The rules of the game are rules of CLIPS: a rule for
; a cell that dies, and a rule for a cell that is born. The events of the
; window are facts too. Vulkan draws 1 square for each cell that is alive,
; with 1 instanced draw.
;
;   a click     makes a dead cell alive, or an alive cell dead
;   space       stop the generations, or start them again
;   n           when the generations are stopped: make 1 generation
;   c           make each cell dead
;   Escape      end the example
;
; The example needs a Vulkan driver, and a program that holds CLIPSVulkan
; and a window library: CLIPSX11 for an X display, or CLIPSWayland for a
; Wayland compositor. Run it from the root of the library:
;   vendor/clips/clips -f2 examples/life.bat
;
; The program has 1 phase fact at a time. Each frame goes through the
; phases in this sequence:
;
;   read          the events of the window become event facts, 1 event for each firing
;   handle        1 rule for each kind of event; the oldest event goes first
;   apply-input   the changes that the clicks asked for go into the cells
;   schedule      a generation starts on each sixth frame
;   decide        the rules of the game make a change fact for each cell that changes
;   apply-step    the changes go into the cells
;   draw          Vulkan draws the cells
;   drawn         the next frame starts, or the example ends
;
; The rules of the phase decide do not change a cell: they only make change
; facts. Thus each cell sees the same generation, and the sequence in which
; these rules fire has no effect.
;
; The example has no loop for the frames or for the events: (run) fires
; the rules until the phase quit leaves no phase fact.

; A test gives the number of frames in this global. 0 is for no limit.
(if (not (member$ frame-limit (get-defglobal-list))) then (build "(defglobal ?*frame-limit* = 0)"))

; The window comes from the window library that the program holds.
(load* (if (member$ wayland-connect (get-function-list))
  then "examples/window-wayland.clp" else "examples/window-x11.clp"))
(load* "examples/window.clp")

(defglobal
  ?*columns* = 40 ?*rows* = 30
  ?*instances* = (create$) ?*alive* = 0 ?*changed* = TRUE
  ?*layout* = nil ?*pipeline* = nil ?*grid* = nil)

(deftemplate cell "1 cell of the grid, and the number of its 8 neighbours that are alive"
  (slot x) (slot y) (slot state (default dead)) (slot neighbours (default 0)))

(deftemplate change "a cell that goes from dead to alive, or from alive to dead"
  (slot x) (slot y))

(deftemplate bump "a change of the count of neighbours of 1 cell, from the change of the cell at from-x from-y"
  (slot x) (slot y) (slot by) (slot from-x) (slot from-y))

(deftemplate clock
  (slot frame (default 0)) (slot generation (default 0)) (slot paused (default FALSE)) (slot interval (default 6)))

;;; ------------------------------------------------------------------------
;;; read: the events of the window become facts
;;; ------------------------------------------------------------------------

(deffacts keys "the action of each key"
  (key-action "space" pause)
  (key-action "n" step)
  (key-action "c" clear)
  (key-action "Escape" quit))

(defrule find-key "gives each key-action fact the code that the key events have"
  (phase start)
  ?k <- (key-action ?name&:(stringp ?name) ?action)
  =>
  (retract ?k)
  (assert (key-action (window-keycode ?name) ?action)))

(defrule started
  ?p <- (phase start)
  (not (key-action ?name&:(stringp ?name) ?))
  =>
  (retract ?p)
  (assert (phase apply-input)))

(deffunction event-fact (?serial ?event)
  "asserts the fact of 1 event of the window. An event that the example does not use gives no fact"
  (switch (nth$ 1 ?event)
    (case close then (assert (event ?serial quit)))
    (case button-press then
      (assert (event ?serial click
        (max 0 (min (- ?*columns* 1) (div (* (nth$ 3 ?event) ?*columns*) ?*width*)))
        (max 0 (min (- ?*rows* 1) (div (* (nth$ 4 ?event) ?*rows*) ?*height*))))))
    (case key-press then
      (do-for-fact ((?k key-action)) (eq (nth$ 1 ?k:implied) (nth$ 2 ?event))
        (assert (event ?serial (nth$ 2 ?k:implied)))))))

(defrule read-event "takes 1 event that waits and asserts its fact. The rule fires again for the next event"
  ?p <- (phase read ?serial)
  =>
  (retract ?p)
  (bind ?event (window-event))
  (if (> (length$ ?event) 0)
   then
    (event-fact ?serial ?event)
    (assert (phase read (+ ?serial 1)))
   else
    (assert (phase handle))))

;;; ------------------------------------------------------------------------
;;; handle: 1 rule for each kind of event. The event with the smallest
;;; serial number goes first.
;;; ------------------------------------------------------------------------

(defrule click "a click asks for the change of 1 cell"
  (phase handle)
  ?e <- (event ?serial click ?x ?y)
  (not (event ?other&:(< ?other ?serial) $?))
  =>
  (retract ?e)
  (assert (change (x ?x) (y ?y))))

(defrule pause
  (phase handle)
  ?e <- (event ?serial pause)
  (not (event ?other&:(< ?other ?serial) $?))
  ?k <- (clock (paused ?paused))
  =>
  (retract ?e)
  (modify ?k (paused (not ?paused))))

(defrule step-when-paused
  (phase handle)
  ?e <- (event ?serial step)
  (not (event ?other&:(< ?other ?serial) $?))
  (clock (paused TRUE))
  =>
  (retract ?e)
  (assert (step-request)))

(defrule step-when-not-paused "the key has no effect while the generations go"
  (phase handle)
  ?e <- (event ?serial step)
  (not (event ?other&:(< ?other ?serial) $?))
  (clock (paused FALSE))
  =>
  (retract ?e))

(defrule clear "asks for the change of each cell that is alive"
  (phase handle)
  ?e <- (event ?serial clear)
  (not (event ?other&:(< ?other ?serial) $?))
  =>
  (retract ?e)
  (do-for-all-facts ((?c cell)) (eq ?c:state alive)
    (assert (change (x ?c:x) (y ?c:y)))))

(defrule quit-event
  ?p <- (phase handle)
  ?e <- (event ?serial quit)
  (not (event ?other&:(< ?other ?serial) $?))
  =>
  (retract ?p ?e)
  (assert (phase quit)))

(defrule events-handled
  ?p <- (phase handle)
  (not (event $?))
  =>
  (retract ?p)
  (assert (phase apply-input)))

;;; ------------------------------------------------------------------------
;;; apply-input and apply-step: the changes go into the cells. A change
;;; makes 8 bump facts, 1 for each neighbour. The grid has no edge: the
;;; neighbour of a cell in the last column is in the first column.
;;; ------------------------------------------------------------------------

(defrule apply-change
  (phase apply-input|apply-step)
  ?c <- (change (x ?x) (y ?y))
  ?cell <- (cell (x ?x) (y ?y) (state ?state))
  =>
  (retract ?c)
  (bind ?by (if (eq ?state alive) then -1 else 1))
  (modify ?cell (state (if (eq ?state alive) then dead else alive)))
  (bind ?*changed* TRUE)
  (loop-for-count (?dx -1 1)
    (loop-for-count (?dy -1 1)
      (if (or (<> ?dx 0) (<> ?dy 0)) then
        (assert (bump (x (mod (+ ?x ?dx ?*columns*) ?*columns*)) (y (mod (+ ?y ?dy ?*rows*) ?*rows*))
                      (by ?by) (from-x ?x) (from-y ?y)))))))

(defrule apply-bump
  (phase apply-input|apply-step)
  ?b <- (bump (x ?x) (y ?y) (by ?by))
  ?cell <- (cell (x ?x) (y ?y) (neighbours ?count))
  =>
  (retract ?b)
  (modify ?cell (neighbours (+ ?count ?by))))

(defrule input-applied
  ?p <- (phase apply-input)
  (not (change))
  (not (bump))
  =>
  (retract ?p)
  (assert (phase schedule)))

(defrule step-applied
  ?p <- (phase apply-step)
  (not (change))
  (not (bump))
  ?k <- (clock (generation ?generation))
  =>
  (retract ?p)
  (modify ?k (generation (+ ?generation 1)))
  (assert (phase draw)))

;;; ------------------------------------------------------------------------
;;; schedule: a generation starts, or the frame only draws
;;; ------------------------------------------------------------------------

(defrule schedule-generation
  ?p <- (phase schedule)
  (clock (paused FALSE) (frame ?frame) (interval ?interval))
  (test (= 0 (mod ?frame ?interval)))
  =>
  (retract ?p)
  (assert (phase decide)))

(defrule schedule-no-generation
  ?p <- (phase schedule)
  (clock (paused FALSE) (frame ?frame) (interval ?interval))
  (test (<> 0 (mod ?frame ?interval)))
  =>
  (retract ?p)
  (assert (phase draw)))

(defrule schedule-step
  ?p <- (phase schedule)
  (clock (paused TRUE))
  ?s <- (step-request)
  =>
  (retract ?p ?s)
  (assert (phase decide)))

(defrule schedule-paused
  ?p <- (phase schedule)
  (clock (paused TRUE))
  (not (step-request))
  =>
  (retract ?p)
  (assert (phase draw)))

;;; ------------------------------------------------------------------------
;;; decide: the rules of the game
;;; ------------------------------------------------------------------------

(defrule die "a cell that is alive stays alive only with 2 or 3 neighbours"
  (phase decide)
  (cell (x ?x) (y ?y) (state alive) (neighbours ?count&~2&~3))
  =>
  (assert (change (x ?x) (y ?y))))

(defrule be-born "a dead cell with 3 neighbours becomes alive"
  (phase decide)
  (cell (x ?x) (y ?y) (state dead) (neighbours 3))
  =>
  (assert (change (x ?x) (y ?y))))

(defrule decided "each cell that changes has its change fact"
  ?p <- (phase decide)
  (not (and (cell (x ?x) (y ?y) (state alive) (neighbours ?count&~2&~3))
            (not (change (x ?x) (y ?y)))))
  (not (and (cell (x ?bx) (y ?by) (state dead) (neighbours 3))
            (not (change (x ?bx) (y ?by)))))
  =>
  (retract ?p)
  (assert (phase apply-step)))

;;; ------------------------------------------------------------------------
;;; draw
;;; ------------------------------------------------------------------------

(deffunction write-instances ()
  "writes the column and the row of each cell that is alive to the instance buffer"
  (bind ?values (create$))
  (do-for-all-facts ((?c cell)) (eq ?c:state alive)
    (bind ?values (create$ ?values ?c:x ?c:y)))
  (bind ?*alive* (div (length$ ?values) 2))
  (vulkan-memory-write (nth$ 3 ?*instances*) 0 float ?values)
  (bind ?*changed* FALSE))

(deffunction draw-cells ()
  "draws 1 frame: 6 corners for each cell that is alive"
  (bind ?commands (window-begin-frame 0.03 0.04 0.06))
  (if (eq ?commands FALSE) then (return FALSE))
  (if ?*changed* then (write-instances))
  (if (> ?*alive* 0) then
    (vulkan-cmd-bind-pipeline ?commands VK_PIPELINE_BIND_POINT_GRAPHICS ?*pipeline*)
    (vulkan-cmd-push-constants ?commands ?*layout* VK_SHADER_STAGE_VERTEX_BIT 0 ?*grid*)
    (vulkan-cmd-bind-vertex-buffers ?commands 0 (create$ (nth$ 1 ?*instances*)) (create$ 0))
    (vulkan-cmd-draw ?commands 6 ?*alive* 0 0))
  (window-end-frame))

(defrule draw
  ?p <- (phase draw)
  ?k <- (clock (frame ?frame))
  =>
  (retract ?p)
  (draw-cells)
  (modify ?k (frame (+ ?frame 1)))
  (assert (phase drawn)))

(defrule next-frame
  ?p <- (phase drawn)
  (test (not (window-limit-reached)))
  =>
  (retract ?p)
  (assert (phase read 1)))

(defrule frame-limit-reached
  ?p <- (phase drawn)
  (test (window-limit-reached))
  =>
  (retract ?p)
  (assert (phase quit)))

(defrule quit
  ?p <- (phase quit)
  (clock (generation ?generation))
  =>
  (retract ?p)
  (println "life: " ?generation " generations, " (length$ (find-all-facts ((?c cell)) (eq ?c:state alive))) " cells")
  (vulkan-device-wait-idle ?*device*)
  (vulkan-destroy-pipeline ?*device* ?*pipeline*)
  (vulkan-destroy-pipeline-layout ?*device* ?*layout*)
  (gpu-destroy-buffer ?*instances*)
  (window-close)
  (println "life: done"))

;;; ------------------------------------------------------------------------
;;; The start
;;; ------------------------------------------------------------------------

(deffunction pattern (?x ?y $?cells)
  "asks for a change of each cell of a pattern. ?cells has a column and a row for each cell"
  (loop-for-count (?i 1 (div (length$ ?cells) 2))
    (assert (change (x (+ ?x (nth$ (- (* ?i 2) 1) ?cells))) (y (+ ?y (nth$ (* ?i 2) ?cells)))))))

(deffunction start ()
  (window-open "CLIPSVulkan life" 640 480 FALSE)
  ; The push constants of the vertex shader: the size of the grid.
  (bind ?*grid* (vulkan-memory 8))
  (vulkan-memory-write ?*grid* 0 float ?*columns* ?*rows*)
  (bind ?*layout* (vulkan-create-pipeline-layout ?*device*
    (vulkan-new VkPipelineLayoutCreateInfo
      pPushConstantRanges (vulkan-new VkPushConstantRange stageFlags VK_SHADER_STAGE_VERTEX_BIT offset 0 size 8))))
  ; The vertex buffer has 1 value for each instance, not for each corner.
  (bind ?*pipeline* (gpu-pipeline "examples/shaders/life.vert.spv" "examples/shaders/life.frag.spv" ?*layout*
    (create$ (vulkan-new VkVertexInputBindingDescription binding 0 stride 8 inputRate VK_VERTEX_INPUT_RATE_INSTANCE))
    (create$ (vulkan-new VkVertexInputAttributeDescription location 0 binding 0 format VK_FORMAT_R32G32_SFLOAT offset 0))))
  (bind ?*instances* (gpu-buffer (* 8 ?*columns* ?*rows*) VK_BUFFER_USAGE_VERTEX_BUFFER_BIT))
  (loop-for-count (?x 0 (- ?*columns* 1))
    (loop-for-count (?y 0 (- ?*rows* 1))
      (assert (cell (x ?x) (y ?y)))))
  (assert (clock))
  ; A glider, a small ship, the R pentomino and a row of 10 cells.
  (pattern 2 2    1 0  2 1  0 2  1 2  2 2)
  (pattern 4 20   1 0  4 0  0 1  0 2  4 2  0 3  1 3  2 3  3 3)
  (pattern 26 8   1 0  2 0  0 1  1 1  1 2)
  (pattern 22 22  0 0  1 0  2 0  3 0  4 0  5 0  6 0  7 0  8 0  9 0)
  (assert (phase start))
  (println "life: the window is on the screen"))

(reset)
(start)
(run)
(exit)
