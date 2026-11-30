; examples/window-wayland.clp -- the window of the examples on a Wayland
; compositor. CLIPSWayland makes the window, and it gives the events. An
; example loads this file before examples/window.clp, which has the steps
; of Vulkan. examples/window-x11.clp has the same functions for an X
; display.
;
; The steps are those of each Wayland client:
;   1. Connect, and bind the globals: wl_compositor, xdg_wm_base and
;      wl_seat.
;   2. Make a wl_surface. Give it the role of a window with xdg_surface and
;      xdg_toplevel. Commit it with no buffer.
;   3. The compositor sends xdg_surface.configure. Answer with
;      ack_configure.
;   4. Vulkan makes its surface from the display and the wl_surface. The
;      swapchain attaches the buffers. The window comes on the screen with
;      the first picture.
;
; The program must link with -rdynamic. Refer to the makefile.

(defglobal
  ?*display* = nil ?*window* = nil ?*width* = 0 ?*height* = 0
  ?*resized* = FALSE
  ?*wl-registry* = nil ?*wl-compositor* = nil ?*wl-wm* = nil ?*wl-seat* = nil
  ?*wl-decorations* = nil ?*wl-pointer* = nil ?*wl-keyboard* = nil
  ?*wl-xdg-surface* = nil ?*wl-toplevel* = nil
  ?*wl-configured* = FALSE ?*wl-next-width* = 0 ?*wl-next-height* = 0
  ?*wl-x* = 0 ?*wl-y* = 0)

(deffunction window-fail (?message)
  "prints a message and stops the program"
  (println "window: " ?message)
  (exit 1))

;;; ------------------------------------------------------------------------
;;; The events
;;; ------------------------------------------------------------------------

(deffunction window-bind (?name ?interface ?version ?highest)
  "binds a global with the lower of 2 versions: that of the compositor and the highest that the file uses"
  (wayland-request ?*wl-registry* bind ?name ?interface (min ?version ?highest)))

(deffunction window-global (?name ?interface ?version)
  "binds 1 global of the compositor when the file uses its interface"
  (switch ?interface
    (case "wl_compositor" then (bind ?*wl-compositor* (window-bind ?name wl_compositor ?version 4)))
    (case "xdg_wm_base" then (bind ?*wl-wm* (window-bind ?name xdg_wm_base ?version 2)))
    (case "zxdg_decoration_manager_v1" then
      (bind ?*wl-decorations* (window-bind ?name zxdg_decoration_manager_v1 ?version 1)))
    (case "wl_seat" then
      (if (eq ?*wl-seat* nil) then (bind ?*wl-seat* (window-bind ?name wl_seat ?version 5))))))

(deffunction window-button (?code)
  "the number that X has for a button of the pointer. Wayland gives the code of the kernel: 272 is the left button"
  (switch ?code
    (case 272 then 1)
    (case 274 then 2)
    (case 273 then 3)
    (default ?code)))

(deffunction window-handle (?object ?interface ?event $?arguments)
  "does the work of 1 event of Wayland, and gives the event of the window as a short multifield"
  (switch (sym-cat ?interface "." ?event)
    (case wl_registry.global then (window-global (expand$ ?arguments)))
    ; The compositor checks that the client is alive.
    (case xdg_wm_base.ping then (wayland-request ?object pong (nth$ 1 ?arguments)))
    ; The size that the compositor gives. 0 lets the client select the size.
    (case xdg_toplevel.configure then
      (bind ?*wl-next-width* (nth$ 1 ?arguments))
      (bind ?*wl-next-height* (nth$ 2 ?arguments)))
    ; The end of a group of configure events. The new size starts here.
    (case xdg_surface.configure then
      (wayland-request ?object ack_configure (nth$ 1 ?arguments))
      (bind ?*wl-configured* TRUE)
      (if (and (> ?*wl-next-width* 0) (> ?*wl-next-height* 0)
               (or (<> ?*width* ?*wl-next-width*) (<> ?*height* ?*wl-next-height*))) then
        (bind ?*width* ?*wl-next-width*)
        (bind ?*height* ?*wl-next-height*)
        (bind ?*resized* TRUE)
        (return (create$ resize ?*width* ?*height*))))
    (case xdg_toplevel.close then (return (create$ close)))
    (case wl_seat.capabilities then
      (bind ?capabilities (wayland-enum-name wl_seat capability (nth$ 1 ?arguments)))
      (if (and (eq ?*wl-pointer* nil) (member$ pointer ?capabilities)) then
        (bind ?*wl-pointer* (wayland-request ?object get_pointer)))
      (if (and (eq ?*wl-keyboard* nil) (member$ keyboard ?capabilities)) then
        (bind ?*wl-keyboard* (wayland-request ?object get_keyboard))))
    ; The keymap comes as a file descriptor. The file does not read it.
    (case wl_keyboard.keymap then (wayland-fd-close (nth$ 2 ?arguments)))
    (case wl_keyboard.key then
      (return (create$
        (if (= (nth$ 4 ?arguments) (wayland-enum wl_keyboard key_state pressed)) then key-press else key-release)
        (nth$ 3 ?arguments))))
    (case wl_pointer.enter then
      (bind ?*wl-x* (integer (nth$ 3 ?arguments)))
      (bind ?*wl-y* (integer (nth$ 4 ?arguments)))
      (return (create$ motion ?*wl-x* ?*wl-y*)))
    (case wl_pointer.motion then
      (bind ?*wl-x* (integer (nth$ 2 ?arguments)))
      (bind ?*wl-y* (integer (nth$ 3 ?arguments)))
      (return (create$ motion ?*wl-x* ?*wl-y*)))
    ; A button event has no position: the last motion event gave it. With a
    ; button down, the pointer can go out of the window and the events
    ; continue. A press there is not a press in the window.
    (case wl_pointer.button then
      (if (and (>= ?*wl-x* 0) (>= ?*wl-y* 0) (< ?*wl-x* ?*width*) (< ?*wl-y* ?*height*)) then
        (return (create$
          (if (= (nth$ 4 ?arguments) (wayland-enum wl_pointer button_state pressed))
           then button-press else button-release)
          (window-button (nth$ 3 ?arguments)) ?*wl-x* ?*wl-y*)))))
  (create$ other))

(deffunction window-event ()
  "the next event of the window as a short multifield, or an empty multifield when no event waits:
   (key-press ?code) (key-release ?code) (button-press ?button ?x ?y) (button-release ?button ?x ?y)
   (motion ?x ?y) (resize ?width ?height) (close), and (other) for each other event.
   The function takes 1 event. A rule of the example calls it again for the next one"
  ; With the time 0, the call reads the events that came and does not wait.
  (if (and (= 0 (wayland-pending ?*display*)) (eq (wayland-dispatch ?*display* 0) FALSE)) then
    (window-fail (str-cat "the connection has the error " (implode$ (wayland-error ?*display*)))))
  (bind ?event (wayland-next-event ?*display*))
  (if (eq ?event FALSE) then (return (create$)))
  (window-handle (expand$ ?event)))

(deffunction window-wait ()
  "sends each request, waits until the compositor has done them all, and does the work of each event that came"
  (if (eq (wayland-roundtrip ?*display*) FALSE) then
    (window-fail (str-cat "the connection has the error " (implode$ (wayland-error ?*display*)))))
  (bind ?event (wayland-next-event ?*display*))
  (while (neq ?event FALSE)
    (window-handle (expand$ ?event))
    (bind ?event (wayland-next-event ?*display*))))

;;; ------------------------------------------------------------------------
;;; The window
;;; ------------------------------------------------------------------------

(deffunction window-make (?title ?width ?height)
  "makes the window and waits for the first configure event"
  (bind ?*display* (wayland-connect))
  (if (not ?*display*) then (window-fail "no Wayland compositor; set WAYLAND_DISPLAY"))
  (bind ?*width* ?width)
  (bind ?*height* ?height)
  (bind ?*wl-registry* (wayland-request ?*display* get_registry))
  (window-wait)
  (if (or (eq ?*wl-compositor* nil) (eq ?*wl-wm* nil)) then
    (window-fail "the compositor does not have wl_compositor and xdg_wm_base"))
  (bind ?*window* (wayland-request ?*wl-compositor* create_surface))
  (bind ?*wl-xdg-surface* (wayland-request ?*wl-wm* get_xdg_surface ?*window*))
  (bind ?*wl-toplevel* (wayland-request ?*wl-xdg-surface* get_toplevel))
  (wayland-request ?*wl-toplevel* set_title ?title)
  (wayland-request ?*wl-toplevel* set_app_id "clips.vulkan")
  ; Some compositors draw the title bar when the client asks for it.
  (if (neq ?*wl-decorations* nil) then
    (wayland-request (wayland-request ?*wl-decorations* get_toplevel_decoration ?*wl-toplevel*)
      set_mode (wayland-enum zxdg_toplevel_decoration_v1 mode server_side)))
  (wayland-request ?*window* commit)
  (while (not ?*wl-configured*) (window-wait))
  ; The size of the first configure event is the size of the first swapchain.
  (bind ?*resized* FALSE))

(deffunction window-keycode (?name)
  "the code that a key event has for the key with a name of X, for example Escape, space or Left.
   Wayland gives the code of the kernel for the position of a key, and a keymap gives the name.
   This table has the positions of a US keyboard. A program for each keyboard reads the keymap
   that wl_keyboard.keymap gives, for example with the library xkbcommon"
  (bind ?codes (create$
    "Escape" 1 "1" 2 "2" 3 "3" 4 "4" 5 "5" 6 "6" 7 "7" 8 "8" 9 "9" 10 "0" 11
    "minus" 12 "equal" 13 "BackSpace" 14 "Tab" 15
    "q" 16 "w" 17 "e" 18 "r" 19 "t" 20 "y" 21 "u" 22 "i" 23 "o" 24 "p" 25 "Return" 28
    "a" 30 "s" 31 "d" 32 "f" 33 "g" 34 "h" 35 "j" 36 "k" 37 "l" 38
    "z" 44 "x" 45 "c" 46 "v" 47 "b" 48 "n" 49 "m" 50 "space" 57
    "Up" 103 "Left" 105 "Right" 106 "Down" 108))
  (bind ?at (member$ ?name ?codes))
  (if ?at then (nth$ (+ ?at 1) ?codes) else 0))

;;; ------------------------------------------------------------------------
;;; The surface of Vulkan
;;; ------------------------------------------------------------------------

(deffunction window-surface-extension ()
  "the name of the extension of Vulkan that makes a surface from a surface of Wayland"
  "VK_KHR_wayland_surface")

(deffunction window-surface (?instance)
  "the surface of the window. The structure takes the addresses that the Wayland client library has for
   the display and for the wl_surface. A value of CLIPSWayland is not such an address:
   wayland-object-pointer gives it"
  (vulkan-create-wayland-surface-khr ?instance
    (vulkan-new VkWaylandSurfaceCreateInfoKHR
      display (wayland-object-pointer ?*display*)
      surface (wayland-object-pointer ?*window*))))

(deffunction window-destroy ()
  "closes the window and the connection to the compositor"
  (wayland-request ?*wl-toplevel* destroy)
  (wayland-request ?*wl-xdg-surface* destroy)
  (wayland-request ?*window* destroy)
  (wayland-roundtrip ?*display*)
  (wayland-disconnect ?*display*))
