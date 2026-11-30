; examples/window-x11.clp -- the window of the examples on an X display.
; CLIPSX11 makes the window, and it gives the events. An example loads this
; file before examples/window.clp, which has the steps of Vulkan.
; examples/window-wayland.clp has the same functions for a Wayland
; compositor.

(defglobal
  ?*display* = nil ?*window* = nil ?*width* = 0 ?*height* = 0
  ?*resized* = FALSE)

(deffunction window-fail (?message)
  "prints a message and stops the program"
  (println "window: " ?message)
  (exit 1))

;;; ------------------------------------------------------------------------
;;; The window and its events
;;; ------------------------------------------------------------------------

(deffunction window-make (?title ?width ?height)
  "makes the window and asks for its key, pointer, size and close events"
  (bind ?*display* (x-open-display))
  (if (not ?*display*) then (window-fail "no X display; set DISPLAY"))
  (bind ?*width* ?width)
  (bind ?*height* ?height)
  (bind ?*window* (x-create-simple-window ?*display* (default-root-window ?*display*) 0 0 ?width ?height 0 0 0))
  (x-select-input ?*display* ?*window* StructureNotifyMask KeyPressMask KeyReleaseMask
    ButtonPressMask ButtonReleaseMask PointerMotionMask)
  ; The window manager sends a ClientMessage event when the user closes the window.
  (x-change-property ?*display* ?*window* "WM_PROTOCOLS" "ATOM" 32 Replace
    (create$ (x-intern-atom ?*display* "WM_DELETE_WINDOW")))
  (x-store-name ?*display* ?*window* ?title)
  (x-map-window ?*display* ?*window*)
  (x-sync ?*display* FALSE))

(deffunction window-keycode (?name)
  "the code that a key event has for the key with a name of X, for example Escape, space or Left"
  (x-keysym-to-keycode ?*display* (x-string-to-keysym ?name)))

(deffunction window-event ()
  "the next event of the window as a short multifield, or an empty multifield when no event waits:
   (key-press ?code) (key-release ?code) (button-press ?button ?x ?y) (button-release ?button ?x ?y)
   (motion ?x ?y) (resize ?width ?height) (close), and (other) for each other event.
   The function takes 1 event. A rule of the example calls it again for the next one"
  (if (= 0 (x-pending ?*display*)) then (return (create$)))
  (bind ?event (x-next-event ?*display*))
  (bind ?before-last (- (length$ ?event) 1))
  (switch (nth$ 2 ?event)
    (case KeyPress then (return (create$ key-press (nth$ ?before-last ?event))))
    (case KeyRelease then (return (create$ key-release (nth$ ?before-last ?event))))
    (case ButtonPress then
      (return (create$ button-press (nth$ ?before-last ?event) (nth$ 10 ?event) (nth$ 11 ?event))))
    (case ButtonRelease then
      (return (create$ button-release (nth$ ?before-last ?event) (nth$ 10 ?event) (nth$ 11 ?event))))
    (case MotionNotify then (return (create$ motion (nth$ 10 ?event) (nth$ 11 ?event))))
    (case ClientMessage then (return (create$ close)))
    (case ConfigureNotify then
      (if (or (<> ?*width* (nth$ 10 ?event)) (<> ?*height* (nth$ 11 ?event))) then
        (bind ?*width* (nth$ 10 ?event))
        (bind ?*height* (nth$ 11 ?event))
        (bind ?*resized* TRUE)
        (return (create$ resize ?*width* ?*height*)))))
  (create$ other))

;;; ------------------------------------------------------------------------
;;; The surface of Vulkan
;;; ------------------------------------------------------------------------

(deffunction window-surface-extension ()
  "the name of the extension of Vulkan that makes a surface from a window of Xlib"
  "VK_KHR_xlib_surface")

(deffunction window-surface (?instance)
  "the surface of the window. The structure takes the display and the number of the window"
  (vulkan-create-xlib-surface-khr ?instance
    (vulkan-new VkXlibSurfaceCreateInfoKHR dpy ?*display* window ?*window*)))

(deffunction window-destroy ()
  "closes the window and the connection to the X server"
  (x-destroy-window ?*display* ?*window*)
  (x-close-display ?*display*))
