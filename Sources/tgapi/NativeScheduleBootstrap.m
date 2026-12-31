#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <mach-o/nlist.h>
#import <mach/mach.h>
#import <dlfcn.h>
#import <stdlib.h>
#import <string.h>

#define TG_BIND_OPCODE_MASK                             0xF0
#define TG_BIND_IMMEDIATE_MASK                          0x0F
#define TG_BIND_OPCODE_DONE                             0x00
#define TG_BIND_OPCODE_SET_DYLIB_ORDINAL_IMM            0x10
#define TG_BIND_OPCODE_SET_DYLIB_ORDINAL_ULEB           0x20
#define TG_BIND_OPCODE_SET_DYLIB_SPECIAL_IMM            0x30
#define TG_BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM    0x40
#define TG_BIND_OPCODE_SET_TYPE_IMM                     0x50
#define TG_BIND_OPCODE_SET_ADDEND_SLEB                  0x60
#define TG_BIND_OPCODE_SET_SEGMENT_AND_OFFSET_ULEB      0x70
#define TG_BIND_OPCODE_ADD_ADDR_ULEB                    0x80
#define TG_BIND_OPCODE_DO_BIND                          0x90
#define TG_BIND_OPCODE_DO_BIND_ADD_ADDR_ULEB            0xA0
#define TG_BIND_OPCODE_DO_BIND_ADD_ADDR_IMM_SCALED      0xB0
#define TG_BIND_OPCODE_DO_BIND_ULEB_TIMES_SKIPPING_ULEB 0xC0

#ifndef LC_DYLD_CHAINED_FIXUPS
#define LC_DYLD_CHAINED_FIXUPS 0x80000034
#endif

#define TG_DYLD_CHAINED_IMPORT              1
#define TG_DYLD_CHAINED_IMPORT_ADDEND       2
#define TG_DYLD_CHAINED_IMPORT_ADDEND64     3
#define TG_DYLD_CHAINED_PTR_64              2
#define TG_DYLD_CHAINED_PTR_64_OFFSET       6
#define TG_DYLD_CHAINED_PTR_START_NONE      0xFFFF
#define TG_DYLD_CHAINED_PTR_START_MULTI     0x8000
#define TG_DYLD_CHAINED_PTR_START_LAST      0x8000

struct TGExtraFEChainedFixupsHeader {
    uint32_t fixupsVersion;
    uint32_t startsOffset;
    uint32_t importsOffset;
    uint32_t symbolsOffset;
    uint32_t importsCount;
    uint32_t importsFormat;
    uint32_t symbolsFormat;
};

static uint64_t TGExtraFEReadULEB128(const uint8_t **cursor, const uint8_t *end) {
    uint64_t result = 0;
    unsigned shift = 0;
    while (*cursor < end && shift < 64) {
        uint8_t byte = *(*cursor)++;
        result |= ((uint64_t)(byte & 0x7f)) << shift;
        if ((byte & 0x80) == 0) break;
        shift += 7;
    }
    return result;
}

static int64_t TGExtraFEReadSLEB128(const uint8_t **cursor, const uint8_t *end) {
    int64_t result = 0;
    unsigned shift = 0;
    uint8_t byte = 0;
    while (*cursor < end && shift < 64) {
        byte = *(*cursor)++;
        result |= ((int64_t)(byte & 0x7f)) << shift;
        shift += 7;
        if ((byte & 0x80) == 0) break;
    }
    if (shift < 64 && (byte & 0x40)) result |= -((int64_t)1 << shift);
    return result;
}

static int TGExtraFEReplaceBinding(void **binding,
                                 void *replacement,
                                 void **original) {
    if (original && *original == NULL) *original = *binding;

    vm_address_t address = (vm_address_t)binding;
    vm_address_t page = address & ~((vm_address_t)vm_page_size - 1);
    kern_return_t protection = vm_protect(mach_task_self(),
                                          page,
                                          vm_page_size,
                                          false,
                                          VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY);
    if (protection != KERN_SUCCESS) return 0;
    *binding = replacement;
    return 1;
}

static BOOL TGExtraFESymbolMatches(const char *candidate, const char *symbolName) {
    if (!candidate) return NO;
    if (candidate[0] == '_') candidate++;
    return strcmp(candidate, symbolName) == 0;
}

static BOOL TGExtraFERangeIsValid(uint64_t offset,
                                uint64_t length,
                                uint64_t totalLength) {
    return offset <= totalLength && length <= totalLength - offset;
}

static int TGExtraFEWalkChainedFixup(const uint8_t *fileBytes,
                                   size_t fileLength,
                                   uint64_t fileOffset,
                                   uintptr_t runtimeAddress,
                                   uint16_t pointerFormat,
                                   const uint8_t *targetImports,
                                   uint32_t importsCount,
                                   void *replacement,
                                   void **original) {
    int replaced = 0;
    uint32_t iterations = 0;
    while (TGExtraFERangeIsValid(fileOffset, sizeof(uint64_t), fileLength) &&
           iterations++ < 100000) {
        uint64_t rawPointer = 0;
        memcpy(&rawPointer, fileBytes + fileOffset, sizeof(rawPointer));

        uint32_t next = 0;
        BOOL isBind = NO;
        uint32_t ordinal = UINT32_MAX;
        uint32_t stride = 0;
        if (pointerFormat == TG_DYLD_CHAINED_PTR_64 ||
            pointerFormat == TG_DYLD_CHAINED_PTR_64_OFFSET) {
            isBind = (rawPointer >> 63) != 0;
            next = (uint32_t)((rawPointer >> 51) & 0xFFF);
            ordinal = (uint32_t)(rawPointer & 0xFFFFFF);
            stride = 4;
        } else {
            break;
        }

        if (isBind && ordinal < importsCount && targetImports[ordinal]) {
            replaced += TGExtraFEReplaceBinding((void **)runtimeAddress,
                                              replacement,
                                              original);
        }
        if (next == 0) break;

        uint64_t advance = (uint64_t)next * stride;
        fileOffset += advance;
        runtimeAddress += (uintptr_t)advance;
    }
    return replaced;
}

static int TGExtraFERebindChainedFixups(const struct mach_header_64 *runtimeHeader,
                                      intptr_t slide,
                                      const char *imagePath,
                                      const char *symbolName,
                                      void *replacement,
                                      void **original) {
    (void)slide;
    if (!runtimeHeader || !imagePath || !symbolName) return 0;
    // Normal message sends cross into TelegramCore from TelegramUI. Limiting the
    // on-disk chained-fixup scan avoids mapping every framework at app launch.
    if (!strstr(imagePath, "TelegramUI")) return 0;

    NSString *path = [NSString stringWithUTF8String:imagePath];
    if (!path) return 0;
    NSData *fileData = [NSData dataWithContentsOfFile:path
                                              options:NSDataReadingMappedIfSafe
                                                error:nil];
    if (!fileData || fileData.length < sizeof(struct mach_header_64)) return 0;

    const uint8_t *fileBytes = (const uint8_t *)fileData.bytes;
    const size_t fileLength = fileData.length;
    const struct mach_header_64 *fileHeader =
        (const struct mach_header_64 *)fileBytes;
    if (fileHeader->magic != MH_MAGIC_64) return 0;

    const struct linkedit_data_command *fixupsCommand = NULL;
    const struct segment_command_64 *segments[64] = { 0 };
    uint32_t segmentCount = 0;
    uint64_t commandOffset = sizeof(struct mach_header_64);
    for (uint32_t index = 0; index < fileHeader->ncmds; index++) {
        if (!TGExtraFERangeIsValid(commandOffset,
                                 sizeof(struct load_command),
                                 fileLength)) return 0;
        const struct load_command *command =
            (const struct load_command *)(fileBytes + commandOffset);
        if (command->cmdsize < sizeof(struct load_command) ||
            !TGExtraFERangeIsValid(commandOffset, command->cmdsize, fileLength)) {
            return 0;
        }
        if (command->cmd == LC_SEGMENT_64 && segmentCount < 64) {
            segments[segmentCount++] =
                (const struct segment_command_64 *)command;
        } else if (command->cmd == LC_DYLD_CHAINED_FIXUPS &&
                   command->cmdsize >= sizeof(struct linkedit_data_command)) {
            fixupsCommand = (const struct linkedit_data_command *)command;
        }
        commandOffset += command->cmdsize;
    }
    if (!fixupsCommand ||
        !TGExtraFERangeIsValid(fixupsCommand->dataoff,
                             fixupsCommand->datasize,
                             fileLength) ||
        fixupsCommand->datasize < sizeof(struct TGExtraFEChainedFixupsHeader)) {
        return 0;
    }

    const uint8_t *fixupsBase = fileBytes + fixupsCommand->dataoff;
    const uint64_t fixupsLength = fixupsCommand->datasize;
    const struct TGExtraFEChainedFixupsHeader *fixupsHeader =
        (const struct TGExtraFEChainedFixupsHeader *)fixupsBase;
    if (fixupsHeader->symbolsFormat != 0 ||
        fixupsHeader->importsCount == 0 ||
        fixupsHeader->importsCount > 1000000 ||
        !TGExtraFERangeIsValid(fixupsHeader->symbolsOffset, 1, fixupsLength)) {
        return 0;
    }

    uint32_t importSize = 0;
    switch (fixupsHeader->importsFormat) {
        case TG_DYLD_CHAINED_IMPORT:
            importSize = 4;
            break;
        case TG_DYLD_CHAINED_IMPORT_ADDEND:
            importSize = 8;
            break;
        case TG_DYLD_CHAINED_IMPORT_ADDEND64:
            importSize = 16;
            break;
        default:
            return 0;
    }
    if (!TGExtraFERangeIsValid(fixupsHeader->importsOffset,
                             (uint64_t)fixupsHeader->importsCount * importSize,
                             fixupsLength)) {
        return 0;
    }

    uint8_t *targetImports = calloc(fixupsHeader->importsCount, sizeof(uint8_t));
    if (!targetImports) return 0;
    const uint8_t *importsBase = fixupsBase + fixupsHeader->importsOffset;
    const char *symbolsBase =
        (const char *)(fixupsBase + fixupsHeader->symbolsOffset);
    const uint64_t symbolsLength = fixupsLength - fixupsHeader->symbolsOffset;
    BOOL foundImport = NO;
    for (uint32_t index = 0; index < fixupsHeader->importsCount; index++) {
        uint64_t nameOffset = 0;
        if (fixupsHeader->importsFormat == TG_DYLD_CHAINED_IMPORT_ADDEND64) {
            uint64_t rawImport = 0;
            memcpy(&rawImport, importsBase + ((uint64_t)index * importSize),
                   sizeof(rawImport));
            nameOffset = rawImport >> 32;
        } else {
            uint32_t rawImport = 0;
            memcpy(&rawImport, importsBase + ((uint64_t)index * importSize),
                   sizeof(rawImport));
            nameOffset = rawImport >> 9;
        }
        if (nameOffset >= symbolsLength) continue;
        const char *candidate = symbolsBase + nameOffset;
        if (!memchr(candidate, '\0', (size_t)(symbolsLength - nameOffset))) continue;
        if (TGExtraFESymbolMatches(candidate, symbolName)) {
            targetImports[index] = 1;
            foundImport = YES;
        }
    }
    if (!foundImport) {
        free(targetImports);
        return 0;
    }

    if (!TGExtraFERangeIsValid(fixupsHeader->startsOffset,
                             sizeof(uint32_t),
                             fixupsLength)) {
        free(targetImports);
        return 0;
    }
    const uint8_t *startsBase = fixupsBase + fixupsHeader->startsOffset;
    const uint64_t startsLength = fixupsLength - fixupsHeader->startsOffset;
    uint32_t startsSegmentCount = 0;
    memcpy(&startsSegmentCount, startsBase, sizeof(startsSegmentCount));
    if (startsSegmentCount > segmentCount ||
        !TGExtraFERangeIsValid(sizeof(uint32_t),
                             (uint64_t)startsSegmentCount * sizeof(uint32_t),
                             startsLength)) {
        free(targetImports);
        return 0;
    }

    int replaced = 0;
    for (uint32_t segmentIndex = 0;
         segmentIndex < startsSegmentCount;
         segmentIndex++) {
        uint32_t segmentInfoOffset = 0;
        memcpy(&segmentInfoOffset,
               startsBase + sizeof(uint32_t) +
                   ((uint64_t)segmentIndex * sizeof(uint32_t)),
               sizeof(segmentInfoOffset));
        if (segmentInfoOffset == 0 ||
            !TGExtraFERangeIsValid(segmentInfoOffset, 22, startsLength)) {
            continue;
        }

        const uint8_t *segmentInfo = startsBase + segmentInfoOffset;
        uint32_t segmentInfoSize = 0;
        uint16_t pageSize = 0;
        uint16_t pointerFormat = 0;
        uint64_t runtimeSegmentOffset = 0;
        uint16_t pageCount = 0;
        memcpy(&segmentInfoSize, segmentInfo, sizeof(segmentInfoSize));
        memcpy(&pageSize, segmentInfo + 4, sizeof(pageSize));
        memcpy(&pointerFormat, segmentInfo + 6, sizeof(pointerFormat));
        memcpy(&runtimeSegmentOffset, segmentInfo + 8,
               sizeof(runtimeSegmentOffset));
        memcpy(&pageCount, segmentInfo + 20, sizeof(pageCount));
        if (pointerFormat != TG_DYLD_CHAINED_PTR_64 &&
            pointerFormat != TG_DYLD_CHAINED_PTR_64_OFFSET) {
            continue;
        }
        if (segmentInfoSize < 22 ||
            !TGExtraFERangeIsValid(segmentInfoOffset,
                                 segmentInfoSize,
                                 startsLength) ||
            !TGExtraFERangeIsValid(22,
                                 (uint64_t)pageCount * sizeof(uint16_t),
                                 segmentInfoSize)) {
            continue;
        }

        const struct segment_command_64 *segment = segments[segmentIndex];
        const uint16_t *pageStarts = (const uint16_t *)(segmentInfo + 22);
        const uint32_t pageStartsCapacity =
            (segmentInfoSize - 22) / sizeof(uint16_t);
        for (uint32_t pageIndex = 0; pageIndex < pageCount; pageIndex++) {
            uint16_t pageStart = pageStarts[pageIndex];
            if (pageStart == TG_DYLD_CHAINED_PTR_START_NONE) continue;

            uint32_t overflowIndex = UINT32_MAX;
            if (pageStart & TG_DYLD_CHAINED_PTR_START_MULTI) {
                overflowIndex = pageStart & ~TG_DYLD_CHAINED_PTR_START_MULTI;
            }
            do {
                BOOL isLast = YES;
                uint16_t chainStart = pageStart;
                if (overflowIndex != UINT32_MAX) {
                    if (overflowIndex >= pageStartsCapacity) break;
                    chainStart = pageStarts[overflowIndex++];
                    isLast = (chainStart & TG_DYLD_CHAINED_PTR_START_LAST) != 0;
                    chainStart &= ~TG_DYLD_CHAINED_PTR_START_LAST;
                }

                const uint64_t pageOffset = (uint64_t)pageIndex * pageSize;
                const uint64_t fileOffset = segment->fileoff +
                    pageOffset + chainStart;
                const uintptr_t runtimeAddress = (uintptr_t)runtimeHeader +
                    (uintptr_t)runtimeSegmentOffset +
                    (uintptr_t)pageOffset + chainStart;
                replaced += TGExtraFEWalkChainedFixup(
                    fileBytes,
                    fileLength,
                    fileOffset,
                    runtimeAddress,
                    pointerFormat,
                    targetImports,
                    fixupsHeader->importsCount,
                    replacement,
                    original);

                if (overflowIndex == UINT32_MAX || isLast) break;
            } while (YES);
        }
    }

    free(targetImports);
    return replaced;
}

static int TGExtraFERebindDyldInfo(const uint8_t *stream,
                                 size_t streamSize,
                                 BOOL isLazy,
                                 intptr_t slide,
                                 const struct segment_command_64 **segments,
                                 uint32_t segmentCount,
                                 const char *symbolName,
                                 void *replacement,
                                 void **original) {
    if (!stream || streamSize == 0) return 0;

    const uint8_t *cursor = stream;
    const uint8_t *end = stream + streamSize;
    const char *currentSymbol = NULL;
    uint32_t segmentIndex = UINT32_MAX;
    uint64_t segmentOffset = 0;
    int replaced = 0;

#define TG_EXTRA_DO_BIND() do { \
    if (segmentIndex < segmentCount && currentSymbol && \
        segmentOffset + sizeof(void *) <= segments[segmentIndex]->vmsize && \
        TGExtraFESymbolMatches(currentSymbol, symbolName)) { \
        void **binding = (void **)((uintptr_t)slide + \
                                   segments[segmentIndex]->vmaddr + \
                                   segmentOffset); \
        replaced += TGExtraFEReplaceBinding(binding, replacement, original); \
    } \
} while (0)

    while (cursor < end) {
        uint8_t byte = *cursor++;
        uint8_t opcode = byte & TG_BIND_OPCODE_MASK;
        uint8_t immediate = byte & TG_BIND_IMMEDIATE_MASK;
        switch (opcode) {
            case TG_BIND_OPCODE_DONE:
                if (!isLazy) {
                    cursor = end;
                } else {
                    currentSymbol = NULL;
                    segmentIndex = UINT32_MAX;
                    segmentOffset = 0;
                }
                break;
            case TG_BIND_OPCODE_SET_DYLIB_ORDINAL_IMM:
            case TG_BIND_OPCODE_SET_DYLIB_SPECIAL_IMM:
            case TG_BIND_OPCODE_SET_TYPE_IMM:
                break;
            case TG_BIND_OPCODE_SET_DYLIB_ORDINAL_ULEB:
                (void)TGExtraFEReadULEB128(&cursor, end);
                break;
            case TG_BIND_OPCODE_SET_SYMBOL_TRAILING_FLAGS_IMM: {
                currentSymbol = (const char *)cursor;
                const void *terminator = memchr(cursor, '\0', (size_t)(end - cursor));
                if (!terminator) {
                    cursor = end;
                } else {
                    cursor = (const uint8_t *)terminator + 1;
                }
                break;
            }
            case TG_BIND_OPCODE_SET_ADDEND_SLEB:
                (void)TGExtraFEReadSLEB128(&cursor, end);
                break;
            case TG_BIND_OPCODE_SET_SEGMENT_AND_OFFSET_ULEB:
                segmentIndex = immediate;
                segmentOffset = TGExtraFEReadULEB128(&cursor, end);
                break;
            case TG_BIND_OPCODE_ADD_ADDR_ULEB:
                segmentOffset += TGExtraFEReadULEB128(&cursor, end);
                break;
            case TG_BIND_OPCODE_DO_BIND:
                TG_EXTRA_DO_BIND();
                segmentOffset += sizeof(void *);
                break;
            case TG_BIND_OPCODE_DO_BIND_ADD_ADDR_ULEB:
                TG_EXTRA_DO_BIND();
                segmentOffset += sizeof(void *) + TGExtraFEReadULEB128(&cursor, end);
                break;
            case TG_BIND_OPCODE_DO_BIND_ADD_ADDR_IMM_SCALED:
                TG_EXTRA_DO_BIND();
                segmentOffset += sizeof(void *) + immediate * sizeof(void *);
                break;
            case TG_BIND_OPCODE_DO_BIND_ULEB_TIMES_SKIPPING_ULEB: {
                uint64_t count = TGExtraFEReadULEB128(&cursor, end);
                uint64_t skip = TGExtraFEReadULEB128(&cursor, end);
                for (uint64_t index = 0; index < count; index++) {
                    TG_EXTRA_DO_BIND();
                    segmentOffset += sizeof(void *) + skip;
                }
                break;
            }
            default:
                cursor = end;
                break;
        }
    }

#undef TG_EXTRA_DO_BIND
    return replaced;
}

static int TGExtraFERebindSection(const struct section_64 *section,
                                intptr_t slide,
                                struct nlist_64 *symbolTable,
                                char *stringTable,
                                uint32_t *indirectSymbolTable,
                                const char *symbolName,
                                void *replacement,
                                void **original) {
    uint32_t sectionType = section->flags & SECTION_TYPE;
    if (sectionType != S_LAZY_SYMBOL_POINTERS &&
        sectionType != S_NON_LAZY_SYMBOL_POINTERS) {
        return 0;
    }

    void **bindings = (void **)(slide + section->addr);
    uint32_t count = (uint32_t)(section->size / sizeof(void *));
    int replaced = 0;
    for (uint32_t index = 0; index < count; index++) {
        uint32_t symbolIndex = indirectSymbolTable[section->reserved1 + index];
        if (symbolIndex == INDIRECT_SYMBOL_ABS ||
            symbolIndex == INDIRECT_SYMBOL_LOCAL ||
            symbolIndex == (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) {
            continue;
        }

        uint32_t stringOffset = symbolTable[symbolIndex].n_un.n_strx;
        if (stringOffset == 0) continue;
        const char *candidate = stringTable + stringOffset;
        if (candidate[0] == '_') candidate++;
        if (strcmp(candidate, symbolName) != 0) continue;

        if (original && *original == NULL) {
            *original = bindings[index];
        }

        replaced += TGExtraFEReplaceBinding(&bindings[index], replacement, original);
    }
    return replaced;
}

int TGExtraFERebindSymbol(const char *symbolName, void *replacement, void **original) {
    if (!symbolName || !replacement) return 0;
    int replaced = 0;

    uint32_t imageCount = _dyld_image_count();
    for (uint32_t imageIndex = 0; imageIndex < imageCount; imageIndex++) {
        const struct mach_header_64 *header =
            (const struct mach_header_64 *)_dyld_get_image_header(imageIndex);
        if (!header || header->magic != MH_MAGIC_64) continue;

        intptr_t slide = _dyld_get_image_vmaddr_slide(imageIndex);
        const struct segment_command_64 *linkedit = NULL;
        const struct symtab_command *symtab = NULL;
        const struct dysymtab_command *dysymtab = NULL;
        const struct dyld_info_command *dyldInfo = NULL;
        const struct segment_command_64 *segments[64] = { 0 };
        uint32_t segmentCount = 0;

        uintptr_t cursor = (uintptr_t)header + sizeof(struct mach_header_64);
        for (uint32_t commandIndex = 0; commandIndex < header->ncmds; commandIndex++) {
            const struct load_command *command = (const struct load_command *)cursor;
            if (command->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *segment =
                    (const struct segment_command_64 *)command;
                if (segmentCount < 64) segments[segmentCount++] = segment;
                if (strcmp(segment->segname, SEG_LINKEDIT) == 0) linkedit = segment;
            } else if (command->cmd == LC_SYMTAB) {
                symtab = (const struct symtab_command *)command;
            } else if (command->cmd == LC_DYSYMTAB) {
                dysymtab = (const struct dysymtab_command *)command;
            } else if (command->cmd == LC_DYLD_INFO ||
                       command->cmd == LC_DYLD_INFO_ONLY) {
                dyldInfo = (const struct dyld_info_command *)command;
            }
            cursor += command->cmdsize;
        }

        replaced += TGExtraFERebindChainedFixups(
            header,
            slide,
            _dyld_get_image_name(imageIndex),
            symbolName,
            replacement,
            original);

        if (!linkedit) continue;
        uintptr_t linkeditBase = (uintptr_t)slide + linkedit->vmaddr - linkedit->fileoff;

        if (dyldInfo) {
            replaced += TGExtraFERebindDyldInfo(
                (const uint8_t *)(linkeditBase + dyldInfo->bind_off),
                dyldInfo->bind_size,
                NO,
                slide,
                segments,
                segmentCount,
                symbolName,
                replacement,
                original);
            replaced += TGExtraFERebindDyldInfo(
                (const uint8_t *)(linkeditBase + dyldInfo->weak_bind_off),
                dyldInfo->weak_bind_size,
                NO,
                slide,
                segments,
                segmentCount,
                symbolName,
                replacement,
                original);
            replaced += TGExtraFERebindDyldInfo(
                (const uint8_t *)(linkeditBase + dyldInfo->lazy_bind_off),
                dyldInfo->lazy_bind_size,
                YES,
                slide,
                segments,
                segmentCount,
                symbolName,
                replacement,
                original);
        }

        if (!symtab || !dysymtab) continue;
        struct nlist_64 *symbolTable =
            (struct nlist_64 *)(linkeditBase + symtab->symoff);
        char *stringTable = (char *)(linkeditBase + symtab->stroff);
        uint32_t *indirectSymbolTable =
            (uint32_t *)(linkeditBase + dysymtab->indirectsymoff);

        cursor = (uintptr_t)header + sizeof(struct mach_header_64);
        for (uint32_t commandIndex = 0; commandIndex < header->ncmds; commandIndex++) {
            const struct load_command *command = (const struct load_command *)cursor;
            if (command->cmd == LC_SEGMENT_64) {
                const struct segment_command_64 *segment =
                    (const struct segment_command_64 *)command;
                const struct section_64 *sections =
                    (const struct section_64 *)(segment + 1);
                for (uint32_t sectionIndex = 0; sectionIndex < segment->nsects; sectionIndex++) {
                    replaced += TGExtraFERebindSection(&sections[sectionIndex],
                                                     slide,
                                                     symbolTable,
                                                     stringTable,
                                                     indirectSymbolTable,
                                                     symbolName,
                                                     replacement,
                                                     original);
                }
            }
            cursor += command->cmdsize;
        }
    }
    return replaced;
}

struct TGExtraFEDyldInterposeTuple {
    const void *replacement;
    const void *replacee;
};

typedef void (*TGExtraFEDyldDynamicInterposeFunction)(
    const struct mach_header *header,
    const struct TGExtraFEDyldInterposeTuple tuples[],
    size_t count
);

int TGExtraFEDynamicInterpose(void *replacee, void *replacement) {
    if (!replacee || !replacement) return 0;

    TGExtraFEDyldDynamicInterposeFunction dynamicInterpose =
        (TGExtraFEDyldDynamicInterposeFunction)dlsym(RTLD_DEFAULT,
                                                   "dyld_dynamic_interpose");
    if (!dynamicInterpose) {
        dynamicInterpose =
            (TGExtraFEDyldDynamicInterposeFunction)dlsym(RTLD_DEFAULT,
                                                       "_dyld_dynamic_interpose");
    }
    if (!dynamicInterpose) return 0;

    const struct TGExtraFEDyldInterposeTuple tuple = {
        .replacement = replacement,
        .replacee = replacee
    };
    int interposedImages = 0;
    const uint32_t imageCount = _dyld_image_count();
    for (uint32_t imageIndex = 0; imageIndex < imageCount; imageIndex++) {
        const struct mach_header *header = _dyld_get_image_header(imageIndex);
        if (!header) continue;
        dynamicInterpose(header, &tuple, 1);
        interposedImages += 1;
    }
    return interposedImages;
}

extern void TGExtraFEInstallNativeScheduleHook(void);
extern void TGExtraFEInstallNetworkServiceHooks(void);
extern int TGExtraFEInstallNativeCopyProtectionHooks(void);
extern void TGExtraFEPreparePreferences(void);

__attribute__((constructor))
static void TGExtraFENativeScheduleBootstrap(void) {
    TGExtraFEPreparePreferences();
    TGExtraFEInstallNetworkServiceHooks();
    TGExtraFEInstallNativeScheduleHook();
    TGExtraFEInstallNativeCopyProtectionHooks();
}
