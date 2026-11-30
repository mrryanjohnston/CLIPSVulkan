# clips.mk -- the makefile of the build directory of CLIPSVulkan. The stage
# step of the root makefile copies it over the makefile of the CLIPS core.
# Thus the objects are each .c file in the directory, not the fixed list of
# the core.
#
# The root makefile passes CLIPS_OS, CFLAGS and LDLIBS. It also passes 1 line
# for each library that the program holds beside this library: its name in
# USE_NAMES, its directory in USE_<name>_DIR and its C files in
# USE_<name>_SOURCES. Each of these files compiles here with
# -DUserFunctions=<name>UserFunctions. Thus UserFunctions of this library
# can call the register function of the other library by that name.

CLIPS_OS ?= LINUX
CC       ?= gcc
CFLAGS   ?= -std=c99 -O3 -fno-strict-aliasing
LDLIBS   ?= -lm
WARNINGS ?= -Wall -Wundef -Wpointer-arith -Wshadow -Wstrict-aliasing -Wredundant-decls

OBJS = $(patsubst %.c,%.o,$(filter-out main.c,$(wildcard *.c)))

USE_NAMES ?=
USE_OBJS  :=

define use-objects
use-$(1)-%.o: $(USE_$(1)_DIR)/%.c
	$$(CC) -c -D$$(CLIPS_OS) $$(CFLAGS) -I. -I$(USE_$(1)_DIR) -DUserFunctions=$(subst -,_,$(1))UserFunctions -MMD -MP -o $$@ $$<
USE_OBJS += $(patsubst %.c,use-$(1)-%.o,$(USE_$(1)_SOURCES))
endef
$(foreach u,$(USE_NAMES),$(eval $(call use-objects,$(u))))

all: clips

%.o: %.c
	$(CC) -c -D$(CLIPS_OS) $(CFLAGS) $(WARNINGS) -MMD -MP $<

clips: main.o $(OBJS) $(USE_OBJS)
	$(CC) -o clips main.o $(OBJS) $(USE_OBJS) $(LDLIBS)

clean:
	-rm -f *.o *.d clips

print-%:
	@echo '$($*)'

.PHONY: all clean
-include $(wildcard *.d)
