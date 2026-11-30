# CLIPSVulkan

A C library that gives a [CLIPS](https://www.clipsrules.net/) program the
[Vulkan](https://www.vulkan.org/) API. Each UDF has the prefix `vulkan-`.
The library has 1 function for each Vulkan command: `vkCreateInstance` is
`vulkan-create-instance`. The build makes the functions from `vk.xml`.

    make                  build vendor/clips/clips with the library
    make test             each example, then the cases of tests/test.bat
    vendor/clips/clips -f2 examples/hello.bat

## The API

[API.md](API.md) describes the functions provided by this library.

## Build

The build needs a C compiler, `make`, `awk`, `curl` and the Xlib headers
(`libx11-dev`). It gets CLIPS, the Vulkan headers and the window library
into `vendor/`.

    make CLIPS_VERSION=svn-7x       6.4.2 (the default), svn-6x or svn-7x
    make VULKAN_VERSION=1.3.296.0   1.3.296.0, 1.4.309.0, 1.4.321.0, 1.4.341.0, 1.4.363.0 (the default) or main
    make WINDOW=wayland             x11 (the default), wayland or none
    make shaders                    compile the GLSL sources of the examples to SPIR-V

The build does not link Vulkan. The program opens `libvulkan.so.1` at the
first command.

## The libraries it needs

The library needs no other library. The program of this repository also
holds 1 window library, because Vulkan does not make a window.

- `WINDOW=x11`: [CLIPSX11](https://github.com/mrryanjohnston/CLIPSX11).
  `make` gets it.
- `WINDOW=wayland`: [CLIPSWayland](https://github.com/mrryanjohnston/CLIPSWayland).
  `make` gets it. It needs the headers of libffi and Expat.
- `WINDOW=none`: no window library.

With CLIPSWayland, give `(wayland-object-pointer ?object)` as the
`display` and the `surface` of `VkWaylandSurfaceCreateInfoKHR`. Link the
program with `-rdynamic`. The makefile adds this flag.

## Examples

Run each example from the root of the library:

    vendor/clips/clips -f2 examples/cube.bat

| Example | What it shows | Needs |
| --- | --- | --- |
| `hello.bat` | The version, 1 structure and the arguments of 1 command | Nothing |
| `devices.bat` | Each Vulkan device of the machine | The Vulkan loader |
| `offscreen.bat` | A triangle that the program prints as characters | A driver |
| `triangle.bat` | A triangle, with each step and no helper file | A window, CLIPSX11 |
| `cube.bat` | A cube that turns. The arrow keys change the turn. | A window |
| `life.bat` | The Game of Life with rules. A click changes a cell. | A window |
| `plasma.bat` | Waves of color from a fragment shader | A window |

Escape stops a window example.

## Tests

    make test                                       each CLIPS version with each window library: 6 programs
    make test CLIPS_VERSION=svn-7x                  1 CLIPS version
    make test WINDOW=wayland                        1 window library
    make test-one CLIPS_VERSION=svn-6x WINDOW=x11   1 build
    make test CLIPS=/path/to/clips                  1 program

The output goes to `vendor/test-runs/<CLIPS version>-<window library>/`.

- A window example runs for 60 frames. `WINDOW=x11` uses `xvfb-run`, or
  `DISPLAY` when the machine has no `xvfb-run`.
- With `WINDOW=wayland`, `triangle.bat` does not run.
- The cases that need a driver do not run on a machine with no Vulkan
  driver. lavapipe is sufficient.

## Licence

[LICENSE](LICENSE) has the licence of the library (MIT), of CLIPS and of
the Vulkan headers.
