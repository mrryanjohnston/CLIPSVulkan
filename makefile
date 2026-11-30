# CLIPSVulkan -- a C library for CLIPS. The repository holds no CLIPS source
# and no Vulkan header. A build gets the versions that you name, copies
# userfunctions.c beside CLIPS, and builds there.
#
#   make                          build vendor/clips/clips from CLIPS 6.4.2 and the Vulkan headers 1.4.363.0 (the defaults)
#   make CLIPS_VERSION=svn-6x     build from branches/64x of the CLIPS Subversion repository
#   make CLIPS_VERSION=svn-7x     build from branches/70x
#   make VULKAN_VERSION=1.3.296.0 build with an other version of the Vulkan headers; refer to VULKAN_VERSIONS
#   make WINDOW=wayland           build with CLIPSWayland as the window library; refer to WINDOW
#   make WINDOW=none              build with no window library; refer to WINDOW
#   make vulkan                   get the Vulkan headers and build only the tables
#   make shaders                  compile the shaders of the examples again
#   make test                     run the tests on each CLIPS version, with CLIPSX11 and then with CLIPSWayland
#   make test-one                 run each example, then tests/test.bat, on 1 build or on CLIPS=<program>
#   make clean                    remove the build of CLIPS and the output of the tests
#   make clean-vulkan             remove the build of the tables
#   make distclean                also remove the fetched sources

.DEFAULT_GOAL := all

CLIPS_VERSION  ?= 6.4.2
CLIPS_VERSIONS := 6.4.2 svn-6x svn-7x

ARCHIVE     := vendor/downloads/clips_core_source_642.tar.gz
ARCHIVE_URL ?= https://sourceforge.net/projects/clipsrules/files/CLIPS/6.4.2/clips_core_source_642.tar.gz/download

CLIPS_SVN_ROOT   ?= https://svn.code.sf.net/p/clipsrules/code
CLIPS_SVN_6X_REV ?= 967
CLIPS_SVN_7X_REV ?= 978

CLIPS_SHA256_6.4.2 := 608a1eb2fc6e9caff30d63d684095f0bca7108f2294d21ee6f5617427c10455a
CLIPS_SHA256 ?= $(CLIPS_SHA256_$(CLIPS_VERSION))
export CLIPS_SHA256

ifeq ($(CLIPS_VERSION),6.4.2)
  CLIPS_TAG    := 6.4.2
  CLIPS_FETCH   = tarball "$(ARCHIVE_URL)" "$(ARCHIVE)"
  CLIPS_ORIGIN := the 6.4.2 release tarball
else ifeq ($(CLIPS_VERSION),svn-6x)
  CLIPS_SVN_URL ?= $(CLIPS_SVN_ROOT)/branches/64x/core
  CLIPS_SVN_REV ?= $(CLIPS_SVN_6X_REV)
  CLIPS_TAG     := svn-6x-r$(CLIPS_SVN_REV)
  CLIPS_FETCH    = svn "$(CLIPS_SVN_URL)" "$(CLIPS_SVN_REV)"
  CLIPS_ORIGIN  := branches/64x at r$(CLIPS_SVN_REV)
else ifeq ($(CLIPS_VERSION),svn-7x)
  CLIPS_SVN_URL ?= $(CLIPS_SVN_ROOT)/branches/70x/core
  CLIPS_SVN_REV ?= $(CLIPS_SVN_7X_REV)
  CLIPS_TAG     := svn-7x-r$(CLIPS_SVN_REV)
  CLIPS_FETCH    = svn "$(CLIPS_SVN_URL)" "$(CLIPS_SVN_REV)"
  CLIPS_ORIGIN  := branches/70x at r$(CLIPS_SVN_REV)
else
  $(error CLIPS_VERSION is '$(CLIPS_VERSION)': expected one of $(CLIPS_VERSIONS))
endif

CLIPS_SRC_DIR   := vendor/clips-source/$(CLIPS_TAG)
BUILD_DIR       := vendor/clips-build/$(CLIPS_TAG)
CLIPS_SRC_STAMP := $(CLIPS_SRC_DIR)/.clips-source
BUILD_STAMP     := $(BUILD_DIR)/.clips-source
CLIPS_LINK      := vendor/clips

BINARY := $(CURDIR)/$(BUILD_DIR)/clips
CLIPS  ?= $(BINARY)

UNAME_S := $(shell uname -s)
ifeq ($(UNAME_S),Darwin)
  CLIPS_OS := DARWIN
else
  CLIPS_OS := LINUX
endif

# @DEP-START@
# ---------------------------------------------------------------------------
# The version of the Vulkan headers of the build. The table has 1 row for
# each version. A release has a URL and a digest. A branch has a git URL.
# The source is the repository Vulkan-Headers of the Khronos Group: the C
# headers, and the registry file vk.xml. scripts/vulkan-tables.awk writes
# the tables of the library from vk.xml, and the C compiler builds them into
# libclipsvulkan.a. The build uses the C compiler, ar and awk.
#
# The build does not need the Vulkan loader. The program opens the loader
# of the system when it runs. A program can use each command of the headers
# of its build that the loader and the driver of the system have.
#
#   make VULKAN_VERSION=1.4.341.0
#   make VULKAN_VERSION=main
# ---------------------------------------------------------------------------

VULKAN_VERSION  ?= 1.4.363.0
VULKAN_VERSIONS := 1.3.296.0 1.4.309.0 1.4.321.0 1.4.341.0 1.4.363.0 main

VULKAN_RELEASES         := https://github.com/KhronosGroup/Vulkan-Headers/archive/refs/tags
VULKAN_URL_1.3.296.0    := $(VULKAN_RELEASES)/vulkan-sdk-1.3.296.0.tar.gz
VULKAN_SHA256_1.3.296.0 := 1e872a0be3890784bbe68dcd89b7e017fed77ba95820841848718c98bda6dc33
VULKAN_URL_1.4.309.0    := $(VULKAN_RELEASES)/vulkan-sdk-1.4.309.0.tar.gz
VULKAN_SHA256_1.4.309.0 := 2bc1b4127950badc80212abf1edfa5c3b5032f3425edf37255863ba7592c1969
VULKAN_URL_1.4.321.0    := $(VULKAN_RELEASES)/vulkan-sdk-1.4.321.0.tar.gz
VULKAN_SHA256_1.4.321.0 := 17f8ff30fd79fb7531efcb7c78c02c17a595208d482a150f06836b0ca97ef8f2
VULKAN_URL_1.4.341.0    := $(VULKAN_RELEASES)/vulkan-sdk-1.4.341.0.tar.gz
VULKAN_SHA256_1.4.341.0 := d73bc5036b6556b741f6985ff600ca720308c5f2850e4a43ceb498bd3de069e7
VULKAN_URL_1.4.363.0    := $(VULKAN_RELEASES)/vulkan-sdk-1.4.363.0.tar.gz
VULKAN_SHA256_1.4.363.0 := 4a078be12bef21cfebc09d878b77a63cff9d68f899254a0b00d0e37ef73e7f7e
VULKAN_GIT_main         := https://github.com/KhronosGroup/Vulkan-Headers.git

VULKAN_URL    ?= $(VULKAN_URL_$(VULKAN_VERSION))
VULKAN_SHA256 ?= $(VULKAN_SHA256_$(VULKAN_VERSION))
VULKAN_GIT    ?= $(VULKAN_GIT_$(VULKAN_VERSION))

VULKAN_DIR   := $(CURDIR)/vendor/vulkan-$(VULKAN_VERSION)
VULKAN_STAMP := $(VULKAN_DIR)/.vulkan-source
VULKAN_BUILD := $(CURDIR)/vendor/vulkan-build/$(VULKAN_VERSION)
VULKAN_LIB   := $(VULKAN_BUILD)/libclipsvulkan.a

ifneq ($(VULKAN_GIT),)
  VULKAN_FETCH = git "$(VULKAN_GIT)" "$(VULKAN_DIR)"
else ifneq ($(VULKAN_URL),)
  VULKAN_FETCH = tarball "$(VULKAN_URL)" "$(VULKAN_SHA256)" "$(VULKAN_DIR)"
else
  $(error VULKAN_VERSION is '$(VULKAN_VERSION)': expected one of $(VULKAN_VERSIONS), or pass VULKAN_URL and VULKAN_SHA256 with it)
endif

AWK ?= awk
AR  ?= ar

VULKAN_CFLAGS := -I$(VULKAN_DIR)/include
VULKAN_LDLIBS := $(VULKAN_LIB) -ldl

$(VULKAN_STAMP): | scripts/fetch-dep.sh
	./scripts/fetch-dep.sh $(VULKAN_FETCH)

# The tables. The files go in a directory with the name .incoming first.
# Thus a build that stops leaves no library that is not complete.
$(VULKAN_LIB): $(VULKAN_STAMP) scripts/vulkan-tables.awk vulkantab.h
	@rm -rf "$(VULKAN_BUILD).incoming"
	@mkdir -p "$(VULKAN_BUILD).incoming"
	$(AWK) -f scripts/vulkan-tables.awk "$(VULKAN_DIR)/registry/vk.xml" > "$(VULKAN_BUILD).incoming/tables.c"
	$(CC) -std=c99 -O1 -I. $(VULKAN_CFLAGS) -c -o "$(VULKAN_BUILD).incoming/tables.o" "$(VULKAN_BUILD).incoming/tables.c"
	$(AR) rcs "$(VULKAN_BUILD).incoming/libclipsvulkan.a" "$(VULKAN_BUILD).incoming/tables.o"
	@rm -rf "$(VULKAN_BUILD)"
	@mv "$(VULKAN_BUILD).incoming" "$(VULKAN_BUILD)"

vulkan: $(VULKAN_LIB)
	@echo "$(VULKAN_LIB)"

clean-vulkan:
	-rm -rf vendor/vulkan-build

print-vulkan-version:
	@echo '$(VULKAN_VERSION)'

print-vulkan-versions:
	@echo '$(VULKAN_VERSIONS)'

print-vulkan-cflags:
	@echo '$(VULKAN_CFLAGS)'

print-vulkan-ldlibs:
	@echo '$(VULKAN_LDLIBS)'

DEP_TARGET := $(VULKAN_LIB)
DEP_CFLAGS := $(VULKAN_CFLAGS)
DEP_LDLIBS := $(VULKAN_LDLIBS)
.PHONY: vulkan clean-vulkan print-vulkan-version print-vulkan-versions print-vulkan-cflags print-vulkan-ldlibs
# @DEP-END@

DEP_TARGET ?=
DEP_CFLAGS ?=
DEP_LDLIBS ?=

# ---------------------------------------------------------------------------
# The window library of the program that this repository builds alone.
# Vulkan draws in a window, and it does not make one. The examples make
# their window with CLIPSX11, a library for CLIPS that binds Xlib. The build
# gets CLIPSX11 into vendor/use/CLIPSX11 with scripts/fetch-use.sh, and
# clips.mk compiles its C file beside this library. A directory on this
# machine takes no commit. The build needs the headers of Xlib.
#
# WINDOW=wayland builds the program with CLIPSWayland in the place of
# CLIPSX11. The examples then make their window on a Wayland compositor.
# The build gets CLIPSWayland into vendor/use/CLIPSWayland in the same
# way, from https://github.com/mrryanjohnston/CLIPSWayland. The build makes
# its Wayland library there (make wayland), and it takes the flags from
# the targets print-wayland-cflags and print-wayland-ldlibs. The build
# needs the headers of libffi and of Expat.
#
# CLIPSWayland holds its own Wayland client library. A Vulkan driver must
# call that library, not the shared library of the machine: the 2 can have
# different versions, and the driver gets the display of the program. Thus
# the program links with -rdynamic. A library that the program opens when
# it runs then finds the Wayland functions of the program first.
#
# CLIPSVulkan itself needs no window library. WINDOW=none builds a program
# with no window: it runs each test, and it does not run the examples that
# open a window.
#
#   make WINDOW=wayland
#   make WINDOW=none
#   make USE_CLIPSX11_URL=/path/to/CLIPSX11 USE_CLIPSX11_COMMIT=
#   make WINDOW=wayland USE_CLIPSWayland_URL=/path/to/CLIPSWayland USE_CLIPSWayland_COMMIT=
# ---------------------------------------------------------------------------

WINDOW ?= x11

USE_NAMES  :=
USE_STAMPS :=
USE_ARGS   :=
WINDOW_CFLAGS :=
WINDOW_LDLIBS :=
USE_PREPARE   :=
COMPOSITOR    :=

ifeq ($(WINDOW),x11)
  USE_NAMES += CLIPSX11
  USE_CLIPSX11_URL     ?= https://github.com/mrryanjohnston/CLIPSX11.git
  USE_CLIPSX11_COMMIT  ?= db48137d33b9ab6f3eb29920f2a559999929ded1
  USE_CLIPSX11_SOURCES ?= userfunctions.c
  WINDOW_CFLAGS := -DVULKAN_WITH_CLIPSX11
  WINDOW_LDLIBS := $(or $(shell pkg-config --libs x11 2>/dev/null),-lX11)
else ifeq ($(WINDOW),wayland)
  USE_NAMES += CLIPSWayland
  USE_CLIPSWayland_URL     ?= https://github.com/mrryanjohnston/CLIPSWayland.git
  USE_CLIPSWayland_COMMIT  ?= fea758527b50204c05b2f188b72d526115bb0666
  USE_CLIPSWayland_SOURCES ?= userfunctions.c
  # make reads these values when the recipe of all runs. The stage step has
  # then put CLIPSWayland in its directory.
  USE_WAYLAND    = $(MAKE) --no-print-directory -s -C "$(USE_DIR)/CLIPSWayland"
  WINDOW_CFLAGS  = -DVULKAN_WITH_CLIPSWAYLAND $(shell $(USE_WAYLAND) print-wayland-cflags)
  WINDOW_LDLIBS  = $(shell $(USE_WAYLAND) print-wayland-ldlibs) -rdynamic
  USE_PREPARE   := use-wayland
  # The compositor of the tests of CLIPSWayland. It has no screen.
  COMPOSITOR     = $(shell $(USE_WAYLAND) compositor 2>/dev/null)
else ifneq ($(WINDOW),none)
  $(error WINDOW is '$(WINDOW)': expected x11, wayland or none)
endif

USE_DIR := $(CURDIR)/vendor/use
define use-rules
$(USE_DIR)/$(1).stamp: scripts/fetch-use.sh makefile
	./scripts/fetch-use.sh "$(USE_$(1)_URL)" "$(USE_$(1)_COMMIT)" "$(USE_DIR)/$(1)"
USE_STAMPS += $(USE_DIR)/$(1).stamp
USE_ARGS += USE_$(1)_DIR="$(USE_DIR)/$(1)" USE_$(1)_SOURCES="$(USE_$(1)_SOURCES)"
endef
$(foreach u,$(USE_NAMES),$(eval $(call use-rules,$(u))))

# The Wayland library of CLIPSWayland: its prepare target.
use-wayland: $(USE_DIR)/CLIPSWayland.stamp
	@$(USE_WAYLAND) wayland > /dev/null

print-use-names:
	@echo '$(USE_NAMES)'

SOURCES := userfunctions.c vulkan.h vulkantab.h clipshandle.h clips.mk

$(CLIPS_SRC_STAMP): | scripts/fetch-clips.sh
	./scripts/fetch-clips.sh $(CLIPS_FETCH) "$(CLIPS_SRC_DIR)"

$(BUILD_STAMP): $(CLIPS_SRC_STAMP)
	mkdir -p "$(BUILD_DIR)"
	cp -R "$(CLIPS_SRC_DIR)/." "$(BUILD_DIR)/"
	touch "$@"

# The stage step also compares the build of the tables and the window
# library with those of the last stage. After a change of VULKAN_VERSION or
# of WINDOW, or after a new build of the tables, the program links again.
BUILD_KEY := $(VULKAN_BUILD) $(WINDOW)

.PHONY: stage
stage: $(BUILD_STAMP) $(DEP_TARGET) $(USE_STAMPS) $(USE_PREPARE)
	@cp -p $(SOURCES) $(BUILD_DIR)/
	@cp -p clips.mk $(BUILD_DIR)/makefile
	@[ "$$(cat "$(BUILD_DIR)/.vulkan-build" 2>/dev/null)" = "$(BUILD_KEY)" ] \
	  || { rm -f "$(BUILD_DIR)/userfunctions.o" "$(BUILD_DIR)"/use-*.o "$(BUILD_DIR)/clips"; echo "$(BUILD_KEY)" > "$(BUILD_DIR)/.vulkan-build"; }
	@[ ! "$(VULKAN_LIB)" -nt "$(BUILD_DIR)/clips" ] || rm -f "$(BUILD_DIR)/userfunctions.o" "$(BUILD_DIR)/clips"
	@[ ! -e "$(CLIPS_LINK)" ] || [ -L "$(CLIPS_LINK)" ] || rm -rf "$(CLIPS_LINK)"
	@ln -sfn "clips-build/$(CLIPS_TAG)" "$(CLIPS_LINK)"

# clips.mk is the makefile of the build directory. Each .c file there is an
# object. Each library in USE_NAMES compiles beside them.
all: stage
	$(MAKE) -C $(BUILD_DIR) CLIPS_OS=$(CLIPS_OS) CFLAGS="-std=c99 -O3 -fno-strict-aliasing $(DEP_CFLAGS) $(WINDOW_CFLAGS)" LDLIBS="-lm $(DEP_LDLIBS) $(WINDOW_LDLIBS)" USE_NAMES="$(USE_NAMES)" $(USE_ARGS)

clips-source: $(CLIPS_SRC_STAMP)
	@cat "$(CLIPS_SRC_STAMP)"

print-clips:
	@echo 'CLIPS_VERSION $(CLIPS_VERSION)'
	@echo 'origin        $(CLIPS_ORIGIN)'
	@echo 'source        $(CLIPS_SRC_DIR)'
	@echo 'build         $(BUILD_DIR)'
	@echo 'binary        $(BINARY)'

print-clips-versions:
	@echo '$(CLIPS_VERSIONS)'

# ---------------------------------------------------------------------------
# The shaders. Vulkan takes a shader as SPIR-V, a binary form. The
# repository holds each shader 2 times: the GLSL source, and the SPIR-V
# file that the examples read. make shaders compiles each
# source again. It uses GLSLANG, the reference compiler of the Khronos
# Group. When GLSLANG is not on the machine, scripts/build-glslang.sh gets
# its source and builds it with cmake and a C++ compiler.
#
#   make shaders
#   make shaders GLSLANG=/path/to/glslangValidator
# ---------------------------------------------------------------------------

GLSLANG_VERSION ?= 1.4.341.0
GLSLANG_URL     ?= https://github.com/KhronosGroup/glslang/archive/refs/tags/vulkan-sdk-$(GLSLANG_VERSION).tar.gz
GLSLANG_SHA256  ?= 18cdf7d40a39001dde842c6a1338b2c9321ac5e487139b9d52b4b9c666da3c86
GLSLANG_BUILT   := $(CURDIR)/vendor/glslang-build/$(GLSLANG_VERSION)/glslang
GLSLANG         ?= $(or $(shell command -v glslangValidator 2>/dev/null),$(shell command -v glslang 2>/dev/null),$(GLSLANG_BUILT))

SHADER_SOURCES := $(wildcard examples/shaders/*.vert examples/shaders/*.frag examples/shaders/*.comp)
SHADER_OBJECTS := $(SHADER_SOURCES:%=%.spv)

$(GLSLANG_BUILT): | scripts/build-glslang.sh scripts/fetch-dep.sh
	./scripts/build-glslang.sh "$(GLSLANG_URL)" "$(GLSLANG_SHA256)" "$(CURDIR)/vendor/glslang-$(GLSLANG_VERSION)" "$(dir $(GLSLANG_BUILT))"

%.spv: % | $(if $(filter $(GLSLANG_BUILT),$(GLSLANG)),$(GLSLANG_BUILT))
	"$(GLSLANG)" -V --quiet -o $@ $<

shaders: $(SHADER_OBJECTS)

clean-shaders:
	-rm -f $(SHADER_OBJECTS)

# ---------------------------------------------------------------------------
# The tests. tests/run.sh runs each example of EXAMPLES as a program of its
# own, and then tests/test.bat. The output of an example goes to
# vendor/tests/<name>.out, and its errors go to vendor/tests/<name>.err.
# tests/test.bat runs the cases and reads these files, with 1
# expect-example form for each name. An example that opens a window runs
# for a fixed number of frames. With WINDOW=wayland, it runs on COMPOSITOR.
# Refer to tests/run.sh.
# ---------------------------------------------------------------------------

EXAMPLES   := hello devices offscreen
WINDOWS    := triangle cube life plasma
TEST_BUILD := $(if $(filter $(BINARY),$(CLIPS)),all)

# make test runs 1 cell for each CLIPS version and each window library.
# A CLIPS_VERSION or a WINDOW that you name keeps only its cells. The output
# of a cell also goes to vendor/test-runs/<CLIPS version>-<window library>/.
# make test fails when the build or the tests of a cell fail. make test-one runs 1 cell: the
# build of CLIPS_VERSION and WINDOW, or CLIPS=<program>.
#
#   make test
#   make test CLIPS_VERSION=svn-7x
#   make test WINDOW=wayland
#   make test-one CLIPS_VERSION=svn-6x WINDOW=x11
#   make test CLIPS=/path/to/clips
TEST_CLIPS_VERSIONS ?= $(if $(filter file,$(origin CLIPS_VERSION)),$(CLIPS_VERSIONS),$(CLIPS_VERSION))
TEST_WINDOWS        ?= $(if $(filter file,$(origin WINDOW)),x11 wayland,$(WINDOW))

test-one: $(TEST_BUILD)
	@COMPOSITOR="$(COMPOSITOR)" ./tests/run.sh "$(CLIPS)" "$(EXAMPLES)" "$(WINDOWS)"

ifeq ($(TEST_BUILD),)
test: test-one
else
test:
	@failed=; cells=0; \
	for version in $(TEST_CLIPS_VERSIONS); do for window in $(TEST_WINDOWS); do \
	  cells=$$((cells + 1)); \
	  echo "== CLIPS $$version, WINDOW=$$window"; \
	  cell="CLIPS_VERSION=$$version WINDOW=$$window"; \
	  if $(MAKE) --no-print-directory -s all $$cell; then \
	    $(MAKE) --no-print-directory -s test-one $$cell || failed="$$failed $$version/$$window"; \
	    mkdir -p "vendor/test-runs/$$version-$$window"; \
	    cp -R vendor/tests/. "vendor/test-runs/$$version-$$window/"; \
	  else \
	    failed="$$failed $$version/$$window"; \
	  fi; \
	done; done; \
	if [ -n "$$failed" ]; then echo "CLIPSVulkan: $$cells cells, failed:$$failed"; exit 1; fi; \
	echo "CLIPSVulkan: $$cells cells, 0 failed"
endif

clean:
	-rm -rf vendor/clips-build vendor/tests vendor/test-runs "$(CLIPS_LINK)"

distclean: clean
	rm -rf vendor

.PHONY: use-wayland all clips-source print-clips print-clips-versions print-use-names shaders clean-shaders test test-one clean distclean
