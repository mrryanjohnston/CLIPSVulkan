; examples/hello.bat -- the first example of CLIPSVulkan. It needs no
; display and no Vulkan driver. Run it from the root of the library:
;   vendor/clips/clips -f2 examples/hello.bat

(deffunction main ()
  (println "CLIPSVulkan " (vulkan-version))
  (println "commands: " (length$ (vulkan-commands)))
  (println "structures: " (length$ (vulkan-structures)))
  ; A structure is a value. The member sType has its value from the start.
  (bind ?info (vulkan-new VkApplicationInfo
    pApplicationName "hello"
    apiVersion (vulkan-api-version 1 3)))
  (println (vulkan-type ?info) " has the members " (implode$ (vulkan-members ?info)))
  (println "sType: " (vulkan-get ?info sType))
  (println "pApplicationName: " (vulkan-get ?info pApplicationName))
  (println "apiVersion: " (implode$ (vulkan-api-version-parts (vulkan-get ?info apiVersion))))
  ; A command is a function. Its arguments are the inputs of the command.
  (println "vulkan-create-instance takes " (implode$ (vulkan-arguments vulkan-create-instance))
           " and gives " (implode$ (vulkan-outputs vulkan-create-instance))))

(main)
(exit)
