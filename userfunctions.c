/* userfunctions.c -- the UDFs of CLIPSVulkan.

   VulkanUserFunctions is the register function. UserFunctions at the end
   is for the program that this repository builds alone. A program that
   holds more than 1 library compiles this file with
   -DUserFunctions=<an other name> and calls VulkanUserFunctions. The
   library keeps its state in environment data. It has no file-scope
   variable.

   The library has no code for 1 command or for 1 structure of Vulkan. The
   tables of vulkantab.h give each command, each structure, each enum and
   each handle type of the Vulkan headers of the build.
   scripts/vulkan-tables.awk writes the tables from the registry file
   vk.xml. This file reads the tables:

     - VulkanUserFunctions registers 1 UDF for each command. Each of these
       UDFs has the same C function, VulkanCommandFunction. The function
       converts each argument to the type of its parameter, calls the
       command, and converts each output to a CLIPS value.
     - vulkan-new, vulkan-set and vulkan-get make, change and read a
       structure. They find each member in the tables.

   The library does not link the Vulkan loader. It opens the loader when
   the program calls the first command, and it gets the address of each
   command from vkGetInstanceProcAddr.

   A program holds a structure, a handle or a block of memory as an
   external address. The address is not a pointer: it is the serial number
   of the object, and the library gives each number 1 time. Each UDF finds
   the number in a table before it uses the object. A number that is not
   in the table is an argument error. */

#define _GNU_SOURCE

#include <dlfcn.h>
#include <limits.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "clips.h"
#include "vulkan.h"
#include "vulkantab.h"

#define Vulkan_VERSION "0.1.0"
#define VULKAN_MAX_ARGUMENTS 64

void VulkanUserFunctions(Environment *);
void VulkanShutdown(Environment *);
void UserFunctions(Environment *);
static void VulkanCleanup(Environment *);

/* The state of 1 call of a UDF: the first error, and the memory that the
   call frees when it ends. */
struct vulkanTemporary {
    struct vulkanTemporary *next;
};

struct vulkanCall {
    Environment *theEnv;
    struct vulkanData *data;
    struct vulkanTemporary *temporaries;
    char error[400];
};

/* 1 CLIPS value, or a part of a multifield. */
struct vulkanInput {
    void *atom;
    size_t begin;
    size_t range;
};

/* The environment data of the library: 1 allocation for each environment. */
struct vulkanData *VulkanData(Environment *theEnv)
{
    return (struct vulkanData *) GetEnvironmentData(theEnv, Vulkan_DATA);
}

/* (vulkan-version): the version of the library and of the Vulkan headers of the build. */
void VulkanVersionFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    char text[96];

    (void) context;
    snprintf(text, sizeof text, Vulkan_VERSION " vulkan %u.%u.%u",
             (unsigned) VK_API_VERSION_MAJOR(VK_HEADER_VERSION_COMPLETE),
             (unsigned) VK_API_VERSION_MINOR(VK_HEADER_VERSION_COMPLETE),
             (unsigned) VK_API_VERSION_PATCH(VK_HEADER_VERSION_COMPLETE));
    returnValue->lexemeValue = CreateString(theEnv, text);
}

/* ------------------------------------------------------------------------
   Errors
   ------------------------------------------------------------------------ */

/* An error of a call: a message on stderr, the evaluation error flag, and
   FALSE as the value of the call. */
static void VulkanError(Environment *theEnv, UDFContext *context, UDFValue *returnValue, const char *format, ...)
{
    char text[512];
    va_list list;

    va_start(list, format);
    vsnprintf(text, sizeof text, format, list);
    va_end(list);
    PrintErrorID(theEnv, "VULKAN", 1, false);
    WriteString(theEnv, STDERR, "Function '");
    WriteString(theEnv, STDERR, UDFContextFunctionName(context));
    WriteString(theEnv, STDERR, "': ");
    WriteString(theEnv, STDERR, text);
    WriteString(theEnv, STDERR, ".\n");
    SetEvaluationError(theEnv, true);
    returnValue->lexemeValue = FalseSymbol(theEnv);
}

/* Keeps the first error of a call. Always returns false. */
static bool VulkanFail(struct vulkanCall *call, const char *format, ...)
{
    va_list list;

    if (call->error[0] != '\0') return false;
    va_start(list, format);
    vsnprintf(call->error, sizeof call->error, format, list);
    va_end(list);
    return false;
}

static void VulkanStartCall(struct vulkanCall *call, Environment *theEnv)
{
    call->theEnv = theEnv;
    call->data = VulkanData(theEnv);
    call->temporaries = NULL;
    call->error[0] = '\0';
}

/* Memory that the call frees when it ends. The bytes are 0. */
static void *VulkanTemporary(struct vulkanCall *call, size_t size)
{
    struct vulkanTemporary *block = calloc(1, sizeof(struct vulkanTemporary) + 16 + size);

    if (block == NULL) {
        VulkanFail(call, "the system has no memory for %lu bytes", (unsigned long) size);
        return NULL;
    }
    block->next = call->temporaries;
    call->temporaries = block;
    return ((unsigned char *) block) + sizeof(struct vulkanTemporary) + (16 - sizeof(struct vulkanTemporary) % 16) % 16;
}

static void VulkanEndCall(struct vulkanCall *call)
{
    struct vulkanTemporary *block;

    while (call->temporaries != NULL) {
        block = call->temporaries;
        call->temporaries = block->next;
        free(block);
    }
}

/* ------------------------------------------------------------------------
   The tables
   ------------------------------------------------------------------------ */

static const char *VulkanTypeAlias(const char *name)
{
    int i;

    for (i = 0; i < VulkanAliasCount; i++) {
        if (strcmp(VulkanAliases[i].name, name) == 0) return VulkanAliases[i].target;
    }
    return name;
}

static const struct vulkanStruct *VulkanFindStruct(const char *name)
{
    int i, pass;

    for (pass = 0; pass < 2; pass++) {
        for (i = 0; i < VulkanStructCount; i++) {
            if (strcmp(VulkanStructs[i].name, name) == 0) return &VulkanStructs[i];
        }
        name = VulkanTypeAlias(name);
    }
    return NULL;
}

static int VulkanFindEnum(const char *name)
{
    int i, pass;

    for (pass = 0; pass < 2; pass++) {
        for (i = 0; i < VulkanEnumCount; i++) {
            if (strcmp(VulkanEnums[i].name, name) == 0) return i;
        }
        name = VulkanTypeAlias(name);
    }
    return -1;
}

static int VulkanFindHandleType(const char *name)
{
    int i;

    for (i = 0; i < VulkanHandleTypeCount; i++) {
        if (strcmp(VulkanHandleTypes[i].name, name) == 0) return i;
    }
    return -1;
}

/* The number of an entry. which is the index of an enum, or -1 for each
   enum. */
static bool VulkanFindEntry(int which, const char *name, int64_t *value)
{
    int e, k;
    int first = (which < 0) ? 0 : which;
    int last = (which < 0) ? VulkanEnumCount - 1 : which;

    for (e = first; e <= last; e++) {
        for (k = 0; k < VulkanEnums[e].count; k++) {
            if (strcmp(VulkanEnums[e].entries[k].name, name) == 0) {
                *value = VulkanEnums[e].entries[k].value;
                return true;
            }
        }
    }
    return false;
}

/* The name of the first entry of an enum that has the number, or NULL. */
static const char *VulkanEntryName(int which, int64_t value)
{
    int k;

    if (which < 0) return NULL;
    for (k = 0; k < VulkanEnums[which].count; k++) {
        if (VulkanEnums[which].entries[k].value == value) return VulkanEnums[which].entries[k].name;
    }
    return NULL;
}

static const struct vulkanField *VulkanFindMember(const struct vulkanStruct *info, const char *name)
{
    int i;

    for (i = 0; i < info->count; i++) {
        if (strcmp(info->members[i].name, name) == 0) return &info->members[i];
    }
    return NULL;
}

static const struct vulkanCommand *VulkanFindCommand(const char *name)
{
    int i;

    for (i = 0; i < VulkanCommandCount; i++) {
        if (strcmp(VulkanCommands[i].name, name) == 0 || strcmp(VulkanCommands[i].udf, name) == 0) return &VulkanCommands[i];
    }
    return NULL;
}

/* The len attribute of a field names the field that holds the length of an
   array. This function gives the index of that field in the same table, or
   -1. "codeSize / 4" gives the field codeSize and the multiplier 4. */
static int VulkanLengthField(const struct vulkanField *fields, int count, const struct vulkanField *field, unsigned *multiplier)
{
    char name[96];
    size_t n = 0;
    const char *p = field->len;
    int i;

    *multiplier = 1;
    if (p == NULL) return -1;
    while (((*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9') || *p == '_') && n + 1 < sizeof name) {
        name[n++] = *p++;
    }
    name[n] = '\0';
    if (n == 0) return -1;
    if (strncmp(p, " / ", 3) == 0 && p[3] >= '1' && p[3] <= '9' && p[4] == '\0') *multiplier = (unsigned) (p[3] - '0');
    else if (*p != '\0' && *p != ',') return -1;
    for (i = 0; i < count; i++) {
        if (strcmp(fields[i].name, name) == 0) return i;
    }
    return -1;
}

static bool VulkanIsString(const struct vulkanField *field)
{
    return field->kind == VULKAN_CHAR && (field->len == NULL || strstr(field->len, "null-terminated") != NULL);
}

/* ------------------------------------------------------------------------
   The objects
   ------------------------------------------------------------------------ */

/* A new object with 1 reference: the value that the program gets. */
static struct vulkanObject *VulkanNewObject(struct vulkanData *data, int kind)
{
    struct vulkanObject *object = calloc(1, sizeof(struct vulkanObject));

    if (object == NULL) return NULL;
    object->header.kind = &data->objectKind;
    object->serial = ++data->serial;
    object->kind = kind;
    object->references = 1;
    object->named = true;
    object->handleType = -1;
    object->next = data->objects;
    if (data->objects != NULL) data->objects->previous = object;
    data->objects = object;
    return object;
}

static unsigned VulkanHandleBucket(int type, uint64_t handle)
{
    return (unsigned) ((handle ^ (handle >> 17) ^ (uint64_t) type * 2654435761u) % VULKAN_BUCKETS);
}

/* Removes a handle from the table that finds a handle by its value. */
static void VulkanForgetHandle(struct vulkanData *data, struct vulkanObject *object)
{
    struct vulkanObject **link;

    if (object->kind != VULKAN_OBJECT_HANDLE) return;
    for (link = &data->handles[VulkanHandleBucket(object->handleType, object->handle)]; *link != NULL; link = &(*link)->nextHandle) {
        if (*link == object) {
            *link = object->nextHandle;
            object->nextHandle = NULL;
            return;
        }
    }
}

static void VulkanRelease(struct vulkanData *data, struct vulkanObject *object);

/* Releases each thing that 1 member of an object points to. field is NULL
   for each member. */
static void VulkanDropKeeps(struct vulkanData *data, struct vulkanObject *object, const struct vulkanField *field)
{
    struct vulkanKeep **link = &object->keeps;
    struct vulkanKeep *keep;

    while (*link != NULL) {
        keep = *link;
        if (field != NULL && keep->field != field) {
            link = &keep->next;
            continue;
        }
        *link = keep->next;
        if (keep->block != NULL) free(keep->block);
        if (keep->object != NULL) VulkanRelease(data, keep->object);
        free(keep);
    }
}

/* Removes 1 reference. The object goes away with its last reference. */
static void VulkanRelease(struct vulkanData *data, struct vulkanObject *object)
{
    if (--object->references > 0) return;
    VulkanDropKeeps(data, object, NULL);
    VulkanForgetHandle(data, object);
    if (object->previous != NULL) object->previous->next = object->next;
    else data->objects = object->next;
    if (object->next != NULL) object->next->previous = object->previous;
    if (object->owned && object->bytes != NULL) free(object->bytes);
    free(object);
}

/* The discard function of the kind: no CLIPS value holds the address of
   the object. */
static void VulkanDiscardObject(Environment *theEnv, void *value)
{
    struct vulkanData *data = VulkanData(theEnv);
    struct vulkanObject *object = (struct vulkanObject *) value;

    if (data == NULL || !object->named) return;
    object->named = false;
    VulkanForgetHandle(data, object);
    VulkanRelease(data, object);
}

static bool VulkanKeep(struct vulkanCall *call, struct vulkanObject *owner, const struct vulkanField *field, void *block, struct vulkanObject *object)
{
    struct vulkanKeep *keep = calloc(1, sizeof(struct vulkanKeep));

    if (keep == NULL) {
        if (block != NULL) free(block);
        return VulkanFail(call, "the system has no memory");
    }
    keep->field = field;
    keep->block = block;
    keep->object = object;
    if (object != NULL) object->references++;
    keep->next = owner->keeps;
    owner->keeps = keep;
    return true;
}

/* Memory for the data of a field. An object keeps it when owner is not
   NULL. The call frees it in the other case. The bytes are 0. */
static void *VulkanBlock(struct vulkanCall *call, struct vulkanObject *owner, const struct vulkanField *field, size_t size)
{
    void *block;

    if (owner == NULL) return VulkanTemporary(call, size);
    block = calloc(1, (size == 0) ? 1 : size);
    if (block == NULL) {
        VulkanFail(call, "the system has no memory for %lu bytes", (unsigned long) size);
        return NULL;
    }
    if (!VulkanKeep(call, owner, field, block, NULL)) return NULL;
    return block;
}

/* The CLIPS value of an object. */
static CLIPSExternalAddress *VulkanAddress(Environment *theEnv, struct vulkanObject *object)
{
    return ClipsHandleCreate(theEnv, VulkanData(theEnv)->addressType, object);
}

/* The object of a CLIPS value. NULL for each other value, for a handle of
   an other library, and for an object after the shutdown. */
static struct vulkanObject *VulkanObjectOf(struct vulkanData *data, void *atom)
{
    struct vulkanObject *object;

    if (((TypeHeader *) atom)->type != EXTERNAL_ADDRESS_TYPE) return NULL;
    object = (struct vulkanObject *) ClipsHandleObject((CLIPSExternalAddress *) atom, data->addressType, &data->objectKind);
    if (object == NULL || object->closed) return NULL;
    return object;
}

/* A new structure with each byte 0. The member sType gets its value. */
static void VulkanStartStruct(const struct vulkanStruct *info, unsigned char *bytes)
{
    const struct vulkanField *field;

    if (info->count > 0 && !info->isUnion) {
        field = &info->members[0];
        if (strcmp(field->name, "sType") == 0 && field->size == 4) {
            int32_t value = (int32_t) field->value;
            memcpy(bytes + field->offset, &value, 4);
        }
    }
}

static struct vulkanObject *VulkanNewStruct(struct vulkanCall *call, const struct vulkanStruct *info, const unsigned char *bytes)
{
    struct vulkanObject *object = VulkanNewObject(call->data, VULKAN_OBJECT_STRUCT);

    if (object != NULL) {
        object->bytes = calloc(1, (info->size == 0) ? 1 : info->size);
        if (object->bytes == NULL) {
            VulkanRelease(call->data, object);
            object = NULL;
        }
    }
    if (object == NULL) {
        VulkanFail(call, "the system has no memory");
        return NULL;
    }
    object->info = info;
    object->size = info->size;
    object->owned = true;
    if (bytes != NULL) memcpy(object->bytes, bytes, info->size);
    else VulkanStartStruct(info, object->bytes);
    return object;
}

/* A block of memory. bytes is NULL for a new block that the object owns. */
static struct vulkanObject *VulkanNewMemory(struct vulkanCall *call, void *bytes, size_t size)
{
    struct vulkanObject *object = VulkanNewObject(call->data, VULKAN_OBJECT_MEMORY);

    if (object != NULL && bytes == NULL) {
        object->bytes = calloc(1, (size == 0) ? 1 : size);
        object->owned = true;
        if (object->bytes == NULL) {
            VulkanRelease(call->data, object);
            object = NULL;
        }
    } else if (object != NULL) {
        object->bytes = bytes;
    }
    if (object == NULL) {
        VulkanFail(call, "the system has no memory for %lu bytes", (unsigned long) size);
        return NULL;
    }
    object->size = size;
    return object;
}

/* The object of a handle. Two values of the same handle are the same
   object. Thus they are equal, and a rule can match them. owner is the
   handle of the device or of the instance that the handle came from, or 0
   when it is not known. */
static struct vulkanObject *VulkanHandleObject(struct vulkanCall *call, int type, uint64_t handle, uint64_t owner, struct vulkanInstance *instance)
{
    struct vulkanData *data = call->data;
    struct vulkanObject *object;
    unsigned bucket = VulkanHandleBucket(type, handle);

    for (object = data->handles[bucket]; object != NULL; object = object->nextHandle) {
        if (object->handleType == type && object->handle == handle && (owner == 0 || object->owner == 0 || object->owner == owner)) {
            if (object->instance == NULL) object->instance = instance;
            if (object->owner == 0) object->owner = owner;
            return object;
        }
    }
    object = VulkanNewObject(data, VULKAN_OBJECT_HANDLE);
    if (object == NULL) {
        VulkanFail(call, "the system has no memory");
        return NULL;
    }
    object->handleType = type;
    object->handle = handle;
    object->owner = owner;
    object->instance = instance;
    object->nextHandle = data->handles[bucket];
    data->handles[bucket] = object;
    return object;
}

/* The print function of the kind. It prints the type of the object and
   its serial number. */
static void VulkanPrintObject(Environment *theEnv, const char *logicalName, void *value)
{
    struct vulkanObject *object = (struct vulkanObject *) value;
    const char *kind = "destroyed";
    char text[160];

    if (object->closed) kind = "closed";
    else if (!object->destroyed) {
        if (object->kind == VULKAN_OBJECT_STRUCT) kind = object->info->name;
        else if (object->kind == VULKAN_OBJECT_HANDLE) kind = VulkanHandleTypes[object->handleType].name;
        else kind = "memory";
    }
    snprintf(text, sizeof text, "<vulkan-%s-%llu>", kind, object->serial);
    WriteString(theEnv, logicalName, text);
}

/* ------------------------------------------------------------------------
   CLIPS values
   ------------------------------------------------------------------------ */

static unsigned short VulkanAtomType(void *atom)
{
    return ((TypeHeader *) atom)->type;
}

static bool VulkanIsNil(void *atom)
{
    return VulkanAtomType(atom) == SYMBOL_TYPE && strcmp(((CLIPSLexeme *) atom)->contents, "nil") == 0;
}

static bool VulkanIsLexeme(void *atom)
{
    return VulkanAtomType(atom) == SYMBOL_TYPE || VulkanAtomType(atom) == STRING_TYPE;
}

static void VulkanInputOf(UDFValue *value, struct vulkanInput *input)
{
    input->atom = value->value;
    input->begin = value->begin;
    input->range = value->range;
}

/* The number of values of an input: the length of a multifield, or 1. */
static size_t VulkanInputCount(const struct vulkanInput *input)
{
    return (VulkanAtomType(input->atom) == MULTIFIELD_TYPE) ? input->range : 1;
}

static void *VulkanInputItem(const struct vulkanInput *input, size_t i)
{
    if (VulkanAtomType(input->atom) != MULTIFIELD_TYPE) return input->atom;
    return ((Multifield *) input->atom)->contents[input->begin + i].value;
}

static void VulkanItemInput(const struct vulkanInput *input, size_t i, struct vulkanInput *item)
{
    item->atom = VulkanInputItem(input, i);
    item->begin = 0;
    item->range = 0;
}

static void VulkanPut(unsigned char *at, size_t size, uint64_t bits)
{
    uint8_t b1 = (uint8_t) bits;
    uint16_t b2 = (uint16_t) bits;
    uint32_t b4 = (uint32_t) bits;

    if (size == 1) memcpy(at, &b1, 1);
    else if (size == 2) memcpy(at, &b2, 2);
    else if (size == 4) memcpy(at, &b4, 4);
    else if (size == 8) memcpy(at, &bits, 8);
}

static uint64_t VulkanTake(const unsigned char *at, size_t size)
{
    uint8_t b1;
    uint16_t b2;
    uint32_t b4;
    uint64_t b8 = 0;

    if (size == 1) { memcpy(&b1, at, 1); b8 = b1; }
    else if (size == 2) { memcpy(&b2, at, 2); b8 = b2; }
    else if (size == 4) { memcpy(&b4, at, 4); b8 = b4; }
    else if (size == 8) memcpy(&b8, at, 8);
    return b8;
}

static int64_t VulkanExtend(uint64_t bits, size_t size)
{
    if (size == 1) return (int8_t) bits;
    if (size == 2) return (int16_t) bits;
    if (size == 4) return (int32_t) bits;
    return (int64_t) bits;
}

/* The number of 1 flag or of 1 enum entry: an integer, or the name of an
   entry of the enum of the field. */
static bool VulkanEntryValue(struct vulkanCall *call, const struct vulkanField *field, void *atom, uint64_t *bits)
{
    int64_t value;
    const char *name;

    if (VulkanAtomType(atom) == INTEGER_TYPE) {
        *bits = (uint64_t) ((CLIPSInteger *) atom)->contents;
        return true;
    }
    if (VulkanAtomType(atom) != SYMBOL_TYPE) return VulkanFail(call, "'%s' must be an integer or the name of an entry", field->name);
    name = ((CLIPSLexeme *) atom)->contents;
    if (!VulkanFindEntry(field->ref, name, &value)) {
        if (field->ref >= 0) return VulkanFail(call, "%s is not an entry of %s, the type of '%s'", name, VulkanEnums[field->ref].name, field->name);
        return VulkanFail(call, "%s is not an entry of an enum", name);
    }
    *bits = (uint64_t) value;
    return true;
}

/* Converts a CLIPS value to a value of a field that is not a pointer, not
   an array and not a structure. bits gets an integer, a handle or the
   bits of a boolean. number gets a float. */
static bool VulkanToScalar(struct vulkanCall *call, const struct vulkanField *field, const struct vulkanInput *input, uint64_t *bits, double *number)
{
    void *atom = input->atom;
    unsigned short type = VulkanAtomType(atom);
    struct vulkanObject *object;
    struct vulkanField constants;
    size_t i;
    uint64_t one;

    *bits = 0;
    *number = 0.0;
    switch (field->kind) {
    case VULKAN_FLOAT:
        if (type == FLOAT_TYPE) *number = ((CLIPSFloat *) atom)->contents;
        else if (type == INTEGER_TYPE) *number = (double) ((CLIPSInteger *) atom)->contents;
        else return VulkanFail(call, "'%s' must be a number", field->name);
        return true;
    case VULKAN_BOOL:
        if (type == SYMBOL_TYPE && strcmp(((CLIPSLexeme *) atom)->contents, "TRUE") == 0) *bits = 1;
        else if (type == SYMBOL_TYPE && strcmp(((CLIPSLexeme *) atom)->contents, "FALSE") == 0) *bits = 0;
        else if (type == INTEGER_TYPE) *bits = (((CLIPSInteger *) atom)->contents != 0);
        else return VulkanFail(call, "'%s' must be TRUE or FALSE", field->name);
        return true;
    case VULKAN_ENUM:
        return VulkanEntryValue(call, field, atom, bits);
    case VULKAN_FLAGS:
        for (i = 0; i < VulkanInputCount(input); i++) {
            if (!VulkanEntryValue(call, field, VulkanInputItem(input, i), &one)) return false;
            *bits |= one;
        }
        return true;
    case VULKAN_HANDLE:
        if (VulkanIsNil(atom)) return true;
        object = VulkanObjectOf(call->data, atom);
        if (object == NULL || object->kind != VULKAN_OBJECT_HANDLE)
            return VulkanFail(call, "'%s' must be a %s or nil", field->name, VulkanHandleTypes[field->ref].name);
        if (object->destroyed) return VulkanFail(call, "'%s' is a destroyed handle", field->name);
        if (object->handleType != field->ref)
            return VulkanFail(call, "'%s' must be a %s, and the value is a %s", field->name,
                              VulkanHandleTypes[field->ref].name, VulkanHandleTypes[object->handleType].name);
        *bits = object->handle;
        return true;
    default:
        if (type == INTEGER_TYPE) {
            *bits = (uint64_t) ((CLIPSInteger *) atom)->contents;
            return true;
        }
        if (type == SYMBOL_TYPE) {
            /* The name of a constant of the API, for example VK_WHOLE_SIZE. */
            constants = *field;
            constants.ref = VulkanFindEnum("constants");
            if (constants.ref >= 0 && VulkanFindEntry(constants.ref, ((CLIPSLexeme *) atom)->contents, (int64_t *) bits)) return true;
            return VulkanFail(call, "'%s' must be an integer or a constant of the API, and %s is not a constant",
                              field->name, ((CLIPSLexeme *) atom)->contents);
        }
        return VulkanFail(call, "'%s' must be an integer", field->name);
    }
}

/* Writes a CLIPS value at a position. size is the size of the C value. */
static bool VulkanStore(struct vulkanCall *call, const struct vulkanField *field, const struct vulkanInput *input, unsigned char *at, size_t size)
{
    uint64_t bits;
    double number;
    float single;

    if (!VulkanToScalar(call, field, input, &bits, &number)) return false;
    if (field->kind == VULKAN_FLOAT) {
        single = (float) number;
        if (size == 4) memcpy(at, &single, 4);
        else if (size == 8) memcpy(at, &number, 8);
    } else {
        VulkanPut(at, size, bits);
    }
    return true;
}

/* Appends the names of the bits of a flags value. A bit that has no name
   goes in as an integer with the other bits of that kind. */
static void VulkanAppendFlags(Environment *theEnv, MultifieldBuilder *builder, int which, uint64_t bits)
{
    int k;
    uint64_t rest = bits;
    int64_t value;

    if (which >= 0) {
        for (k = 0; k < VulkanEnums[which].count; k++) {
            value = VulkanEnums[which].entries[k].value;
            if (value == 0 || ((uint64_t) value & ((uint64_t) value - 1)) != 0) continue;
            if ((rest & (uint64_t) value) == 0) continue;
            MBAppendSymbol(builder, VulkanEnums[which].entries[k].name);
            rest &= ~(uint64_t) value;
        }
    }
    if (rest != 0) MBAppendInteger(builder, (long long) rest);
    (void) theEnv;
}

/* Appends the CLIPS value of a C value that is not a pointer, not an array
   and not a structure. plain makes a flags value an integer. */
static bool VulkanAppendScalar(struct vulkanCall *call, MultifieldBuilder *builder, const struct vulkanField *field,
                               const unsigned char *at, size_t size, bool plain, uint64_t owner, struct vulkanInstance *instance)
{
    uint64_t bits = VulkanTake(at, size);
    const char *name;
    struct vulkanObject *object;
    float single;
    double number;

    switch (field->kind) {
    case VULKAN_FLOAT:
        if (size == 4) { memcpy(&single, at, 4); number = single; }
        else memcpy(&number, at, 8);
        MBAppendFloat(builder, number);
        return true;
    case VULKAN_BOOL:
        MBAppendSymbol(builder, (bits != 0) ? "TRUE" : "FALSE");
        return true;
    case VULKAN_ENUM:
        name = VulkanEntryName(field->ref, VulkanExtend(bits, size));
        if (name != NULL) MBAppendSymbol(builder, name);
        else MBAppendInteger(builder, VulkanExtend(bits, size));
        return true;
    case VULKAN_FLAGS:
        if (plain || field->ref < 0) MBAppendInteger(builder, (long long) bits);
        else VulkanAppendFlags(call->theEnv, builder, field->ref, bits);
        return true;
    case VULKAN_HANDLE:
        if (bits == 0) {
            MBAppendSymbol(builder, "nil");
            return true;
        }
        object = VulkanHandleObject(call, field->ref, bits, owner, instance);
        if (object == NULL) return false;
        MBAppendCLIPSExternalAddress(builder, VulkanAddress(call->theEnv, object));
        return true;
    case VULKAN_INT:
    case VULKAN_CHAR:
        MBAppendInteger(builder, VulkanExtend(bits, size));
        return true;
    default:
        MBAppendInteger(builder, (long long) bits);
        return true;
    }
}

/* The address that a CLIPS value gives for a pointer to void or to a type
   of an other library: nil, a block of memory, a structure, an external
   address of an other library, or an integer. size gets the number of
   bytes when the library knows it. */
static bool VulkanToPointer(struct vulkanCall *call, const struct vulkanField *field, void *atom, void **pointer,
                            size_t *size, struct vulkanObject **source)
{
    struct vulkanObject *object;

    *pointer = NULL;
    *size = 0;
    *source = NULL;
    if (VulkanIsNil(atom)) return true;
    if (VulkanAtomType(atom) == INTEGER_TYPE) {
        *pointer = (void *) (uintptr_t) ((CLIPSInteger *) atom)->contents;
        return true;
    }
    if (VulkanAtomType(atom) != EXTERNAL_ADDRESS_TYPE)
        return VulkanFail(call, "'%s' must be a block of memory, a structure, an external address or nil", field->name);
    if (((CLIPSExternalAddress *) atom)->type != call->data->addressType) {
        *pointer = ((CLIPSExternalAddress *) atom)->contents;
        return true;
    }
    /* An address of the handle pattern. A handle of an other library
       holds a record of that library, and not the data of a command. */
    object = VulkanObjectOf(call->data, atom);
    if (object == NULL || object->kind == VULKAN_OBJECT_HANDLE)
        return VulkanFail(call, "'%s' must be a block of memory, a structure, an external address or nil", field->name);
    *pointer = object->bytes;
    *size = object->size;
    *source = object;
    return true;
}

/* The structure of a CLIPS value, when it has the type of the field. */
static struct vulkanObject *VulkanStructOf(struct vulkanCall *call, const struct vulkanField *field, void *atom)
{
    struct vulkanObject *object = VulkanObjectOf(call->data, atom);

    if (object == NULL || object->kind != VULKAN_OBJECT_STRUCT) {
        VulkanFail(call, "'%s' must be a %s", field->name, VulkanStructs[field->ref].name);
        return NULL;
    }
    if (object->info != &VulkanStructs[field->ref]) {
        VulkanFail(call, "'%s' must be a %s, and the value is a %s", field->name, VulkanStructs[field->ref].name, object->info->name);
        return NULL;
    }
    return object;
}

/* Makes the C data of a field that is a pointer from a CLIPS value. owner
   is the structure that keeps the data, or NULL when the data is for 1
   call. count gets the number of elements. bytes gets the number of bytes
   when the value is a block of memory. */
static bool VulkanToArray(struct vulkanCall *call, const struct vulkanField *field, const struct vulkanInput *input,
                          struct vulkanObject *owner, void **pointer, size_t *count, size_t *bytes)
{
    void *atom = input->atom;
    size_t n = VulkanInputCount(input);
    size_t i, length;
    struct vulkanObject *object;
    struct vulkanInput item;
    unsigned char *block;
    char **strings;
    void **pointers;
    char *text;
    const char *contents;
    unsigned levels = field->pointer + ((field->flags & VULKAN_ARRAY) ? 1u : 0u);

    *pointer = NULL;
    *count = 0;
    *bytes = 0;
    if (VulkanIsNil(atom)) return true;

    /* A string, and an array of strings. */
    if (field->kind == VULKAN_CHAR && levels == 1 && VulkanIsString(field)) {
        if (!VulkanIsLexeme(atom)) return VulkanFail(call, "'%s' must be a string or nil", field->name);
        contents = ((CLIPSLexeme *) atom)->contents;
        length = strlen(contents);
        text = VulkanBlock(call, owner, field, length + 1);
        if (text == NULL) return false;
        memcpy(text, contents, length + 1);
        *pointer = text;
        *count = length;
        return true;
    }
    if (field->kind == VULKAN_CHAR && levels == 2) {
        length = 0;
        for (i = 0; i < n; i++) {
            if (!VulkanIsLexeme(VulkanInputItem(input, i))) return VulkanFail(call, "each value of '%s' must be a string", field->name);
            length += strlen(((CLIPSLexeme *) VulkanInputItem(input, i))->contents) + 1;
        }
        strings = VulkanBlock(call, owner, field, (n + 1) * sizeof(char *) + length);
        if (strings == NULL) return false;
        text = (char *) (strings + n + 1);
        for (i = 0; i < n; i++) {
            contents = ((CLIPSLexeme *) VulkanInputItem(input, i))->contents;
            length = strlen(contents) + 1;
            memcpy(text, contents, length);
            strings[i] = text;
            text += length;
        }
        *pointer = strings;
        *count = n;
        return true;
    }

    /* A structure, an array of structures, and an array of pointers to structures. */
    if (field->kind == VULKAN_STRUCT && levels == 1) {
        if (VulkanAtomType(atom) != MULTIFIELD_TYPE) {
            object = VulkanStructOf(call, field, atom);
            if (object == NULL) return false;
            if (owner != NULL && !VulkanKeep(call, owner, field, NULL, object)) return false;
            *pointer = object->bytes;
            *count = 1;
            return true;
        }
        if (n == 0) return true;
        block = VulkanBlock(call, owner, field, n * field->elementSize);
        if (block == NULL) return false;
        for (i = 0; i < n; i++) {
            object = VulkanStructOf(call, field, VulkanInputItem(input, i));
            if (object == NULL) return false;
            memcpy(block + i * field->elementSize, object->bytes, field->elementSize);
            if (owner != NULL && !VulkanKeep(call, owner, field, NULL, object)) return false;
        }
        *pointer = block;
        *count = n;
        return true;
    }
    if (field->kind == VULKAN_STRUCT && levels == 2) {
        pointers = VulkanBlock(call, owner, field, (n + 1) * sizeof(void *));
        if (pointers == NULL) return false;
        for (i = 0; i < n; i++) {
            object = VulkanStructOf(call, field, VulkanInputItem(input, i));
            if (object == NULL) return false;
            pointers[i] = object->bytes;
            if (owner != NULL && !VulkanKeep(call, owner, field, NULL, object)) return false;
        }
        *pointer = pointers;
        *count = n;
        return true;
    }

    /* A pointer to data that has no type in the tables. */
    if (levels != 1 || field->kind == VULKAN_VOID || field->kind == VULKAN_OPAQUE || field->kind == VULKAN_FUNCTION
        || field->kind == VULKAN_POINTER || field->elementSize == 0) {
        if (!VulkanToPointer(call, field, atom, pointer, bytes, &object)) return false;
        if (object != NULL && owner != NULL && !VulkanKeep(call, owner, field, NULL, object)) return false;
        *count = *bytes;
        return true;
    }

    /* An array of numbers, of entries or of handles. A block of memory
       gives the bytes of the array as they are. */
    object = VulkanObjectOf(call->data, atom);
    if (object != NULL && object->kind == VULKAN_OBJECT_MEMORY) {
        if (owner != NULL && !VulkanKeep(call, owner, field, NULL, object)) return false;
        *pointer = object->bytes;
        *bytes = object->size;
        *count = object->size / field->elementSize;
        return true;
    }
    if (n == 0) return true;
    block = VulkanBlock(call, owner, field, n * field->elementSize);
    if (block == NULL) return false;
    for (i = 0; i < n; i++) {
        VulkanItemInput(input, i, &item);
        if (!VulkanStore(call, field, &item, block + i * field->elementSize, field->elementSize)) return false;
    }
    *pointer = block;
    *count = n;
    return true;
}

/* A new structure that is a copy of C data. The copy keeps parent, because
   the pointers of the copy can point to data that parent keeps. */
static struct vulkanObject *VulkanCopyStruct(struct vulkanCall *call, int ref, const unsigned char *bytes, struct vulkanObject *parent)
{
    struct vulkanObject *object = VulkanNewStruct(call, &VulkanStructs[ref], bytes);

    if (object != NULL && parent != NULL && !VulkanKeep(call, object, NULL, NULL, parent)) {
        VulkanRelease(call->data, object);
        return NULL;
    }
    return object;
}

/* Appends count elements of an array of C values. */
static bool VulkanAppendElements(struct vulkanCall *call, MultifieldBuilder *builder, const struct vulkanField *field,
                                 const unsigned char *base, size_t count, struct vulkanObject *parent, uint64_t owner,
                                 struct vulkanInstance *instance, bool plain)
{
    size_t i;
    struct vulkanObject *object;

    for (i = 0; i < count; i++) {
        if (field->kind == VULKAN_STRUCT) {
            object = VulkanCopyStruct(call, field->ref, base + i * field->elementSize, parent);
            if (object == NULL) return false;
            MBAppendCLIPSExternalAddress(builder, VulkanAddress(call->theEnv, object));
        } else if (!VulkanAppendScalar(call, builder, field, base + i * field->elementSize, field->elementSize, plain, owner, instance)) {
            return false;
        }
    }
    return true;
}

/* The value that a call gives from a builder: nothing gives nil, 1 value
   that is not an array gives the value, and an array gives a multifield. */
static void VulkanBuilderValue(Environment *theEnv, MultifieldBuilder *builder, bool plural, UDFValue *returnValue)
{
    Multifield *multifield = MBCreate(builder);

    if (plural || multifield->length > 1) {
        returnValue->begin = 0;
        returnValue->range = multifield->length;
        returnValue->multifieldValue = multifield;
    } else if (multifield->length == 1) {
        returnValue->value = multifield->contents[0].value;
    } else {
        returnValue->lexemeValue = CreateSymbol(theEnv, "nil");
    }
}

/* ------------------------------------------------------------------------
   The members of a structure
   ------------------------------------------------------------------------ */

/* Writes the length of an array in the member that the len attribute of
   the array names. */
static void VulkanSetLength(struct vulkanObject *object, const struct vulkanField *field, size_t count)
{
    unsigned multiplier;
    int index = VulkanLengthField(object->info->members, object->info->count, field, &multiplier);
    const struct vulkanField *length;

    if (index < 0) return;
    length = &object->info->members[index];
    if (length->pointer != 0 || (length->flags & (VULKAN_ARRAY | VULKAN_BITFIELD)) != 0) return;
    if (length->kind != VULKAN_UINT && length->kind != VULKAN_INT) return;
    VulkanPut(object->bytes + length->offset, length->size, (uint64_t) count * multiplier);
}

/* Gives 1 member of a structure a value. */
static bool VulkanSetMember(struct vulkanCall *call, struct vulkanObject *object, const struct vulkanField *field, const struct vulkanInput *input)
{
    unsigned char *at = object->bytes + field->offset;
    struct vulkanObject *other;
    struct vulkanInput item;
    void *pointer;
    size_t count, bytes, i, n, length;
    const char *contents;

    if (field->flags & VULKAN_BITFIELD) return VulkanFail(call, "'%s' is a bit-field, and the library cannot change it", field->name);
    VulkanDropKeeps(call->data, object, field);

    if (field->pointer > 0) {
        if (!VulkanToArray(call, field, input, object, &pointer, &count, &bytes)) return false;
        memcpy(at, &pointer, sizeof(void *));
        if (!(field->kind == VULKAN_CHAR && field->pointer == 1) && !(field->kind == VULKAN_STRUCT && field->len == NULL)) {
            /* A block of memory for an array gives the length in the unit of the len attribute. */
            if (bytes != 0 && field->elementSize == 0) count = bytes;
            VulkanSetLength(object, field, count);
        }
        return true;
    }

    if (field->flags & VULKAN_ARRAY) {
        memset(at, 0, field->size);
        if (field->kind == VULKAN_CHAR) {
            if (!VulkanIsLexeme(input->atom)) return VulkanFail(call, "'%s' must be a string", field->name);
            contents = ((CLIPSLexeme *) input->atom)->contents;
            length = strlen(contents);
            if (length >= field->size) return VulkanFail(call, "'%s' has room for %u bytes", field->name, field->size - 1);
            memcpy(at, contents, length);
            return true;
        }
        n = VulkanInputCount(input);
        if (field->count == 0 || n > field->count) return VulkanFail(call, "'%s' has room for %u values", field->name, field->count);
        for (i = 0; i < n; i++) {
            if (field->kind == VULKAN_STRUCT) {
                other = VulkanStructOf(call, field, VulkanInputItem(input, i));
                if (other == NULL) return false;
                memcpy(at + i * field->elementSize, other->bytes, field->elementSize);
                if (!VulkanKeep(call, object, field, NULL, other)) return false;
            } else {
                VulkanItemInput(input, i, &item);
                if (!VulkanStore(call, field, &item, at + i * field->elementSize, field->elementSize)) return false;
            }
        }
        VulkanSetLength(object, field, n);
        return true;
    }

    if (field->kind == VULKAN_STRUCT) {
        other = VulkanStructOf(call, field, input->atom);
        if (other == NULL) return false;
        memcpy(at, other->bytes, field->size);
        return VulkanKeep(call, object, field, NULL, other);
    }
    if (field->kind == VULKAN_FUNCTION || field->kind == VULKAN_POINTER) {
        if (!VulkanToPointer(call, field, input->atom, &pointer, &bytes, &other)) return false;
        memcpy(at, &pointer, sizeof(void *));
        return true;
    }
    if (field->kind == VULKAN_VOID || field->size == 0 || field->size > 8)
        return VulkanFail(call, "the library cannot change '%s'", field->name);
    return VulkanStore(call, field, input, at, field->size);
}

/* The structure whose member sType has the value, or NULL. */
static const struct vulkanStruct *VulkanStructOfType(int32_t type)
{
    int i;

    for (i = 0; i < VulkanStructCount; i++) {
        if (VulkanStructs[i].count > 0 && !VulkanStructs[i].isUnion && strcmp(VulkanStructs[i].members[0].name, "sType") == 0
            && VulkanStructs[i].members[0].value == type) return &VulkanStructs[i];
    }
    return NULL;
}

/* Appends the value of 1 member of a structure. plural becomes true when
   the value is an array. */
static bool VulkanGetMember(struct vulkanCall *call, MultifieldBuilder *builder, struct vulkanObject *object,
                            const struct vulkanField *field, bool *plural)
{
    const unsigned char *at = object->bytes + field->offset;
    const unsigned char *pointer;
    const struct vulkanField *length;
    const struct vulkanStruct *info;
    struct vulkanObject *other;
    unsigned multiplier;
    size_t count = 0, i;
    bool counted = false;
    int index;
    int32_t type;
    char *const *strings;
    char text[512];

    if (field->flags & VULKAN_BITFIELD) return VulkanFail(call, "'%s' is a bit-field, and the library cannot read it", field->name);
    index = VulkanLengthField(object->info->members, object->info->count, field, &multiplier);
    if (index >= 0) {
        length = &object->info->members[index];
        if (length->pointer == 0 && (length->flags & (VULKAN_ARRAY | VULKAN_BITFIELD)) == 0
            && (length->kind == VULKAN_UINT || length->kind == VULKAN_INT)) {
            count = (size_t) (VulkanTake(object->bytes + length->offset, length->size) / multiplier);
            counted = true;
        }
    }

    if (field->pointer > 0) {
        memcpy(&pointer, at, sizeof(void *));
        if (pointer == NULL) {
            if (counted && !(field->kind == VULKAN_CHAR && field->pointer == 1)) *plural = true;
            else MBAppendSymbol(builder, "nil");
            return true;
        }
        if (field->kind == VULKAN_CHAR && field->pointer == 1 && VulkanIsString(field)) {
            MBAppendString(builder, (const char *) pointer);
            return true;
        }
        if (field->kind == VULKAN_CHAR && field->pointer == 2 && counted) {
            strings = (char *const *) pointer;
            for (i = 0; i < count; i++) MBAppendString(builder, (strings[i] == NULL) ? "" : strings[i]);
            *plural = true;
            return true;
        }
        if (field->kind == VULKAN_VOID && field->pointer == 1 && strcmp(field->name, "pNext") == 0) {
            /* The next structure of a chain: its first member gives its type. */
            memcpy(&type, pointer, 4);
            info = VulkanStructOfType(type);
            if (info != NULL) {
                other = VulkanNewStruct(call, info, pointer);
                if (other == NULL) return false;
                if (!VulkanKeep(call, other, NULL, NULL, object)) return false;
                MBAppendCLIPSExternalAddress(builder, VulkanAddress(call->theEnv, other));
                return true;
            }
        }
        if (field->pointer == 1 && field->kind == VULKAN_STRUCT) {
            if (!counted) count = 1;
            else *plural = true;
            return VulkanAppendElements(call, builder, field, pointer, count, object, 0, NULL, true);
        }
        if (field->pointer == 1 && counted && field->elementSize != 0 && field->kind != VULKAN_VOID && field->kind != VULKAN_OPAQUE
            && field->kind != VULKAN_FUNCTION && field->kind != VULKAN_POINTER) {
            *plural = true;
            return VulkanAppendElements(call, builder, field, pointer, count, object, 0, NULL, true);
        }
        /* An address that has no type in the tables: a block of memory that the library does not own. */
        other = VulkanNewMemory(call, (void *) (uintptr_t) pointer, counted ? count : 0);
        if (other == NULL) return false;
        if (!VulkanKeep(call, other, NULL, NULL, object)) return false;
        MBAppendCLIPSExternalAddress(builder, VulkanAddress(call->theEnv, other));
        return true;
    }

    if (field->flags & VULKAN_ARRAY) {
        if (field->kind == VULKAN_CHAR) {
            count = (field->size < sizeof text) ? field->size : sizeof text - 1;
            memcpy(text, at, count);
            text[count] = '\0';
            MBAppendString(builder, text);
            return true;
        }
        if (field->count == 0) return VulkanFail(call, "the library cannot read '%s'", field->name);
        if (!counted || count > field->count) count = field->count;
        *plural = true;
        return VulkanAppendElements(call, builder, field, at, count, object, 0, NULL, true);
    }

    if (field->kind == VULKAN_STRUCT) return VulkanAppendElements(call, builder, field, at, 1, object, 0, NULL, true);
    if (field->kind == VULKAN_FUNCTION || field->kind == VULKAN_POINTER) {
        memcpy(&pointer, at, sizeof(void *));
        MBAppendInteger(builder, (long long) (uintptr_t) pointer);
        return true;
    }
    if (field->kind == VULKAN_VOID || field->size == 0 || field->size > 8)
        return VulkanFail(call, "the library cannot read '%s'", field->name);
    if (field->kind == VULKAN_FLAGS && field->ref >= 0) *plural = true;
    return VulkanAppendScalar(call, builder, field, at, field->size, false, 0, NULL);
}

/* Reads pairs of a member name and a value from the arguments of a UDF,
   from the argument first, and gives each member its value. */
static bool VulkanSetMembers(struct vulkanCall *call, UDFContext *context, struct vulkanObject *object, unsigned first)
{
    unsigned count = UDFArgumentCount(context);
    unsigned i;
    UDFValue name, value;
    struct vulkanInput input;
    const struct vulkanField *field;

    if ((count - first + 1) % 2 != 0) return VulkanFail(call, "each member must have a value");
    for (i = first; i < count; i += 2) {
        UDFNthArgument(context, i, ANY_TYPE_BITS, &name);
        UDFNthArgument(context, i + 1, ANY_TYPE_BITS, &value);
        if (name.header->type != SYMBOL_TYPE) return VulkanFail(call, "argument %u must be the name of a member", i);
        field = VulkanFindMember(object->info, name.lexemeValue->contents);
        if (field == NULL) return VulkanFail(call, "%s has no member %s", object->info->name, name.lexemeValue->contents);
        VulkanInputOf(&value, &input);
        if (!VulkanSetMember(call, object, field, &input)) return false;
    }
    return true;
}

/* (vulkan-new ?type [?member ?value]...): makes a structure. Each byte is
   0, and the member sType has the value of the type. Returns the
   structure, or FALSE on an error. */
void VulkanNewFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanCall call;
    UDFValue type;
    const struct vulkanStruct *info;
    struct vulkanObject *object;

    VulkanStartCall(&call, theEnv);
    if (!UDFNthArgument(context, 1, SYMBOL_BIT, &type)) return;
    info = VulkanFindStruct(type.lexemeValue->contents);
    if (info == NULL) {
        VulkanError(theEnv, context, returnValue, "%s is not a structure of the Vulkan headers of the build", type.lexemeValue->contents);
        return;
    }
    object = VulkanNewStruct(&call, info, NULL);
    if (object != NULL && !VulkanSetMembers(&call, context, object, 2)) {
        object->named = false;
        VulkanRelease(call.data, object);
        object = NULL;
    }
    VulkanEndCall(&call);
    if (object == NULL) {
        VulkanError(theEnv, context, returnValue, "%s", call.error);
        return;
    }
    returnValue->externalAddressValue = VulkanAddress(theEnv, object);
}

/* The structure that is the first argument of a UDF, or NULL with an error. */
static struct vulkanObject *VulkanStructArgument(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue value;
    struct vulkanObject *object;

    UDFNthArgument(context, 1, ANY_TYPE_BITS, &value);
    object = VulkanObjectOf(VulkanData(theEnv), value.value);
    if (object == NULL || object->kind != VULKAN_OBJECT_STRUCT) {
        VulkanError(theEnv, context, returnValue, "argument 1 must be a structure");
        return NULL;
    }
    return object;
}

/* (vulkan-set ?structure ?member ?value [?member ?value]...): gives each
   member its value. Returns the structure, or FALSE on an error. */
void VulkanSetFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanCall call;
    struct vulkanObject *object = VulkanStructArgument(theEnv, context, returnValue);
    bool ok;

    if (object == NULL) return;
    VulkanStartCall(&call, theEnv);
    ok = VulkanSetMembers(&call, context, object, 2);
    VulkanEndCall(&call);
    if (!ok) {
        VulkanError(theEnv, context, returnValue, "%s", call.error);
        return;
    }
    returnValue->externalAddressValue = VulkanAddress(theEnv, object);
}

/* (vulkan-get ?structure ?member): the value of a member. Returns FALSE on
   an error. */
void VulkanGetFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanCall call;
    struct vulkanObject *object = VulkanStructArgument(theEnv, context, returnValue);
    const struct vulkanField *field;
    MultifieldBuilder *builder;
    UDFValue name;
    bool plural = false;

    if (object == NULL) return;
    if (!UDFNthArgument(context, 2, SYMBOL_BIT, &name)) return;
    field = VulkanFindMember(object->info, name.lexemeValue->contents);
    if (field == NULL) {
        VulkanError(theEnv, context, returnValue, "%s has no member %s", object->info->name, name.lexemeValue->contents);
        return;
    }
    VulkanStartCall(&call, theEnv);
    builder = CreateMultifieldBuilder(theEnv, 8);
    if (VulkanGetMember(&call, builder, object, field, &plural)) VulkanBuilderValue(theEnv, builder, plural, returnValue);
    else VulkanError(theEnv, context, returnValue, "%s", call.error);
    MBDispose(builder);
    VulkanEndCall(&call);
}

/* (vulkan-type ?value): the type of a structure or of a handle, or the
   symbol memory for a block of memory. Returns FALSE for an other value. */
void VulkanTypeFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue value;
    struct vulkanObject *object;

    UDFNthArgument(context, 1, ANY_TYPE_BITS, &value);
    object = VulkanObjectOf(VulkanData(theEnv), value.value);
    if (object == NULL || object->destroyed) returnValue->lexemeValue = FalseSymbol(theEnv);
    else if (object->kind == VULKAN_OBJECT_STRUCT) returnValue->lexemeValue = CreateSymbol(theEnv, object->info->name);
    else if (object->kind == VULKAN_OBJECT_HANDLE) returnValue->lexemeValue = CreateSymbol(theEnv, VulkanHandleTypes[object->handleType].name);
    else returnValue->lexemeValue = CreateSymbol(theEnv, "memory");
}

/* The structure type that the first argument of a UDF names: a symbol, or
   a structure. */
static const struct vulkanStruct *VulkanStructTypeArgument(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue value;
    struct vulkanObject *object;
    const struct vulkanStruct *info = NULL;

    UDFNthArgument(context, 1, ANY_TYPE_BITS, &value);
    if (value.header->type == SYMBOL_TYPE) info = VulkanFindStruct(value.lexemeValue->contents);
    else {
        object = VulkanObjectOf(VulkanData(theEnv), value.value);
        if (object != NULL && object->kind == VULKAN_OBJECT_STRUCT) info = object->info;
    }
    if (info == NULL) VulkanError(theEnv, context, returnValue, "argument 1 must be a structure or the name of a structure type");
    return info;
}

/* (vulkan-members ?type): the names of the members of a structure type. */
void VulkanMembersFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    const struct vulkanStruct *info = VulkanStructTypeArgument(theEnv, context, returnValue);
    MultifieldBuilder *builder;
    int i;

    if (info == NULL) return;
    builder = CreateMultifieldBuilder(theEnv, (size_t) info->count);
    for (i = 0; i < info->count; i++) MBAppendSymbol(builder, info->members[i].name);
    returnValue->multifieldValue = MBCreate(builder);
    returnValue->begin = 0;
    returnValue->range = returnValue->multifieldValue->length;
    MBDispose(builder);
}

/* (vulkan-size ?type): the number of bytes of a structure type. */
void VulkanSizeFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    const struct vulkanStruct *info = VulkanStructTypeArgument(theEnv, context, returnValue);

    if (info == NULL) return;
    returnValue->integerValue = CreateInteger(theEnv, (long long) info->size);
}

/* (vulkan-offset ?type ?member): the position of a member in the bytes of
   a structure type. */
void VulkanOffsetFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    const struct vulkanStruct *info = VulkanStructTypeArgument(theEnv, context, returnValue);
    const struct vulkanField *field;
    UDFValue name;

    if (info == NULL) return;
    if (!UDFNthArgument(context, 2, SYMBOL_BIT, &name)) return;
    field = VulkanFindMember(info, name.lexemeValue->contents);
    if (field == NULL || (field->flags & VULKAN_BITFIELD)) {
        VulkanError(theEnv, context, returnValue, "%s has no member %s with a position", info->name, name.lexemeValue->contents);
        return;
    }
    returnValue->integerValue = CreateInteger(theEnv, (long long) field->offset);
}

/* ------------------------------------------------------------------------
   Enums
   ------------------------------------------------------------------------ */

/* (vulkan-enum ?name ...): the number of an entry of an enum, or of a
   constant of the API. More than 1 name gives the bits of each name
   together. An argument can be a multifield of names. */
void VulkanEnumFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    unsigned count = UDFArgumentCount(context);
    unsigned i;
    size_t k;
    UDFValue value;
    struct vulkanInput input;
    void *atom;
    int64_t one, all = 0;

    for (i = 1; i <= count; i++) {
        UDFNthArgument(context, i, ANY_TYPE_BITS, &value);
        VulkanInputOf(&value, &input);
        for (k = 0; k < VulkanInputCount(&input); k++) {
            atom = VulkanInputItem(&input, k);
            if (VulkanAtomType(atom) == INTEGER_TYPE) one = ((CLIPSInteger *) atom)->contents;
            else if (VulkanAtomType(atom) != SYMBOL_TYPE) {
                VulkanError(theEnv, context, returnValue, "each argument must be the name of an entry or an integer");
                return;
            } else if (!VulkanFindEntry(-1, ((CLIPSLexeme *) atom)->contents, &one)) {
                VulkanError(theEnv, context, returnValue, "%s is not an entry of an enum", ((CLIPSLexeme *) atom)->contents);
                return;
            }
            all |= one;
        }
    }
    returnValue->integerValue = CreateInteger(theEnv, all);
}

/* The enum that the first argument of a UDF names. The name of a flags
   type, for example VkQueueFlags, gives the enum of its bits. */
static int VulkanEnumArgument(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue name;
    int which;
    char text[128];
    const char *found;

    if (!UDFNthArgument(context, 1, SYMBOL_BIT, &name)) return -1;
    which = VulkanFindEnum(name.lexemeValue->contents);
    if (which < 0 && (found = strstr(name.lexemeValue->contents, "Flags")) != NULL && strlen(name.lexemeValue->contents) + 4 < sizeof text) {
        snprintf(text, sizeof text, "%.*sFlagBits%s", (int) (found - name.lexemeValue->contents), name.lexemeValue->contents, found + 5);
        which = VulkanFindEnum(text);
    }
    if (which < 0) VulkanError(theEnv, context, returnValue, "%s is not an enum of the Vulkan headers of the build", name.lexemeValue->contents);
    return which;
}

/* (vulkan-enum-name ?enum ?integer): the name of the entry that has the
   number. For the enum of a flags type: a multifield of the names of the
   bits. Returns FALSE when the enum has no entry with the number. */
void VulkanEnumNameFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    int which = VulkanEnumArgument(theEnv, context, returnValue);
    UDFValue number;
    const char *name;
    MultifieldBuilder *builder;

    if (which < 0) return;
    if (!UDFNthArgument(context, 2, INTEGER_BIT, &number)) return;
    if (VulkanEnums[which].bitmask) {
        builder = CreateMultifieldBuilder(theEnv, 8);
        VulkanAppendFlags(theEnv, builder, which, (uint64_t) number.integerValue->contents);
        returnValue->multifieldValue = MBCreate(builder);
        returnValue->begin = 0;
        returnValue->range = returnValue->multifieldValue->length;
        MBDispose(builder);
        return;
    }
    name = VulkanEntryName(which, number.integerValue->contents);
    if (name == NULL) returnValue->lexemeValue = FalseSymbol(theEnv);
    else returnValue->lexemeValue = CreateSymbol(theEnv, name);
}

/* (vulkan-enum-entries ?enum): the names of the entries of an enum. */
void VulkanEnumEntriesFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    int which = VulkanEnumArgument(theEnv, context, returnValue);
    MultifieldBuilder *builder;
    int k;

    if (which < 0) return;
    builder = CreateMultifieldBuilder(theEnv, (size_t) VulkanEnums[which].count + 1);
    for (k = 0; k < VulkanEnums[which].count; k++) MBAppendSymbol(builder, VulkanEnums[which].entries[k].name);
    returnValue->multifieldValue = MBCreate(builder);
    returnValue->begin = 0;
    returnValue->range = returnValue->multifieldValue->length;
    MBDispose(builder);
}

/* (vulkan-result): the name of the VkResult of the last command that gives
   one. */
void VulkanResultFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanData *data = VulkanData(theEnv);
    const char *name = VulkanEntryName(VulkanFindEnum("VkResult"), data->result);

    (void) context;
    if (name != NULL) returnValue->lexemeValue = CreateSymbol(theEnv, name);
    else returnValue->integerValue = CreateInteger(theEnv, data->result);
}

/* (vulkan-api-version ?major ?minor [?patch]): the number of a version of
   the API, as VK_MAKE_API_VERSION gives it. */
void VulkanApiVersionFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue major, minor, patch;
    long long last = 0;

    if (!UDFNthArgument(context, 1, INTEGER_BIT, &major)) return;
    if (!UDFNthArgument(context, 2, INTEGER_BIT, &minor)) return;
    if (UDFArgumentCount(context) > 2) {
        if (!UDFNthArgument(context, 3, INTEGER_BIT, &patch)) return;
        last = patch.integerValue->contents;
    }
    returnValue->integerValue = CreateInteger(theEnv, (long long) VK_MAKE_API_VERSION(0, (uint32_t) major.integerValue->contents,
                                                                                    (uint32_t) minor.integerValue->contents, (uint32_t) last));
}

/* (vulkan-api-version-parts ?integer): the major, the minor and the patch
   number of a version of the API. */
void VulkanApiVersionPartsFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue version;
    MultifieldBuilder *builder;
    uint32_t v;

    if (!UDFNthArgument(context, 1, INTEGER_BIT, &version)) return;
    v = (uint32_t) version.integerValue->contents;
    builder = CreateMultifieldBuilder(theEnv, 3);
    MBAppendInteger(builder, VK_API_VERSION_MAJOR(v));
    MBAppendInteger(builder, VK_API_VERSION_MINOR(v));
    MBAppendInteger(builder, VK_API_VERSION_PATCH(v));
    returnValue->multifieldValue = MBCreate(builder);
    returnValue->begin = 0;
    returnValue->range = 3;
    MBDispose(builder);
}

/* ------------------------------------------------------------------------
   Handles
   ------------------------------------------------------------------------ */

/* (vulkan-handle-value ?handle): the number of a handle. */
void VulkanHandleValueFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue value;
    struct vulkanObject *object;

    UDFNthArgument(context, 1, ANY_TYPE_BITS, &value);
    object = VulkanObjectOf(VulkanData(theEnv), value.value);
    if (object == NULL || object->kind != VULKAN_OBJECT_HANDLE) {
        VulkanError(theEnv, context, returnValue, "argument 1 must be a handle");
        return;
    }
    returnValue->integerValue = CreateInteger(theEnv, (long long) object->handle);
}

/* (vulkan-handle ?type ?integer): the handle of a type that has the
   number. A program uses it for a handle that an other library made. */
void VulkanHandleFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanCall call;
    UDFValue type, number;
    struct vulkanObject *object;
    int which;

    if (!UDFNthArgument(context, 1, SYMBOL_BIT, &type)) return;
    if (!UDFNthArgument(context, 2, INTEGER_BIT, &number)) return;
    which = VulkanFindHandleType(type.lexemeValue->contents);
    if (which < 0) {
        VulkanError(theEnv, context, returnValue, "%s is not a handle type", type.lexemeValue->contents);
        return;
    }
    if (number.integerValue->contents == 0) {
        returnValue->lexemeValue = CreateSymbol(theEnv, "nil");
        return;
    }
    VulkanStartCall(&call, theEnv);
    object = VulkanHandleObject(&call, which, (uint64_t) number.integerValue->contents, 0, NULL);
    VulkanEndCall(&call);
    if (object == NULL) {
        VulkanError(theEnv, context, returnValue, "%s", call.error);
        return;
    }
    returnValue->externalAddressValue = VulkanAddress(theEnv, object);
}

/* ------------------------------------------------------------------------
   Blocks of memory
   ------------------------------------------------------------------------ */

/* The size and the kind of a type name of the memory UDFs. kind is i for a
   signed integer, u for an unsigned integer and f for a float. */
static bool VulkanMemoryType(const char *name, size_t *size, char *kind)
{
    static const struct { const char *name; size_t size; char kind; } types[] = {
        { "int8", 1, 'i' }, { "uint8", 1, 'u' }, { "int16", 2, 'i' }, { "uint16", 2, 'u' },
        { "int32", 4, 'i' }, { "uint32", 4, 'u' }, { "int64", 8, 'i' }, { "uint64", 8, 'u' },
        { "float", 4, 'f' }, { "double", 8, 'f' }
    };
    size_t i;

    for (i = 0; i < sizeof types / sizeof types[0]; i++) {
        if (strcmp(types[i].name, name) == 0) {
            *size = types[i].size;
            *kind = types[i].kind;
            return true;
        }
    }
    return false;
}

/* The bytes of an argument that is a block of memory or a structure. */
static struct vulkanObject *VulkanBytesArgument(Environment *theEnv, UDFContext *context, UDFValue *returnValue, unsigned position)
{
    UDFValue value;
    struct vulkanObject *object;

    UDFNthArgument(context, position, ANY_TYPE_BITS, &value);
    object = VulkanObjectOf(VulkanData(theEnv), value.value);
    if (object == NULL || object->kind == VULKAN_OBJECT_HANDLE || object->bytes == NULL) {
        VulkanError(theEnv, context, returnValue, "argument %u must be a block of memory or a structure", position);
        return NULL;
    }
    return object;
}

/* TRUE when a range of bytes is in an object. An object with the size 0 is
   memory of Vulkan whose size the library does not know. */
static bool VulkanInRange(const struct vulkanObject *object, long long offset, unsigned long long bytes)
{
    if (offset < 0) return false;
    if (object->size == 0) return true;
    return (unsigned long long) offset <= object->size && bytes <= object->size - (unsigned long long) offset;
}

/* (vulkan-memory ?bytes): a new block of memory. Each byte is 0. */
void VulkanMemoryFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanCall call;
    UDFValue size;
    struct vulkanObject *object;

    if (!UDFNthArgument(context, 1, INTEGER_BIT, &size)) return;
    if (size.integerValue->contents < 0) {
        VulkanError(theEnv, context, returnValue, "argument 1 must be 0 or more");
        return;
    }
    VulkanStartCall(&call, theEnv);
    object = VulkanNewMemory(&call, NULL, (size_t) size.integerValue->contents);
    VulkanEndCall(&call);
    if (object == NULL) {
        VulkanError(theEnv, context, returnValue, "%s", call.error);
        return;
    }
    returnValue->externalAddressValue = VulkanAddress(theEnv, object);
}

/* (vulkan-memory-file ?path): a new block of memory with the bytes of a
   file, for example of a SPIR-V file. Returns FALSE when the file does not
   open. */
void VulkanMemoryFileFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanCall call;
    UDFValue path;
    struct vulkanObject *object = NULL;
    FILE *file;
    long size = -1;

    if (!UDFNthArgument(context, 1, LEXEME_BITS, &path)) return;
    returnValue->lexemeValue = FalseSymbol(theEnv);
    file = fopen(path.lexemeValue->contents, "rb");
    if (file == NULL) return;
    if (fseek(file, 0, SEEK_END) == 0) size = ftell(file);
    if (size >= 0 && fseek(file, 0, SEEK_SET) == 0) {
        VulkanStartCall(&call, theEnv);
        object = VulkanNewMemory(&call, NULL, (size_t) size);
        VulkanEndCall(&call);
        if (object != NULL && fread(object->bytes, 1, (size_t) size, file) != (size_t) size) {
            object->named = false;
            VulkanRelease(call.data, object);
            object = NULL;
        }
    }
    fclose(file);
    if (object != NULL) returnValue->externalAddressValue = VulkanAddress(theEnv, object);
}

/* (vulkan-memory-save ?memory ?path [?offset ?bytes]): writes the bytes of
   a block to a file. Returns the number of bytes, or FALSE on an error. */
void VulkanMemorySaveFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanObject *object = VulkanBytesArgument(theEnv, context, returnValue, 1);
    UDFValue path, offset, bytes;
    long long from = 0, count;
    FILE *file;
    bool ok;

    if (object == NULL) return;
    if (!UDFNthArgument(context, 2, LEXEME_BITS, &path)) return;
    count = (long long) object->size;
    if (UDFArgumentCount(context) > 2) {
        if (!UDFNthArgument(context, 3, INTEGER_BIT, &offset)) return;
        from = offset.integerValue->contents;
        count = (long long) object->size - from;
    }
    if (UDFArgumentCount(context) > 3) {
        if (!UDFNthArgument(context, 4, INTEGER_BIT, &bytes)) return;
        count = bytes.integerValue->contents;
    }
    if (count < 0 || !VulkanInRange(object, from, (unsigned long long) count)) {
        VulkanError(theEnv, context, returnValue, "the bytes are not in the block");
        return;
    }
    returnValue->lexemeValue = FalseSymbol(theEnv);
    file = fopen(path.lexemeValue->contents, "wb");
    if (file == NULL) return;
    ok = fwrite(object->bytes + from, 1, (size_t) count, file) == (size_t) count;
    if (fclose(file) != 0) ok = false;
    if (ok) returnValue->integerValue = CreateInteger(theEnv, count);
}

/* (vulkan-memory-size ?memory): the number of bytes of a block or of a
   structure. 0 is for memory of Vulkan whose size the library does not
   know. */
void VulkanMemorySizeFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanObject *object = VulkanBytesArgument(theEnv, context, returnValue, 1);

    if (object == NULL) return;
    returnValue->integerValue = CreateInteger(theEnv, (long long) object->size);
}

/* (vulkan-memory-write ?memory ?offset ?type ?value ...): writes numbers
   of 1 type from a position. A value can be a multifield. Returns the
   position after the last number. */
void VulkanMemoryWriteFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanObject *object = VulkanBytesArgument(theEnv, context, returnValue, 1);
    unsigned count = UDFArgumentCount(context);
    unsigned i;
    size_t k, size, total = 0;
    char kind;
    UDFValue offset, type, value;
    struct vulkanInput input;
    void *atom;
    unsigned char *at;
    float single;
    double number;
    long long integer;

    if (object == NULL) return;
    if (!UDFNthArgument(context, 2, INTEGER_BIT, &offset)) return;
    if (!UDFNthArgument(context, 3, SYMBOL_BIT, &type)) return;
    if (!VulkanMemoryType(type.lexemeValue->contents, &size, &kind)) {
        VulkanError(theEnv, context, returnValue, "%s is not a type: use int8, uint8, int16, uint16, int32, uint32, int64, uint64, float or double",
                    type.lexemeValue->contents);
        return;
    }
    for (i = 4; i <= count; i++) {
        UDFNthArgument(context, i, ANY_TYPE_BITS, &value);
        VulkanInputOf(&value, &input);
        total += VulkanInputCount(&input);
    }
    if (!VulkanInRange(object, offset.integerValue->contents, (unsigned long long) total * size)) {
        VulkanError(theEnv, context, returnValue, "%lu values of %lu bytes at %lld are not in the block of %lu bytes",
                    (unsigned long) total, (unsigned long) size, offset.integerValue->contents, (unsigned long) object->size);
        return;
    }
    at = object->bytes + offset.integerValue->contents;
    for (i = 4; i <= count; i++) {
        UDFNthArgument(context, i, ANY_TYPE_BITS, &value);
        VulkanInputOf(&value, &input);
        for (k = 0; k < VulkanInputCount(&input); k++) {
            atom = VulkanInputItem(&input, k);
            if (VulkanAtomType(atom) == FLOAT_TYPE) {
                number = ((CLIPSFloat *) atom)->contents;
                integer = (long long) number;
            } else if (VulkanAtomType(atom) == INTEGER_TYPE) {
                integer = ((CLIPSInteger *) atom)->contents;
                number = (double) integer;
            } else {
                VulkanError(theEnv, context, returnValue, "each value must be a number");
                return;
            }
            if (kind == 'f' && size == 4) { single = (float) number; memcpy(at, &single, 4); }
            else if (kind == 'f') memcpy(at, &number, 8);
            else VulkanPut(at, size, (uint64_t) integer);
            at += size;
        }
    }
    returnValue->integerValue = CreateInteger(theEnv, offset.integerValue->contents + (long long) (total * size));
}

/* (vulkan-memory-read ?memory ?offset ?type [?count]): reads numbers of 1
   type from a position. With no count: 1 number. With a count: a
   multifield. */
void VulkanMemoryReadFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanObject *object = VulkanBytesArgument(theEnv, context, returnValue, 1);
    UDFValue offset, type, count;
    size_t size, k, total = 1;
    char kind;
    const unsigned char *at;
    MultifieldBuilder *builder;
    float single;
    double number;
    bool plural = false;

    if (object == NULL) return;
    if (!UDFNthArgument(context, 2, INTEGER_BIT, &offset)) return;
    if (!UDFNthArgument(context, 3, SYMBOL_BIT, &type)) return;
    if (!VulkanMemoryType(type.lexemeValue->contents, &size, &kind)) {
        VulkanError(theEnv, context, returnValue, "%s is not a type: use int8, uint8, int16, uint16, int32, uint32, int64, uint64, float or double",
                    type.lexemeValue->contents);
        return;
    }
    if (UDFArgumentCount(context) > 3) {
        if (!UDFNthArgument(context, 4, INTEGER_BIT, &count)) return;
        if (count.integerValue->contents < 0) {
            VulkanError(theEnv, context, returnValue, "argument 4 must be 0 or more");
            return;
        }
        total = (size_t) count.integerValue->contents;
        plural = true;
    }
    if (!VulkanInRange(object, offset.integerValue->contents, (unsigned long long) total * size)) {
        VulkanError(theEnv, context, returnValue, "%lu values of %lu bytes at %lld are not in the block of %lu bytes",
                    (unsigned long) total, (unsigned long) size, offset.integerValue->contents, (unsigned long) object->size);
        return;
    }
    at = object->bytes + offset.integerValue->contents;
    builder = CreateMultifieldBuilder(theEnv, total + 1);
    for (k = 0; k < total; k++) {
        if (kind == 'f' && size == 4) { memcpy(&single, at, 4); MBAppendFloat(builder, single); }
        else if (kind == 'f') { memcpy(&number, at, 8); MBAppendFloat(builder, number); }
        else if (kind == 'i') MBAppendInteger(builder, VulkanExtend(VulkanTake(at, size), size));
        else MBAppendInteger(builder, (long long) VulkanTake(at, size));
        at += size;
    }
    VulkanBuilderValue(theEnv, builder, plural, returnValue);
    MBDispose(builder);
}

/* (vulkan-memory-copy ?to ?to-offset ?from ?from-offset ?bytes): copies
   bytes between 2 blocks or structures. Returns the position after the
   last byte in the first block. */
void VulkanMemoryCopyFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanObject *to = VulkanBytesArgument(theEnv, context, returnValue, 1);
    struct vulkanObject *from;
    UDFValue toOffset, fromOffset, bytes;

    if (to == NULL) return;
    from = VulkanBytesArgument(theEnv, context, returnValue, 3);
    if (from == NULL) return;
    if (!UDFNthArgument(context, 2, INTEGER_BIT, &toOffset)) return;
    if (!UDFNthArgument(context, 4, INTEGER_BIT, &fromOffset)) return;
    if (!UDFNthArgument(context, 5, INTEGER_BIT, &bytes)) return;
    if (bytes.integerValue->contents < 0
        || !VulkanInRange(to, toOffset.integerValue->contents, (unsigned long long) bytes.integerValue->contents)
        || !VulkanInRange(from, fromOffset.integerValue->contents, (unsigned long long) bytes.integerValue->contents)) {
        VulkanError(theEnv, context, returnValue, "the bytes are not in the blocks");
        return;
    }
    memmove(to->bytes + toOffset.integerValue->contents, from->bytes + fromOffset.integerValue->contents,
            (size_t) bytes.integerValue->contents);
    returnValue->integerValue = CreateInteger(theEnv, toOffset.integerValue->contents + bytes.integerValue->contents);
}

/* ------------------------------------------------------------------------
   The Vulkan loader
   ------------------------------------------------------------------------ */

/* Opens the Vulkan loader. path is NULL for the usual names. */
static bool VulkanOpenLibrary(struct vulkanData *data, const char *path)
{
    static const char *const names[] = { "libvulkan.so.1", "libvulkan.so", "libvulkan.1.dylib", "libvulkan.dylib", "libMoltenVK.dylib" };
    size_t i;
    void *symbol;

    if (data->library != NULL) return true;
    if (path != NULL) data->library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    for (i = 0; data->library == NULL && path == NULL && i < sizeof names / sizeof names[0]; i++) {
        data->library = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    }
    if (data->library == NULL) return false;
    symbol = dlsym(data->library, "vkGetInstanceProcAddr");
    if (symbol == NULL) {
        dlclose(data->library);
        data->library = NULL;
        return false;
    }
    memcpy(&data->getInstanceProcAddr, &symbol, sizeof symbol);
    return true;
}

/* (vulkan-open [?path]): opens the Vulkan loader of the system, or the
   library at a path. The first command opens the loader when the program
   did not. Returns TRUE, or FALSE when the system has no loader. */
void VulkanOpenFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanData *data = VulkanData(theEnv);
    UDFValue path;
    const char *name = NULL;

    if (UDFArgumentCount(context) > 0) {
        if (!UDFNthArgument(context, 1, LEXEME_BITS, &path)) return;
        name = path.lexemeValue->contents;
    }
    returnValue->lexemeValue = VulkanOpenLibrary(data, name) ? TrueSymbol(theEnv) : FalseSymbol(theEnv);
}

/* The address of a command for an instance. instance is NULL for a command
   that needs no instance. */
static void (*VulkanFunctionOf(struct vulkanData *data, struct vulkanInstance *instance, int index))(void)
{
    void (***table)(void) = (instance != NULL) ? &instance->functions : &data->functions;

    if (*table == NULL) {
        *table = calloc((size_t) VulkanCommandCount, sizeof(void (*)(void)));
        if (*table == NULL) return NULL;
    }
    if ((*table)[index] == NULL) {
        (*table)[index] = data->getInstanceProcAddr((instance != NULL) ? instance->instance : NULL, VulkanCommands[index].name);
    }
    return (*table)[index];
}

/* ------------------------------------------------------------------------
   The commands
   ------------------------------------------------------------------------ */

static bool VulkanIsOutput(const struct vulkanField *field)
{
    if (field->pointer == 0 || (field->flags & VULKAN_CONST)) return false;
    if (field->kind == VULKAN_OPAQUE) return false;
    if (field->kind == VULKAN_VOID && field->pointer == 1) return false;
    return true;
}

static int VulkanFindParameter(const struct vulkanCommand *command, const char *name, size_t length)
{
    int i;

    for (i = 0; i < command->count; i++) {
        if (strlen(command->params[i].name) == length && strncmp(command->params[i].name, name, length) == 0) return i;
    }
    return -1;
}

/* Gives each parameter of a command its role. Refer to vulkan.h. */
static void VulkanMakePlan(const struct vulkanCommand *command, struct vulkanPlan *plan)
{
    const struct vulkanField *field;
    const char *len, *end, *arrow;
    int i, j;
    bool input, output;

    memset(plan, 0, sizeof *plan);
    if (command->count > VULKAN_MAX_PARAMETERS) return;
    plan->usable = true;
    for (i = 0; i < command->count; i++) {
        plan->lenParam[i] = -1;
        plan->lenOwner[i] = -1;
        len = command->params[i].len;
        if (len == NULL) continue;
        end = strchr(len, ',');
        if (end == NULL) end = len + strlen(len);
        arrow = strstr(len, "->");
        if (arrow != NULL && arrow < end) {
            j = VulkanFindParameter(command, len, (size_t) (arrow - len));
            if (j >= 0 && command->params[j].kind == VULKAN_STRUCT && command->params[j].pointer == 1
                && strcspn(arrow + 2, ",-> ") == (size_t) (end - arrow - 2)) {
                plan->lenOwner[i] = (signed char) j;
                plan->lenMember[i] = arrow + 2;
            }
        } else {
            j = VulkanFindParameter(command, len, (size_t) (end - len));
            if (j >= 0 && j != i) plan->lenParam[i] = (signed char) j;
        }
    }
    for (i = 0; i < command->count; i++) {
        field = &command->params[i];
        if (field->kind == VULKAN_STRUCT && strcmp(VulkanStructs[field->ref].name, "VkAllocationCallbacks") == 0) {
            plan->role[i] = VULKAN_ROLE_NULL;
        } else if (VulkanIsOutput(field)) {
            plan->role[i] = VULKAN_ROLE_OUT;
            if (plan->lenParam[i] >= 0 || plan->lenOwner[i] >= 0) plan->role[i] = VULKAN_ROLE_OUT_ARRAY;
        } else {
            plan->role[i] = VULKAN_ROLE_INPUT;
        }
    }
    /* A parameter that is the length of an array. */
    for (j = 0; j < command->count; j++) {
        field = &command->params[j];
        if (field->kind != VULKAN_UINT && field->kind != VULKAN_INT) continue;
        input = false;
        output = false;
        for (i = 0; i < command->count; i++) {
            if (plan->lenParam[i] != j) continue;
            if (plan->role[i] == VULKAN_ROLE_INPUT) input = true;
            if (plan->role[i] == VULKAN_ROLE_OUT_ARRAY) output = true;
        }
        if (field->pointer == 0 && input) plan->role[j] = VULKAN_ROLE_COUNT;
        else if (field->pointer == 1 && plan->role[j] == VULKAN_ROLE_OUT && output) plan->role[j] = VULKAN_ROLE_COUNT_OUT;
    }
    for (i = 0; i < command->count; i++) {
        if (plan->role[i] == VULKAN_ROLE_INPUT) plan->inputs++;
        if (plan->role[i] == VULKAN_ROLE_OUT && command->params[i].kind == VULKAN_STRUCT && command->params[i].pointer == 1) plan->structOutputs++;
        /* An output array needs a length that the library can find. */
        if (plan->role[i] == VULKAN_ROLE_OUT_ARRAY && plan->lenParam[i] >= 0) {
            j = plan->lenParam[i];
            if (plan->role[j] != VULKAN_ROLE_COUNT_OUT && command->params[j].pointer != 0) plan->usable = false;
        }
    }
    plan->destroys = strncmp(command->name, "vkDestroy", 9) == 0 || strncmp(command->name, "vkFree", 6) == 0;
}

/* The C function of each command UDF. The command is the context of the
   UDF.

   The arguments are the input parameters of the command, in the sequence
   of the command. The library gives these parameters, and the program
   does not: the allocator, the length of each input array, and each
   output. After the inputs, the program can give 1 structure for each
   output that is 1 structure. The command then fills that structure.

   The value of the call is the output of the command. More than 1 output
   and an output array give a multifield. A command with no output gives
   the name of its VkResult, or TRUE. An error of a command gives FALSE,
   and vulkan-result gives the name of the error. */
static void VulkanCommandFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    const struct vulkanCommand *command = (const struct vulkanCommand *) context->context;
    struct vulkanData *data = VulkanData(theEnv);
    int index = (int) (command - VulkanCommands);
    const struct vulkanPlan *plan = (data->plans != NULL) ? &data->plans[index] : NULL;
    const struct vulkanField *field, *member;
    struct vulkanCall call;
    struct vulkanInput input;
    struct vulkanObject *object, *structs[VULKAN_MAX_PARAMETERS];
    struct vulkanInstance *instance = NULL;
    union vulkanValue a[VULKAN_MAX_PARAMETERS], result;
    UDFValue arguments[VULKAN_MAX_ARGUMENTS];
    size_t counts[VULKAN_MAX_PARAMETERS], lengths[VULKAN_MAX_PARAMETERS], bytes, n, k;
    bool counted[VULKAN_MAX_PARAMETERS], plural = false, twice = false;
    unsigned given = UDFArgumentCount(context);
    unsigned next = 0, extra;
    unsigned char *storage[VULKAN_MAX_PARAMETERS];
    void (*function)(void) = NULL;
    void *pointer;
    uint64_t bits, owner = 0, mapped = 0;
    double number;
    int i, j, pass, outputs = 0;
    MultifieldBuilder *builder;
    const char *name;

    if (given > VULKAN_MAX_ARGUMENTS) {
        VulkanError(theEnv, context, returnValue, "the call has more than %d arguments", VULKAN_MAX_ARGUMENTS);
        return;
    }
    if (data->plans == NULL) {
        VulkanError(theEnv, context, returnValue, "the library is not usable after its shutdown");
        return;
    }
    for (i = 0; i < (int) given; i++) UDFNthArgument(context, (unsigned) i + 1, ANY_TYPE_BITS, &arguments[i]);
    if (!VulkanOpenLibrary(data, NULL)) {
        VulkanError(theEnv, context, returnValue, "the system has no Vulkan loader: libvulkan.so.1 does not open");
        return;
    }
    VulkanStartCall(&call, theEnv);
    memset(a, 0, sizeof a);
    memset(counts, 0, sizeof counts);
    memset(counted, 0, sizeof counted);
    memset(lengths, 0, sizeof lengths);
    memset(storage, 0, sizeof storage);
    memset(structs, 0, sizeof structs);
    result.i = 0;

    /* The inputs. */
    for (i = 0; i < command->count && call.error[0] == '\0'; i++) {
        field = &command->params[i];
        if (plan->role[i] != VULKAN_ROLE_INPUT) continue;
        VulkanInputOf(&arguments[next++], &input);
        if (field->pointer == 0 && (field->flags & VULKAN_ARRAY) == 0) {
            if (!VulkanToScalar(&call, field, &input, &bits, &number)) break;
            if (field->kind == VULKAN_FLOAT) a[i].d = number;
            else if (field->kind == VULKAN_HANDLE) {
                if (VulkanHandleTypes[field->ref].dispatchable) a[i].p = (void *) (uintptr_t) bits;
                else a[i].u = bits;
                object = VulkanObjectOf(data, input.atom);
                if (object != NULL && instance == NULL) instance = object->instance;
                if (object != NULL && owner == 0 && VulkanHandleTypes[field->ref].dispatchable) owner = object->handle;
            } else if (field->kind == VULKAN_FUNCTION || field->kind == VULKAN_POINTER) a[i].p = (void *) (uintptr_t) bits;
            else a[i].u = bits;
            if (strcmp(field->name, "size") == 0) mapped = bits;
            continue;
        }
        if (!VulkanToArray(&call, field, &input, NULL, &pointer, &n, &bytes)) break;
        a[i].p = pointer;
        structs[i] = (field->kind == VULKAN_STRUCT && field->pointer == 1) ? VulkanObjectOf(data, input.atom) : NULL;
        if (bytes != 0 && field->elementSize == 0) n = bytes;
        /* The length of the array goes in the parameter that the registry names. */
        j = plan->lenParam[i];
        if (j >= 0 && plan->role[j] == VULKAN_ROLE_COUNT && pointer != NULL) {
            if (counted[j] && counts[j] != n) {
                VulkanFail(&call, "'%s' has %lu values, and an other array of the same length has %lu",
                           field->name, (unsigned long) n, (unsigned long) counts[j]);
                break;
            }
            counts[j] = n;
            counted[j] = true;
        }
        /* A block of memory that the command fills: the output that is its
           length starts with the size of the block. */
        if (j >= 0 && plan->role[j] == VULKAN_ROLE_OUT && pointer != NULL) {
            counts[j] = n;
            counted[j] = true;
        }
    }
    for (i = 0; i < command->count; i++) {
        if (plan->role[i] == VULKAN_ROLE_COUNT) a[i].u = counts[i];
    }

    /* The outputs: memory for each one. */
    extra = next;
    for (i = 0; i < command->count && call.error[0] == '\0'; i++) {
        field = &command->params[i];
        if (plan->role[i] == VULKAN_ROLE_COUNT_OUT) {
            storage[i] = VulkanTemporary(&call, 8);
            a[i].p = storage[i];
            twice = true;
        } else if (plan->role[i] == VULKAN_ROLE_OUT) {
            if (field->kind == VULKAN_STRUCT && field->pointer == 1) {
                if (extra < given) {
                    structs[i] = VulkanStructOf(&call, field, arguments[extra++].value);
                } else {
                    structs[i] = VulkanNewStruct(&call, &VulkanStructs[field->ref], NULL);
                    if (structs[i] != NULL) VulkanAddress(theEnv, structs[i]);
                }
                if (structs[i] != NULL) a[i].p = structs[i]->bytes;
            } else {
                storage[i] = VulkanTemporary(&call, (field->elementSize > 8) ? field->elementSize : 8);
                if (storage[i] != NULL && counted[i]) VulkanPut(storage[i], field->elementSize, counts[i]);
                a[i].p = storage[i];
            }
        } else if (plan->role[i] == VULKAN_ROLE_OUT_ARRAY) {
            j = plan->lenParam[i];
            if (j >= 0 && plan->role[j] == VULKAN_ROLE_COUNT_OUT) continue;
            if (j >= 0) {
                lengths[i] = (size_t) a[j].u;
            } else {
                j = plan->lenOwner[i];
                member = (structs[j] != NULL) ? VulkanFindMember(structs[j]->info, plan->lenMember[i]) : NULL;
                if (member == NULL || member->pointer != 0 || member->size > 8) {
                    VulkanFail(&call, "the library cannot find the length of '%s'", field->name);
                    break;
                }
                lengths[i] = (size_t) VulkanTake(structs[j]->bytes + member->offset, member->size);
            }
            storage[i] = VulkanTemporary(&call, (lengths[i] + 1) * ((field->elementSize == 0) ? 1 : field->elementSize));
            if (storage[i] != NULL && field->kind == VULKAN_STRUCT) {
                for (k = 0; k < lengths[i]; k++) VulkanStartStruct(&VulkanStructs[field->ref], storage[i] + k * field->elementSize);
            }
            a[i].p = storage[i];
        }
    }
    if (call.error[0] == '\0' && extra < given) VulkanFail(&call, "the call has %u arguments, and the command uses %u", given, extra);

    /* The call. A command that gives the length of an output array gets 2
       calls: the first gives the length, and the second gives the data. */
    if (call.error[0] == '\0') {
        if (command->count == 0 || command->params[0].kind != VULKAN_HANDLE) instance = NULL;
        else if (instance == NULL) instance = data->lastInstance;
        function = VulkanFunctionOf(data, instance, index);
        if (function == NULL) VulkanFail(&call, "the Vulkan loader has no command %s for this instance", command->name);
    }
    for (pass = 0; pass < 2 && call.error[0] == '\0'; pass++) {
        command->call(function, a, &result);
        if (command->result == 'r' && result.i < 0) break;
        if (!twice) break;
        for (i = 0; i < command->count && call.error[0] == '\0'; i++) {
            field = &command->params[i];
            j = plan->lenParam[i];
            if (plan->role[i] != VULKAN_ROLE_OUT_ARRAY || j < 0 || plan->role[j] != VULKAN_ROLE_COUNT_OUT) continue;
            if (pass == 0) continue;
            /* The second call gives the number of elements that it wrote. */
            n = (size_t) VulkanTake(storage[j], command->params[j].elementSize);
            if (n < lengths[i]) lengths[i] = n;
        }
        for (i = 0; pass == 0 && i < command->count && call.error[0] == '\0'; i++) {
            field = &command->params[i];
            j = plan->lenParam[i];
            if (plan->role[i] != VULKAN_ROLE_OUT_ARRAY || j < 0 || plan->role[j] != VULKAN_ROLE_COUNT_OUT) continue;
            lengths[i] = (size_t) VulkanTake(storage[j], command->params[j].elementSize);
            storage[i] = VulkanTemporary(&call, (lengths[i] + 1) * ((field->elementSize == 0) ? 1 : field->elementSize));
            if (storage[i] != NULL && field->kind == VULKAN_STRUCT) {
                for (k = 0; k < lengths[i]; k++) VulkanStartStruct(&VulkanStructs[field->ref], storage[i] + k * field->elementSize);
            }
            a[i].p = storage[i];
        }
    }
    if (call.error[0] != '\0') {
        VulkanError(theEnv, context, returnValue, "%s", call.error);
        VulkanEndCall(&call);
        return;
    }
    if (command->result == 'r') data->result = result.i;
    if (command->result == 'r' && result.i < 0) {
        returnValue->lexemeValue = FalseSymbol(theEnv);
        VulkanEndCall(&call);
        return;
    }

    /* A new instance has its own table of commands. */
    if (strcmp(command->name, "vkCreateInstance") == 0) {
        instance = calloc(1, sizeof(struct vulkanInstance));
        if (instance != NULL) {
            memcpy(&instance->instance, storage[command->count - 1], sizeof(void *));
            instance->next = data->instances;
            data->instances = instance;
            data->lastInstance = instance;
        }
    }

    /* A destroyed handle is not usable after the call. */
    if (plan->destroys) {
        next = 0;
        object = NULL;
        for (i = 0; i < command->count; i++) {
            field = &command->params[i];
            if (plan->role[i] != VULKAN_ROLE_INPUT) continue;
            VulkanInputOf(&arguments[next++], &input);
            if (field->kind != VULKAN_HANDLE) continue;
            if (field->pointer == 0 && (field->flags & VULKAN_ARRAY) == 0) {
                object = VulkanObjectOf(data, input.atom);
                continue;
            }
            for (k = 0; k < VulkanInputCount(&input); k++) {
                struct vulkanObject *each = VulkanObjectOf(data, VulkanInputItem(&input, k));
                if (each != NULL && each->kind == VULKAN_OBJECT_HANDLE) {
                    each->destroyed = true;
                    VulkanForgetHandle(data, each);
                }
            }
            object = NULL;
            break;
        }
        if (object != NULL && object->kind == VULKAN_OBJECT_HANDLE) {
            if (strcmp(command->name, "vkDestroyInstance") == 0 && object->instance != NULL) {
                object->instance->instance = NULL;
                if (data->lastInstance == object->instance) data->lastInstance = NULL;
            }
            object->destroyed = true;
            VulkanForgetHandle(data, object);
        }
    }

    /* The value of the call. */
    builder = CreateMultifieldBuilder(theEnv, 8);
    for (i = 0; i < command->count && call.error[0] == '\0'; i++) {
        field = &command->params[i];
        if (plan->role[i] == VULKAN_ROLE_OUT) {
            outputs++;
            if (field->kind == VULKAN_STRUCT && field->pointer == 1) {
                MBAppendCLIPSExternalAddress(builder, VulkanAddress(theEnv, structs[i]));
            } else if (field->pointer > 1 || field->kind == VULKAN_VOID) {
                /* An address: memory of Vulkan that the program reads and writes. */
                memcpy(&pointer, storage[i], sizeof(void *));
                if (pointer == NULL) MBAppendSymbol(builder, "nil");
                else {
                    object = VulkanNewMemory(&call, pointer, (mapped == UINT64_MAX) ? 0 : (size_t) mapped);
                    if (object != NULL) MBAppendCLIPSExternalAddress(builder, VulkanAddress(theEnv, object));
                }
            } else {
                if (field->kind == VULKAN_FLAGS && field->ref >= 0) plural = true;
                VulkanAppendScalar(&call, builder, field, storage[i], field->elementSize, false, owner, instance);
            }
        } else if (plan->role[i] == VULKAN_ROLE_OUT_ARRAY) {
            outputs++;
            plural = true;
            if (field->kind == VULKAN_VOID || field->elementSize == 0) {
                object = VulkanNewMemory(&call, NULL, lengths[i]);
                if (object != NULL) {
                    memcpy(object->bytes, storage[i], lengths[i]);
                    MBAppendCLIPSExternalAddress(builder, VulkanAddress(theEnv, object));
                    plural = false;
                }
            } else if (field->kind == VULKAN_CHAR) {
                MBAppendString(builder, (const char *) storage[i]);
                plural = false;
            } else {
                VulkanAppendElements(&call, builder, field, storage[i], lengths[i], NULL, owner, instance, true);
            }
        }
    }
    if (call.error[0] != '\0') {
        VulkanError(theEnv, context, returnValue, "%s", call.error);
    } else if (outputs > 0) {
        VulkanBuilderValue(theEnv, builder, plural, returnValue);
    } else if (command->result == 'r') {
        name = VulkanEntryName(VulkanFindEnum("VkResult"), result.i);
        if (name != NULL) returnValue->lexemeValue = CreateSymbol(theEnv, name);
        else returnValue->integerValue = CreateInteger(theEnv, result.i);
    } else if (command->result == 'b') {
        returnValue->lexemeValue = (result.i != 0) ? TrueSymbol(theEnv) : FalseSymbol(theEnv);
    } else if (command->result == 'u') {
        returnValue->integerValue = CreateInteger(theEnv, (long long) result.u);
    } else {
        returnValue->lexemeValue = TrueSymbol(theEnv);
    }
    MBDispose(builder);
    VulkanEndCall(&call);
}

/* The command that the first argument of a UDF names: the name of its UDF,
   or its name in the API. */
static const struct vulkanCommand *VulkanCommandArgument(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    UDFValue name;
    const struct vulkanCommand *command;

    if (!UDFNthArgument(context, 1, LEXEME_BITS, &name)) return NULL;
    command = VulkanFindCommand(name.lexemeValue->contents);
    if (command == NULL || !VulkanData(theEnv)->plans[command - VulkanCommands].usable) {
        VulkanError(theEnv, context, returnValue, "%s is not a command of the library", name.lexemeValue->contents);
        return NULL;
    }
    return command;
}

/* Gives the names of the parameters of a command that have 1 of 2 roles. */
static void VulkanParameterNames(Environment *theEnv, UDFContext *context, UDFValue *returnValue, int first, int second)
{
    const struct vulkanCommand *command = VulkanCommandArgument(theEnv, context, returnValue);
    const struct vulkanPlan *plan;
    MultifieldBuilder *builder;
    int i;

    if (command == NULL) return;
    plan = &VulkanData(theEnv)->plans[command - VulkanCommands];
    builder = CreateMultifieldBuilder(theEnv, 8);
    for (i = 0; i < command->count; i++) {
        if (plan->role[i] == first || plan->role[i] == second) MBAppendSymbol(builder, command->params[i].name);
    }
    returnValue->multifieldValue = MBCreate(builder);
    returnValue->begin = 0;
    returnValue->range = returnValue->multifieldValue->length;
    MBDispose(builder);
}

/* (vulkan-arguments ?command): the names of the parameters that the
   program gives as arguments, in their sequence. */
void VulkanArgumentsFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    VulkanParameterNames(theEnv, context, returnValue, VULKAN_ROLE_INPUT, VULKAN_ROLE_INPUT);
}

/* (vulkan-outputs ?command): the names of the parameters that are the
   value of the call. */
void VulkanOutputsFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    VulkanParameterNames(theEnv, context, returnValue, VULKAN_ROLE_OUT, VULKAN_ROLE_OUT_ARRAY);
}

/* (vulkan-commands): the name of the UDF of each command. */
void VulkanCommandsFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    struct vulkanData *data = VulkanData(theEnv);
    MultifieldBuilder *builder = CreateMultifieldBuilder(theEnv, (size_t) VulkanCommandCount + 1);
    int i;

    (void) context;
    for (i = 0; i < VulkanCommandCount; i++) {
        if (data->plans[i].usable) MBAppendSymbol(builder, VulkanCommands[i].udf);
    }
    returnValue->multifieldValue = MBCreate(builder);
    returnValue->begin = 0;
    returnValue->range = returnValue->multifieldValue->length;
    MBDispose(builder);
}

/* (vulkan-structures): the name of each structure type. */
void VulkanStructuresFunction(Environment *theEnv, UDFContext *context, UDFValue *returnValue)
{
    MultifieldBuilder *builder = CreateMultifieldBuilder(theEnv, (size_t) VulkanStructCount + 1);
    int i;

    (void) context;
    for (i = 0; i < VulkanStructCount; i++) MBAppendSymbol(builder, VulkanStructs[i].name);
    returnValue->multifieldValue = MBCreate(builder);
    returnValue->begin = 0;
    returnValue->range = returnValue->multifieldValue->length;
    MBDispose(builder);
}

/* ------------------------------------------------------------------------
   The register function and the shutdown function
   ------------------------------------------------------------------------ */

void VulkanUserFunctions(Environment *theEnv)
{
    struct vulkanData *data;
    int i;

    AllocateEnvironmentData(theEnv, Vulkan_DATA, sizeof(struct vulkanData), VulkanCleanup);
    data = VulkanData(theEnv);
    /* The values of the library use the address type of the handle
       pattern, which the libraries of a program share. Each object of the
       library has 1 kind. */
    data->objectKind.name = "vulkan-object";
    data->objectKind.print = VulkanPrintObject;
    data->objectKind.discard = VulkanDiscardObject;
    data->addressType = ClipsHandleType(theEnv);
    AddUDF(theEnv, "vulkan-version", "s", 0, 0, NULL, VulkanVersionFunction, "VulkanVersionFunction", NULL);
    AddUDF(theEnv, "vulkan-open", "b", 0, 1, ";sy", VulkanOpenFunction, "VulkanOpenFunction", NULL);
    AddUDF(theEnv, "vulkan-new", "be", 1, UNBOUNDED, "*;y", VulkanNewFunction, "VulkanNewFunction", NULL);
    AddUDF(theEnv, "vulkan-set", "be", 3, UNBOUNDED, "*;e", VulkanSetFunction, "VulkanSetFunction", NULL);
    AddUDF(theEnv, "vulkan-get", "*", 2, 2, ";e;y", VulkanGetFunction, "VulkanGetFunction", NULL);
    AddUDF(theEnv, "vulkan-type", "y", 1, 1, NULL, VulkanTypeFunction, "VulkanTypeFunction", NULL);
    AddUDF(theEnv, "vulkan-members", "bm", 1, 1, ";ey", VulkanMembersFunction, "VulkanMembersFunction", NULL);
    AddUDF(theEnv, "vulkan-size", "bl", 1, 1, ";ey", VulkanSizeFunction, "VulkanSizeFunction", NULL);
    AddUDF(theEnv, "vulkan-offset", "bl", 2, 2, ";ey;y", VulkanOffsetFunction, "VulkanOffsetFunction", NULL);
    AddUDF(theEnv, "vulkan-enum", "bl", 1, UNBOUNDED, "lym", VulkanEnumFunction, "VulkanEnumFunction", NULL);
    AddUDF(theEnv, "vulkan-enum-name", "bym", 2, 2, ";y;l", VulkanEnumNameFunction, "VulkanEnumNameFunction", NULL);
    AddUDF(theEnv, "vulkan-enum-entries", "bm", 1, 1, ";y", VulkanEnumEntriesFunction, "VulkanEnumEntriesFunction", NULL);
    AddUDF(theEnv, "vulkan-result", "yl", 0, 0, NULL, VulkanResultFunction, "VulkanResultFunction", NULL);
    AddUDF(theEnv, "vulkan-api-version", "l", 2, 3, "l", VulkanApiVersionFunction, "VulkanApiVersionFunction", NULL);
    AddUDF(theEnv, "vulkan-api-version-parts", "m", 1, 1, ";l", VulkanApiVersionPartsFunction, "VulkanApiVersionPartsFunction", NULL);
    AddUDF(theEnv, "vulkan-handle", "bey", 2, 2, ";y;l", VulkanHandleFunction, "VulkanHandleFunction", NULL);
    AddUDF(theEnv, "vulkan-handle-value", "bl", 1, 1, ";e", VulkanHandleValueFunction, "VulkanHandleValueFunction", NULL);
    AddUDF(theEnv, "vulkan-memory", "be", 1, 1, ";l", VulkanMemoryFunction, "VulkanMemoryFunction", NULL);
    AddUDF(theEnv, "vulkan-memory-file", "be", 1, 1, ";sy", VulkanMemoryFileFunction, "VulkanMemoryFileFunction", NULL);
    AddUDF(theEnv, "vulkan-memory-save", "bl", 2, 4, ";e;sy;l;l", VulkanMemorySaveFunction, "VulkanMemorySaveFunction", NULL);
    AddUDF(theEnv, "vulkan-memory-size", "bl", 1, 1, ";e", VulkanMemorySizeFunction, "VulkanMemorySizeFunction", NULL);
    AddUDF(theEnv, "vulkan-memory-write", "bl", 4, UNBOUNDED, "dlm;e;l;y", VulkanMemoryWriteFunction, "VulkanMemoryWriteFunction", NULL);
    AddUDF(theEnv, "vulkan-memory-read", "bdlm", 3, 4, ";e;l;y;l", VulkanMemoryReadFunction, "VulkanMemoryReadFunction", NULL);
    AddUDF(theEnv, "vulkan-memory-copy", "bl", 5, 5, ";e;l;e;l;l", VulkanMemoryCopyFunction, "VulkanMemoryCopyFunction", NULL);
    AddUDF(theEnv, "vulkan-arguments", "bm", 1, 1, ";sy", VulkanArgumentsFunction, "VulkanArgumentsFunction", NULL);
    AddUDF(theEnv, "vulkan-outputs", "bm", 1, 1, ";sy", VulkanOutputsFunction, "VulkanOutputsFunction", NULL);
    AddUDF(theEnv, "vulkan-commands", "m", 0, 0, NULL, VulkanCommandsFunction, "VulkanCommandsFunction", NULL);
    AddUDF(theEnv, "vulkan-structures", "m", 0, 0, NULL, VulkanStructuresFunction, "VulkanStructuresFunction", NULL);

    /* 1 UDF for each command of the tables. */
    data->plans = calloc((size_t) VulkanCommandCount + 1, sizeof(struct vulkanPlan));
    if (data->plans == NULL) return;
    for (i = 0; i < VulkanCommandCount; i++) {
        VulkanMakePlan(&VulkanCommands[i], &data->plans[i]);
        if (!data->plans[i].usable) continue;
        AddUDF(theEnv, VulkanCommands[i].udf, "*", (unsigned short) data->plans[i].inputs,
               (unsigned short) (data->plans[i].inputs + data->plans[i].structOutputs), NULL,
               VulkanCommandFunction, "VulkanCommandFunction", (void *) &VulkanCommands[i]);
    }
}

/* Releases the memory of each object, each table of commands and the
   Vulkan loader. The function does not destroy an object of Vulkan: the
   program does that with the destroy commands. The environment can
   continue after the call. Thus an object that a CLIPS value holds stays
   as a closed object: its address stays good, each function refuses it,
   and it goes away when no value holds the address. */
void VulkanShutdown(Environment *theEnv)
{
    struct vulkanData *data = VulkanData(theEnv);
    struct vulkanObject *object;
    struct vulkanObject *next;
    struct vulkanInstance *instance;

    if (data == NULL) return;
    /* Each object goes away with its last reference. Take the references
       of the CLIPS values first, then the objects that a ring of
       references keeps. */
    for (object = data->objects; object != NULL; object = object->next) object->references++;
    for (object = data->objects; object != NULL; object = object->next) VulkanDropKeeps(data, object, NULL);
    for (object = data->objects; object != NULL; object = next) {
        next = object->next;
        object->references = 1;
        if (!object->named) {
            VulkanRelease(data, object);
            continue;
        }
        object->closed = true;
        VulkanForgetHandle(data, object);
        if (object->owned && object->bytes != NULL) free(object->bytes);
        object->bytes = NULL;
        object->size = 0;
    }
    while (data->instances != NULL) {
        instance = data->instances;
        data->instances = instance->next;
        free(instance->functions);
        free(instance);
    }
    data->lastInstance = NULL;
    free(data->functions);
    data->functions = NULL;
    free(data->plans);
    data->plans = NULL;
    if (data->library != NULL) dlclose(data->library);
    data->library = NULL;
    data->getInstanceProcAddr = NULL;
}

/* The clean-up function of the environment data. The core calls it when
   the environment goes away. No CLIPS value is left then, and thus each
   closed object goes away too. */
static void VulkanCleanup(Environment *theEnv)
{
    struct vulkanData *data = VulkanData(theEnv);
    struct vulkanObject *object;

    if (data == NULL) return;
    VulkanShutdown(theEnv);
    while (data->objects != NULL) {
        object = data->objects;
        object->references = 1;
        VulkanRelease(data, object);
    }
}

/* The program that this repository builds alone also holds the window
   library of the examples: CLIPSX11, or CLIPSWayland with WINDOW=wayland.
   The makefile compiles that library with
   -DUserFunctions=<its name>UserFunctions. */
#ifdef VULKAN_WITH_CLIPSX11
extern void CLIPSX11UserFunctions(Environment *);
#endif
#ifdef VULKAN_WITH_CLIPSWAYLAND
extern void CLIPSWaylandUserFunctions(Environment *);
#endif

void UserFunctions(Environment *theEnv)
{
#ifdef VULKAN_WITH_CLIPSX11
    CLIPSX11UserFunctions(theEnv);
#endif
#ifdef VULKAN_WITH_CLIPSWAYLAND
    CLIPSWaylandUserFunctions(theEnv);
#endif
    VulkanUserFunctions(theEnv);
}
