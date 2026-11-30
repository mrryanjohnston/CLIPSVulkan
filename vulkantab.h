/* vulkantab.h -- the tables that scripts/vulkan-tables.awk writes from
   vk.xml, the registry file of the Vulkan headers. userfunctions.c reads
   the tables. It has no code for 1 command or for 1 structure.

   This file also includes the Vulkan headers. The headers of the window
   systems name types of Xlib, of XCB and of Wayland. The declarations below
   give these types. Thus a build needs no header of a window system. */

#ifndef VULKAN_TAB_H
#define VULKAN_TAB_H

#include <stddef.h>
#include <stdint.h>

typedef struct _XDisplay Display;
typedef unsigned long Window;
typedef unsigned long VisualID;
typedef struct xcb_connection_t xcb_connection_t;
typedef uint32_t xcb_window_t;
typedef uint32_t xcb_visualid_t;
struct wl_display;
struct wl_surface;

#include "vulkan/vulkan_core.h"
#include "vulkan/vulkan_xlib.h"
#include "vulkan/vulkan_xcb.h"
#include "vulkan/vulkan_wayland.h"

/* The kind of the type of a field. */
enum vulkanKind {
    VULKAN_VOID,      /* void: only behind a pointer */
    VULKAN_CHAR,
    VULKAN_INT,
    VULKAN_UINT,
    VULKAN_FLOAT,     /* float or double: the size says which */
    VULKAN_BOOL,      /* VkBool32 */
    VULKAN_ENUM,      /* ref is an index of VulkanEnums, or -1 */
    VULKAN_FLAGS,     /* a bitmask; ref is the enum of its bits, or -1 */
    VULKAN_HANDLE,    /* ref is an index of VulkanHandleTypes */
    VULKAN_STRUCT,    /* a structure or a union; ref is an index of VulkanStructs */
    VULKAN_FUNCTION,  /* a pointer to a function */
    VULKAN_POINTER,   /* a type that is a pointer, for example VkRemoteAddressNV */
    VULKAN_OPAQUE     /* a type of an other library, for example Display */
};

#define VULKAN_CONST    1   /* the declaration starts with const */
#define VULKAN_OPTIONAL 2   /* the registry has an optional attribute */
#define VULKAN_BITFIELD 4   /* a bit-field: it has no position */
#define VULKAN_ARRAY    8   /* an array of a fixed length */

/* 1 member of a structure, or 1 parameter of a command. */
struct vulkanField {
    const char *name;
    unsigned char kind;
    unsigned char pointer;      /* the number of * in the declaration */
    unsigned short flags;
    int ref;
    unsigned int elementSize;   /* the size of the type without the pointers; 0 when it is not known */
    unsigned int offset;        /* a member: its position */
    unsigned int size;          /* a member: its size */
    unsigned int count;         /* an array of a fixed length: the number of elements */
    const char *len;            /* the len attribute of the registry, or NULL */
    int64_t value;              /* the member sType: the value for this structure */
};

struct vulkanEntry {
    const char *name;
    int64_t value;
};

struct vulkanEnum {
    const char *name;
    int bitmask;
    int width;
    int count;
    const struct vulkanEntry *entries;
};

struct vulkanHandleType {
    const char *name;
    int dispatchable;
};

struct vulkanStruct {
    const char *name;
    size_t size;
    int isUnion;
    int count;
    const struct vulkanField *members;
};

struct vulkanAlias {
    const char *name;
    const char *target;
};

/* 1 argument of a call, or its return value. */
union vulkanValue {
    void *p;
    uint64_t u;
    int64_t i;
    double d;
};

/* 1 command. result is v for void, r for VkResult, b for VkBool32 and u for
   an integer. call converts each argument to the type of its parameter and
   calls the function f. */
struct vulkanCommand {
    const char *name;
    const char *udf;
    char result;
    int count;
    const struct vulkanField *params;
    void (*call)(void (*f)(void), const union vulkanValue *a, union vulkanValue *r);
};

extern const struct vulkanEnum VulkanEnums[];
extern const int VulkanEnumCount;
extern const struct vulkanHandleType VulkanHandleTypes[];
extern const int VulkanHandleTypeCount;
extern const struct vulkanStruct VulkanStructs[];
extern const int VulkanStructCount;
extern const struct vulkanAlias VulkanAliases[];
extern const int VulkanAliasCount;
extern const struct vulkanCommand VulkanCommands[];
extern const int VulkanCommandCount;

#endif
