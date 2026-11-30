/* vulkan.h -- the environment data of CLIPSVulkan. The library keeps its
   state here, not in file-scope variables. Thus more than 1 environment
   can hold the library. */

#ifndef VULKAN_Vulkan_H
#define VULKAN_Vulkan_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "clips.h"
#include "clipshandle.h"
#include "vulkantab.h"

/* The position of the environment data of this library. The core uses the
   positions below USER_ENVIRONMENT_DATA. MAXIMUM_ENVIRONMENT_POSITIONS is
   100. Thus the libraries of 1 program share 30 positions. Change the
   number when an other library of the same program uses it.
   AllocateEnvironmentData rejects the second allocation. */
#define Vulkan_DATA (USER_ENVIRONMENT_DATA + 11)

#define VULKAN_BUCKETS 1024
#define VULKAN_MAX_PARAMETERS 24

/* The kinds of object that a program can hold. */
#define VULKAN_OBJECT_STRUCT 1
#define VULKAN_OBJECT_HANDLE 2
#define VULKAN_OBJECT_MEMORY 3

struct vulkanObject;

/* 1 thing that the bytes of an object point to: a block of memory, or an
   other object. field is the member that points to it. A new value for the
   member releases the things of the old value. */
struct vulkanKeep {
    struct vulkanKeep *next;
    const struct vulkanField *field;
    void *block;
    struct vulkanObject *object;
};

/* 1 VkInstance and the address of each command for it. */
struct vulkanInstance {
    struct vulkanInstance *next;
    void *instance;
    void (**functions)(void);
};

/* 1 object: a structure, a handle or a block of memory. The value that a
   program holds is an external address of the handle pattern, and it
   holds the object. header is the first field for that pattern. serial is
   different for each object of an environment, and no serial comes 2
   times: the value shows it when CLIPS prints it. named is true while a
   value of the program holds the address. closed is true after the
   shutdown of the library: the object holds nothing then, and each
   function refuses it. references counts the value of the program and
   each object that keeps this object. */
struct vulkanObject {
    struct clipsHandle header;
    unsigned long long serial;
    int kind;
    int references;
    bool named;
    bool closed;
    bool owned;
    bool destroyed;
    struct vulkanObject *next;
    struct vulkanObject *previous;
    /* a structure: info and bytes. A block of memory: bytes and size. */
    const struct vulkanStruct *info;
    unsigned char *bytes;
    size_t size;
    struct vulkanKeep *keeps;
    /* a handle */
    int handleType;
    uint64_t handle;
    uint64_t owner;
    struct vulkanInstance *instance;
    struct vulkanObject *nextHandle;
};

/* How the library calls 1 command. Each parameter has 1 role. */
#define VULKAN_ROLE_INPUT     1   /* the program gives the value */
#define VULKAN_ROLE_NULL      2   /* pAllocator: always NULL */
#define VULKAN_ROLE_COUNT     3   /* the length of an input array: the library counts */
#define VULKAN_ROLE_COUNT_OUT 4   /* the length of an output array: the command gives it */
#define VULKAN_ROLE_OUT       5   /* 1 output value */
#define VULKAN_ROLE_OUT_ARRAY 6   /* an output array */

struct vulkanPlan {
    unsigned char role[VULKAN_MAX_PARAMETERS];
    signed char lenParam[VULKAN_MAX_PARAMETERS];    /* the parameter that is the length, or -1 */
    signed char lenOwner[VULKAN_MAX_PARAMETERS];    /* the parameter whose member is the length, or -1 */
    const char *lenMember[VULKAN_MAX_PARAMETERS];
    int inputs;
    int structOutputs;
    bool destroys;
    bool usable;
};

struct vulkanData {
    unsigned long long serial;
    int addressType;                        /* the number that ClipsHandleType gave */
    struct clipsHandleKind objectKind;      /* the kind of each object of the library */
    struct vulkanObject *handles[VULKAN_BUCKETS];
    struct vulkanObject *objects;
    void *library;
    void (*(*getInstanceProcAddr)(void *, const char *))(void);
    void (**functions)(void);
    struct vulkanInstance *instances;
    struct vulkanInstance *lastInstance;
    struct vulkanPlan *plans;
    long long result;
};

struct vulkanData *VulkanData(Environment *theEnv);

#endif
