# The API of CLIPSVulkan

Each name has the prefix `vulkan-`. The library has 2 groups of functions:

- 1 function for each command of Vulkan. This file gives the rules that
  each of them obeys. The
  [Vulkan specification](https://registry.khronos.org/vulkan/) is the
  reference for what a command does.
- The functions for structures, enums, handles and blocks of memory. This
  file gives each of them.

## How the library operates

### Objects

A structure, a handle and a block of memory are values of CLIPS: external
addresses. A program binds them, puts them in facts and compares them.

```
<vulkan-VkInstanceCreateInfo-3>    a structure
<vulkan-VkDevice-9>                a handle
<vulkan-memory-12>                 a block of memory
<vulkan-destroyed-9>               a handle after its destroy command
<vulkan-closed-3>                  an object after the shutdown of the library
```

The library releases the memory of a structure or of a block when no value
of the program uses it. A structure keeps each thing that its members
point to. Thus a program can make a structure in the arguments of an other
structure, and it does not free a structure.

Two values of the same handle are equal. A rule can match a handle in 2
facts.

The library does not destroy an object of Vulkan. The program calls the
destroy command of each object that it made, as a C program does. A handle
is not usable after its destroy command or its free command.

### Commands

The name of the function of a command is the name of the command in lower
case, with `vulkan-` in place of `vk` and a `-` between the words:

| Command | Function |
| --- | --- |
| `vkCreateInstance` | `vulkan-create-instance` |
| `vkCmdBindVertexBuffers` | `vulkan-cmd-bind-vertex-buffers` |
| `vkCreateSwapchainKHR` | `vulkan-create-swapchain-khr` |
| `vkGetPhysicalDeviceFeatures2` | `vulkan-get-physical-device-features2` |

The arguments of the function are the input parameters of the command, in
the sequence of the command. The library gives these parameters, and the
program does not:

- `pAllocator`. The library gives `NULL`.
- A parameter that is the length of an input array. The library counts the
  values. Two arrays that have the same length parameter must have the
  same number of values.
- Each output parameter.

`vulkan-arguments` gives the names of the arguments of a function, and
`vulkan-outputs` gives the names of its outputs.

```clips
(vulkan-arguments vulkan-cmd-bind-vertex-buffers)   ; (commandBuffer firstBinding pBuffers pOffsets)
(vulkan-outputs vulkan-create-device)               ; (pDevice)
```

The value of a call is the output of the command:

| The command | The value of the call |
| --- | --- |
| has 1 output that is not an array | the output |
| has an output array, or more than 1 output | a multifield |
| has no output and gives a `VkResult` | the name of the result, for example `VK_SUCCESS` or `VK_TIMEOUT` |
| has no output and gives a `VkBool32` | `TRUE` or `FALSE` |
| has no output and no result | `TRUE` |
| gives a `VkResult` that is an error | `FALSE` |

After an error, `(vulkan-result)` gives the name of the error.

A command that gives a list needs 2 calls in C: 1 for the length and 1 for
the data. The function does the 2 calls and gives the list.

```clips
(vulkan-enumerate-physical-devices ?instance)       ; (<vulkan-VkPhysicalDevice-5> <vulkan-VkPhysicalDevice-6>)
```

When an output is 1 structure, the function makes the structure and gives
it. The program can give its own structure as an argument after the
inputs. The command then fills that structure. Use this for a structure
with a `pNext` chain:

```clips
(bind ?features (vulkan-new VkPhysicalDeviceFeatures2
  pNext (vulkan-new VkPhysicalDeviceVulkan12Features)))
(vulkan-get-physical-device-features2 ?physical ?features)
(vulkan-get (vulkan-get ?features pNext) timelineSemaphore)   ; TRUE
```

`vulkan-map-memory` gives a block of memory. The program reads and writes
the memory of the device with `vulkan-memory-read` and
`vulkan-memory-write`.

The library does not have the 2 commands that give the address of a
function, `vkGetInstanceProcAddr` and `vkGetDeviceProcAddr`, and it does
not have the commands of the extensions for 1 operating system other than
the surface extensions of Xlib, XCB and Wayland.

### The values of members and of arguments

A member of a structure and an argument of a command take the same values.
`vulkan-get` and the output of a command give the values of the right
column.

| The C type | The program gives | The library gives |
| --- | --- | --- |
| an integer | an integer, or the name of a constant of the API, for example `VK_WHOLE_SIZE` | an integer |
| `float`, `double` | a float or an integer | a float |
| `VkBool32` | `TRUE` or `FALSE` | `TRUE` or `FALSE` |
| an enum | the name of an entry of that enum, or an integer | the name, or an integer when the number has no name |
| a flags type | the name of a bit, an integer, or a multifield of these | a multifield with the name of each bit |
| a handle | a handle of that type, or `nil` | the handle, or `nil` |
| a structure | a structure of that type | a copy of the structure |
| `const char *` | a string, a symbol or `nil` | a string, or `nil` |
| a `char` array of fixed length | a string or a symbol | a string |
| `const char * const *` | a multifield of strings | a multifield of strings |
| a pointer to a structure | a structure, a multifield of structures for an array, or `nil` | a copy of the structure, or a multifield of copies |
| a pointer to numbers, to enums or to handles | a multifield, a block of memory, or `nil` | a multifield |
| an array of fixed length | a multifield with not more values than the array | a multifield |
| `void *` and a pointer to a type of an other library | a block of memory, a structure, an external address of an other library, an integer, or `nil` | a block of memory, or `nil` |

The library examines each value. A value of the wrong type, the name of an
entry of an other enum and a handle of an other type are errors.

When a member is an array with a length member, a new value of the array
sets the length member. `ppEnabledExtensionNames` sets
`enabledExtensionCount`. `pCode` of `VkShaderModuleCreateInfo` takes a
block of memory and sets `codeSize` in bytes.

`vulkan-get` gives a copy of a structure in a structure. A change of the
copy does not change the first structure: set the member again.

### Errors

A wrong argument is an error of CLIPS. The library writes a message to
`stderr`, and the call gives `FALSE` and stops the rule or the function
that made it:

```
[VULKAN1] Function 'vulkan-new': VkExtent2D has no member depth.
```

An error of a command of Vulkan is not an error of CLIPS. The call gives
`FALSE`, the program continues, and `(vulkan-result)` gives the name of
the error.

## The UDFs

### vulkan-version

```clips
(vulkan-version)   ; "0.1.0 vulkan 1.4.363"
```

The version of the library, and the version of the Vulkan headers of the
build.

### vulkan-open

```clips
(vulkan-open)
(vulkan-open "/path/to/libvulkan.so.1")
```

Opens the Vulkan loader of the machine, or the library at a path. Returns
`TRUE`, or `FALSE` when the library does not open. The first command opens
the loader when the program did not. Call `vulkan-open` to find if the
machine has Vulkan.

### vulkan-new

```clips
(vulkan-new <type> [<member> <value>]...)
```

Makes a structure. Each byte is 0, and the member `sType` has the value of
the type. Each pair gives 1 member a value. Returns the structure.

```clips
(vulkan-new VkExtent2D width 640 height 480)
```

### vulkan-set

```clips
(vulkan-set <structure> <member> <value> [<member> <value>]...)
```

Gives each member its value. Returns the structure.

### vulkan-get

```clips
(vulkan-get <structure> <member>)
```

The value of a member. Refer to the table of values.

### vulkan-type

```clips
(vulkan-type <value>)
```

The name of the type of a structure or of a handle, or the symbol `memory`
for a block of memory. Returns `FALSE` for a destroyed handle and for each
other value.

### vulkan-members

```clips
(vulkan-members VkExtent3D)   ; (width height depth)
```

The names of the members of a structure type. The argument is the name of
the type, or a structure.

### vulkan-size

```clips
(vulkan-size VkExtent3D)   ; 12
```

The number of bytes of a structure type.

### vulkan-offset

```clips
(vulkan-offset VkExtent3D depth)   ; 8
```

The position of a member in the bytes of a structure type.

### vulkan-structures

```clips
(vulkan-structures)
```

The name of each structure type of the headers of the build.

### vulkan-commands

```clips
(vulkan-commands)
```

The name of the function of each command.

### vulkan-arguments

```clips
(vulkan-arguments <command>)
```

The names of the parameters that the program gives as arguments, in their
sequence. The argument is the name of the function or the name of the
command: `vulkan-create-device` or `vkCreateDevice`.

### vulkan-outputs

```clips
(vulkan-outputs <command>)
```

The names of the parameters that are the value of the call.

### vulkan-result

```clips
(vulkan-result)   ; VK_ERROR_OUT_OF_DATE_KHR
```

The name of the `VkResult` of the last command that gives one.

### vulkan-enum

```clips
(vulkan-enum VK_FORMAT_B8G8R8A8_UNORM)                  ; 44
(vulkan-enum VK_QUEUE_GRAPHICS_BIT VK_QUEUE_COMPUTE_BIT) ; 3
(vulkan-enum VK_MAX_PHYSICAL_DEVICE_NAME_SIZE)          ; 256
```

The number of an entry of an enum or of a constant of the API. More than 1
name gives the bits of each name together. An argument can be a multifield
of names.

### vulkan-enum-name

```clips
(vulkan-enum-name VkFormat 44)      ; VK_FORMAT_B8G8R8A8_UNORM
(vulkan-enum-name VkQueueFlags 3)   ; (VK_QUEUE_GRAPHICS_BIT VK_QUEUE_COMPUTE_BIT)
```

The name of the entry of an enum that has a number, or `FALSE` when the
enum has no entry with the number. For a flags type: a multifield with the
name of each bit.

### vulkan-enum-entries

```clips
(vulkan-enum-entries VkPresentModeKHR)
```

The names of the entries of an enum.

### vulkan-api-version

```clips
(vulkan-api-version 1 3)       ; 4206592
(vulkan-api-version 1 3 250)
```

The number of a version of the API from its major, minor and patch
numbers, as the macro `VK_MAKE_API_VERSION` gives it.

### vulkan-api-version-parts

```clips
(vulkan-api-version-parts 4206592)   ; (1 3 0)
```

The major, the minor and the patch number of a version of the API.

### vulkan-handle

```clips
(vulkan-handle <type> <integer>)
```

The handle of a type that has a number. Use it for a handle that an other
library made. The number 0 gives `nil`.

### vulkan-handle-value

```clips
(vulkan-handle-value <handle>)
```

The number of a handle.

### vulkan-memory

```clips
(vulkan-memory <bytes>)
```

Makes a block of memory. Each byte is 0. A program uses a block for the
data of push constants, and to make the bytes of a buffer before a copy.

### vulkan-memory-file

```clips
(vulkan-memory-file "examples/shaders/triangle.vert.spv")
```

Makes a block of memory with the bytes of a file. Returns `FALSE` when the
file does not open.

### vulkan-memory-save

```clips
(vulkan-memory-save <memory> <path> [<offset> [<bytes>]])
```

Writes the bytes of a block to a file. Returns the number of bytes, or
`FALSE` when the file does not open.

### vulkan-memory-size

```clips
(vulkan-memory-size <memory>)
```

The number of bytes of a block or of a structure. The value is 0 for
memory of Vulkan whose size the library does not know, for example after
`vulkan-map-memory` with the size `VK_WHOLE_SIZE`. The library does not
examine the positions in such a block.

### vulkan-memory-write

```clips
(vulkan-memory-write <memory> <offset> <type> <value>...)
```

Writes numbers of 1 type from a position. A value can be a multifield.
Returns the position after the last number. The types are `int8`, `uint8`,
`int16`, `uint16`, `int32`, `uint32`, `int64`, `uint64`, `float` and
`double`. A position out of the block is an error.

```clips
(vulkan-memory-write ?vertices 0 float  0.0 -0.5  0.5 0.5  -0.5 0.5)   ; 24
```

### vulkan-memory-read

```clips
(vulkan-memory-read <memory> <offset> <type> [<count>])
```

Reads numbers of 1 type from a position. With no count: 1 number. With a
count: a multifield.

### vulkan-memory-copy

```clips
(vulkan-memory-copy <to> <to-offset> <from> <from-offset> <bytes>)
```

Copies bytes between 2 blocks or structures. Returns the position after
the last byte in the first block.
