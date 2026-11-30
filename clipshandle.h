/* clipshandle.h -- the handle pattern, version 1. The file is the same in
   each library that carries it: do not change it in a library.

   A handle is an object of C that a library gives to CLIPS as an external
   address. CLIPS calls a function of the library when no value holds the
   address, and the library releases the object then.

   An environment of CLIPS has room for 10 types of external address
   (MAXIMUM_EXTERNAL_ADDRESS_TYPES), and the core takes 1. The libraries of
   one program share that room. With this pattern, each library that
   carries the file uses the same type, with the name handle-1. The first
   library that asks for the type registers it, and each other library finds
   it by its name. A library that does not carry the file keeps its own
   types, and the 2 sorts of library operate in 1 program.

   The contract is the layout of the 2 structures below and the name of
   the type. A change to one of them gets a new name, handle-2, so 2
   versions do not read the objects of each other.

   How a library uses the file:

     1. Each structure that the library gives to CLIPS has a
        struct clipsHandle as its first field.
     2. The environment data of the library holds 1 struct clipsHandleKind
        for each sort of object, and the number that ClipsHandleType
        gives. The register function fills them.
     3. The library sets the kind field of an object and makes its address
        with ClipsHandleCreate.
     4. The library reads an argument with ClipsHandleObject, which gives
        NULL for an address that holds an object of an other kind or of an
        other library.

   Each function here is static, so the file adds no global symbol, and 2
   libraries that carry it link in 1 program. Include it after clips.h. */

#ifndef CLIPSHANDLE_H
#define CLIPSHANDLE_H

#include <string.h>

#define ClipsHandle_TYPE_NAME "handle-1"

/* A sort of object: its name, and the 2 functions of its library. The
   record stays as long as the environment, in the environment data of the
   library. */
struct clipsHandleKind {
    const char *name;                                           /* for example avif-image */
    void (*print)(Environment *, const char *, void *);         /* prints the object to a logical name */
    void (*discard)(Environment *, void *);                     /* releases the object; no value holds its address */
};

/* The first field of each object that an address of the type holds. */
struct clipsHandle {
    const struct clipsHandleKind *kind;
};

/* The print function of the type: the kind of the object prints it. CLIPS
   gives a print function the address value, and not what it holds. */
static void ClipsHandlePrint(Environment *theEnv, const char *logicalName, void *theValue)
{
    struct clipsHandle *handle = (struct clipsHandle *) ((CLIPSExternalAddress *) theValue)->contents;

    if (handle != NULL && handle->kind != NULL && handle->kind->print != NULL)
    { handle->kind->print(theEnv, logicalName, handle); }
    else
    { WriteString(theEnv, logicalName, "<handle>"); }
}

/* The discard function of the type: the kind of the object releases it.
   CLIPS gives a discard function what the address holds. */
static bool ClipsHandleDiscard(Environment *theEnv, void *theValue)
{
    struct clipsHandle *handle = (struct clipsHandle *) theValue;

    if (handle != NULL && handle->kind != NULL && handle->kind->discard != NULL)
    { handle->kind->discard(theEnv, handle); }
    return true;
}

/* The number of the type of the pattern in an environment. The function
   registers the type when no library of the program did so before. */
static inline int ClipsHandleType(Environment *theEnv)
{
    struct externalAddressType type;
    int i;

    for (i = 0; i < EvaluationData(theEnv)->numberOfAddressTypes; i++)
    {
        if (strcmp(EvaluationData(theEnv)->ExternalAddressTypes[i]->name, ClipsHandle_TYPE_NAME) == 0) return i;
    }
    type.name = ClipsHandle_TYPE_NAME;
    type.shortPrintFunction = ClipsHandlePrint;
    type.longPrintFunction = ClipsHandlePrint;
    type.discardFunction = ClipsHandleDiscard;
    type.newFunction = NULL;
    type.callFunction = NULL;
    return InstallExternalAddressType(theEnv, &type);
}

/* The external address of an object. The kind field of the object is set. */
static inline CLIPSExternalAddress *ClipsHandleCreate(Environment *theEnv, int type, void *object)
{
    return CreateExternalAddress(theEnv, object, (unsigned short) type);
}

/* The object of an external address, when the address has the type of the
   pattern and the object has the kind. NULL for each other address. */
static inline void *ClipsHandleObject(CLIPSExternalAddress *address, int type, const struct clipsHandleKind *kind)
{
    struct clipsHandle *handle;

    if (address == NULL || address->type != type) return NULL;
    handle = (struct clipsHandle *) address->contents;
    if (handle == NULL || handle->kind != kind) return NULL;
    return handle;
}

#endif
