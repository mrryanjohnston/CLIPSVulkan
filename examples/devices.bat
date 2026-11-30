; examples/devices.bat -- shows each Vulkan device of the machine: its name,
; its type, its version of the API, its queue families and its memory. The
; example needs a Vulkan driver. It needs no display. Run it from the root
; of the library:
;   vendor/clips/clips -f2 examples/devices.bat

(deffunction megabytes (?bytes)
  (div ?bytes 1048576))

(deffunction show-device (?physical)
  "prints the properties of 1 physical device"
  (bind ?properties (vulkan-get-physical-device-properties ?physical))
  (println "device: " (vulkan-get ?properties deviceName))
  (println "  type: " (vulkan-get ?properties deviceType))
  (println "  api: " (implode$ (vulkan-api-version-parts (vulkan-get ?properties apiVersion))))
  (println "  largest 2D image: " (vulkan-get (vulkan-get ?properties limits) maxImageDimension2D))
  (println "  extensions: " (length$ (vulkan-enumerate-device-extension-properties ?physical nil)))
  ; A flags member gives a multifield with the name of each bit.
  (bind ?index 0)
  (foreach ?family (vulkan-get-physical-device-queue-family-properties ?physical)
    (println "  queue family " ?index ": " (vulkan-get ?family queueCount) " queues, "
             (implode$ (vulkan-get ?family queueFlags)))
    (bind ?index (+ ?index 1)))
  ; The member memoryHeaps is an array of 16 structures. memoryHeapCount gives the number in use.
  (bind ?memory (vulkan-get-physical-device-memory-properties ?physical))
  (bind ?heaps (vulkan-get ?memory memoryHeaps))
  (loop-for-count (?i 1 (vulkan-get ?memory memoryHeapCount))
    (println "  memory heap " (- ?i 1) ": " (megabytes (vulkan-get (nth$ ?i ?heaps) size)) " MB "
             (implode$ (vulkan-get (nth$ ?i ?heaps) flags)))))

(deffunction main ()
  (if (not (vulkan-open)) then
    (println "devices: the machine has no Vulkan loader")
    (return))
  (println "loader: Vulkan " (implode$ (vulkan-api-version-parts (vulkan-enumerate-instance-version))))
  (println "instance extensions: " (length$ (vulkan-enumerate-instance-extension-properties nil)))
  (bind ?instance (vulkan-create-instance
    (vulkan-new VkInstanceCreateInfo
      pApplicationInfo (vulkan-new VkApplicationInfo
        pApplicationName "devices"
        apiVersion (vulkan-api-version 1 0)))))
  (if (not ?instance) then
    (println "devices: no instance: " (vulkan-result))
    (return))
  (bind ?devices (vulkan-enumerate-physical-devices ?instance))
  (println "devices: " (length$ ?devices))
  (foreach ?physical ?devices (show-device ?physical))
  (vulkan-destroy-instance ?instance))

(main)
(exit)
