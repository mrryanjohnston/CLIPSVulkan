# scripts/vulkan-tables.awk -- writes the tables of CLIPSVulkan from vk.xml,
# the registry file of the Vulkan headers. The registry gives each enum,
# each structure, each handle type and each command of the API. The output
# is 1 C file that defines the tables of vulkantab.h. The C compiler gives
# the size and the position of each member. Thus this script does not
# calculate the layout of a structure.
#
#   awk -f scripts/vulkan-tables.awk vk.xml > tables.c
#
# The record separator is "<". Thus each record starts with the name of 1
# tag. The script keeps these parts of the registry:
#
#   - each feature of the API "vulkan": the core versions
#   - each extension that the API "vulkan" supports, when its platform is
#     xlib, xcb or wayland, or when it has no platform
#
# The script does not keep an extension of an other platform, and it does
# not keep a provisional extension. The value of each enum entry of these
# extensions stays in the tables, because an entry is only a number.
#
# A command that the tables cannot call does not go in. The script writes
# the name of each such command on stderr when VERBOSE is 1.

BEGIN {
    RS = "<"
    section = ""
    comment = 0
    structs = 0
    enums = 0
    handles = 0
    commands = 0

    scalar["char"] = "CHAR"
    scalar["int8_t"] = "INT"
    scalar["int16_t"] = "INT"
    scalar["int32_t"] = "INT"
    scalar["int64_t"] = "INT"
    scalar["int"] = "INT"
    scalar["uint8_t"] = "UINT"
    scalar["uint16_t"] = "UINT"
    scalar["uint32_t"] = "UINT"
    scalar["uint64_t"] = "UINT"
    scalar["size_t"] = "UINT"
    scalar["float"] = "FLOAT"
    scalar["double"] = "FLOAT"
    scalar["void"] = "VOID"
    scalar["VkBool32"] = "BOOL"

    platformOk[""] = 1
    platformOk["xlib"] = 1
    platformOk["xcb"] = 1
    platformOk["wayland"] = 1
}

# The part of a record that is the tag: the text before the first ">" that
# is not in a quoted value.
function tag(record,    i, c, quoted, n) {
    quoted = 0
    n = length(record)
    for (i = 1; i <= n; i++) {
        c = substr(record, i, 1)
        if (c == "\"") quoted = !quoted
        else if (c == ">" && !quoted) return substr(record, 1, i - 1)
    }
    return record
}

# The value of 1 attribute of a tag, or "" when the tag does not have it.
function attribute(text, name,    pattern, found) {
    pattern = "[ \t\r\n]" name "[ \t\r\n]*=[ \t\r\n]*\"[^\"]*\""
    if (!match(text, pattern)) return ""
    found = substr(text, RSTART, RLENGTH)
    sub(/^[^"]*"/, "", found)
    sub(/"$/, "", found)
    return found
}

function unescape(text) {
    gsub(/&gt;/, ">", text)
    gsub(/&lt;/, "<", text)
    gsub(/&quot;/, "\"", text)
    gsub(/&amp;/, "\\&", text)
    return text
}

# TRUE when an api attribute includes the API "vulkan". An empty attribute
# includes each API.
function has_api(api) {
    return api == "" || ("," api ",") ~ /,vulkan,/
}

function trim(text) {
    gsub(/[ \t\r\n]+/, " ", text)
    sub(/^ /, "", text)
    sub(/ $/, "", text)
    return text
}

function fail(message) {
    print "vulkan-tables: " message > "/dev/stderr"
    failed = 1
    exit 1
}

function note(message) {
    if (VERBOSE) print "vulkan-tables: " message > "/dev/stderr"
}

# vkCreateInstance gives create-instance. A new word starts at an upper
# case letter after a lower case letter or a digit, and at the last upper
# case letter of a group before a lower case letter.
function kebab(name,    i, n, c, p, q, out) {
    sub(/^vk/, "", name)
    n = length(name)
    out = ""
    for (i = 1; i <= n; i++) {
        c = substr(name, i, 1)
        if (i > 1 && c ~ /[A-Z]/) {
            p = substr(name, i - 1, 1)
            q = (i < n) ? substr(name, i + 1, 1) : ""
            if (p ~ /[a-z0-9]/ || (p ~ /[A-Z]/ && q ~ /[a-z]/)) out = out "-"
        }
        out = out tolower(c)
    }
    return out
}

# The number of an enum entry as C text, or "@name" for an alias.
function entry_value(text, extension,    v, number) {
    v = attribute(text, "alias")
    if (v != "") return "@" v
    v = attribute(text, "value")
    if (v != "") return "(int64_t) (" v ")"
    v = attribute(text, "bitpos")
    if (v != "") return "(int64_t) (UINT64_C(1) << " v ")"
    v = attribute(text, "offset")
    if (v != "") {
        number = attribute(text, "extnumber")
        if (number == "") number = extension
        if (number == "") return ""
        number = 1000000000 + (number - 1) * 1000 + v
        return ((attribute(text, "dir") == "-") ? "-" : "") sprintf("%d", number)
    }
    return ""
}

function add_enum(name, bitmask, width) {
    if (name in enumIndex) return enumIndex[name]
    enumIndex[name] = enums
    enumName[enums] = name
    enumBitmask[enums] = bitmask
    enumWidth[enums] = width
    entries[enums] = 0
    return enums++
}

function add_entry(e, name, value,    k) {
    if (value == "" || ((e, name) in entrySeen)) return
    entrySeen[e, name] = 1
    k = entries[e]++
    entryName[e, k] = name
    entryValue[e, k] = value
    valueOf[name] = value
}

# The start of a member, a parameter or a prototype.
function start_field(text) {
    fLen = attribute(text, "altlen")
    if (fLen == "") fLen = attribute(text, "len")
    fLen = unescape(fLen)
    fOptional = attribute(text, "optional")
    fValues = attribute(text, "values")
    fApi = attribute(text, "api")
    fType = ""
    fName = ""
    fBefore = ""
    fAfter = ""
}

function field_text(text) {
    if (fName == "") fBefore = fBefore text
    else fAfter = fAfter text
}

{
    if (comment) {
        if (index($0, "-->")) comment = 0
        next
    }
    if (substr($0, 1, 3) == "!--") {
        if (!index($0, "-->")) comment = 1
        next
    }
    text = tag($0)
    after = substr($0, length(text) + 2)
    word = text
    sub(/[ \t\r\n\/].*$/, "", word)
    if (substr(text, 1, 1) == "/") word = "/" substr(text, 2)
    closed = (text ~ /\/$/)
}

# The text of a <comment> tag is not a part of a declaration.
word == "comment" { inComment = 1; next }
word == "/comment" { inComment = 0; if (inField) field_text(after); next }
inComment { next }

word == "types" { section = "types"; next }
word == "/types" { section = ""; next }
word == "commands" { section = "commands"; next }
word == "/commands" { section = ""; next }

# ---------------------------------------------------------------------------
# The types
# ---------------------------------------------------------------------------

section == "types" && word == "type" && text != "type" && !inType {
    tCategory = attribute(text, "category")
    tName = attribute(text, "name")
    tAlias = attribute(text, "alias")
    tApi = has_api(attribute(text, "api"))
    tBits = attribute(text, "bitvalues")
    if (tBits == "") tBits = attribute(text, "requires")
    tInner = ""
    tText = after
    members = 0
    if (closed) {
        if (tApi) finish_type()
    } else {
        inType = 1
    }
    next
}

function finish_type(    i, s) {
    if (tName == "") return
    if (tAlias != "") {
        if (!(tName in aliasOf)) aliasOf[tName] = tAlias
        return
    }
    if (tName in category) return
    if (tCategory == "struct" || tCategory == "union") {
        category[tName] = "struct"
        s = structs++
        structName[s] = tName
        structUnion[s] = (tCategory == "union")
        structOf[tName] = s
        structMembers[s] = members
        for (i = 0; i < members; i++) {
            sName[s, i] = mName[i]; sType[s, i] = mType[i]; sBefore[s, i] = mBefore[i]
            sAfter[s, i] = mAfter[i]; sLen[s, i] = mLen[i]; sOptional[s, i] = mOptional[i]
            sValues[s, i] = mValues[i]
        }
    } else if (tCategory == "handle") {
        category[tName] = "handle"
        handleIndex[tName] = handles
        handleName[handles] = tName
        handleDispatch[handles] = (tInner == "VK_DEFINE_HANDLE")
        handles++
    } else if (tCategory == "enum") {
        category[tName] = "enum"
    } else if (tCategory == "bitmask") {
        category[tName] = "bitmask"
        bitmaskWidth[tName] = (tInner == "VkFlags64") ? 64 : 32
        bitmaskBits[tName] = tBits
    } else if (tCategory == "basetype") {
        if (tText ~ /\*/) category[tName] = "pointer"
        else if (tName in scalar) category[tName] = "scalar"
        else if (tInner in scalar) { category[tName] = "scalar"; scalar[tName] = scalar[tInner] }
        else if (tInner == "VkFlags" || tInner == "VkFlags64") { category[tName] = "scalar"; scalar[tName] = "UINT" }
        else if (!(tName in scalar)) category[tName] = "opaque"
    } else if (tCategory == "funcpointer") {
        category[tName] = "function"
    }
}

inType && word == "member" {
    start_field(text)
    field_text(after)
    inField = 1
    next
}

inType && word == "/member" {
    inField = 0
    if (has_api(fApi)) {
        mName[members] = fName; mType[members] = fType; mBefore[members] = fBefore
        mAfter[members] = fAfter; mLen[members] = fLen; mOptional[members] = fOptional
        mValues[members] = fValues
        members++
    }
    field_text(after)
    next
}

inType && word == "type" {
    if (inField) { if (fType == "") fType = after; field_text(after) }
    else { if (tInner == "") tInner = after; tText = tText after }
    inInner = 1
    next
}

inType && word == "/type" {
    if (inInner) {
        inInner = 0
        if (inField) field_text(after); else tText = tText after
    } else {
        inType = 0
        if (tApi) finish_type()
    }
    next
}

inType && word == "name" {
    if (inField) { if (fName == "") fName = after; else field_text(after) }
    else { if (tName == "") tName = after; tText = tText after }
    next
}

inType {
    if (inField) field_text(after); else tText = tText after
    next
}

# ---------------------------------------------------------------------------
# The enums
# ---------------------------------------------------------------------------

section == "" && word == "enums" {
    eType = attribute(text, "type")
    if (eType == "enum" || eType == "bitmask") {
        current = add_enum(attribute(text, "name"), eType == "bitmask", (attribute(text, "bitwidth") == "64") ? 64 : 32)
        if (!closed) section = "enums"
    } else if (!closed) {
        section = "constants"
    }
    next
}

word == "/enums" { section = ""; next }

section == "enums" && word == "enum" {
    if (has_api(attribute(text, "api"))) add_entry(current, attribute(text, "name"), entry_value(text, ""))
    next
}

# The constants of the API, for example VK_WHOLE_SIZE. They are the entries
# of the enum "constants". A constant that is a string or a float does not
# go in.
section == "constants" && word == "enum" {
    if (has_api(attribute(text, "api"))) {
        v = attribute(text, "value")
        if (attribute(text, "alias") != "") add_entry(add_enum("constants", 0, 64), attribute(text, "name"), "@" attribute(text, "alias"))
        else if (v != "" && v !~ /[".]/ && v !~ /[0-9]F/) add_entry(add_enum("constants", 0, 64), attribute(text, "name"), "(int64_t) (" v ")")
    }
    next
}

section == "constants" { next }

# ---------------------------------------------------------------------------
# The commands
# ---------------------------------------------------------------------------

section == "commands" && word == "command" {
    cApi = has_api(attribute(text, "api"))
    if (closed) {
        if (cApi && attribute(text, "alias") != "") commandAlias[attribute(text, "name")] = attribute(text, "alias")
    } else {
        inCommand = 1
        params = 0
        cName = ""
    }
    next
}

# The text of an <implicitexternsyncparams> tag names no parameter.
word == "implicitexternsyncparams" { inImplicit = 1; next }
word == "/implicitexternsyncparams" { inImplicit = 0; next }
inImplicit { next }

inCommand && (word == "proto" || word == "param") {
    start_field(text)
    field_text(after)
    inField = 1
    next
}

inCommand && word == "/proto" {
    inField = 0
    cName = fName
    cReturn = fType
    cReturnPointer = (fBefore ~ /\*/)
    next
}

inCommand && word == "/param" {
    inField = 0
    if (has_api(fApi)) {
        mName[params] = fName; mType[params] = fType; mBefore[params] = fBefore
        mAfter[params] = fAfter; mLen[params] = fLen; mOptional[params] = fOptional
        params++
    }
    next
}

inCommand && word == "type" { if (inField) { if (fType == "") fType = after; field_text(after) } next }
inCommand && word == "name" { if (inField) { if (fName == "") fName = after; else field_text(after) } next }

inCommand && word == "/command" {
    inCommand = 0
    inField = 0
    if (cApi && cName != "" && !(cName in commandOf)) {
        c = commands++
        commandOf[cName] = c
        commandName[c] = cName
        commandReturn[c] = cReturn
        commandReturnPointer[c] = cReturnPointer
        commandParams[c] = params
        for (i = 0; i < params; i++) {
            pName[c, i] = mName[i]; pType[c, i] = mType[i]; pBefore[c, i] = mBefore[i]
            pAfter[c, i] = mAfter[i]; pLen[c, i] = mLen[i]; pOptional[c, i] = mOptional[i]
        }
    }
    next
}

inCommand { if (inField) field_text(after); next }

# ---------------------------------------------------------------------------
# The features and the extensions: the names that the build has
# ---------------------------------------------------------------------------

section == "" && word == "feature" {
    section = "feature"
    included = has_api(attribute(text, "api"))
    entryOk = included
    extension = ""
    next
}

word == "/feature" && section == "feature" { section = ""; next }

section == "" && word == "extension" {
    section = "extension"
    supported = has_api(attribute(text, "supported")) && attribute(text, "supported") != ""
    included = supported && (attribute(text, "platform") in platformOk) && attribute(text, "provisional") != "true"
    entryOk = supported
    extension = attribute(text, "number")
    next
}

word == "/extension" { section = ""; next }

(section == "feature" || section == "extension") && word == "require" {
    inRequire = has_api(attribute(text, "api"))
    next
}
word == "/require" { inRequire = 0; next }
word == "remove" { inRemove = 1; next }
word == "/remove" { inRemove = 0; next }

(section == "feature" || section == "extension") && inRequire && !inRemove {
    if (word == "type" && included) wanted[attribute(text, "name")] = 1
    else if (word == "command" && included) wantedCommand[attribute(text, "name")] = 1
    else if (word == "enum" && entryOk && attribute(text, "extends") != "" && has_api(attribute(text, "api"))) {
        pending++
        pendingEnum[pending] = attribute(text, "extends")
        pendingName[pending] = attribute(text, "name")
        pendingValue[pending] = entry_value(text, extension)
    }
    next
}

# ---------------------------------------------------------------------------
# The output
# ---------------------------------------------------------------------------

# The name that an alias chain ends at.
function canonical(name,    guard) {
    guard = 0
    while ((name in aliasOf) && guard++ < 10) name = aliasOf[name]
    return name
}

# Sets kind and ref for the name of a type.
function classify(name,    bits) {
    name = canonical(name)
    ref = -1
    if (name in scalar) { kind = scalar[name]; return }
    if (!(name in category)) { kind = "OPAQUE"; return }
    if (category[name] == "enum") {
        kind = "ENUM"
        if (name in enumIndex) ref = enumIndex[name]
    } else if (category[name] == "bitmask") {
        kind = "FLAGS"
        bits = canonical(bitmaskBits[name])
        if (bits in enumIndex) ref = enumIndex[bits]
    } else if (category[name] == "handle") {
        kind = "HANDLE"
        ref = handleIndex[name]
    } else if (category[name] == "struct") {
        if (structOf[name] in structUsed) { kind = "STRUCT"; ref = structNumber[structOf[name]] }
        else kind = "OPAQUE"
    } else if (category[name] == "function") {
        kind = "FUNCTION"
    } else if (category[name] == "pointer") {
        kind = "POINTER"
    } else {
        kind = "OPAQUE"
    }
}

function use_struct(name,    s) {
    name = canonical(name)
    if (!(name in structOf)) return
    s = structOf[name]
    if (s in structUsed) return
    structUsed[s] = 1
    changed = 1
}

function c_string(text) {
    gsub(/\\/, "\\\\", text)
    gsub(/"/, "\\\"", text)
    return "\"" text "\""
}

# 1 row of a field table. owner is the C name of the structure, or "" for a
# parameter.
function field_row(owner, name, type, before, afterName, len, optional, values,    stars, flags, pointer, size, offset, count, element, value, t) {
    classify(type)
    t = before
    stars = gsub(/\*/, "*", t)
    pointer = stars
    flags = "0"
    if (before ~ /^[ \t\r\n]*const/) flags = flags " | VULKAN_CONST"
    if (optional != "") flags = flags " | VULKAN_OPTIONAL"
    if (afterName ~ /^[ \t\r\n]*:/) flags = flags " | VULKAN_BITFIELD"
    if (afterName ~ /\[/) flags = flags " | VULKAN_ARRAY"
    element = "0"
    if (kind == "FUNCTION" || kind == "POINTER") element = "sizeof(void *)"
    else if (kind != "VOID" && kind != "OPAQUE") element = "sizeof(" canonical(type) ")"
    offset = "0"; size = "0"; count = "0"
    if (owner != "" && afterName !~ /^[ \t\r\n]*:/) {
        offset = "offsetof(" owner ", " name ")"
        size = "sizeof(((" owner " *) 0)->" name ")"
        if (afterName ~ /\[/ && element != "0" && stars == 0) count = size " / " element
    }
    value = "0"
    if (values != "") {
        sub(/,.*/, "", values)
        if (values in valueOf) value = valueOf[values]
    }
    return "    { " c_string(name) ", VULKAN_" kind ", " pointer ", " flags ", " ref ", " element ", " offset ", " size ", " count ", " ((len == "") ? "NULL" : c_string(len)) ", " value " },"
}

END {
    if (failed) exit 1
    if (structs == 0 || commands == 0 || enums == 0) fail("the input is not a Vulkan registry")

    # The entries that the extensions and the features add to an enum.
    for (i = 1; i <= pending; i++) {
        name = canonical(pendingEnum[i])
        if (name in enumIndex) add_entry(enumIndex[name], pendingName[i], pendingValue[i])
    }
    # An alias entry gets the number of its target.
    for (e = 0; e < enums; e++) {
        for (k = 0; k < entries[e]; k++) {
            guard = 0
            while (substr(entryValue[e, k], 1, 1) == "@" && guard++ < 10) {
                target = substr(entryValue[e, k], 2)
                entryValue[e, k] = (target in valueOf) ? valueOf[target] : ""
            }
            valueOf[entryName[e, k]] = entryValue[e, k]
        }
    }

    # The commands of the build. An alias is a command of its own with the
    # parameters of its target.
    count = 0
    for (c = 0; c < commands; c++) {
        if (commandName[c] in wantedCommand) { order[count] = commandName[c]; tgt[count] = c; count++ }
    }
    for (name in commandAlias) {
        if (!(name in wantedCommand)) continue
        t = name
        guard = 0
        while ((t in commandAlias) && guard++ < 10) t = commandAlias[t]
        if (t in commandOf) { order[count] = name; tgt[count] = commandOf[t]; count++ }
    }
    # The sequence of a for-in loop is not fixed. Sort the aliases by name.
    first = 0
    for (c = 0; c < commands; c++) if (commandName[c] in wantedCommand) first++
    for (i = first + 1; i < count; i++) {
        n = order[i]; t = tgt[i]
        for (j = i - 1; j >= first && order[j] > n; j--) { order[j + 1] = order[j]; tgt[j + 1] = tgt[j] }
        order[j + 1] = n; tgt[j + 1] = t
    }

    # The structures of the build: each one that a kept feature or extension
    # names, each one that a command uses, and each one that such a
    # structure uses.
    for (s = 0; s < structs; s++) if (structName[s] in wanted) structUsed[s] = 1
    for (name in wanted) use_struct(name)
    for (i = 0; i < count; i++) {
        c = tgt[i]
        for (k = 0; k < commandParams[c]; k++) use_struct(pType[c, k])
    }
    changed = 1
    while (changed) {
        changed = 0
        for (s = 0; s < structs; s++) {
            if (!(s in structUsed)) continue
            for (k = 0; k < structMembers[s]; k++) use_struct(sType[s, k])
        }
    }
    used = 0
    for (s = 0; s < structs; s++) if (s in structUsed) structNumber[s] = used++

    print "/* tables.c -- scripts/vulkan-tables.awk wrote this file. Do not change it. */"
    print ""
    print "#include <stddef.h>"
    print "#include <stdint.h>"
    print "#include \"vulkantab.h\""
    print ""

    # The enums.
    for (e = 0; e < enums; e++) {
        n = 0
        print "static const struct vulkanEntry entries_" e "[] = {"
        for (k = 0; k < entries[e]; k++) {
            if (entryValue[e, k] == "") continue
            print "    { " c_string(entryName[e, k]) ", " entryValue[e, k] " },"
            n++
        }
        if (n == 0) print "    { NULL, 0 }"
        print "};"
        entryCount[e] = n
    }
    print ""
    print "const struct vulkanEnum VulkanEnums[] = {"
    for (e = 0; e < enums; e++)
        print "    { " c_string(enumName[e]) ", " enumBitmask[e] ", " enumWidth[e] ", " entryCount[e] ", entries_" e " },"
    print "};"
    print "const int VulkanEnumCount = " enums ";"
    print ""

    # The handle types.
    print "const struct vulkanHandleType VulkanHandleTypes[] = {"
    for (h = 0; h < handles; h++) print "    { " c_string(handleName[h]) ", " handleDispatch[h] " },"
    print "};"
    print "const int VulkanHandleTypeCount = " handles ";"
    print ""

    # The structures.
    for (s = 0; s < structs; s++) {
        if (!(s in structUsed)) continue
        print "static const struct vulkanField members_" structNumber[s] "[] = {"
        for (k = 0; k < structMembers[s]; k++)
            print field_row(structName[s], sName[s, k], sType[s, k], sBefore[s, k], sAfter[s, k], sLen[s, k], sOptional[s, k], sValues[s, k])
        if (structMembers[s] == 0) print "    { NULL, 0, 0, 0, 0, 0, 0, 0, 0, NULL, 0 }"
        print "};"
    }
    print ""
    print "const struct vulkanStruct VulkanStructs[] = {"
    for (s = 0; s < structs; s++) {
        if (!(s in structUsed)) continue
        print "    { " c_string(structName[s]) ", sizeof(" structName[s] "), " structUnion[s] ", " structMembers[s] ", members_" structNumber[s] " },"
    }
    print "};"
    print "const int VulkanStructCount = " used ";"
    print ""

    # The other names of a type.
    print "const struct vulkanAlias VulkanAliases[] = {"
    n = 0
    for (name in aliasOf) names[n++] = name
    for (i = 1; i < n; i++) {
        t = names[i]
        for (j = i - 1; j >= 0 && names[j] > t; j--) names[j + 1] = names[j]
        names[j + 1] = t
    }
    aliases = 0
    for (i = 0; i < n; i++) {
        t = canonical(names[i])
        if ((t in structOf) && (structOf[t] in structUsed)) { print "    { " c_string(names[i]) ", " c_string(t) " },"; aliases++ }
        else if (t in enumIndex) { print "    { " c_string(names[i]) ", " c_string(t) " },"; aliases++ }
    }
    if (aliases == 0) print "    { NULL, NULL }"
    print "};"
    print "const int VulkanAliasCount = " aliases ";"
    print ""

    # The commands: the parameters, the function that calls each one, and
    # the table.
    kept = 0
    for (c = 0; c < commands; c++) {
        if (!(commandName[c] in wantedCommand)) {
            needed = 0
            for (i = 0; i < count; i++) if (tgt[i] == c) needed = 1
            if (!needed) continue
        }
        # The return value.
        r = canonical(commandReturn[c])
        if (commandReturnPointer[c]) { note(commandName[c] " returns a pointer"); continue }
        if (r == "void") result = "v"
        else if (r == "VkResult") result = "r"
        else if (r == "VkBool32") result = "b"
        else if ((r in scalar) && (scalar[r] == "UINT" || scalar[r] == "INT")) result = "u"
        else { note(commandName[c] " returns " r); continue }
        call = ""
        ok = 1
        for (k = 0; k < commandParams[c]; k++) {
            classify(pType[c, k])
            t = trim(pBefore[c, k])
            stars = (pBefore[c, k] ~ /\*/) || (pAfter[c, k] ~ /\[/)
            if (pAfter[c, k] ~ /\[/) t = t " *"
            if (stars) arg = "(" t ") a[" k "].p"
            else if (kind == "STRUCT") { ok = 0; note(commandName[c] " has a structure as a value"); break }
            else if (kind == "FLOAT") arg = "(" t ") a[" k "].d"
            else if (kind == "HANDLE" && handleDispatch[ref]) arg = "(" t ") a[" k "].p"
            else if (kind == "HANDLE") arg = "(" t ") a[" k "].u"
            else if (kind == "FUNCTION" || kind == "POINTER") arg = "(" t ") a[" k "].p"
            else if (kind == "VOID") { ok = 0; break }
            else arg = "(" t ") a[" k "].u"
            call = call ((k > 0) ? ", " : "") arg
        }
        if (!ok) continue
        callable[c] = 1
        print "static const struct vulkanField params_" c "[] = {"
        for (k = 0; k < commandParams[c]; k++)
            print field_row("", pName[c, k], pType[c, k], pBefore[c, k], pAfter[c, k], pLen[c, k], pOptional[c, k], "")
        if (commandParams[c] == 0) print "    { NULL, 0, 0, 0, 0, 0, 0, 0, 0, NULL, 0 }"
        print "};"
        print "static void call_" c "(void (*f)(void), const union vulkanValue *a, union vulkanValue *r)"
        print "{"
        call = "((PFN_" commandName[c] ") f)(" call ")"
        if (result == "v") print "    (void) r; (void) a;\n    " call ";"
        else if (result == "u") print "    (void) a;\n    r->u = (uint64_t) " call ";"
        else print "    (void) a;\n    r->i = (int64_t) " call ";"
        print "}"
        commandResult[c] = result
    }
    print ""
    print "const struct vulkanCommand VulkanCommands[] = {"
    for (i = 0; i < count; i++) {
        c = tgt[i]
        if (!(c in callable)) continue
        print "    { " c_string(order[i]) ", " c_string("vulkan-" kebab(order[i])) ", '" commandResult[c] "', " commandParams[c] ", params_" c ", call_" c " },"
        kept++
    }
    print "};"
    print "const int VulkanCommandCount = " kept ";"
}
