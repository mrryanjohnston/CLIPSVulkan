;; tests/test.bat -- the tests of CLIPSVulkan. make test runs each example
;; of the makefile as a program of its own, writes its output under
;; vendor/tests/, and then runs this file from the root of the library:
;;
;;   make test
;;   make test CLIPS=/path/to/clips
;;
;; A case is 1 expect form: a name, the expected value and the call. An
;; example is 1 expect-example form. The exit status is 1 when a case fails,
;; when a form of this file does not load, or when a case stops with an
;; error.
;;
;; The cases of test-tables need no Vulkan driver. The cases of test-device
;; need one. They do not run on a machine with no driver, and the last line
;; then says so.
(set-reset-globals FALSE)
(defglobal ?*test-ran* = 0 ?*test-failed* = 0 ?*test-skipped* = 0)

(deffunction expect (?what ?expected ?actual)
  "1 case: counts it, and prints it when the 2 values are not equal"
  (bind ?*test-ran* (+ ?*test-ran* 1))
  (if (neq ?expected ?actual) then
    (bind ?*test-failed* (+ ?*test-failed* 1))
    (println "FAILED: " ?what)
    (println "  expected: " ?expected)
    (println "  actual:   " ?actual)))

(deffunction skip (?what ?cause)
  "counts a part of the tests that does not run on this machine"
  (bind ?*test-skipped* (+ ?*test-skipped* 1))
  (println "skipped: " ?what ": " ?cause))

(deffunction test-lines (?file)
  "the lines of a file, or FALSE when the file does not open"
  (if (not (open ?file test-file "r")) then (return FALSE))
  (bind ?lines (create$))
  (bind ?line (readline test-file))
  (while (neq ?line EOF)
    (bind ?lines (create$ ?lines ?line))
    (bind ?line (readline test-file)))
  (close test-file)
  ?lines)

(deffunction test-blank (?line)
  "TRUE for a line of an .expected file that is empty, has only spaces and tabs, or starts with #"
  (if (eq (sub-string 1 1 ?line) "#") then (return TRUE))
  (loop-for-count (?i 1 (str-length ?line))
    (if (not (member$ (sub-string ?i ?i ?line) (create$ " " "	"))) then (return FALSE)))
  TRUE)

(deffunction test-example-problem (?name)
  "the first problem of 1 example, or FALSE. make test wrote its output to vendor/tests/<name>.out and its errors to vendor/tests/<name>.err"
  (bind ?printed (test-lines (str-cat "vendor/tests/" ?name ".out")))
  (bind ?errors (test-lines (str-cat "vendor/tests/" ?name ".err")))
  (bind ?expected (test-lines (str-cat "examples/" ?name ".expected")))
  (if (or (eq ?printed FALSE) (eq ?errors FALSE)) then (return "make test did not run it; add it to EXAMPLES in the makefile"))
  (if (eq ?expected FALSE) then (return (str-cat "examples/" ?name ".expected does not open")))
  (if (> (length$ ?errors) 0) then (return (str-cat "it wrote an error: " (nth$ 1 ?errors))))
  (foreach ?line ?expected
    (if (not (test-blank ?line)) then
      (bind ?found FALSE)
      (foreach ?each ?printed
        (if (neq FALSE (str-index ?line ?each)) then (bind ?found TRUE) (break)))
      (if (not ?found) then (return (str-cat "the output has no line with: " ?line)))))
  FALSE)

(deffunction expect-example (?name)
  "1 example: each line of examples/<name>.expected must be a part of 1 line that the example printed, and the example must write no error"
  (expect (str-cat "examples/" ?name) FALSE (test-example-problem ?name)))

(deffunction expect-window-example (?name $?lines)
  "1 example that opens a window. tests/run.sh wrote to vendor/tests/<name>.skip the word run, or the cause that stopped it. ?lines are more lines that the output must have"
  (bind ?state (test-lines (str-cat "vendor/tests/" ?name ".skip")))
  (if (or (eq ?state FALSE) (= 0 (length$ ?state))) then
    (expect (str-cat "examples/" ?name) "a run of tests/run.sh" "no run")
    (return))
  (if (neq (nth$ 1 ?state) "run") then
    (skip (str-cat "examples/" ?name) (nth$ 1 ?state))
    (return))
  (expect-example ?name)
  (bind ?printed (test-lines (str-cat "vendor/tests/" ?name ".out")))
  (foreach ?line ?lines
    (expect (str-cat "examples/" ?name " prints " ?line) TRUE (neq FALSE (member$ ?line ?printed)))))

(deffunction test-end ()
  "prints the count and gives the exit status"
  (println "CLIPSVulkan: " ?*test-ran* " ran, " ?*test-failed* " failed"
           (if (> ?*test-skipped* 0) then (str-cat ", " ?*test-skipped* " skipped") else ""))
  (if (= 0 ?*test-failed*) then 0 else 1))

;;; ------------------------------------------------------------------------
;;; The cases that need no driver: the tables, the structures, the enums and
;;; the blocks of memory
;;; ------------------------------------------------------------------------

(deffunction test-structures ()
  (bind ?app (vulkan-new VkApplicationInfo pApplicationName "test" applicationVersion 7 apiVersion (vulkan-api-version 1 2 3)))
  (expect "the type of a structure" VkApplicationInfo (vulkan-type ?app))
  (expect "sType has its value" VK_STRUCTURE_TYPE_APPLICATION_INFO (vulkan-get ?app sType))
  (expect "a string member" "test" (vulkan-get ?app pApplicationName))
  (expect "a string member with no value" nil (vulkan-get ?app pEngineName))
  (expect "an integer member" 7 (vulkan-get ?app applicationVersion))
  (expect "the parts of a version" (create$ 1 2 3) (vulkan-api-version-parts (vulkan-get ?app apiVersion)))
  (expect "vulkan-set gives the structure" ?app (vulkan-set ?app pEngineName "engine" engineVersion 2))
  (expect "a member after vulkan-set" "engine" (vulkan-get ?app pEngineName))
  (expect "a string goes back to nil" nil (progn (vulkan-set ?app pEngineName nil) (vulkan-get ?app pEngineName)))
  (expect "the members of a type" (create$ sType pNext pApplicationName applicationVersion pEngineName engineVersion apiVersion)
    (vulkan-members VkApplicationInfo))
  (expect "the size of a type" 48 (vulkan-size VkApplicationInfo))
  (expect "the position of a member" 16 (vulkan-offset VkApplicationInfo pApplicationName))
  (expect "the size of a structure value" 48 (vulkan-memory-size ?app))
  (expect "a type that is not in the headers" FALSE (vulkan-type 3))

  ; An array of strings sets its count.
  (bind ?info (vulkan-new VkInstanceCreateInfo pApplicationInfo ?app ppEnabledExtensionNames (create$ "a" "bc" "def")))
  (expect "the count of an array of strings" 3 (vulkan-get ?info enabledExtensionCount))
  (expect "an array of strings" (create$ "a" "bc" "def") (vulkan-get ?info ppEnabledExtensionNames))
  (expect "an array with no value" (create$) (vulkan-get ?info ppEnabledLayerNames))
  (expect "a pointer to a structure gives a structure of the type" VkApplicationInfo (vulkan-type (vulkan-get ?info pApplicationInfo)))
  (expect "a pointer to a structure gives its members" "test" (vulkan-get (vulkan-get ?info pApplicationInfo) pApplicationName))
  (expect "an empty array sets the count to 0" 0
    (progn (vulkan-set ?info ppEnabledExtensionNames (create$)) (vulkan-get ?info enabledExtensionCount)))

  ; Enums, flags and booleans.
  (bind ?image (vulkan-new VkImageCreateInfo format VK_FORMAT_R8G8B8A8_UNORM
    usage (create$ VK_IMAGE_USAGE_SAMPLED_BIT VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT)
    extent (vulkan-new VkExtent3D width 4 height 5 depth 6)))
  (expect "an enum member" VK_FORMAT_R8G8B8A8_UNORM (vulkan-get ?image format))
  (expect "an enum member takes an integer" VK_FORMAT_B8G8R8A8_SRGB (progn (vulkan-set ?image format 50) (vulkan-get ?image format)))
  (expect "a flags member" (create$ VK_IMAGE_USAGE_SAMPLED_BIT VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT) (vulkan-get ?image usage))
  (expect "a flags member with 1 name" (create$ VK_IMAGE_USAGE_STORAGE_BIT)
    (progn (vulkan-set ?image usage VK_IMAGE_USAGE_STORAGE_BIT) (vulkan-get ?image usage)))
  (expect "a flags member with no bit" (create$) (vulkan-get ?image flags))
  (expect "a structure in a structure" (create$ 4 5 6)
    (create$ (vulkan-get (vulkan-get ?image extent) width) (vulkan-get (vulkan-get ?image extent) height)
             (vulkan-get (vulkan-get ?image extent) depth)))
  (bind ?swapchain (vulkan-new VkSwapchainCreateInfoKHR clipped TRUE))
  (expect "a boolean member" TRUE (vulkan-get ?swapchain clipped))
  (expect "a handle member with no value" nil (vulkan-get ?swapchain oldSwapchain))

  ; Floats, arrays of fixed length, and unions.
  (bind ?viewport (vulkan-new VkViewport width 640 height 480.5 maxDepth 1.0))
  (expect "a float member" (create$ 640.0 480.5 1.0)
    (create$ (vulkan-get ?viewport width) (vulkan-get ?viewport height) (vulkan-get ?viewport maxDepth)))
  (bind ?blend (vulkan-new VkPipelineColorBlendStateCreateInfo blendConstants (create$ 0.25 0.5 0.75 1.0)))
  (expect "an array of fixed length" (create$ 0.25 0.5 0.75 1.0) (vulkan-get ?blend blendConstants))
  (bind ?clear (vulkan-new VkClearValue color (vulkan-new VkClearColorValue float32 (create$ 0.5 0.25 0.125 1.0))))
  (expect "a union" (create$ 0.5 0.25 0.125 1.0) (vulkan-get (vulkan-get ?clear color) float32))
  (expect "the other member of a union has the same bytes" 1056964608
    (nth$ 1 (vulkan-get (vulkan-get ?clear color) uint32)))

  ; An array of structures sets its count, and an array of numbers too.
  (bind ?queue (vulkan-new VkDeviceQueueCreateInfo queueFamilyIndex 2 pQueuePriorities (create$ 1.0 0.5)))
  (expect "the count of an array of numbers" 2 (vulkan-get ?queue queueCount))
  (expect "an array of numbers" (create$ 1.0 0.5) (vulkan-get ?queue pQueuePriorities))
  (bind ?device (vulkan-new VkDeviceCreateInfo pQueueCreateInfos (create$ ?queue ?queue)))
  (expect "the count of an array of structures" 2 (vulkan-get ?device queueCreateInfoCount))
  (expect "an array of structures" 2 (vulkan-get (nth$ 2 (vulkan-get ?device pQueueCreateInfos)) queueFamilyIndex))
  (expect "1 structure is an array of 1" 1
    (vulkan-get (vulkan-new VkDeviceCreateInfo pQueueCreateInfos ?queue) queueCreateInfoCount))

  ; A chain of structures.
  (bind ?features (vulkan-new VkPhysicalDeviceFeatures2 pNext (vulkan-new VkPhysicalDeviceVulkan12Features timelineSemaphore TRUE)))
  (expect "the next structure of a chain" VkPhysicalDeviceVulkan12Features (vulkan-type (vulkan-get ?features pNext)))
  (expect "a member of the next structure" TRUE (vulkan-get (vulkan-get ?features pNext) timelineSemaphore))
  (expect "a chain with no next structure" nil (vulkan-get (vulkan-new VkPhysicalDeviceFeatures2) pNext))

  ; The code of a shader: a block of memory sets the size in bytes.
  (bind ?code (vulkan-memory 16))
  (expect "the size of the code of a shader" 16
    (vulkan-get (vulkan-new VkShaderModuleCreateInfo pCode ?code) codeSize))
  (expect "a constant of the API in an integer member" 4294967295
    (vulkan-get (vulkan-new VkSubpassDependency srcSubpass VK_SUBPASS_EXTERNAL) srcSubpass)))

(deffunction test-enums ()
  (expect "the number of an entry" 44 (vulkan-enum VK_FORMAT_B8G8R8A8_UNORM))
  (expect "the bits of 2 entries" 3 (vulkan-enum VK_QUEUE_GRAPHICS_BIT VK_QUEUE_COMPUTE_BIT))
  (expect "the bits of a multifield of entries" 3 (vulkan-enum (create$ VK_QUEUE_GRAPHICS_BIT VK_QUEUE_COMPUTE_BIT)))
  (expect "a constant of the API" 256 (vulkan-enum VK_MAX_PHYSICAL_DEVICE_NAME_SIZE))
  (expect "the name of a number" VK_FORMAT_B8G8R8A8_UNORM (vulkan-enum-name VkFormat 44))
  (expect "a number with no name" FALSE (vulkan-enum-name VkFormat 999999))
  (expect "the names of the bits" (create$ VK_QUEUE_GRAPHICS_BIT VK_QUEUE_COMPUTE_BIT) (vulkan-enum-name VkQueueFlagBits 3))
  (expect "the name of a flags type gives its bits" (create$ VK_QUEUE_GRAPHICS_BIT VK_QUEUE_COMPUTE_BIT) (vulkan-enum-name VkQueueFlags 3))
  (expect "the entries of an enum" TRUE (neq FALSE (member$ VK_SUCCESS (vulkan-enum-entries VkResult))))
  (expect "a negative entry" -3 (vulkan-enum VK_ERROR_INITIALIZATION_FAILED))
  (expect "a version of the API" 4206592 (vulkan-api-version 1 3))
  (expect "the parts of a version of the API" (create$ 1 3 250) (vulkan-api-version-parts (vulkan-api-version 1 3 250))))

(deffunction test-memory ()
  (bind ?memory (vulkan-memory 32))
  (expect "the type of a block" memory (vulkan-type ?memory))
  (expect "the size of a block" 32 (vulkan-memory-size ?memory))
  (expect "a new block has the value 0" (create$ 0 0 0 0) (vulkan-memory-read ?memory 0 uint32 4))
  (expect "a write gives the next position" 12 (vulkan-memory-write ?memory 0 float 1.0 (create$ 2.5 -3.0)))
  (expect "floats" (create$ 1.0 2.5 -3.0) (vulkan-memory-read ?memory 0 float 3))
  (expect "the bytes of a float" 1065353216 (vulkan-memory-read ?memory 0 uint32))
  (expect "signed and unsigned bytes" (create$ -1 255) (progn (vulkan-memory-write ?memory 16 int8 -1)
    (create$ (vulkan-memory-read ?memory 16 int8) (vulkan-memory-read ?memory 16 uint8))))
  (expect "16 bits" (create$ 513 2 1) (progn (vulkan-memory-write ?memory 20 uint16 513)
    (create$ (vulkan-memory-read ?memory 20 uint16) (vulkan-memory-read ?memory 21 uint8) (vulkan-memory-read ?memory 20 uint8))))
  (expect "64 bits and doubles" (create$ 1099511627776 0.1) (progn (vulkan-memory-write ?memory 24 int64 1099511627776)
    (bind ?first (vulkan-memory-read ?memory 24 int64)) (vulkan-memory-write ?memory 24 double 0.1)
    (create$ ?first (vulkan-memory-read ?memory 24 double))))
  (bind ?copy (vulkan-memory 12))
  (expect "a copy gives the next position" 12 (vulkan-memory-copy ?copy 0 ?memory 0 12))
  (expect "the bytes of a copy" (create$ 1.0 2.5 -3.0) (vulkan-memory-read ?copy 0 float 3))
  (expect "a save gives the number of bytes" 12 (vulkan-memory-save ?copy "vendor/tests/memory.bin"))
  (bind ?file (vulkan-memory-file "vendor/tests/memory.bin"))
  (expect "the size of a file" 12 (vulkan-memory-size ?file))
  (expect "the bytes of a file" (create$ 1.0 2.5 -3.0) (vulkan-memory-read ?file 0 float 3))
  (expect "a file that is not there" FALSE (vulkan-memory-file "vendor/tests/no-such-file"))
  ; The bytes of a structure are a block too.
  (bind ?extent (vulkan-new VkExtent2D width 3 height 9))
  (expect "the bytes of a structure" (create$ 3 9) (vulkan-memory-read ?extent 0 uint32 2)))

(deffunction test-commands ()
  (expect "1 function for each command" TRUE (neq FALSE (member$ vulkan-create-instance (vulkan-commands))))
  (expect "the structures of the headers" TRUE (neq FALSE (member$ VkInstanceCreateInfo (vulkan-structures))))
  (expect "the arguments of a command" (create$ pCreateInfo) (vulkan-arguments vulkan-create-instance))
  (expect "the name of the API finds a command" (create$ pCreateInfo) (vulkan-arguments vkCreateInstance))
  (expect "the outputs of a command" (create$ pInstance) (vulkan-outputs vulkan-create-instance))
  (expect "the count of an array is not an argument" (create$ commandBuffer firstBinding pBuffers pOffsets)
    (vulkan-arguments vulkan-cmd-bind-vertex-buffers))
  (expect "the count of a list is not an output" (create$ pPhysicalDevices)
    (vulkan-outputs vulkan-enumerate-physical-devices))
  (expect "the allocator is not an argument" (create$ device buffer) (vulkan-arguments vulkan-destroy-buffer))
  (expect "a function exists for a command of an extension" TRUE
    (neq FALSE (member$ vulkan-create-swapchain-khr (get-function-list))))
  ; A handle of an other library: the same number gives the same value.
  (bind ?handle (vulkan-handle VkSurfaceKHR 4660))
  (expect "the type of a handle" VkSurfaceKHR (vulkan-type ?handle))
  (expect "the number of a handle" 4660 (vulkan-handle-value ?handle))
  (expect "the same number gives the same handle" ?handle (vulkan-handle VkSurfaceKHR 4660))
  (expect "the number 0 is no handle" nil (vulkan-handle VkSurfaceKHR 0))
  (expect "a handle in a member" ?handle (vulkan-get (vulkan-new VkSwapchainCreateInfoKHR surface ?handle) surface)))

;;; ------------------------------------------------------------------------
;;; The cases that need a driver
;;; ------------------------------------------------------------------------

(deffunction test-memory-type (?physical ?bits $?flags)
  (bind ?types (vulkan-get (vulkan-get-physical-device-memory-properties ?physical) memoryTypes))
  (loop-for-count (?i 0 (- (length$ ?types) 1))
    (if (and (= 1 (mod (div ?bits (integer (** 2 ?i))) 2))
             (subsetp ?flags (vulkan-get (nth$ (+ ?i 1) ?types) propertyFlags)))
     then (return ?i)))
  FALSE)

(deffunction test-device ()
  (if (not (vulkan-open)) then
    (skip "the cases with a device" "the machine has no Vulkan loader")
    (return))
  (expect "the version of the loader" 1 (nth$ 1 (vulkan-api-version-parts (vulkan-enumerate-instance-version))))
  (expect "a list of structures" VkExtensionProperties
    (vulkan-type (nth$ 1 (vulkan-enumerate-instance-extension-properties nil))))
  ; An error of a command gives FALSE, and vulkan-result gives its name.
  (expect "an error gives FALSE" FALSE
    (vulkan-create-instance (vulkan-new VkInstanceCreateInfo ppEnabledExtensionNames (create$ "VK_no_such_extension"))))
  (expect "the name of the error" VK_ERROR_EXTENSION_NOT_PRESENT (vulkan-result))
  (bind ?instance (vulkan-create-instance (vulkan-new VkInstanceCreateInfo
    pApplicationInfo (vulkan-new VkApplicationInfo pApplicationName "test" apiVersion (vulkan-api-version 1 0)))))
  (if (not ?instance) then
    (skip "the cases with a device" (str-cat "the loader gives no instance: " (vulkan-result)))
    (return))
  (expect "the result of the last command" VK_SUCCESS (vulkan-result))
  (expect "the type of an instance" VkInstance (vulkan-type ?instance))
  (bind ?devices (vulkan-enumerate-physical-devices ?instance))
  (if (= 0 (length$ ?devices)) then
    (vulkan-destroy-instance ?instance)
    (skip "the cases with a device" "the machine has no Vulkan driver")
    (return))
  (bind ?physical (nth$ 1 ?devices))
  (expect "the type of a physical device" VkPhysicalDevice (vulkan-type ?physical))
  (expect "the same handle is the same value" ?devices (vulkan-enumerate-physical-devices ?instance))
  (bind ?properties (vulkan-get-physical-device-properties ?physical))
  (expect "a structure that a command fills" VkPhysicalDeviceProperties (vulkan-type ?properties))
  (expect "a string of fixed length" TRUE (> (str-length (vulkan-get ?properties deviceName)) 0))
  (expect "an enum that a command fills" TRUE
    (neq FALSE (member$ (vulkan-get ?properties deviceType) (vulkan-enum-entries VkPhysicalDeviceType))))
  ; The program gives the structure of a chain, and the command fills it.
  (bind ?features (vulkan-new VkPhysicalDeviceFeatures2))
  (if (member$ vulkan-get-physical-device-features2 (get-function-list)) then
    (if (>= (vulkan-get ?properties apiVersion) (vulkan-api-version 1 1)) then
      (expect "a command fills the structure of the program" ?features (vulkan-get-physical-device-features2 ?physical ?features))))
  (bind ?families (vulkan-get-physical-device-queue-family-properties ?physical))
  (expect "a list with no result" TRUE (> (length$ ?families) 0))
  (bind ?family 0)
  (foreach ?each ?families
    (if (member$ VK_QUEUE_GRAPHICS_BIT (vulkan-get ?each queueFlags)) then (bind ?family (- ?each-index 1)) (break)))
  (bind ?device (vulkan-create-device ?physical (vulkan-new VkDeviceCreateInfo
    pQueueCreateInfos (vulkan-new VkDeviceQueueCreateInfo queueFamilyIndex ?family pQueuePriorities (create$ 1.0)))))
  (expect "the type of a device" VkDevice (vulkan-type ?device))
  (bind ?queue (vulkan-get-device-queue ?device ?family 0))
  (expect "the type of a queue" VkQueue (vulkan-type ?queue))

  ; A buffer: the program writes it, a command copies it, and the program reads the copy.
  (bind ?from (vulkan-create-buffer ?device (vulkan-new VkBufferCreateInfo size 64 usage VK_BUFFER_USAGE_TRANSFER_SRC_BIT sharingMode VK_SHARING_MODE_EXCLUSIVE)))
  (bind ?to (vulkan-create-buffer ?device (vulkan-new VkBufferCreateInfo size 64 usage VK_BUFFER_USAGE_TRANSFER_DST_BIT sharingMode VK_SHARING_MODE_EXCLUSIVE)))
  (bind ?needs (vulkan-get-buffer-memory-requirements ?device ?from))
  (expect "a size that a command fills" TRUE (>= (vulkan-get ?needs size) 64))
  (bind ?type (test-memory-type ?physical (vulkan-get ?needs memoryTypeBits) VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))
  (bind ?from-memory (vulkan-allocate-memory ?device (vulkan-new VkMemoryAllocateInfo allocationSize (vulkan-get ?needs size) memoryTypeIndex ?type)))
  (bind ?needs (vulkan-get-buffer-memory-requirements ?device ?to))
  (bind ?type (test-memory-type ?physical (vulkan-get ?needs memoryTypeBits) VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT VK_MEMORY_PROPERTY_HOST_COHERENT_BIT))
  (bind ?to-memory (vulkan-allocate-memory ?device (vulkan-new VkMemoryAllocateInfo allocationSize (vulkan-get ?needs size) memoryTypeIndex ?type)))
  (expect "a command with no output gives its result" VK_SUCCESS (vulkan-bind-buffer-memory ?device ?from ?from-memory 0))
  (vulkan-bind-buffer-memory ?device ?to ?to-memory 0)
  (bind ?mapped (vulkan-map-memory ?device ?from-memory 0 64 0))
  (expect "mapped memory is a block" memory (vulkan-type ?mapped))
  (expect "the size of mapped memory" 64 (vulkan-memory-size ?mapped))
  (vulkan-memory-write ?mapped 0 uint32 11 22 33 44)
  (expect "a command with no result gives TRUE" TRUE (vulkan-unmap-memory ?device ?from-memory))
  (bind ?pool (vulkan-create-command-pool ?device (vulkan-new VkCommandPoolCreateInfo queueFamilyIndex ?family)))
  (bind ?buffers (vulkan-allocate-command-buffers ?device (vulkan-new VkCommandBufferAllocateInfo
    commandPool ?pool level VK_COMMAND_BUFFER_LEVEL_PRIMARY commandBufferCount 2)))
  (expect "the length of an output comes from a structure" 2 (length$ ?buffers))
  (bind ?commands (nth$ 1 ?buffers))
  (vulkan-begin-command-buffer ?commands (vulkan-new VkCommandBufferBeginInfo))
  (vulkan-cmd-copy-buffer ?commands ?from ?to (vulkan-new VkBufferCopy size 16))
  (vulkan-end-command-buffer ?commands)
  (bind ?fence (vulkan-create-fence ?device (vulkan-new VkFenceCreateInfo)))
  (expect "a fence that is not signaled" VK_NOT_READY (vulkan-get-fence-status ?device ?fence))
  (expect "the commands go to the queue" VK_SUCCESS
    (vulkan-queue-submit ?queue (vulkan-new VkSubmitInfo pCommandBuffers (create$ ?commands)) ?fence))
  (expect "the wait for a fence" VK_SUCCESS (vulkan-wait-for-fences ?device (create$ ?fence) TRUE VK_WHOLE_SIZE))
  (bind ?mapped (vulkan-map-memory ?device ?to-memory 0 VK_WHOLE_SIZE 0))
  (expect "the bytes that the device copied" (create$ 11 22 33 44) (vulkan-memory-read ?mapped 0 uint32 4))
  (vulkan-unmap-memory ?device ?to-memory)

  ; A destroyed handle is not usable.
  (vulkan-destroy-fence ?device ?fence)
  (expect "a destroyed handle has no type" FALSE (vulkan-type ?fence))
  (expect "2 command buffers go away with 1 call" TRUE (vulkan-free-command-buffers ?device ?pool ?buffers))
  (expect "a freed handle has no type" FALSE (vulkan-type ?commands))
  (vulkan-destroy-command-pool ?device ?pool)
  (vulkan-destroy-buffer ?device ?from)
  (vulkan-destroy-buffer ?device ?to)
  (vulkan-free-memory ?device ?from-memory)
  (vulkan-free-memory ?device ?to-memory)
  (vulkan-destroy-device ?device)
  (expect "the instance goes away" TRUE (vulkan-destroy-instance ?instance))
  (expect "a destroyed instance has no type" FALSE (vulkan-type ?instance))
  (expect-example devices)
  (expect-example offscreen))

(deffunction test-cases ()
  (expect "version" "0.1.0 vulkan " (sub-string 1 13 (vulkan-version)))
  (test-structures)
  (test-enums)
  (test-memory)
  (test-commands)
  (expect-example hello)
  (test-device)
  (expect-window-example triangle)
  (expect-window-example cube)
  (expect-window-example life "life: 10 generations, 47 cells")
  (expect-window-example plasma))

(exit (progn (test-cases) (test-end)))
(exit 1)
