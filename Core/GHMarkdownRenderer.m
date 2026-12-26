#import "GHMarkdownRenderer.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHLegacyRuntime.h"
#import "GHEmojiShortcodes.h"
#import "GHLegacySVGURLProtocol.h"
#import "GHAuthManager.h"
#import "GHDiskCache.h"
#import "GHCompat.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <zlib.h>

static const NSUInteger kStackTableColumnThreshold = 3;

static NSCache *GHInlineImageMemoryCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = GHIsLowMemoryDevice() ? 20 : 60;
    });
    return cache;
}

static NSString *GHInlineImageDiskDirectory(void) {
    static NSString *directory = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        directory = GHDiskCacheDirectory(@"ReadmeInlineImages");
        GHDiskCachePruneInBackground(directory, 10 * 1024 * 1024);
    });
    return directory;
}

static NSCache *GHSignedAttachmentCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 16;
    });
    return cache;
}

static NSCache *GHRenderedReadmeMemoryCache(void) {
    static NSCache *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = GHIsLowMemoryDevice() ? 6 : 16;
    });
    return cache;
}

static NSString *GHRenderedReadmeDiskDirectory(void) {
    static NSString *directory = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        directory = GHDiskCacheDirectory(@"RenderedReadmes");
        GHDiskCachePruneInBackground(directory, 4 * 1024 * 1024);
    });
    return directory;
}

static NSString *GHRestoreMarkdownPlaceholders(NSString *text,
                                               NSArray *codeBlocks,
                                               NSArray *inlineCodes,
                                               NSArray *htmlTags) {
    NSUInteger length = text.length;
    if (length == 0 || [text rangeOfString:@"\x02"].location == NSNotFound) return text;

    NSMutableString *output = [NSMutableString stringWithCapacity:length + (codeBlocks.count + inlineCodes.count + htmlTags.count) * 16];
    NSUInteger cursor = 0;
    while (cursor < length) {
        NSRange marker = [text rangeOfString:@"\x02" options:0 range:NSMakeRange(cursor, length - cursor)];
        if (marker.location == NSNotFound) {
            [output appendString:[text substringFromIndex:cursor]];
            break;
        }
        if (marker.location > cursor) {
            [output appendString:[text substringWithRange:NSMakeRange(cursor, marker.location - cursor)]];
        }
        NSUInteger endSearchStart = marker.location + 1;
        NSRange endMarker = (endSearchStart < length)
            ? [text rangeOfString:@"\x03" options:0 range:NSMakeRange(endSearchStart, MIN((NSUInteger)24, length - endSearchStart))]
            : NSMakeRange(NSNotFound, 0);
        if (endMarker.location != NSNotFound) {
            NSString *token = [text substringWithRange:NSMakeRange(endSearchStart, endMarker.location - endSearchStart)];
            NSArray *targetArray = nil;
            NSUInteger prefixLen = 0;
            if ([token hasPrefix:@"CODEBLOCK"]) {
                targetArray = codeBlocks;
                prefixLen = 9;
            } else if ([token hasPrefix:@"INLINECODE"]) {
                targetArray = inlineCodes;
                prefixLen = 10;
            } else if ([token hasPrefix:@"HTMLTAG"]) {
                targetArray = htmlTags;
                prefixLen = 7;
            }
            if (targetArray && token.length > prefixLen) {
                NSUInteger idx = 0;
                BOOL validDigits = YES;
                for (NSUInteger i = prefixLen; i < token.length; i++) {
                    unichar c = [token characterAtIndex:i];
                    if (c < '0' || c > '9') { validDigits = NO; break; }
                    idx = idx * 10 + (NSUInteger)(c - '0');
                }
                if (validDigits && idx < targetArray.count) {
                    [output appendString:targetArray[idx]];
                    cursor = endMarker.location + 1;
                    continue;
                }
            }
        }
        [output appendString:@"\x02"];
        cursor = marker.location + 1;
    }
    return output;
}

static NSRegularExpression *GHMarkdownRegex(NSString *pattern, NSRegularExpressionOptions options) {
    static NSCache *cache;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        cache = [[NSCache alloc] init];
        cache.countLimit = 48;
    });
    NSString *key = [NSString stringWithFormat:@"%lu:%@", (unsigned long)options, pattern];
    NSRegularExpression *regex = [cache objectForKey:key];
    if (!regex) {
        regex = [NSRegularExpression regularExpressionWithPattern:pattern options:options error:NULL];
        if (regex) [cache setObject:regex forKey:key];
    }
    return regex;
}

static NSString *GHStringByReplacingPattern(NSString *string, NSString *pattern, NSString *replacement) {
    NSRegularExpression *regex = GHMarkdownRegex(pattern, 0);
    if (!regex) return string;
    return [regex stringByReplacingMatchesInString:string options:0 range:NSMakeRange(0, string.length) withTemplate:replacement];
}

typedef int (*GHZlibInflateInit2Fn)(z_streamp, int, const char *, int);
typedef int (*GHZlibInflateFn)(z_streamp, int);
typedef int (*GHZlibInflateEndFn)(z_streamp);

static GHZlibInflateInit2Fn gGHZlibInflateInit2 = NULL;
static GHZlibInflateFn gGHZlibInflate = NULL;
static GHZlibInflateEndFn gGHZlibInflateEnd = NULL;

static BOOL GHLoadZlib(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/usr/lib/libz.1.dylib", RTLD_LAZY);
        if (handle) {
            gGHZlibInflateInit2 = (GHZlibInflateInit2Fn)dlsym(handle, "inflateInit2_");
            gGHZlibInflate = (GHZlibInflateFn)dlsym(handle, "inflate");
            gGHZlibInflateEnd = (GHZlibInflateEndFn)dlsym(handle, "inflateEnd");
        }
    });
    return gGHZlibInflateInit2 && gGHZlibInflate && gGHZlibInflateEnd;
}

static NSData *GHGunzipDataIfNeeded(NSData *data) {
    if (data.length < 2) return data;
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    BOOL isGzip = (bytes[0] == 0x1f && bytes[1] == 0x8b);
    BOOL isZlib = (bytes[0] == 0x78 && (bytes[1] == 0x01 || bytes[1] == 0x9c || bytes[1] == 0xda));
    if (!isGzip && !isZlib) return data;
    if (!GHLoadZlib()) return data;

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = (Bytef *)data.bytes;
    strm.avail_in = (uInt)data.length;

    if (gGHZlibInflateInit2(&strm, 15 + 32, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) {
        return data;
    }

    NSMutableData *decompressed = [NSMutableData dataWithLength:MAX((NSUInteger)4096, data.length * 3)];
    int status = Z_OK;
    while (status == Z_OK) {
        if (strm.total_out >= decompressed.length) {
            [decompressed increaseLengthBy:MAX((NSUInteger)16384, data.length)];
        }
        strm.next_out = (Bytef *)((unsigned char *)decompressed.mutableBytes + strm.total_out);
        strm.avail_out = (uInt)(decompressed.length - strm.total_out);
        status = gGHZlibInflate(&strm, Z_NO_FLUSH);
    }
    gGHZlibInflateEnd(&strm);
    if (status != Z_STREAM_END) return data;
    [decompressed setLength:strm.total_out];
    return decompressed;
}

static uint32_t GHReadBE32(const uint8_t *p) {
    return ((uint32_t)p[0] << 24) |
           ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) |
           ((uint32_t)p[3]);
}

static uint8_t GHPaethPredictor(int a, int b, int c) {
    int p = a + b - c;
    int pa = p > a ? p - a : a - p;
    int pb = p > b ? p - b : b - p;
    int pc = p > c ? p - c : c - p;
    if (pa <= pb && pa <= pc) return (uint8_t)a;
    if (pb <= pc) return (uint8_t)b;
    return (uint8_t)c;
}

typedef struct {
    size_t offset;
    size_t length;
} GHPNGIDATRange;

static NSData *GHStreamingDownscalePNGData(NSData *pngData, BOOL asPNG, CGFloat maxWidth, CGFloat quality) {
    if (pngData.length < 33 || maxWidth < 1.0f) return nil;
    const uint8_t *bytes = (const uint8_t *)pngData.bytes;
    static const uint8_t kSig[8] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A};
    if (memcmp(bytes, kSig, 8) != 0) return nil;
    if (!GHLoadZlib()) return nil;

    uint32_t width = 0, height = 0;
    uint8_t bitDepth = 0, colorType = 0, compression = 0, filter = 0, interlace = 0;
    BOOL hasIHDR = NO;

    const uint8_t *plte = NULL;
    size_t plteLen = 0;
    const uint8_t *trns = NULL;
    size_t trnsLen = 0;

    GHPNGIDATRange *idatRanges = NULL;
    size_t idatCount = 0;
    size_t idatCap = 0;

    size_t pos = 8;
    size_t totalLen = pngData.length;
    while (pos + 12 <= totalLen) {
        uint32_t chunkLen = GHReadBE32(bytes + pos);
        const uint8_t *chunkType = bytes + pos + 4;
        size_t dataOffset = pos + 8;
        if (chunkLen > totalLen - dataOffset || totalLen - (dataOffset + chunkLen) < 4) break;

        if (memcmp(chunkType, "IHDR", 4) == 0 && chunkLen >= 13) {
            width = GHReadBE32(bytes + dataOffset);
            height = GHReadBE32(bytes + dataOffset + 4);
            bitDepth = bytes[dataOffset + 8];
            colorType = bytes[dataOffset + 9];
            compression = bytes[dataOffset + 10];
            filter = bytes[dataOffset + 11];
            interlace = bytes[dataOffset + 12];
            hasIHDR = YES;
        } else if (memcmp(chunkType, "PLTE", 4) == 0) {
            plte = bytes + dataOffset;
            plteLen = chunkLen;
        } else if (memcmp(chunkType, "tRNS", 4) == 0) {
            trns = bytes + dataOffset;
            trnsLen = chunkLen;
        } else if (memcmp(chunkType, "IDAT", 4) == 0) {
            if (idatCount == idatCap) {
                size_t nextCap = idatCap == 0 ? 16 : idatCap * 2;
                GHPNGIDATRange *grown = (GHPNGIDATRange *)realloc(idatRanges, nextCap * sizeof(GHPNGIDATRange));
                if (!grown) {
                    free(idatRanges);
                    return nil;
                }
                idatRanges = grown;
                idatCap = nextCap;
            }
            idatRanges[idatCount].offset = dataOffset;
            idatRanges[idatCount].length = chunkLen;
            idatCount++;
        } else if (memcmp(chunkType, "IEND", 4) == 0) {
            break;
        }
        pos = dataOffset + chunkLen + 4;
    }

    if (!hasIHDR || idatCount == 0 ||
        bitDepth != 8 || compression != 0 || filter != 0 || interlace != 0 ||
        width == 0 || height == 0 || width > 16384 || height > 16384) {
        free(idatRanges);
        return nil;
    }

    size_t bpp = 0;
    switch (colorType) {
        case 0: bpp = 1; break; // Grayscale
        case 2: bpp = 3; break; // RGB
        case 3: bpp = 1; break; // Palette
        case 4: bpp = 2; break; // Grayscale + Alpha
        case 6: bpp = 4; break; // RGBA
        default:
            free(idatRanges);
            return nil;
    }
    if (colorType == 3 && (plte == NULL || plteLen < 3)) {
        free(idatRanges);
        return nil;
    }

    uint32_t maxW = (uint32_t)floorf(maxWidth);
    if (maxW < 1) maxW = 1;
    uint32_t dstW = width > maxW ? maxW : width;
    uint32_t dstH = (uint32_t)floor((double)height * ((double)dstW / (double)width));
    if (dstH < 1) dstH = 1;
    if (dstH > 2048) {
        dstH = 2048;
        dstW = (uint32_t)floor((double)width * ((double)dstH / (double)height));
        if (dstW < 1) dstW = 1;
    }

    size_t stride = (size_t)width * bpp;
    size_t rawRowBytes = stride + 1;

    uint8_t *prevRow = (uint8_t *)calloc(1, stride);
    uint8_t *currRow = (uint8_t *)malloc(stride);
    uint8_t *rawRow = (uint8_t *)malloc(rawRowBytes);
    uint32_t *acc = (uint32_t *)calloc((size_t)dstW * 5, sizeof(uint32_t));
    uint8_t *dstRGBA = (uint8_t *)calloc((size_t)dstW * (size_t)dstH * 4, 1);

    if (!prevRow || !currRow || !rawRow || !acc || !dstRGBA) {
        free(idatRanges);
        free(prevRow);
        free(currRow);
        free(rawRow);
        free(acc);
        free(dstRGBA);
        return nil;
    }

    BOOL isDark = [GHThemeManager sharedManager].darkModeEnabled;
    uint32_t bgR = isDark ? 18 : 255;
    uint32_t bgG = isDark ? 18 : 255;
    uint32_t bgB = isDark ? 18 : 255;

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    if (gGHZlibInflateInit2(&strm, 15, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) {
        free(idatRanges);
        free(prevRow);
        free(currRow);
        free(rawRow);
        free(acc);
        free(dstRGBA);
        return nil;
    }

    size_t idatIdx = 0;
    size_t rawFilled = 0;
    uint32_t srcY = 0;
    BOOL ok = YES;

    while (srcY < height && ok) {
        if (strm.avail_in == 0) {
            if (idatIdx >= idatCount) {
                ok = NO;
                break;
            }
            strm.next_in = (Bytef *)(bytes + idatRanges[idatIdx].offset);
            strm.avail_in = (uInt)idatRanges[idatIdx].length;
            idatIdx++;
        }

        strm.next_out = (Bytef *)(rawRow + rawFilled);
        strm.avail_out = (uInt)(rawRowBytes - rawFilled);

        int zret = gGHZlibInflate(&strm, Z_NO_FLUSH);
        rawFilled = rawRowBytes - strm.avail_out;

        if (zret != Z_OK && zret != Z_STREAM_END) {
            ok = NO;
            break;
        }

        if (rawFilled == rawRowBytes) {
            uint8_t filterType = rawRow[0];
            const uint8_t *src = rawRow + 1;
            switch (filterType) {
                case 0: // None
                    memcpy(currRow, src, stride);
                    break;
                case 1: // Sub
                    for (size_t i = 0; i < stride; i++) {
                        uint8_t a = i >= bpp ? currRow[i - bpp] : 0;
                        currRow[i] = (uint8_t)(src[i] + a);
                    }
                    break;
                case 2: // Up
                    for (size_t i = 0; i < stride; i++) {
                        currRow[i] = (uint8_t)(src[i] + prevRow[i]);
                    }
                    break;
                case 3: // Average
                    for (size_t i = 0; i < stride; i++) {
                        uint8_t a = i >= bpp ? currRow[i - bpp] : 0;
                        uint8_t b = prevRow[i];
                        currRow[i] = (uint8_t)(src[i] + ((a + b) >> 1));
                    }
                    break;
                case 4: // Paeth
                    for (size_t i = 0; i < stride; i++) {
                        uint8_t a = i >= bpp ? currRow[i - bpp] : 0;
                        uint8_t b = prevRow[i];
                        uint8_t c = i >= bpp ? prevRow[i - bpp] : 0;
                        currRow[i] = (uint8_t)(src[i] + GHPaethPredictor(a, b, c));
                    }
                    break;
                default:
                    ok = NO;
                    break;
            }
            if (!ok) break;

            uint32_t dstY = (uint32_t)(((uint64_t)srcY * dstH) / height);
            if (dstY >= dstH) dstY = dstH - 1;

            for (uint32_t srcX = 0; srcX < width; srcX++) {
                uint32_t r = 0, g = 0, b = 0, a = 255;
                const uint8_t *px = currRow + (size_t)srcX * bpp;
                switch (colorType) {
                    case 0:
                        r = g = b = px[0];
                        break;
                    case 2:
                        r = px[0]; g = px[1]; b = px[2];
                        break;
                    case 3: {
                        size_t idx = px[0];
                        size_t pOff = idx * 3;
                        if (pOff + 2 < plteLen) {
                            r = plte[pOff];
                            g = plte[pOff + 1];
                            b = plte[pOff + 2];
                        }
                        if (trns && idx < trnsLen) a = trns[idx];
                        break;
                    }
                    case 4:
                        r = g = b = px[0];
                        a = px[1];
                        break;
                    case 6:
                        r = px[0]; g = px[1]; b = px[2]; a = px[3];
                        break;
                }
                uint32_t dstX = (uint32_t)(((uint64_t)srcX * dstW) / width);
                if (dstX >= dstW) dstX = dstW - 1;
                uint32_t *slot = acc + (size_t)dstX * 5;
                slot[0] += r;
                slot[1] += g;
                slot[2] += b;
                slot[3] += a;
                slot[4] += 1;
            }

            BOOL flushRow = (srcY == height - 1) || (((uint64_t)(srcY + 1) * dstH) / height) != dstY;
            if (flushRow) {
                uint8_t *outRow = dstRGBA + (size_t)dstY * (size_t)dstW * 4;
                for (uint32_t dstX = 0; dstX < dstW; dstX++) {
                    uint32_t *slot = acc + (size_t)dstX * 5;
                    uint32_t cnt = slot[4] > 0 ? slot[4] : 1;
                    uint32_t r = slot[0] / cnt;
                    uint32_t g = slot[1] / cnt;
                    uint32_t b = slot[2] / cnt;
                    uint32_t a = slot[3] / cnt;
                    uint8_t *out = outRow + (size_t)dstX * 4;
                    if (!asPNG) {
                        out[0] = (uint8_t)((r * a + bgR * (255 - a) + 127) / 255);
                        out[1] = (uint8_t)((g * a + bgG * (255 - a) + 127) / 255);
                        out[2] = (uint8_t)((b * a + bgB * (255 - a) + 127) / 255);
                        out[3] = 255;
                    } else {
                        out[0] = (uint8_t)((r * a + 127) / 255);
                        out[1] = (uint8_t)((g * a + 127) / 255);
                        out[2] = (uint8_t)((b * a + 127) / 255);
                        out[3] = (uint8_t)a;
                    }
                }
                memset(acc, 0, (size_t)dstW * 5 * sizeof(uint32_t));
            }

            uint8_t *tmp = prevRow;
            prevRow = currRow;
            currRow = tmp;
            rawFilled = 0;
            srcY++;
        } else if (zret == Z_STREAM_END) {
            ok = NO;
            break;
        }
    }

    gGHZlibInflateEnd(&strm);
    free(idatRanges);
    free(prevRow);
    free(currRow);
    free(rawRow);
    free(acc);

    if (!ok || srcY != height) {
        free(dstRGBA);
        return nil;
    }

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGBitmapInfo bitmapInfo = asPNG
        ? (kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big)
        : (kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGContextRef ctx = CGBitmapContextCreate(dstRGBA, dstW, dstH, 8, (size_t)dstW * 4, cs, bitmapInfo);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        free(dstRGBA);
        return nil;
    }
    CGImageRef cgImg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    free(dstRGBA);
    if (!cgImg) return nil;

    __block NSData *encoded = nil;
    GHLegacyPerformUIKitDrawing(^{
        @autoreleasepool {
            UIImage *img = [UIImage imageWithCGImage:cgImg];
            if (img) {
                encoded = asPNG ? UIImagePNGRepresentation(img) : UIImageJPEGRepresentation(img, quality);
            }
        }
    });
    CGImageRelease(cgImg);
    return encoded;
}

@implementation GHMarkdownRenderer

+ (void)registerInlineImageProtocolIfNeeded {
}

+ (NSString *)replaceMatchesInString:(NSString *)string
                              pattern:(NSString *)pattern
                              options:(NSRegularExpressionOptions)options
                            transform:(NSString *(^)(NSArray *groups))transform {
    NSRegularExpression *regex = GHMarkdownRegex(pattern, options);
    if (!regex) return string;

    __block NSMutableString *result = nil;
    __block NSUInteger lastLocation = 0;

    [regex enumerateMatchesInString:string
                             options:0
                               range:NSMakeRange(0, string.length)
                          usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        if (!result) result = [NSMutableString stringWithCapacity:string.length];
        [result appendString:[string substringWithRange:NSMakeRange(lastLocation, match.range.location - lastLocation)]];

        NSMutableArray *groups = [NSMutableArray array];
        for (NSUInteger i = 1; i < match.numberOfRanges; i++) {
            NSRange r = [match rangeAtIndex:i];
            [groups addObject:(r.location == NSNotFound) ? @"" : [string substringWithRange:r]];
        }
        [result appendString:transform(groups)];
        lastLocation = match.range.location + match.range.length;
    }];

    if (!result) return string;
    [result appendString:[string substringFromIndex:lastLocation]];
    return result;
}

+ (NSString *)extractFencedCodeBlocksFromMarkdown:(NSString *)markdown
                                    intoCodeBlocks:(NSMutableArray *)codeBlocks {
    if (markdown.length == 0) return markdown ?: @"";

    static NSRegularExpression *fenceLineRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{

        fenceLineRegex = [NSRegularExpression regularExpressionWithPattern:@"^([ \\t]*)(`{3,})[^`]*$"
                                                                     options:0
                                                                       error:nil];
    });

    NSArray *lines = [markdown componentsSeparatedByString:@"\n"];
    NSMutableArray *outputLines = [NSMutableArray array];
    NSUInteger lineIndex = 0;

    while (lineIndex < lines.count) {
        NSString *line = lines[lineIndex];
        NSTextCheckingResult *openMatch = [fenceLineRegex firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];

        if (!openMatch) {
            [outputLines addObject:line];
            lineIndex++;
            continue;
        }

        NSString *fenceChars = [line substringWithRange:[openMatch rangeAtIndex:2]];
        NSUInteger closeLineIndex = NSNotFound;
        for (NSUInteger j = lineIndex + 1; j < lines.count; j++) {
            NSString *candidate = lines[j];
            NSString *trimmedCandidate = [candidate stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            BOOL isAllBackticks = trimmedCandidate.length >= fenceChars.length;
            if (isAllBackticks) {
                for (NSUInteger k = 0; k < trimmedCandidate.length; k++) {
                    if ([trimmedCandidate characterAtIndex:k] != '`') { isAllBackticks = NO; break; }
                }
            }
            if (isAllBackticks) { closeLineIndex = j; break; }
        }

        if (closeLineIndex == NSNotFound) {

            [outputLines addObject:line];
            lineIndex++;
            continue;
        }

        NSMutableArray *codeLines = [NSMutableArray array];
        for (NSUInteger j = lineIndex + 1; j < closeLineIndex; j++) {
            [codeLines addObject:lines[j]];
        }
        NSString *code = [self escapeHTML:[codeLines componentsJoinedByString:@"\n"]];
        NSString *html = [NSString stringWithFormat:@"<pre><code>%@</code></pre>", code];
        [codeBlocks addObject:html];
        [outputLines addObject:[NSString stringWithFormat:@"\x02CODEBLOCK%lu\x03", (unsigned long)(codeBlocks.count - 1)]];

        lineIndex = closeLineIndex + 1;
    }

    return [outputLines componentsJoinedByString:@"\n"];
}

+ (NSString *)escapeHTML:(NSString *)text {
    text = [text stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    text = [text stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    text = [text stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    return text;
}

+ (NSString *)escapeHTMLAttribute:(NSString *)text {
    text = [self escapeHTML:text];
    text = [text stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
    return text;
}

+ (NSString *)escapePlainTextPreservingHTML:(NSString *)text {
    text = [self replaceMatchesInString:text
        pattern:@"&(?!(?:[a-zA-Z]+|#[0-9]+|#x[0-9a-fA-F]+);)"
        options:0
        transform:^NSString *(NSArray *groups) {
            return @"&amp;";
        }];

    text = [self replaceMatchesInString:text
        pattern:@"<(?![a-zA-Z/!])"
        options:0
        transform:^NSString *(NSArray *groups) {
            return @"&lt;";
        }];

    return text;
}

+ (NSArray *)tableCellsFromLine:(NSString *)line {
    NSString *trimmedLine = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([trimmedLine hasPrefix:@"|"]) {
        trimmedLine = [trimmedLine substringFromIndex:1];
    }
    if ([trimmedLine hasSuffix:@"|"]) {
        trimmedLine = [trimmedLine substringToIndex:trimmedLine.length - 1];
    }

    NSArray *rawCells = [trimmedLine componentsSeparatedByString:@"|"];
    NSMutableArray *cells = [NSMutableArray array];
    for (NSString *cell in rawCells) {
        [cells addObject:[cell stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]];
    }
    return cells;
}

+ (NSString *)htmlFromTableCell:(id)cell {
    if ([cell isKindOfClass:[NSDictionary class]]) {
        NSString *html = ((NSDictionary *)cell)[@"html"];
        return html.length > 0 ? html : @"";
    }
    return [cell isKindOfClass:[NSString class]] ? cell : @"";
}

+ (NSUInteger)colspanFromTableCell:(id)cell {
    if ([cell isKindOfClass:[NSDictionary class]]) {
        NSUInteger colspan = [((NSDictionary *)cell)[@"colspan"] unsignedIntegerValue];
        return MAX((NSUInteger)1, colspan);
    }
    return 1;
}

+ (NSString *)anchorSlugFromHeadingHTML:(NSString *)headingHTML {
    if (headingHTML.length == 0) return @"";

    NSString *text = GHStringByReplacingPattern(headingHTML, @"<[^>]+>", @"");
    text = [text stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    text = [text stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    text = [text stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    text = [text stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    text = [text lowercaseString];

    NSMutableString *slug = [NSMutableString stringWithCapacity:text.length];
    NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
    NSCharacterSet *digits = [NSCharacterSet decimalDigitCharacterSet];

    for (NSUInteger i = 0; i < text.length; i++) {
        unichar c = [text characterAtIndex:i];
        if ([letters characterIsMember:c] || [digits characterIsMember:c] || c == '-' || c == '_') {
            [slug appendFormat:@"%C", c];
        } else if (c == ' ') {
            [slug appendString:@"-"];
        }

    }
    return slug;
}

+ (NSString *)tableMarkupWithHeaderCells:(NSArray *)headerCells rows:(NSArray *)rows {
    NSUInteger columnCount = headerCells.count;
    if (columnCount == 0) {
        for (NSArray *rowCells in rows) {
            if (rowCells.count > columnCount) columnCount = rowCells.count;
        }
    }

    NSMutableString *tableHTML = [NSMutableString string];
    if (columnCount > kStackTableColumnThreshold) {
        [tableHTML appendString:@"<div class=\"table-stack\">"];
        for (NSArray *rowCells in rows) {
            [tableHTML appendString:@"<div class=\"table-stack-row\">"];
            for (NSUInteger i = 0; i < rowCells.count; i++) {
                NSString *cellHTML = [self htmlFromTableCell:rowCells[i]];

                if ([self colspanFromTableCell:rowCells[i]] > 1) {
                    [tableHTML appendFormat:@"<div class=\"table-stack-cell\">%@</div>", cellHTML];
                    continue;
                }
                NSString *label = i < headerCells.count ? [self htmlFromTableCell:headerCells[i]] : @"";
                if (label.length > 0) {
                    [tableHTML appendFormat:@"<div class=\"table-stack-cell\">"
                                              "<span class=\"table-stack-label\">%@</span>%@</div>",
                                             label, cellHTML];
                } else {
                    [tableHTML appendFormat:@"<div class=\"table-stack-cell\">%@</div>", cellHTML];
                }
            }
            [tableHTML appendString:@"</div>"];
        }
        [tableHTML appendString:@"</div>"];
    } else {
        [tableHTML appendString:@"<div class=\"table-scroll\"><div class=\"table-scroll-inner\"><table>"];
        if (headerCells.count > 0) {
            [tableHTML appendString:@"<thead><tr>"];
            for (id headerCell in headerCells) {
                [tableHTML appendFormat:@"<th>%@</th>", [self htmlFromTableCell:headerCell]];
            }
            [tableHTML appendString:@"</tr></thead>"];
        }
        [tableHTML appendString:@"<tbody>"];
        for (NSArray *rowCells in rows) {
            [tableHTML appendString:@"<tr>"];
            for (id cell in rowCells) {
                NSUInteger colspan = [self colspanFromTableCell:cell];

                if (colspan > 1) {
                    [tableHTML appendFormat:@"<td colspan=\"%lu\">%@</td>",
                                            (unsigned long)colspan, [self htmlFromTableCell:cell]];
                } else {
                    [tableHTML appendFormat:@"<td>%@</td>", [self htmlFromTableCell:cell]];
                }
            }
            [tableHTML appendString:@"</tr>"];
        }
        [tableHTML appendString:@"</tbody></table></div></div>"];
    }
    return tableHTML;
}

+ (NSUInteger)colspanFromTagAttributes:(NSString *)attributes {
    if (attributes.length == 0) return 1;

    static NSRegularExpression *colspanRegex = nil;
    static dispatch_once_t colspanOnceToken;
    dispatch_once(&colspanOnceToken, ^{
        colspanRegex = [NSRegularExpression regularExpressionWithPattern:@"\\bcolspan\\s*=\\s*\"?(\\d+)"
                                                                 options:NSRegularExpressionCaseInsensitive
                                                                   error:nil];
    });
    if (!colspanRegex) return 1;

    NSTextCheckingResult *match = [colspanRegex firstMatchInString:attributes
                                                           options:0
                                                             range:NSMakeRange(0, attributes.length)];
    if (!match || match.numberOfRanges < 2) return 1;

    NSInteger value = [[attributes substringWithRange:[match rangeAtIndex:1]] integerValue];
    return value > 1 ? (NSUInteger)value : 1;
}

+ (NSString *)plainLabelFromTableCellHTML:(NSString *)cellHTML {
    if (cellHTML.length == 0) return @"";

    NSTextCheckingResult *altMatch = nil;
    static NSRegularExpression *altRegex = nil;
    static dispatch_once_t altOnceToken;
    dispatch_once(&altOnceToken, ^{
        altRegex = [NSRegularExpression regularExpressionWithPattern:@"<img\\b[^>]*\\balt=\"([^\"]*)\""
                                                                options:NSRegularExpressionCaseInsensitive
                                                                  error:nil];
    });
    if (altRegex) {
        altMatch = [altRegex firstMatchInString:cellHTML options:0 range:NSMakeRange(0, cellHTML.length)];
    }
    if (altMatch && [altMatch rangeAtIndex:1].length > 0) {
        return [cellHTML substringWithRange:[altMatch rangeAtIndex:1]];
    }

    NSString *stripped = GHStringByReplacingPattern(cellHTML, @"<[^>]+>", @"");
    return [stripped stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

+ (NSString *)rasterizeLogoBadgesInHTML:(NSString *)html {
    if (html.length == 0 || [html rangeOfString:@"img.shields.io" options:NSCaseInsensitiveSearch].location == NSNotFound) {
        return html ?: @"";
    }

    static NSArray *githubSocialBadgePathFragments = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        githubSocialBadgePathFragments = @[@"/github/stars/", @"/github/forks/",
                                            @"/github/watchers/", @"/github/followers/"];
    });

    return [self replaceMatchesInString:html
        pattern:@"\\bsrc=\"(https://img\\.shields\\.io/[^\"]*)\""
        options:NSRegularExpressionCaseInsensitive
        transform:^NSString *(NSArray *groups) {
            NSString *url = groups[0];

            BOOL mayHaveLogo = [url rangeOfString:@"logo=" options:NSCaseInsensitiveSearch].location != NSNotFound;
            if (!mayHaveLogo) {
                for (NSString *fragment in githubSocialBadgePathFragments) {
                    if ([url rangeOfString:fragment options:NSCaseInsensitiveSearch].location != NSNotFound) {
                        mayHaveLogo = YES;
                        break;
                    }
                }
            }
            if (!mayHaveLogo) {
                return [NSString stringWithFormat:@"src=\"%@\"", url];
            }

            NSString *rasterURL = [url stringByReplacingOccurrencesOfString:@"://img.shields.io/"
                                                                    withString:@"://raster.shields.io/"
                                                                       options:NSCaseInsensitiveSearch
                                                                         range:NSMakeRange(0, url.length)];
            return [NSString stringWithFormat:@"src=\"%@\"", rasterURL];
        }];
}

+ (NSString *)restyleRawHTMLTablesInHTML:(NSString *)html {
    if (html.length == 0 || [html rangeOfString:@"<table" options:NSCaseInsensitiveSearch].location == NSNotFound) {
        return html ?: @"";
    }

    static NSRegularExpression *rowRegex = nil;
    static NSRegularExpression *cellRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSRegularExpressionOptions opts = NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators;
        rowRegex = [NSRegularExpression regularExpressionWithPattern:@"<tr\\b[^>]*>(.*?)</tr\\s*>"
                                                               options:opts
                                                                 error:nil];

        cellRegex = [NSRegularExpression regularExpressionWithPattern:@"<t([hd])\\b([^>]*)>(.*?)</t[hd]\\s*>"
                                                                options:opts
                                                                  error:nil];
    });
    if (!rowRegex || !cellRegex) return html;

    NSRegularExpressionOptions tableOpts = NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators;
    return [self replaceMatchesInString:html
        pattern:@"<table\\b[^>]*>(.*?)</table\\s*>"
        options:tableOpts
        transform:^NSString *(NSArray *groups) {
            NSString *innerHTML = groups[0];

            NSMutableArray *rows = [NSMutableArray array];
            __block BOOL firstRowHasHeaderCell = NO;
            [rowRegex enumerateMatchesInString:innerHTML
                                        options:0
                                          range:NSMakeRange(0, innerHTML.length)
                                     usingBlock:^(NSTextCheckingResult *rowMatch, NSMatchingFlags flags, BOOL *stopRow) {
                NSString *rowInnerHTML = [innerHTML substringWithRange:[rowMatch rangeAtIndex:1]];
                BOOL isFirstRow = (rows.count == 0);
                NSMutableArray *cells = [NSMutableArray array];
                [cellRegex enumerateMatchesInString:rowInnerHTML
                                             options:0
                                               range:NSMakeRange(0, rowInnerHTML.length)
                                          usingBlock:^(NSTextCheckingResult *cellMatch, NSMatchingFlags cellFlags, BOOL *stopCell) {
                    NSString *tagType = [rowInnerHTML substringWithRange:[cellMatch rangeAtIndex:1]];
                    if (isFirstRow && [tagType caseInsensitiveCompare:@"h"] == NSOrderedSame) {
                        firstRowHasHeaderCell = YES;
                    }
                    NSString *cellAttributes = [rowInnerHTML substringWithRange:[cellMatch rangeAtIndex:2]];
                    NSString *cellHTML = [rowInnerHTML substringWithRange:[cellMatch rangeAtIndex:3]];
                    NSString *trimmed = [cellHTML stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

                    NSUInteger colspan = [self colspanFromTagAttributes:cellAttributes];
                    if (colspan > 1) {
                        [cells addObject:@{@"html": trimmed, @"colspan": @(colspan)}];
                    } else {
                        [cells addObject:trimmed];
                    }
                }];
                if (cells.count > 0) [rows addObject:cells];
            }];

            if (rows.count == 0) {
                return [NSString stringWithFormat:@"<table>%@</table>", innerHTML];
            }

            if (rows.count == 1 && !firstRowHasHeaderCell) {
                return [self tableMarkupWithHeaderCells:nil rows:rows];
            }

            NSArray *headerRowCells = rows[0];
            NSMutableArray *headerLabels = [NSMutableArray array];
            for (id headerCell in headerRowCells) {
                [headerLabels addObject:[self plainLabelFromTableCellHTML:[self htmlFromTableCell:headerCell]]];
            }

            NSArray *dataRows = rows.count > 1
                ? [rows subarrayWithRange:NSMakeRange(1, rows.count - 1)]
                : @[];

            return [self tableMarkupWithHeaderCells:headerLabels rows:dataRows];
        }];
}

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown {
    return [self bodyHTMLFromMarkdown:markdown repoOwner:nil repoName:nil progress:nil];
}

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown progress:(void (^)(NSString *stepName))progressBlock {
    return [self bodyHTMLFromMarkdown:markdown repoOwner:nil repoName:nil progress:progressBlock];
}

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown repoOwner:(NSString *)repoOwner repoName:(NSString *)repoName {
    return [self bodyHTMLFromMarkdown:markdown repoOwner:repoOwner repoName:repoName progress:nil];
}

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown
                          repoOwner:(NSString *)repoOwner
                           repoName:(NSString *)repoName
                           progress:(void (^)(NSString *stepName))progressBlock {
    return [self bodyHTMLFromMarkdown:markdown repoOwner:repoOwner repoName:repoName repoDefaultBranch:nil progress:progressBlock];
}

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown
                          repoOwner:(NSString *)repoOwner
                           repoName:(NSString *)repoName
                  repoDefaultBranch:(NSString *)repoDefaultBranch
                           progress:(void (^)(NSString *stepName))progressBlock {
    void (^step)(NSString *) = ^(NSString *name) {
        if (progressBlock) progressBlock(name);
    };
    step(@"старт");

    NSMutableArray *codeBlocks = [NSMutableArray array];
    NSMutableArray *inlineCodes = [NSMutableArray array];

    NSString *text = ([markdown rangeOfString:@"```"].location != NSNotFound)
        ? [self extractFencedCodeBlocksFromMarkdown:markdown intoCodeBlocks:codeBlocks]
        : (markdown ?: @"");
    step(@"1-код-блоки");

    text = [self replaceMatchesInString:text
        pattern:@"`([^`\\n]+)`"
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *code = [self escapeHTML:groups[0]];
            NSString *html = [NSString stringWithFormat:@"<code>%@</code>", code];
            [inlineCodes addObject:html];
            return [NSString stringWithFormat:@"\x02INLINECODE%lu\x03", (unsigned long)(inlineCodes.count - 1)];
        }];
    step(@"2-инлайн-код");

    static NSRegularExpression *styleAttributeRegex = nil;
    static dispatch_once_t styleOnceToken;
    dispatch_once(&styleOnceToken, ^{
        styleAttributeRegex = [NSRegularExpression regularExpressionWithPattern:@"(<[a-zA-Z][^<>]*?)\\s+style\\s*=\\s*(\"[^\"]*\"|'[^']*')"
                                                                         options:NSRegularExpressionCaseInsensitive
                                                                           error:nil];
    });
    text = [styleAttributeRegex stringByReplacingMatchesInString:text
                                                         options:0
                                                           range:NSMakeRange(0, text.length)
                                                    withTemplate:@"$1"];

    text = GHHTMLByReplacingEmojiShortcodes(text);

    NSMutableDictionary *linkDefinitions = [NSMutableDictionary dictionary];
    text = [self replaceMatchesInString:text
        pattern:@"^\\[([^\\]]+)\\]:\\s*(\\S+).*$"
        options:NSRegularExpressionAnchorsMatchLines
        transform:^NSString *(NSArray *groups) {
            NSString *label = [groups[0] lowercaseString];
            NSString *url = groups[1];
            linkDefinitions[label] = url;
            return @"";
        }];
    step(@"2b-определения-ссылок");

    if (linkDefinitions.count > 0) {
        text = [self replaceMatchesInString:text
            pattern:@"\\[([^\\]]+)\\]\\[([^\\]]*)\\]"
            options:0
            transform:^NSString *(NSArray *groups) {
                NSString *linkText = groups[0];
                NSString *labelGroup = groups[1];
                NSString *label = labelGroup.length > 0 ? labelGroup : groups[0];
                NSString *url = linkDefinitions[[label lowercaseString]];
                if (url.length == 0) {
                    return [NSString stringWithFormat:@"[%@][%@]", groups[0], groups[1]];
                }
                return [NSString stringWithFormat:@"<a href=\"%@\">%@</a>", url, linkText];
            }];
        step(@"2d-ссылки-по-метке");
    }

    NSMutableArray *htmlTags = [NSMutableArray array];
    text = [self replaceMatchesInString:text
        pattern:@"<(/?[a-zA-Z][^<>]*)>"
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *tagHTML = [NSString stringWithFormat:@"<%@>", groups[0]];
            [htmlTags addObject:tagHTML];
            return [NSString stringWithFormat:@"\x02HTMLTAG%lu\x03", (unsigned long)(htmlTags.count - 1)];
        }];
    step(@"2e-html-теги");

    text = [self escapePlainTextPreservingHTML:text];
    step(@"3-экранирование");

    text = [self replaceMatchesInString:text
        pattern:@"^(#{1,6})\\s+(.+)$"
        options:NSRegularExpressionAnchorsMatchLines
        transform:^NSString *(NSArray *groups) {
            NSUInteger level = ((NSString *)groups[0]).length;

            NSString *slug = [self anchorSlugFromHeadingHTML:groups[1]];
            if (slug.length > 0) {
                return [NSString stringWithFormat:@"<h%lu id=\"%@\">%@</h%lu>",
                                                  (unsigned long)level, slug, groups[1], (unsigned long)level];
            }
            return [NSString stringWithFormat:@"<h%lu>%@</h%lu>", (unsigned long)level, groups[1], (unsigned long)level];
        }];
    step(@"4-заголовки");

    text = [self replaceMatchesInString:text
        pattern:@"^(-{3,}|\\*{3,})$"
        options:NSRegularExpressionAnchorsMatchLines
        transform:^NSString *(NSArray *groups) {
            return @"<hr/>";
        }];
    step(@"5-hr");

    BOOL hasRepoContext = repoOwner.length > 0 && repoName.length > 0;
    NSString *tagAlternative = @"(<[^>]+>)";
    NSString *markdownTargetAlternative = @"(\\]\\([^)\\s]+\\))";
    NSString *parenURLAlternative = @"(\\(https?://[^\\s<>()\"']+\\))";
    NSString *urlAlternative = @"(?<![(\"'])(https?://[^\\s<>()\"']+)";

    NSString *shaAlternative = @"(?<![a-zA-Z0-9_/@\"'#=-])([0-9a-fA-F]{7,40})(?![a-zA-Z0-9_-])";
    NSString *combinedPattern = hasRepoContext
        ? [NSString stringWithFormat:@"%@|%@|%@|%@|%@", tagAlternative, markdownTargetAlternative, parenURLAlternative, urlAlternative, shaAlternative]
        : [NSString stringWithFormat:@"%@|%@|%@|%@", tagAlternative, markdownTargetAlternative, parenURLAlternative, urlAlternative];

    text = [self replaceMatchesInString:text
        pattern:combinedPattern
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *htmlTag = groups[0];
            if (htmlTag.length > 0) return htmlTag;
            NSString *mdTarget = groups.count > 1 ? groups[1] : @"";
            if (mdTarget.length > 0) return mdTarget;
            NSString *parenURL = groups.count > 2 ? groups[2] : @"";
            if (parenURL.length > 0) return parenURL;
            NSString *url = groups.count > 3 ? groups[3] : @"";
            NSString *bareSHA = (hasRepoContext && groups.count > 4) ? groups[4] : @"";

            if (url.length > 0) {

                static NSRegularExpression *commitRegex = nil;
                static dispatch_once_t onceToken;
                dispatch_once(&onceToken, ^{
                    commitRegex = [NSRegularExpression regularExpressionWithPattern:
                        @"^https?://github\\.com/([^/]+)/([^/]+)/commit/([0-9a-fA-F]{7,40})"
                                                                            options:NSRegularExpressionCaseInsensitive
                                                                              error:nil];
                });
                NSTextCheckingResult *commitMatch = [commitRegex firstMatchInString:url options:0 range:NSMakeRange(0, url.length)];
                if (commitMatch) {
                    NSString *owner = [url substringWithRange:[commitMatch rangeAtIndex:1]];
                    NSString *repo = [url substringWithRange:[commitMatch rangeAtIndex:2]];
                    NSString *sha = [url substringWithRange:[commitMatch rangeAtIndex:3]];
                    NSString *shortSHA = sha.length > 7 ? [sha substringToIndex:7] : sha;
                    return [NSString stringWithFormat:
                        @"<a class=\"commit-ref\" href=\"%@\">%@/%@@<code>%@</code></a>",
                        url, owner, repo, shortSHA];
                }
                return [NSString stringWithFormat:@"<a href=\"%@\">%@</a>", url, url];
            }

            NSString *shortSHA = bareSHA.length > 7 ? [bareSHA substringToIndex:7] : bareSHA;
            NSString *commitURL = [NSString stringWithFormat:@"https://github.com/%@/%@/commit/%@", repoOwner, repoName, bareSHA];
            return [NSString stringWithFormat:@"<a class=\"commit-ref\" href=\"%@\"><code>%@</code></a>", commitURL, shortSHA];
        }];
    step(@"5a-ссылки-на-коммиты-и-url");

    text = [self replaceMatchesInString:text
        pattern:@"!\\[([^\\]]*)\\]\\(([^)]+)\\)"
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *rawAlt = groups[0];
            NSString *altAttr = rawAlt.length > 0 ? rawAlt : GHL(@"изображение");
            altAttr = [self escapeHTMLAttribute:altAttr];
            NSString *rawSrc = groups[1];
            if (repoDefaultBranch.length > 0 && repoOwner.length > 0 && repoName.length > 0
                && [rawSrc rangeOfString:@"://"].location == NSNotFound
                && ![rawSrc hasPrefix:@"//"]
                && ![rawSrc hasPrefix:@"data:"]) {
                NSString *relativePath = [rawSrc hasPrefix:@"/"] ? [rawSrc substringFromIndex:1] : rawSrc;
                rawSrc = [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/%@/%@",
                          repoOwner, repoName, repoDefaultBranch, relativePath];
            }
            NSString *src = [self escapeHTMLAttribute:rawSrc];
            return [NSString stringWithFormat:@"<img src=\"%@\" alt=\"%@\"/>", src, altAttr];
        }];
    step(@"6-картинки");

    text = [self replaceMatchesInString:text
        pattern:@"\\[([^\\]]+)\\]\\(([^)]+)\\)"
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *href = [self escapeHTMLAttribute:groups[1]];
            return [NSString stringWithFormat:@"<a href=\"%@\">%@</a>", href, groups[0]];
        }];
    step(@"7-ссылки");

    text = [self replaceMatchesInString:text
        pattern:@"<(/?[a-zA-Z][^<>]*)>"
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *tagHTML = [NSString stringWithFormat:@"<%@>", groups[0]];
            [htmlTags addObject:tagHTML];
            return [NSString stringWithFormat:@"\x02HTMLTAG%lu\x03", (unsigned long)(htmlTags.count - 1)];
        }];
    step(@"7б-защита-собственных-тегов");

    text = [self replaceMatchesInString:text
        pattern:@"\\*\\*([^*]+)\\*\\*|__([^_]+)__"
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *first = groups[0];
            NSString *content = first.length > 0 ? first : groups[1];
            return [NSString stringWithFormat:@"<strong>%@</strong>", content];
        }];
    step(@"8-жирный");

    text = [self replaceMatchesInString:text
        pattern:@"\\*([^*]+)\\*|_([^_]+)_"
        options:0
        transform:^NSString *(NSArray *groups) {
            NSString *first = groups[0];
            NSString *content = first.length > 0 ? first : groups[1];
            return [NSString stringWithFormat:@"<em>%@</em>", content];
        }];
    step(@"9-курсив");

    text = [self replaceMatchesInString:text
        pattern:@"(^>\\s?.*(?:\\n>\\s?.*)*)"
        options:NSRegularExpressionAnchorsMatchLines
        transform:^NSString *(NSArray *groups) {
            NSString *block = groups[0];
            NSArray *lines = [block componentsSeparatedByString:@"\n"];
            NSMutableArray *cleaned = [NSMutableArray array];
            for (NSString *line in lines) {
                NSString *stripped = GHStringByReplacingPattern(line, @"^>\\s?", @"");
                [cleaned addObject:stripped];
            }
            return [NSString stringWithFormat:@"<blockquote>%@</blockquote>", [cleaned componentsJoinedByString:@"<br/>"]];
        }];
    step(@"10-цитаты");

    NSArray *lines = [text componentsSeparatedByString:@"\n"];
    NSMutableArray *outputLines = [NSMutableArray array];
    NSMutableArray *currentListItems = [NSMutableArray array];
    BOOL inOrderedList = NO;

    static NSRegularExpression *taskRegex = nil;
    static NSRegularExpression *unorderedRegex = nil;
    static NSRegularExpression *orderedRegex = nil;
    static NSRegularExpression *tableSeparatorRegex = nil;
    static dispatch_once_t listRegexOnceToken;
    dispatch_once(&listRegexOnceToken, ^{
        taskRegex = [NSRegularExpression regularExpressionWithPattern:@"^\\[([ xX])\\]\\s+(.*)$" options:0 error:nil];
        unorderedRegex = [NSRegularExpression regularExpressionWithPattern:@"^[-*+]\\s+(.+)$" options:0 error:nil];
        orderedRegex = [NSRegularExpression regularExpressionWithPattern:@"^\\d+\\.\\s+(.+)$" options:0 error:nil];
        tableSeparatorRegex = [NSRegularExpression regularExpressionWithPattern:@"^\\s*\\|?\\s*:?-{2,}:?\\s*(\\|\\s*:?-{2,}:?\\s*)*\\|?\\s*$" options:0 error:nil];
    });

    void (^flushList)(void) = ^{
        if (currentListItems.count == 0) return;
        NSString *tag = inOrderedList ? @"ol" : @"ul";
        NSMutableString *listHTML = [NSMutableString stringWithFormat:@"<%@>", tag];
        for (NSString *item in currentListItems) {
            NSTextCheckingResult *taskMatch = [taskRegex firstMatchInString:item options:0 range:NSMakeRange(0, item.length)];
            if (taskMatch) {
                BOOL checked = [[item substringWithRange:[taskMatch rangeAtIndex:1]] caseInsensitiveCompare:@"x"] == NSOrderedSame;
                NSString *label = [item substringWithRange:[taskMatch rangeAtIndex:2]];
                [listHTML appendFormat:@"<li class=\"task-list-item\"><input type=\"checkbox\" disabled=\"disabled\"%@/>%@</li>",
                    checked ? @" checked=\"checked\"" : @"", label];
            } else {
                [listHTML appendFormat:@"<li>%@</li>", item];
            }
        }
        [listHTML appendFormat:@"</%@>", tag];
        [outputLines addObject:listHTML];
        [currentListItems removeAllObjects];
    };

    NSUInteger lineIndex = 0;
    while (lineIndex < lines.count) {
        NSString *line = lines[lineIndex];

        BOOL looksLikeTableHeader = [line rangeOfString:@"|"].location != NSNotFound;
        BOOL nextIsSeparator = NO;
        if (looksLikeTableHeader && lineIndex + 1 < lines.count) {
            NSString *nextLine = lines[lineIndex + 1];
            nextIsSeparator = [tableSeparatorRegex firstMatchInString:nextLine options:0 range:NSMakeRange(0, nextLine.length)] != nil
                              && [nextLine rangeOfString:@"-"].location != NSNotFound;
        }

        if (looksLikeTableHeader && nextIsSeparator) {
            flushList();

            NSArray *headerCells = [self tableCellsFromLine:line];
            lineIndex += 2;

            NSMutableArray *rows = [NSMutableArray array];
            while (lineIndex < lines.count && [lines[lineIndex] rangeOfString:@"|"].location != NSNotFound) {
                [rows addObject:[self tableCellsFromLine:lines[lineIndex]]];
                lineIndex++;
            }

            NSString *tableHTML = [self tableMarkupWithHeaderCells:headerCells rows:rows];
            [outputLines addObject:tableHTML];
            continue;
        }

        NSTextCheckingResult *uMatch = [unorderedRegex firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        NSTextCheckingResult *oMatch = [orderedRegex firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];

        if (uMatch) {
            if (inOrderedList) flushList();
            inOrderedList = NO;
            [currentListItems addObject:[line substringWithRange:[uMatch rangeAtIndex:1]]];
        } else if (oMatch) {
            if (!inOrderedList) flushList();
            inOrderedList = YES;
            [currentListItems addObject:[line substringWithRange:[oMatch rangeAtIndex:1]]];
        } else {
            flushList();
            [outputLines addObject:line];
        }

        lineIndex++;
    }
    flushList();
    text = [outputLines componentsJoinedByString:@"\n"];
    step(@"11-списки-таблицы");

    static NSSet *blockTags = nil;
    static NSRegularExpression *leadingTagRegex = nil;
    static NSRegularExpression *htmlPlaceholderRegex = nil;
    static dispatch_once_t blockOnceToken;
    dispatch_once(&blockOnceToken, ^{
        blockTags = [NSSet setWithObjects:
            @"h1", @"h2", @"h3", @"h4", @"h5", @"h6",
            @"p", @"div", @"ul", @"ol", @"li",
            @"table", @"thead", @"tbody", @"tfoot", @"tr", @"td", @"th",
            @"caption", @"colgroup", @"col",
            @"blockquote", @"pre", @"hr", @"details", @"summary",
            @"center", @"figure", @"figcaption", @"section",
            @"header", @"footer", @"nav", @"article", @"aside",
            @"dl", @"dt", @"dd", @"form", nil];
        leadingTagRegex = [NSRegularExpression regularExpressionWithPattern:@"^</?([a-zA-Z][a-zA-Z0-9]*)" options:0 error:nil];
        htmlPlaceholderRegex = [NSRegularExpression regularExpressionWithPattern:@"^\x02HTMLTAG(\\d+)\x03" options:0 error:nil];
    });

    NSArray *blocks = [text componentsSeparatedByString:@"\n\n"];
    NSMutableArray *paragraphs = [NSMutableArray array];
    for (NSString *block in blocks) {
        NSString *trimmed = [block stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (trimmed.length == 0) continue;

        BOOL isBlockTag = [trimmed hasPrefix:@"\x02CODEBLOCK"];
        if (!isBlockTag) {
            NSString *tagCandidate = nil;
            if ([trimmed hasPrefix:@"<"]) {
                tagCandidate = trimmed;
            } else if ([trimmed hasPrefix:@"\x02HTMLTAG"]) {
                NSTextCheckingResult *phMatch = [htmlPlaceholderRegex firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)];
                if (phMatch) {
                    NSUInteger idx = (NSUInteger)[[trimmed substringWithRange:[phMatch rangeAtIndex:1]] integerValue];
                    if (idx < htmlTags.count) tagCandidate = htmlTags[idx];
                }
            }
            if (tagCandidate.length > 0 && leadingTagRegex) {
                NSTextCheckingResult *tagMatch = [leadingTagRegex firstMatchInString:tagCandidate options:0 range:NSMakeRange(0, tagCandidate.length)];
                if (tagMatch) {
                    NSString *tagName = [[tagCandidate substringWithRange:[tagMatch rangeAtIndex:1]] lowercaseString];
                    isBlockTag = [blockTags containsObject:tagName];
                }
            }
        }

        if (isBlockTag) {
            [paragraphs addObject:trimmed];
        } else {
            NSString *withBreaks = [trimmed stringByReplacingOccurrencesOfString:@"\n" withString:@"<br/>"];
            [paragraphs addObject:[NSString stringWithFormat:@"<p>%@</p>", withBreaks]];
        }
    }
    text = [paragraphs componentsJoinedByString:@"\n"];
    step(@"12-абзацы");

    text = GHRestoreMarkdownPlaceholders(text, codeBlocks, inlineCodes, htmlTags);
    step(@"13-восстановление-плейсхолдеров");

    step(@"13d-пропущено-растеризация-бейджиков-отключена");

    text = [self restyleRawHTMLTablesInHTML:text];
    step(@"13e-сырые-html-таблицы");

    return text;
}

+ (NSString *)htmlDocumentFromMarkdown:(NSString *)markdown {
    NSString *body = [self bodyHTMLFromMarkdown:markdown ?: @""];
    return [self htmlDocumentWrappingBody:body];
}

+ (NSString *)htmlDocumentFromMarkdown:(NSString *)markdown pixelWidth:(CGFloat)pixelWidth {
    NSString *body = [self bodyHTMLFromMarkdown:markdown ?: @""];
    return [self htmlDocumentWrappingBody:body pixelWidth:pixelWidth];
}

+ (NSString *)htmlDocumentWrappingBody:(NSString *)bodyHTML {
    return [self htmlDocumentWrappingBody:bodyHTML pixelWidth:0];
}

+ (NSString *)markdownFromBase64Content:(NSString *)base64String {
    static const char table[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    static char reverseTable[128];
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        memset(reverseTable, -1, sizeof(reverseTable));
        for (int i = 0; i < 64; i++) {
            reverseTable[(unsigned char)table[i]] = i;
        }
    });

    const char *input = [base64String cStringUsingEncoding:NSASCIIStringEncoding];
    if (!input) return nil;

    NSUInteger inputLength = strlen(input);
    NSMutableData *output = [NSMutableData dataWithLength:((inputLength * 3) / 4) + 1];
    uint8_t *outBytes = (uint8_t *)output.mutableBytes;
    NSUInteger outLen = 0;

    uint32_t buffer = 0;
    int bitsCollected = 0;

    for (NSUInteger i = 0; i < inputLength; i++) {
        unsigned char c = (unsigned char)input[i];
        if (c >= 128 || reverseTable[c] == -1) {
            continue;
        }

        buffer = (buffer << 6) | reverseTable[c];
        bitsCollected += 6;

        if (bitsCollected >= 8) {
            bitsCollected -= 8;
            outBytes[outLen++] = (uint8_t)((buffer >> bitsCollected) & 0xFF);
        }
    }
    [output setLength:outLen];

    NSString *markdown = [[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding];
    markdown = [markdown stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    return [markdown stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
}

+ (NSDictionary *)cachedRenderedReadmeForKey:(NSString *)key {
    if (key.length == 0) return nil;
    NSString *hashed = GHDiskCacheKey(key);
    NSDictionary *memEntry = [GHRenderedReadmeMemoryCache() objectForKey:hashed];
    if ([memEntry isKindOfClass:[NSDictionary class]]) return memEntry;

    NSString *path = [[GHRenderedReadmeDiskDirectory() stringByAppendingPathComponent:hashed] stringByAppendingPathExtension:@"plist"];
    NSDictionary *diskEntry = [NSDictionary dictionaryWithContentsOfFile:path];
    if ([diskEntry isKindOfClass:[NSDictionary class]]) {
        [GHRenderedReadmeMemoryCache() setObject:diskEntry forKey:hashed];
        GHDiskCacheTouch(path);
        return diskEntry;
    }
    return nil;
}

+ (void)cacheRenderedReadme:(NSDictionary *)entry forKey:(NSString *)key {
    if (![entry isKindOfClass:[NSDictionary class]] || key.length == 0) return;
    NSString *hashed = GHDiskCacheKey(key);
    NSDictionary *snapshot = [entry copy];
    [GHRenderedReadmeMemoryCache() setObject:snapshot forKey:hashed];
    NSString *path = [[GHRenderedReadmeDiskDirectory() stringByAppendingPathComponent:hashed] stringByAppendingPathExtension:@"plist"];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        [snapshot writeToFile:path atomically:YES];
    });
}

+ (void)clearCaches {
    [GHInlineImageMemoryCache() removeAllObjects];
    [GHSignedAttachmentCache() removeAllObjects];
    [GHRenderedReadmeMemoryCache() removeAllObjects];
}

+ (NSDictionary *)signedUserAttachmentURLsForOwner:(NSString *)owner repo:(NSString *)repo {
    if (owner.length == 0 || repo.length == 0) return @{};
    NSString *cacheKey = [NSString stringWithFormat:@"%@/%@", owner, repo];
    NSDictionary *cachedEntry = [GHSignedAttachmentCache() objectForKey:cacheKey];
    if (cachedEntry) {
        NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - [cachedEntry[@"time"] doubleValue];
        if (age >= 0 && age < 300.0) {
            NSDictionary *map = cachedEntry[@"map"];
            if ([map isKindOfClass:[NSDictionary class]]) return map;
        }
    }

    NSString *apiURLString = [NSString stringWithFormat:@"https://api.github.com/repos/%@/%@/readme", owner, repo];
    NSURL *apiURL = [NSURL URLWithString:apiURLString];
    if (!apiURL) return @{};

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:apiURL
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:12.0];
    [request setValue:@"application/vnd.github.html+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"no-cache" forHTTPHeaderField:@"Cache-Control"];
    NSString *token = [GHAuthManager sharedManager].accessToken;
    if (token.length > 0) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    }

    NSURLResponse *response = nil;
    NSError *error = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:&error];
    if (error || data.length == 0) return @{};
    data = GHGunzipDataIfNeeded(data);
    NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (html.length == 0) {
        html = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    }
    if (html.length == 0) return @{};

    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"https://private-user-images\\.githubusercontent\\.com/[^\"]+"
                                                                           options:0
                                                                             error:nil];
    NSRegularExpression *uuidRegex = [NSRegularExpression regularExpressionWithPattern:@"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
                                                                               options:0
                                                                                 error:nil];
    if (!regex || !uuidRegex) return map;

    [regex enumerateMatchesInString:html options:0 range:NSMakeRange(0, html.length)
                         usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        NSString *rawURL = [[html substringWithRange:match.range] stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
        NSTextCheckingResult *uuidMatch = [uuidRegex firstMatchInString:rawURL options:0 range:NSMakeRange(0, rawURL.length)];
        if (!uuidMatch) return;
        NSString *uuid = [[rawURL substringWithRange:uuidMatch.range] lowercaseString];
        if (!map[uuid]) map[uuid] = rawURL;
    }];
    if (map.count > 0) {
        [GHSignedAttachmentCache() setObject:@{@"map": map, @"time": @([NSDate timeIntervalSinceReferenceDate])} forKey:cacheKey];
    }
    return map;
}

+ (NSString *)inlineUserAttachmentImagesInHTML:(NSString *)html
                                     ownerLogin:(NSString *)ownerLogin
                                       repoName:(NSString *)repoName {
    if (html.length == 0 || ownerLogin.length == 0 || repoName.length == 0) return html ?: @"";

    static NSRegularExpression *attachmentImgRegex = nil;
    static dispatch_once_t onceToken;

    html = [self rasterizeRemoteSVGImagesInHTML:html];

    dispatch_once(&onceToken, ^{

        attachmentImgRegex = [NSRegularExpression regularExpressionWithPattern:
            @"\\bsrc=\"(https://(?:github\\.com/user-attachments/assets/"
             "|private-user-images\\.githubusercontent\\.com/"
             "|user-images\\.githubusercontent\\.com/"
             "|data\\.jsdelivr\\.com/)[^\"]+)\""
                                                                        options:0
                                                                          error:nil];
    });
    if (!attachmentImgRegex) return html;

    NSMutableArray *urls = [NSMutableArray array];
    [attachmentImgRegex enumerateMatchesInString:html
                                          options:0
                                            range:NSMakeRange(0, html.length)
                                       usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        NSString *urlString = [html substringWithRange:[match rangeAtIndex:1]];
        if (![urls containsObject:urlString]) [urls addObject:urlString];
    }];
    if (urls.count == 0) return html;

    static const NSUInteger kMaxInlinedImages = 6;
    static const NSUInteger kMaxTotalInlinedBytes = 1500 * 1024;

    NSMutableString *result = [html mutableCopy];
    BOOL preIOS3 = (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0);
    NSRegularExpression *uuidRegex = [NSRegularExpression regularExpressionWithPattern:@"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}"
                                                                               options:0
                                                                                 error:nil];

    NSMutableArray *inlineTargets = [NSMutableArray array];
    for (NSString *urlString in urls) {
        BOOL isBadge = ([urlString rangeOfString:@"jsdelivr.com" options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (isBadge) {
            NSString *badgeURL = [self proxiedImageURLStringForURLString:urlString asBadge:YES];
            if (badgeURL.length > 0) {
                [result replaceOccurrencesOfString:urlString
                                        withString:badgeURL
                                           options:0
                                             range:NSMakeRange(0, result.length)];
            }
            continue;
        }
        if (inlineTargets.count < kMaxInlinedImages) {
            [inlineTargets addObject:urlString];
        }
    }

    NSCache *inlineMemCache = GHInlineImageMemoryCache();
    NSString *inlineDiskDir = GHInlineImageDiskDirectory();
    NSMutableDictionary *fetchedDataURIs = [NSMutableDictionary dictionary];
    NSMutableDictionary *fetchedRawSizes = [NSMutableDictionary dictionary];
    NSMutableDictionary *fetchedSignedFallbacks = [NSMutableDictionary dictionary];
    NSMutableDictionary *fetchedGifCandidates = [NSMutableDictionary dictionary];
    NSMutableDictionary *fetchedFailures = [NSMutableDictionary dictionary];

    NSMutableArray *uncachedTargets = [NSMutableArray array];
    for (NSString *urlString in inlineTargets) {
        NSString *imgCacheKey = GHDiskCacheKey([NSString stringWithFormat:@"%@|%d", urlString, preIOS3 ? 1 : 0]);
        NSString *cachedDataURI = [inlineMemCache objectForKey:imgCacheKey];
        if (!cachedDataURI) {
            NSString *diskPath = [[inlineDiskDir stringByAppendingPathComponent:imgCacheKey] stringByAppendingPathExtension:@"uri"];
            cachedDataURI = [NSString stringWithContentsOfFile:diskPath encoding:NSASCIIStringEncoding error:NULL];
            if (cachedDataURI.length > 0) {
                [inlineMemCache setObject:cachedDataURI forKey:imgCacheKey];
                GHDiskCacheTouch(diskPath);
            }
        }
        if (cachedDataURI.length > 0) {
            fetchedDataURIs[urlString] = cachedDataURI;
            fetchedRawSizes[urlString] = @((cachedDataURI.length * 3) / 4);
        } else {
            [uncachedTargets addObject:urlString];
        }
    }

    if (uncachedTargets.count > 0) {
        NSObject *stateLock = [[NSObject alloc] init];
        __block BOOL wsrvFailed = NO;
        __block NSDictionary *signedByUUID = nil;

        NSOperationQueue *fetchQueue = [[NSOperationQueue alloc] init];
        fetchQueue.maxConcurrentOperationCount = (uncachedTargets.count > 1) ? 3 : 1;

        for (NSString *urlString in uncachedTargets) {
            [fetchQueue addOperationWithBlock:^{
                BOOL isUserAttachment = ([urlString rangeOfString:@"github.com/user-attachments/assets/" options:NSCaseInsensitiveSearch].location != NSNotFound);
                NSMutableArray *candidates = [[self candidateSourceURLStringsForURLString:urlString] mutableCopy];
                NSMutableArray *attemptFailures = [NSMutableArray array];
                NSString *signedFallbackURL = nil;
                NSString *gifCandidateURL = nil;
                NSString *dataURI = nil;
                NSUInteger approxBytes = 0;

                for (NSUInteger ci = 0; ci < candidates.count; ci++) {
                    NSString *candidate = candidates[ci];
                    NSString *candidateHost = [NSURL URLWithString:candidate].host.lowercaseString ?: @"";
                    BOOL isWsrv = [candidateHost isEqualToString:@"wsrv.nl"] || [candidateHost isEqualToString:@"images.weserv.nl"];
                    BOOL skipWsrv = NO;
                    if (isWsrv) {
                        @synchronized (stateLock) { skipWsrv = wsrvFailed; }
                    }
                    if (skipWsrv) continue;

                    NSString *failureReason = nil;
                    NSData *imageData = [self imageDataByFetchingURLString:candidate
                                                                   timeout:(isWsrv ? 4.0 : 15.0)
                                                             failureReason:&failureReason];

                    if (imageData.length == 0) {
                        if (isWsrv) {
                            @synchronized (stateLock) { wsrvFailed = YES; }
                        }
                        [attemptFailures addObject:[NSString stringWithFormat:@"%@ — %@",
                                                    candidateHost.length > 0 ? candidateHost : candidate,
                                                    failureReason ?: @"нет данных"]];
                        // Lazily try GitHub API signed URL only after all direct/proxy candidates fail (e.g. private repo).
                        if (ci + 1 == candidates.count && isUserAttachment) {
                            NSDictionary *resolvedMap = nil;
                            @synchronized (stateLock) {
                                if (signedByUUID == nil) {
                                    signedByUUID = [self signedUserAttachmentURLsForOwner:ownerLogin repo:repoName] ?: @{};
                                }
                                resolvedMap = signedByUUID;
                            }
                            if (uuidRegex && resolvedMap.count > 0) {
                                NSTextCheckingResult *uuidMatch = [uuidRegex firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
                                if (uuidMatch) {
                                    NSString *su = resolvedMap[[[urlString substringWithRange:uuidMatch.range] lowercaseString]];
                                    if (su.length > 0) {
                                        signedFallbackURL = su;
                                        [candidates addObject:su];
                                    }
                                }
                            }
                        }
                        continue;
                    }

                    const unsigned char *rawBytes = (const unsigned char *)imageData.bytes;
                    BOOL isJPEG = (imageData.length >= 4 && rawBytes[0] == 0xFF && rawBytes[1] == 0xD8);
                    BOOL gif = imageData.length >= 6 && (memcmp(rawBytes, "GIF87a", 6) == 0 ||
                                                         memcmp(rawBytes, "GIF89a", 6) == 0);
                    NSData *compressed = nil;
                    NSString *mimeType = nil;
                    if (isWsrv && isJPEG && imageData.length <= (preIOS3 ? 48 * 1024 : 160 * 1024)) {
                        compressed = imageData;
                        mimeType = @"image/jpeg";
                    } else if (gif && (!preIOS3 || imageData.length <= 48 * 1024)) {
                        compressed = imageData;
                        mimeType = @"image/gif";
                        gifCandidateURL = candidate;
                    } else if (preIOS3) {
                        compressed = [self downscaledImageDataFromImageData:imageData
                                                                     asPNG:NO
                                                                  maxWidth:300.0
                                                                   quality:0.72];
                        if (compressed.length > 48 * 1024) {
                            NSData *smaller = [self downscaledImageDataFromImageData:compressed
                                                                               asPNG:NO
                                                                            maxWidth:240.0
                                                                             quality:0.55];
                            if (smaller.length > 0) compressed = smaller;
                        }
                        mimeType = @"image/jpeg";
                    } else {
                        compressed = [self downscaledImageDataFromImageData:imageData
                                                                     asPNG:NO
                                                                  maxWidth:640.0
                                                                   quality:0.6];
                        mimeType = @"image/jpeg";
                    }
                    if (compressed.length == 0) {
                        [attemptFailures addObject:[NSString stringWithFormat:@"%@ — не удалось разобрать как картинку (%lu Б)",
                                                    candidateHost.length > 0 ? candidateHost : candidate,
                                                    (unsigned long)imageData.length]];
                        continue;
                    }

                    NSString *base64 = [self base64StringFromData:compressed];
                    if (base64.length == 0) break;
                    dataURI = [NSString stringWithFormat:@"data:%@;base64,%@", mimeType, base64];
                    approxBytes = compressed.length;
                    break;
                }

                if (dataURI.length > 0) {
                    NSString *imgCacheKey = GHDiskCacheKey([NSString stringWithFormat:@"%@|%d", urlString, preIOS3 ? 1 : 0]);
                    [inlineMemCache setObject:dataURI forKey:imgCacheKey];
                    NSString *diskPath = [[inlineDiskDir stringByAppendingPathComponent:imgCacheKey] stringByAppendingPathExtension:@"uri"];
                    NSString *dataURICopy = [dataURI copy];
                    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                        [dataURICopy writeToFile:diskPath atomically:YES encoding:NSASCIIStringEncoding error:NULL];
                    });
                }

                @synchronized (stateLock) {
                    if (dataURI.length > 0) {
                        fetchedDataURIs[urlString] = dataURI;
                        fetchedRawSizes[urlString] = @(approxBytes);
                    }
                    if (gifCandidateURL.length > 0) {
                        fetchedGifCandidates[urlString] = gifCandidateURL;
                    }
                    if (signedFallbackURL.length > 0) {
                        fetchedSignedFallbacks[urlString] = signedFallbackURL;
                    }
                    if (attemptFailures.count > 0) {
                        fetchedFailures[urlString] = attemptFailures;
                    }
                }
            }];
        }
        [fetchQueue waitUntilAllOperationsAreFinished];
    }

    NSUInteger inlinedCount = 0;
    NSUInteger inlinedBytes = 0;
    NSMutableArray *diagnostics = [NSMutableArray array];

    for (NSString *urlString in urls) {
        BOOL isBadge = ([urlString rangeOfString:@"jsdelivr.com" options:NSCaseInsensitiveSearch].location != NSNotFound);
        if (isBadge) continue;

        NSString *replacement = nil;
        if (inlinedCount < kMaxInlinedImages && inlinedBytes < kMaxTotalInlinedBytes) {
            NSString *dataURI = fetchedDataURIs[urlString];
            NSUInteger approxBytes = [fetchedRawSizes[urlString] unsignedIntegerValue];
            if (dataURI.length > 0) {
                if ((inlinedBytes + approxBytes) <= kMaxTotalInlinedBytes) {
                    replacement = dataURI;
                    inlinedCount += 1;
                    inlinedBytes += approxBytes;
                } else {
                    NSString *gifURL = fetchedGifCandidates[urlString];
                    if (gifURL.length > 0) replacement = [self escapeHTMLAttribute:gifURL];
                }
            }
        }

        if (replacement.length == 0) {
            NSArray *failures = fetchedFailures[urlString];
            if (failures.count > 0) [diagnostics addObjectsFromArray:failures];
            NSString *signedFallbackURL = fetchedSignedFallbacks[urlString];
            replacement = signedFallbackURL.length > 0 ? signedFallbackURL : [self proxiedImageURLStringForURLString:urlString];
        }

        if (replacement.length == 0) continue;
        [result replaceOccurrencesOfString:[NSString stringWithFormat:@"src=\"%@\"", urlString]
                                 withString:[NSString stringWithFormat:@"src=\"%@\"", [self escapeHTMLAttribute:replacement]]
                                    options:0
                                      range:NSMakeRange(0, result.length)];
    }

    if (diagnostics.count > 0) {
        NSMutableString *diagBlock = [NSMutableString string];
        [diagBlock appendString:@"<div style=\"margin:16px 0;padding:10px;border:1px solid #b34;"
                                 "-webkit-border-radius:6px;border-radius:6px;font-size:12px;line-height:1.5;opacity:0.85\">"];
        [diagBlock appendString:@"<b>Картинки: не удалось загрузить</b><br/>"];
        for (NSString *line in diagnostics) {
            [diagBlock appendFormat:@"%@<br/>", [self escapeHTML:line]];
        }
        [diagBlock appendString:@"</div>"];
        [result appendString:diagBlock];
    }

    return result;
}

+ (NSArray *)candidateSourceURLStringsForURLString:(NSString *)urlString {
    if (urlString.length == 0) return @[];

    NSMutableArray *candidates = [NSMutableArray array];
    NSString *escaped = [urlString stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];

    escaped = [escaped stringByReplacingOccurrencesOfString:@"&" withString:@"%26"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"?" withString:@"%3F"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"=" withString:@"%3D"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"/" withString:@"%2F"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@":" withString:@"%3A"];

    if (escaped.length > 0) {
        if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
            [candidates addObject:[NSString stringWithFormat:@"https://wsrv.nl/?w=300&we&output=jpg&q=75&url=%@", escaped]];
            [candidates addObject:[NSString stringWithFormat:@"https://images.weserv.nl/?w=300&we&output=jpg&q=75&url=%@", escaped]];
        } else {
            [candidates addObject:[NSString stringWithFormat:@"https://wsrv.nl/?w=640&we&output=jpg&url=%@", escaped]];
            [candidates addObject:[NSString stringWithFormat:@"https://images.weserv.nl/?w=640&we&output=jpg&url=%@", escaped]];
        }
    }
    [candidates addObject:urlString];

    return candidates;
}

+ (NSData *)imageDataByFetchingURLString:(NSString *)urlString
                          failureReason:(NSString **)failureReason {
    return [self imageDataByFetchingURLString:urlString timeout:12.0 failureReason:failureReason];
}

+ (NSData *)imageDataByFetchingURLString:(NSString *)urlString
                                timeout:(NSTimeInterval)timeout
                          failureReason:(NSString **)failureReason {
    if (urlString.length == 0) return nil;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) {
        if (failureReason) *failureReason = @"некорректный адрес";
        return nil;
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                          cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                      timeoutInterval:timeout];
    request.HTTPMethod = @"GET";
    [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 6_0 like Mac OS X) AppleWebKit/536.26 (KHTML, like Gecko) Version/6.0 Mobile/10A5376e Safari/8536.25"
   forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://github.com/" forHTTPHeaderField:@"Referer"];
    [request setValue:@"image/png,image/jpeg,image/gif,image/webp" forHTTPHeaderField:@"Accept"];

    NSURLResponse *response = nil;
    NSError *error = nil;
    NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:&error];

    if (error || data.length == 0) {

        NSString *reason = error ? [NSString stringWithFormat:@"%@ (код %ld)",
                                    error.localizedDescription ?: @"ошибка сети",
                                    (long)error.code]
                                 : @"пустой ответ";
        if (failureReason) *failureReason = reason;
        return nil;
    }

    if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
        NSInteger statusCode = [(NSHTTPURLResponse *)response statusCode];
        if (statusCode < 200 || statusCode >= 300) {
            if (failureReason) *failureReason = [NSString stringWithFormat:@"HTTP %ld", (long)statusCode];
            return nil;
        }
    }

    return data;
}

+ (NSData *)downscaledJPEGDataFromImageData:(NSData *)imageData {
    return [self downscaledImageDataFromImageData:imageData asPNG:NO maxWidth:640.0 quality:0.6];
}

+ (NSData *)downscaledImageDataFromImageData:(NSData *)imageData asPNG:(BOOL)asPNG maxWidth:(CGFloat)maxWidth {
    return [self downscaledImageDataFromImageData:imageData asPNG:asPNG maxWidth:maxWidth quality:0.6];
}

+ (NSData *)downscaledImageDataFromImageData:(NSData *)imageData asPNG:(BOOL)asPNG maxWidth:(CGFloat)maxWidth quality:(CGFloat)quality {
    if (imageData.length == 0) return nil;

    if (imageData.length >= 8) {
        static const uint8_t kPNGSig[8] = {0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A};
        BOOL preIOS3 = (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0);
        if (memcmp(imageData.bytes, kPNGSig, 8) == 0 && (preIOS3 || imageData.length > 256 * 1024)) {
            NSData *streamed = GHStreamingDownscalePNGData(imageData, asPNG, maxWidth, quality);
            if (streamed.length > 0) return streamed;
        }
    }

    __block NSData *result = nil;
    GHLegacyPerformUIKitDrawing(^{
        @autoreleasepool {
            result = [self unsafeDownscaledImageDataFromImageData:imageData asPNG:asPNG maxWidth:maxWidth quality:quality];
        }
    });
    return result;
}

typedef const void *GHImageSourceRef;
static GHImageSourceRef (*gh_CGImageSourceCreateWithData)(CFDataRef, CFDictionaryRef);
static CGImageRef (*gh_CGImageSourceCreateThumbnailAtIndex)(GHImageSourceRef, size_t, CFDictionaryRef);
static CFStringRef gh_kCGImageSourceCreateThumbnailFromImageAlways;
static CFStringRef gh_kCGImageSourceThumbnailMaxPixelSize;
static CFStringRef gh_kCGImageSourceCreateThumbnailWithTransform;

static BOOL GHLoadImageIO(void) {
    static int state = 0;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/Frameworks/ImageIO.framework/ImageIO", RTLD_LAZY);
        if (!handle) handle = dlopen("/System/Library/PrivateFrameworks/ImageIO.framework/ImageIO", RTLD_LAZY);
        if (!handle) handle = RTLD_DEFAULT;
        gh_CGImageSourceCreateWithData = dlsym(handle, "CGImageSourceCreateWithData");
        gh_CGImageSourceCreateThumbnailAtIndex = dlsym(handle, "CGImageSourceCreateThumbnailAtIndex");
        CFStringRef *always = dlsym(handle, "kCGImageSourceCreateThumbnailFromImageAlways");
        CFStringRef *maxSize = dlsym(handle, "kCGImageSourceThumbnailMaxPixelSize");
        CFStringRef *withTransform = dlsym(handle, "kCGImageSourceCreateThumbnailWithTransform");
        gh_kCGImageSourceCreateThumbnailFromImageAlways = always ? *always : NULL;
        gh_kCGImageSourceThumbnailMaxPixelSize = maxSize ? *maxSize : NULL;
        gh_kCGImageSourceCreateThumbnailWithTransform = withTransform ? *withTransform : NULL;
        state = (gh_CGImageSourceCreateWithData && gh_CGImageSourceCreateThumbnailAtIndex &&
                 gh_kCGImageSourceCreateThumbnailFromImageAlways && gh_kCGImageSourceThumbnailMaxPixelSize) ? 1 : 2;
    });
    return state == 1;
}

+ (UIImage *)thumbnailImageFromData:(NSData *)imageData maxPixelSize:(CGFloat)maxPixelSize {
    if (imageData.length == 0 || maxPixelSize <= 0 || !GHLoadImageIO()) return nil;
    GHImageSourceRef source = gh_CGImageSourceCreateWithData((__bridge CFDataRef)imageData, NULL);
    if (!source) return nil;
    NSMutableDictionary *options = [NSMutableDictionary dictionaryWithObjectsAndKeys:
        @YES, (__bridge NSString *)gh_kCGImageSourceCreateThumbnailFromImageAlways,
        @((NSInteger)ceil(maxPixelSize)), (__bridge NSString *)gh_kCGImageSourceThumbnailMaxPixelSize,
        nil];
    if (gh_kCGImageSourceCreateThumbnailWithTransform != NULL) {
        options[(__bridge NSString *)gh_kCGImageSourceCreateThumbnailWithTransform] = @YES;
    }
    CGImageRef thumb = gh_CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
    CFRelease(source);
    if (!thumb) return nil;
    UIImage *result = [UIImage imageWithCGImage:thumb];
    CGImageRelease(thumb);
    return result;
}

+ (NSData *)unsafeDownscaledImageDataFromImageData:(NSData *)imageData asPNG:(BOOL)asPNG maxWidth:(CGFloat)maxWidth quality:(CGFloat)quality {
    UIImage *image = [self thumbnailImageFromData:imageData maxPixelSize:maxWidth];
    if (image == nil) {
        image = [UIImage imageWithData:imageData];
    }
    if (image == nil || image.size.width <= 0 || image.size.height <= 0) return nil;

    CGSize targetSize = image.size;
    if (targetSize.width > maxWidth) {
        targetSize = CGSizeMake(maxWidth, floorf(image.size.height * (maxWidth / image.size.width)));
    }
    if (targetSize.width < 1.0) targetSize.width = 1.0;
    if (targetSize.height < 1.0) targetSize.height = 1.0;

    UIGraphicsBeginImageContextWithOptions(targetSize, !asPNG, 1.0);
    if (!asPNG) {
        [GHWebViewBackgroundColor() setFill];
        UIRectFill(CGRectMake(0, 0, targetSize.width, targetSize.height));
    }
    [image drawInRect:CGRectMake(0, 0, targetSize.width, targetSize.height)];
    UIImage *resized = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (resized == nil) return nil;
    return asPNG ? UIImagePNGRepresentation(resized) : UIImageJPEGRepresentation(resized, quality);
}

+ (NSString *)base64StringFromData:(NSData *)data {
    if (data.length == 0) return nil;
    static const char table[] =
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

    const unsigned char *input = (const unsigned char *)data.bytes;
    NSUInteger length = data.length;

    NSMutableData *output = [NSMutableData dataWithLength:((length + 2) / 3) * 4];
    char *out = (char *)output.mutableBytes;

    NSUInteger i = 0, j = 0;
    while (i + 2 < length) {
        out[j++] = table[(input[i] >> 2) & 0x3F];
        out[j++] = table[((input[i] & 0x3) << 4) | ((input[i + 1] >> 4) & 0xF)];
        out[j++] = table[((input[i + 1] & 0xF) << 2) | ((input[i + 2] >> 6) & 0x3)];
        out[j++] = table[input[i + 2] & 0x3F];
        i += 3;
    }

    if (i < length) {
        out[j++] = table[(input[i] >> 2) & 0x3F];
        if (i + 1 < length) {
            out[j++] = table[((input[i] & 0x3) << 4) | ((input[i + 1] >> 4) & 0xF)];
            out[j++] = table[(input[i + 1] & 0xF) << 2];
            out[j++] = '=';
        } else {
            out[j++] = table[(input[i] & 0x3) << 4];
            out[j++] = '=';
            out[j++] = '=';
        }
    }

    return [[NSString alloc] initWithBytes:output.bytes length:j encoding:NSASCIIStringEncoding];
}

+ (NSString *)resolvedFinalURLStringForPossibleRedirectURLString:(NSString *)urlString {
    if (urlString.length == 0) return urlString;
    if ([urlString rangeOfString:@"github.com/user-attachments/assets/" options:NSCaseInsensitiveSearch].location == NSNotFound) {
        return urlString;
    }

    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return urlString;

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                             cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                         timeoutInterval:8.0];

    request.HTTPMethod = @"GET";

    [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 6_0 like Mac OS X) AppleWebKit/536.26 (KHTML, like Gecko) Version/6.0 Mobile/10A5376e Safari/8536.25"
    forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"https://github.com/" forHTTPHeaderField:@"Referer"];

    NSURLResponse *response = nil;
    NSError *error = nil;

    [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:&error];

    if (error || response.URL == nil) {

        return urlString;
    }
    return response.URL.absoluteString;
}

+ (NSString *)rasterizeRemoteSVGImagesInHTML:(NSString *)html {
    if (html.length == 0) return html;

    static NSRegularExpression *svgImgRegex = nil;
    static dispatch_once_t svgOnceToken;
    dispatch_once(&svgOnceToken, ^{

        svgImgRegex = [NSRegularExpression regularExpressionWithPattern:
            @"\\bsrc=\"(https?://[^\"]+?\\.svg(?:\\?[^\"]*)?)\""
                                                                options:NSRegularExpressionCaseInsensitive
                                                                  error:nil];
    });
    if (!svgImgRegex) return html;

    NSMutableArray *urls = [NSMutableArray array];
    [svgImgRegex enumerateMatchesInString:html
                                  options:0
                                    range:NSMakeRange(0, html.length)
                               usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        if (match.numberOfRanges < 2) return;
        NSString *url = [html substringWithRange:[match rangeAtIndex:1]];

        if ([[[NSURL URLWithString:url] host] caseInsensitiveCompare:@"raw.githubusercontent.com"] == NSOrderedSame) return;
        NSArray *skipHosts = @[@"shields.io", @"deepwiki.com", @"starchart.cc", @"badgen.net"];
        for (NSString *host in skipHosts) {
            if ([url rangeOfString:host options:NSCaseInsensitiveSearch].location != NSNotFound) return;
        }

        if (![urls containsObject:url]) [urls addObject:url];
    }];

    if (urls.count == 0) return html;

    NSMutableString *result = [html mutableCopy];
    for (NSString *urlString in urls) {
        NSString *proxied = [self proxiedImageURLStringForURLString:urlString];
        if (proxied.length == 0) continue;

        proxied = [proxied stringByReplacingOccurrencesOfString:@"&output=jpg" withString:@"&output=png"];
        if ([proxied rangeOfString:@"&output=png"].location == NSNotFound) {
            proxied = [proxied stringByAppendingString:@"&output=png"];
        }
        [result replaceOccurrencesOfString:urlString
                                withString:proxied
                                   options:0
                                     range:NSMakeRange(0, result.length)];
    }
    return result;
}

+ (NSString *)downscaleRemoteImagesInHTML:(NSString *)html {
    if (html.length == 0) return html ?: @"";

    static NSRegularExpression *imgTagRegex = nil;
    static NSRegularExpression *imgDimAttrRegex = nil;
    static dispatch_once_t imgOnceToken;
    dispatch_once(&imgOnceToken, ^{
        imgTagRegex = [NSRegularExpression regularExpressionWithPattern:@"<img\\b[^>]*>"
                                                                options:NSRegularExpressionCaseInsensitive
                                                                  error:nil];
        imgDimAttrRegex = [NSRegularExpression regularExpressionWithPattern:@"\\s+(?:width|height)\\s*=\\s*(?:\"[^\"]*\"|'[^']*'|[^\\s>]+)"
                                                                    options:NSRegularExpressionCaseInsensitive
                                                                      error:nil];
    });
    if (!imgTagRegex) return html;

    NSArray *skippedHosts = @[@"wsrv.nl", @"weserv.nl", @"avatars.githubusercontent.com", @"shields.io",
                              @"badgen.net", @"deepwiki.com", @"starchart.cc", @"jsdelivr.com",
                              @"githubassets.com"];

    NSMutableString *result = [NSMutableString stringWithCapacity:html.length];
    __block NSUInteger lastLocation = 0;
    [imgTagRegex enumerateMatchesInString:html options:0 range:NSMakeRange(0, html.length)
                               usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        NSString *tag = [html substringWithRange:match.range];
        NSString *urlString = [self attribute:@"src" inTag:tag];
        if (urlString.length == 0) return;
        NSString *decoded = [urlString stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
        NSURL *url = [NSURL URLWithString:decoded];
        NSString *host = url.host.lowercaseString ?: @"";
        NSString *path = url.path.lowercaseString ?: @"";

        BOOL skip = url == nil || [path hasSuffix:@".svg"] || [path hasSuffix:@".gif"];
        for (NSString *skippedHost in skippedHosts) {
            if ([host hasSuffix:skippedHost]) skip = YES;
        }
        if ([host isEqualToString:@"github.com"] && [path hasSuffix:@".png"] && [url.query rangeOfString:@"size="].location != NSNotFound) skip = YES;

        NSString *proxied = skip ? nil : [self proxiedImageURLStringForURLString:decoded];
        if (proxied.length == 0) return;

        NSString *newTag = [tag stringByReplacingOccurrencesOfString:urlString withString:[self escapeHTMLAttribute:proxied]];
        if (imgDimAttrRegex) {
            newTag = [imgDimAttrRegex stringByReplacingMatchesInString:newTag options:0 range:NSMakeRange(0, newTag.length) withTemplate:@""];
        }
        [result appendString:[html substringWithRange:NSMakeRange(lastLocation, match.range.location - lastLocation)]];
        [result appendString:newTag];
        lastLocation = NSMaxRange(match.range);
    }];
    if (lastLocation == 0) return html;
    [result appendString:[html substringFromIndex:lastLocation]];
    return result;
}

+ (NSString *)proxiedImageURLStringForURLString:(NSString *)urlString {
    return [self proxiedImageURLStringForURLString:urlString asBadge:NO];
}

+ (NSString *)proxiedImageURLStringForURLString:(NSString *)urlString asBadge:(BOOL)isBadge {
    if (urlString.length == 0) return nil;

    CFStringRef escaped = CFURLCreateStringByAddingPercentEscapes(
        NULL,
        (__bridge CFStringRef)urlString,
        NULL,
        CFSTR(":/?#[]@!$&'()*+,;="),
        kCFStringEncodingUTF8);
    if (!escaped) return nil;
    NSString *encodedTarget = (__bridge_transfer NSString *)escaped;

    if (isBadge) {
        return [NSString stringWithFormat:@"https://wsrv.nl/?h=40&we&_badge=1&url=%@", encodedTarget];
    }
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        return [NSString stringWithFormat:@"https://wsrv.nl/?w=480&we&output=png&url=%@", encodedTarget];
    }
    return [NSString stringWithFormat:@"https://wsrv.nl/?w=640&we&output=jpg&url=%@", encodedTarget];
}

+ (NSString *)attribute:(NSString *)name inTag:(NSString *)tag {
    NSString *pattern = [NSString stringWithFormat:@"\\s%@\\s*=\\s*([\"'])(.*?)\\1", name];
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern
        options:NSRegularExpressionCaseInsensitive error:NULL];
    NSTextCheckingResult *match = [regex firstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
    return match ? [tag substringWithRange:[match rangeAtIndex:2]] : nil;
}

+ (NSString *)htmlBySelectingPictureSources:(NSString *)html dark:(BOOL)dark {
    if ([html rangeOfString:@"<picture" options:NSCaseInsensitiveSearch].location == NSNotFound) return html;
    return [self replaceMatchesInString:html pattern:@"<picture\\b[^>]*>(.*?)</picture\\s*>"
        options:NSRegularExpressionCaseInsensitive | NSRegularExpressionDotMatchesLineSeparators transform:^NSString *(NSArray *groups) {
        NSString *content = groups[0];
        NSRegularExpression *tags = [NSRegularExpression regularExpressionWithPattern:@"<(source|img)\\b[^>]*>"
            options:NSRegularExpressionCaseInsensitive error:NULL];
        NSString *image = nil;
        NSString *lightSource = nil;
        NSString *darkSource = nil;
        for (NSTextCheckingResult *match in [tags matchesInString:content options:0 range:NSMakeRange(0, content.length)]) {
            NSString *tag = [content substringWithRange:match.range];
            if ([[content substringWithRange:[match rangeAtIndex:1]] caseInsensitiveCompare:@"img"] == NSOrderedSame) {
                image = tag;
                break;
            }
            NSString *media = [[self attribute:@"media" inTag:tag].lowercaseString
                stringByReplacingOccurrencesOfString:@" " withString:@""];
            NSString *srcset = [self attribute:@"srcset" inTag:tag];
            if (!media.length || !srcset.length) continue;
            NSCharacterSet *whitespace = [NSCharacterSet whitespaceAndNewlineCharacterSet];
            NSString *candidate = [[[srcset componentsSeparatedByString:@","] firstObject] stringByTrimmingCharactersInSet:whitespace];
            NSString *url = [[candidate componentsSeparatedByCharactersInSet:whitespace] firstObject];
            if (!url.length || [url hasPrefix:@"data:"]) continue;
            if ([media rangeOfString:@"prefers-color-scheme:dark"].location != NSNotFound && !darkSource) darkSource = url;
            if ([media rangeOfString:@"prefers-color-scheme:light"].location != NSNotFound && !lightSource) lightSource = url;
        }
        if (!image || (!darkSource && !lightSource)) return [NSString stringWithFormat:@"<picture>%@</picture>", content];
        NSString *fallback = [self attribute:@"src" inTag:image];
        NSString *lightURL = lightSource ?: fallback;
        NSString *darkURL = darkSource ?: fallback;
        if (!lightURL.length || !darkURL.length) return image;
        // The values originated in HTML attributes. Preserve existing entities and escape either quote style.
        lightURL = [lightURL stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
        darkURL = [darkURL stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
        NSString *attributes = [NSString stringWithFormat:@" src=\"%@\" data-gh-picture-light=\"%@\" data-gh-picture-dark=\"%@\"",
            dark ? darkURL : lightURL, lightURL, darkURL];
        NSRegularExpression *imageSources = [NSRegularExpression regularExpressionWithPattern:@"\\s(?:src|srcset)\\s*=\\s*([\"'])(.*?)\\1"
            options:NSRegularExpressionCaseInsensitive error:NULL];
        image = [imageSources stringByReplacingMatchesInString:image options:0 range:NSMakeRange(0, image.length) withTemplate:@""];
        return [image stringByReplacingCharactersInRange:NSMakeRange(4, 0) withString:attributes];
    }];
}

+ (NSString *)htmlDocumentWrappingBody:(NSString *)bodyHTML pixelWidth:(CGFloat)pixelWidth {
    return [self htmlDocumentWrappingBody:bodyHTML pixelWidth:pixelWidth imageScript:@""];
}

+ (NSString *)profileBodyByResolvingStatsImages:(NSString *)body login:(NSString *)login {
    if (!body.length || [body rangeOfString:@"https://github-readme-stats-fast.vercel.app/"].location == NSNotFound) return body;
    if ([login rangeOfString:@"^[A-Za-z0-9-]+$" options:NSRegularExpressionSearch].location == NSNotFound) return body;

    NSURL *profileURL = [NSURL URLWithString:[@"https://github.com/" stringByAppendingString:login]];
    NSURLRequest *request = [NSURLRequest requestWithURL:profileURL cachePolicy:NSURLRequestUseProtocolCachePolicy timeoutInterval:6];
    NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:NULL error:NULL];
    if (!data.length) return body;
    NSString *profile = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!profile.length) return body;

    // GitHub signs the image proxy URL and includes the exact original URL as hex.
    NSRegularExpression *camo = GHMarkdownRegex(@"https://camo\\.githubusercontent\\.com/[0-9a-f]{64}/([0-9a-f]+)", 0);
    NSMutableDictionary *proxyURLs = [NSMutableDictionary dictionary];
    [camo enumerateMatchesInString:profile options:0 range:NSMakeRange(0, profile.length)
        usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
            proxyURLs[[profile substringWithRange:[match rangeAtIndex:1]]] = [profile substringWithRange:match.range];
        }];
    if (!proxyURLs.count) return body;

    return [self replaceMatchesInString:body pattern:@"(https://github-readme-stats-fast\\.vercel\\.app/[^\"'<>\\s]+)" options:0
        transform:^NSString *(NSArray *groups) {
            NSString *url = [groups[0] stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
            NSData *bytes = [url dataUsingEncoding:NSUTF8StringEncoding];
            const unsigned char *characters = bytes.bytes;
            NSMutableString *hex = [NSMutableString stringWithCapacity:bytes.length * 2];
            for (NSUInteger index = 0; index < bytes.length; index++) [hex appendFormat:@"%02x", characters[index]];
            return proxyURLs[hex] ?: groups[0];
        }];
}

+ (NSString *)readmePreviewBodyWithFullLink:(NSString *)body {
    return [NSString stringWithFormat:@"<div class=\"readme-clip\">%@</div>"
        "<a href=\"app://readme-full\" class=\"show-more\">%@<span class=\"show-more-chev\"></span></a>",
        body, [self escapeHTML:GHL(@"Открыть README полностью")]];
}

+ (NSString *)htmlDocumentForProfileReadmeBody:(NSString *)bodyHTML pixelWidth:(CGFloat)pixelWidth {
    return [self htmlDocumentWrappingBody:bodyHTML pixelWidth:pixelWidth imageScript:[GHLegacySVGURLProtocol bitmapOverlayScript]];
}

+ (NSString *)htmlDocumentWrappingBody:(NSString *)bodyHTML pixelWidth:(CGFloat)pixelWidth imageScript:(NSString *)imageScript {
    NSString *viewportWidth = (pixelWidth > 0)
        ? [NSString stringWithFormat:@"%.0f", pixelWidth]
        : @"device-width";

    NSString *css =

        @"*{-webkit-box-sizing:border-box;box-sizing:border-box;}"

        "html,body{max-width:100%;}"
        "body{font-family:-apple-system,Helvetica;font-size:15px;line-height:1.45;color:#000;margin:0;padding:12px 16px 16px 16px;word-wrap:break-word;overflow-wrap:break-word;}"

        "#readme-root{overflow-x:hidden;max-width:100%;}"
        "h1,h2,h3,h4,h5,h6{font-weight:bold;margin:14px 0 6px;line-height:1.25;}"
        "h1{font-size:22px;border-bottom:1px solid #ddd;padding-bottom:4px;}"
        "h2{font-size:19px;border-bottom:1px solid #eee;padding-bottom:3px;}"
        "h3{font-size:17px;}"
        "p{margin:8px 0;}"
        "a{color:#0366d6;text-decoration:none;word-wrap:break-word;overflow-wrap:break-word;}"
        "code{background:#f2f2f2;padding:1px 4px;-webkit-border-radius:3px;border-radius:3px;font-family:Menlo,'Courier New',monospace;font-size:13px;word-wrap:break-word;overflow-wrap:break-word;}"
        "pre{background:#f6f8fa;padding:10px;-webkit-border-radius:5px;border-radius:5px;overflow-x:auto;max-width:100%;box-sizing:border-box;}"

        "pre code{background:transparent;padding:0;white-space:pre-wrap;word-wrap:break-word;overflow-wrap:break-word;word-break:break-word;}"
        "blockquote{border-left:3px solid #ddd;margin:8px 0;padding:2px 12px;color:#555;}"
        "ul,ol{margin:6px 0;padding-left:22px;}"
        "li{margin:3px 0;word-wrap:break-word;overflow-wrap:break-word;}"

        "li.task-list-item{list-style:none;margin-left:-18px;}"
        "li.task-list-item input{margin-right:6px;vertical-align:middle;}"
        "img{max-width:100%;height:auto !important;}"

        "img[src*=\"_badge=1\"]{height:20px;width:auto;max-width:100%;}"
        "hr{border:none;border-top:1px solid #ddd;margin:14px 0;}"

        "table{border-collapse:collapse;margin:10px 0;font-size:14px;box-sizing:border-box;}"
        ".table-scroll{overflow-x:auto;overflow-y:hidden;position:relative;width:100%;max-width:100%;margin:10px 0;-webkit-overflow-scrolling:touch;}"
        ".table-scroll-inner{display:block;position:relative;left:0px;min-width:100%;}"
        ".table-scroll table{margin:0;width:auto;min-width:100%;}"
        ".gh-tbar{display:block;margin:-4px 0 10px;height:24px;line-height:24px;font-size:13px;user-select:none;-webkit-user-select:none;}"
        ".gh-tbtn{display:inline-block;width:30px;height:22px;line-height:20px;text-align:center;border:1px solid #bbb;background:#f2f2f2;color:#333;font-weight:bold;text-decoration:none;vertical-align:middle;-webkit-border-radius:4px;cursor:pointer;}"
        ".gh-ttrack{display:inline-block;position:relative;height:6px;margin:0 8px;background:#e2e2e2;vertical-align:middle;-webkit-border-radius:3px;overflow:hidden;}"
        ".gh-tthumb{display:block;position:relative;left:0px;height:6px;background:#888;-webkit-border-radius:3px;}"

        ".table-scroll th,.table-scroll td{min-width:110px;vertical-align:top;}"

        ".table-stack{margin:10px 0;}"
        ".table-stack-row{border:1px solid #ddd;-webkit-border-radius:6px;border-radius:6px;padding:8px 10px;margin:0 0 8px;}"
        ".table-stack-cell{padding:4px 0;}"
        ".table-stack-cell:not(:last-child){border-bottom:1px solid #eee;}"
        ".table-stack-label{display:block;font-size:11px;text-transform:uppercase;"
        "letter-spacing:0.03em;color:#888;margin-bottom:2px;}"

        "th,td{border:1px solid #ddd;padding:6px 8px;text-align:left;word-wrap:break-word;overflow-wrap:break-word;box-sizing:border-box;}"
        "th{background:#f6f8fa;font-weight:bold;}"

        ".show-more{display:block;width:100%;min-height:44px;line-height:20px;padding:11px 28px;margin:6px 0 4px;text-align:center;"
        "color:#408cff !important;font-size:15px;font-weight:bold;text-decoration:none;"
        "-webkit-border-radius:12px;border-radius:12px;border:1px solid #d9d9d9;background:#fff;-webkit-tap-highlight-color:rgba(0,122,255,0.15);}"
        ".show-more-chev{display:inline-block;width:6px;height:6px;margin:0 2px 0 7px;vertical-align:1px;"
        "border-top:2px solid #408cff;border-right:2px solid #408cff;-webkit-transform:rotate(45deg);}"

        ".readme-clip{max-height:280px;overflow:hidden;position:relative;}"

        ".readme-clip::after{content:'';position:absolute;left:0;right:0;bottom:0;height:72px;pointer-events:none;"
        "background:-webkit-gradient(linear,left top,left bottom,from(rgba(255,255,255,0)),to(rgba(255,255,255,1)));"
        "background:-webkit-linear-gradient(top,rgba(255,255,255,0),rgba(255,255,255,1));}"
        ".readme-loading{padding:10px 12px;text-align:center;color:#666;font-size:13px;}"

        ".issue-header{padding-bottom:4px;}"
        ".issue-state{font-size:13px;font-weight:bold;margin-bottom:4px;}"
        ".issue-title{margin:0 0 6px;}"
        ".issue-meta{font-size:13px;color:#666;}"

        ".avatar{width:18px;height:18px;-webkit-border-radius:9px;border-radius:9px;vertical-align:middle;margin-right:5px;}"

        ".commit-ref{text-decoration:none;}"
        ".commit-ref code{background:#eee;-webkit-border-radius:4px;border-radius:4px;padding:1px 5px;font-size:0.9em;color:#0366d6;}"

        ".comments-heading{font-weight:bold;font-size:15px;margin:18px 0 8px;padding-top:12px;border-top:1px solid #eee;}"
        ".comment{background:#f6f8fa;border:1px solid #eee;-webkit-border-radius:6px;border-radius:6px;padding:10px 12px;margin:0 0 10px;}"
        ".comment-meta{font-size:12px;color:#666;font-weight:bold;margin-bottom:6px;}"
        ".comment-body{font-size:14px;}"
        ".comment-body p:first-child{margin-top:0;}"
        ".comment-body p:last-child{margin-bottom:0;}"
        ".comments-error{color:#cb2431;font-size:13px;padding:10px 0;}"

        ".pr-branches{font-size:13px;color:#555;background:#f6f8fa;border:1px solid #eee;"
        "-webkit-border-radius:6px;border-radius:6px;padding:6px 10px;margin:6px 0 0;word-wrap:break-word;overflow-wrap:break-word;}"

        ".issue-labels{display:inline;}"
        ".issue-label{display:inline-block;padding:2px 8px;margin:0 0 0 6px;"
        "vertical-align:middle;-webkit-border-radius:10px;border-radius:10px;font-size:11px;font-weight:bold;line-height:1.6;"
        "white-space:nowrap;}";

    NSString *darkCss =
        @"body{background:#121212;color:#e6e6e6;}"
        "h1{border-bottom-color:#333;}"
        "h2{border-bottom-color:#2a2a2a;}"
        "a{color:#58a6ff;}"
        "code{background:#2a2a2a;color:#e6e6e6;}"
        "pre{background:#1c1c1c;}"
        "blockquote{border-left-color:#444;color:#a0a0a0;}"
        "hr{border-top-color:#333;}"
        "th,td{border-color:#333;}"
        "th{background:#1c1c1c;}"
        ".table-stack-row{border-color:#333;}"
        ".table-stack-cell:not(:last-child){border-bottom-color:#2a2a2a;}"
        ".table-stack-label{color:#888;}"
        ".gh-tbtn{border-color:#444;background:#262626;color:#ddd;}"
        ".gh-ttrack{background:#2c2c2c;}"
        ".gh-tthumb{background:#777;}"
        ".show-more{color:#408cff !important;border-color:#383838;background:#262626;-webkit-tap-highlight-color:rgba(64,140,255,0.2);}"
        ".show-more-chev{border-color:#408cff;}"
        ".gh-legacy .show-more{color:#ffffff !important;border-color:#050505;text-shadow:0 -1px 0 rgba(0,0,0,0.6);"
        "background:-webkit-gradient(linear,left top,left bottom,from(#737373),color-stop(0.49,#595959),color-stop(0.50,#474747),to(#292929));"
        "-webkit-box-shadow:inset 0 1px 0 rgba(255,255,255,0.22),0 1px 2px rgba(0,0,0,0.45);}"
        ".gh-legacy .show-more:active{background:#242424;}.gh-legacy .show-more-chev{border-color:#ffffff;}"
        ".readme-clip::after{background:-webkit-gradient(linear,left top,left bottom,from(rgba(18,18,18,0)),to(rgba(18,18,18,1)));"
        "background:-webkit-linear-gradient(top,rgba(18,18,18,0),rgba(18,18,18,1));}"
        ".readme-loading{color:#999;}"
        ".issue-meta{color:#999;}"
        ".commit-ref code{background:#2a2a2a;color:#58a6ff;}"
        ".comments-heading{border-top-color:#2a2a2a;}"
        ".comment{background:#1c1c1c;border-color:#2a2a2a;}"
        ".comment-meta{color:#999;}"
        ".pr-branches{color:#a0a0a0;background:#1c1c1c;border-color:#2a2a2a;}";

    BOOL isDark = [GHThemeManager sharedManager].darkModeEnabled;
    bodyHTML = [self htmlBySelectingPictureSources:bodyHTML ?: @"" dark:isDark];

    NSString *initialThemeJS = [self themeToggleScriptForDarkModeEnabled:isDark];

    NSString *imageFallbackJS =
        @"document.addEventListener('DOMContentLoaded', function(){"
         "var bridgeTimer=0;"
         "function bridge(){if(bridgeTimer)return;bridgeTimer=setTimeout(function(){bridgeTimer=0;"
         "try{window.location.href='app://readme-img-loaded';}catch(e){}},0);}"
         "function fallback(img){"
         "if(img.getAttribute('data-gh-done'))return;img.setAttribute('data-gh-done','1');"
         "if(img.parentNode){if(img.alt)img.parentNode.replaceChild(document.createTextNode(img.alt),img);else img.parentNode.removeChild(img);}"
         "bridge();"
         "}"
         "bridge();var imgs=document.getElementsByTagName('img');"
         "for(var i=0;i<imgs.length;i++){"
         "(function(img){"
         "if((' '+(img.className||'')+' ').indexOf(' avatar ')>=0)return;"
         "var isData=(img.src||'').indexOf('data:')===0;"
         "var timer;"
         "if(img.complete&&(img.naturalWidth>0||img.width>0)){img.setAttribute('data-gh-done','1');bridge();}"
         "else if(!isData)timer=setTimeout(function(){fallback(img);},25000);"
         "img.addEventListener('load',function(){clearTimeout(timer);"
         "if(img.getAttribute('data-gh-done')){if(window.ghPendingBitmapSources)bridge();return;}"
         "img.setAttribute('data-gh-done','1');bridge();},false);"

         "img.addEventListener('error',function(){"
         "if((img.src||'').indexOf('data:')===0){clearTimeout(timer);fallback(img);return;}"
         "var retry=parseInt(img.getAttribute('data-gh-retry')||'0',10);"
         "if(retry>=2){clearTimeout(timer);fallback(img);return;}"
         "img.setAttribute('data-gh-retry',String(retry+1));"
         "setTimeout(function(){"
         "if(img.getAttribute('data-gh-done'))return;"
         "if(retry===0){"
         "if(img.src.indexOf('https://wsrv.nl/')===0){img.src=img.src.replace('https://wsrv.nl/','https://images.weserv.nl/');}"
         "else{img.src=img.src+(img.src.indexOf('?')>=0?'&':'?')+'gh_retry=1';}"
         "}else{"
         "var m=img.src.match(/[?&]url=([^&]+)/);"
         "if(img.src.indexOf('https://images.weserv.nl/')===0&&m){"
         "try{img.src=decodeURIComponent(m[1]);return;}catch(e){}"
         "}"
         "clearTimeout(timer);fallback(img);"
         "}"
         "},1200);"
         "},false);"
         "})(imgs[i]);"
         "}"
         "},false);";

    initialThemeJS = [imageScript stringByAppendingString:initialThemeJS];
    NSString *hscrollJS = [self legacyOverflowScrollScript];
    NSString *emojiJS = [self legacyEmojiScript];

    NSString *legacyCSS = [self legacyChromeCSS];
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        UIColor *fadeTop = isDark ? [UIColor colorWithRed:18/255.0 green:18/255.0 blue:18/255.0 alpha:0.0]
                                  : [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:0.0];
        UIColor *fadeBottom = isDark ? [UIColor colorWithRed:18/255.0 green:18/255.0 blue:18/255.0 alpha:1.0]
                                     : [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:1.0];
        NSString *fadeURI = GHVerticalGradientDataURI(fadeTop, fadeBottom, 72.0);
        if (fadeURI.length > 0) {
            legacyCSS = [legacyCSS stringByAppendingFormat:
                @".readme-clip:after,.readme-clip::after{background:url('%@') left bottom repeat-x;}",
                fadeURI];
        }
        if (GHUsesLegacyLook()) {
            NSString *btnURI = GHGlossyButtonDataURI(isDark, 38.0);
            if (btnURI.length > 0) {
                legacyCSS = [legacyCSS stringByAppendingFormat:
                    @".show-more{background:%@ url('%@') left top repeat-x;}",
                    isDark ? @"#292929" : @"#455e87", btnURI];
            }
        }
    }

    NSString *htmlClass = GHUsesLegacyLook() ? @"gh-legacy" : @"";
    if (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        htmlClass = htmlClass.length > 0 ? [htmlClass stringByAppendingString:@" gh-ios2"] : @"gh-ios2";
    }

    return [NSString stringWithFormat:
        @"<!DOCTYPE html><html class=\"%@\"><head>"
        "<meta name=\"viewport\" content=\"width=%@, initial-scale=1.0, maximum-scale=1.0, user-scalable=no\"/>"
        "<style id=\"gh-base-style\">%@</style>"
        "<style id=\"gh-dark-style\" media=\"%@\">%@</style>"
        "<style id=\"gh-legacy-style\">%@</style>"
        "<script>%@</script>"
        "<script>%@</script>"
        "<script>%@</script>"
        "<script>%@</script>"
        "</head><body><div id=\"readme-root\">%@</div></body></html>",
        htmlClass, viewportWidth, css, isDark ? @"all" : @"print", darkCss, legacyCSS,
        initialThemeJS, imageFallbackJS, hscrollJS, emojiJS, bodyHTML ?: @""];
}

// iOS 3-6: state pills, labels and buttons get the lit top half and rim of native controls.
+ (NSString *)legacyChromeCSS {
    if (!GHUsesLegacyLook()) return @"";
    return @".gh-state,.issue-label{"
            "background-image:-webkit-gradient(linear,left top,left bottom,from(rgba(255,255,255,0.32)),color-stop(0.5,rgba(255,255,255,0.10)),"
            "color-stop(0.5,rgba(0,0,0,0)),to(rgba(0,0,0,0.10))) !important;"
            "border:1px solid rgba(0,0,0,0.28);-webkit-box-shadow:inset 0 1px 0 rgba(255,255,255,0.35);}"
            ".gh-state{text-shadow:0 -1px 0 rgba(0,0,0,0.35);}"
            ".show-more{width:auto;min-height:0;margin:8px 0 3px;padding:9px 14px;font-size:14px;font-weight:bold;"
            "-webkit-box-sizing:border-box;-webkit-border-radius:8px;border-radius:8px;color:#ffffff !important;"
            "border:1px solid #2e405e;"
            "background:-webkit-gradient(linear,left top,left bottom,from(#96accb),color-stop(0.49,#7a90b1),color-stop(0.50,#657ea4),to(#455e87));"
            "text-shadow:0 -1px 0 rgba(0,0,0,0.45);"
            "-webkit-box-shadow:inset 0 1px 0 rgba(255,255,255,0.45),0 1px 2px rgba(0,0,0,0.22);}"
            ".show-more:active{background:-webkit-gradient(linear,left top,left bottom,from(#546b91),to(#304569));}"
            ".show-more-chev{border-color:#ffffff;}";
}

+ (NSString *)themeToggleScriptForDarkModeEnabled:(BOOL)darkModeEnabled {
    return [NSString stringWithFormat:
        @"(function(){var s=document.getElementById('gh-dark-style');"
        "if(s){s.setAttribute('media','%@');s.disabled=%@;if(s.sheet){s.sheet.disabled=%@;}}"
        "var images=document.getElementsByTagName('img');for(var i=0;i<images.length;i++){"
        "var url=images[i].getAttribute('data-gh-picture-%@');"
        "if(url&&images[i].getAttribute('src')!==url){"
        "if(window.ghClearBitmapOverlay)window.ghClearBitmapOverlay(images[i]);"
        "images[i].removeAttribute('data-gh-done');"
        "images[i].removeAttribute('data-gh-retried');images[i].setAttribute('src',url);}}})();",
        darkModeEnabled ? @"all" : @"print",
        darkModeEnabled ? @"false" : @"true",
        darkModeEnabled ? @"false" : @"true",
        darkModeEnabled ? @"dark" : @"light"];
}

+ (NSString *)legacyEmojiScript {
    if ([[[UIDevice currentDevice] systemVersion] floatValue] >= 5.0f) return @"";
    return
        @"document.addEventListener('DOMContentLoaded',function(){"
        "var BASE='https://cdn.jsdelivr.net/gh/jdecked/twemoji@15.1.0/assets/72x72/';"
        "var SKIN='(?:\\uD83C[\\uDFFB-\\uDFFF])?';"
        "var PIC='(?:[\\uD83C-\\uD83E][\\uDC00-\\uDFFF]|[\\u2600-\\u27BF\\u2B05-\\u2B55\\u2194-\\u21AA\\u2934\\u2935\\u231A\\u231B\\u23E9-\\u23FA"
        "\\u25AA-\\u25FE\\u3030\\u303D\\u3297\\u3299\\u203C\\u2049\\u2122\\u2139\\u24C2\\u00A9\\u00AE]\\uFE0F"
        "|[\\u231A\\u231B\\u23E9-\\u23EC\\u23F0\\u23F3\\u25FD\\u25FE\\u2614\\u2615\\u2648-\\u2653\\u267F\\u2693\\u26A1\\u26AA\\u26AB"
        "\\u26BD\\u26BE\\u26C4\\u26C5\\u26CE\\u26D4\\u26EA\\u26F2\\u26F3\\u26F5\\u26FA\\u26FD\\u2705\\u270A\\u270B\\u2728\\u274C\\u274E"
        "\\u2753-\\u2755\\u2757\\u2795-\\u2797\\u27B0\\u27BF\\u2B1B\\u2B1C\\u2B50\\u2B55])';"
        "var JOINED='(?:[\\uD83C-\\uD83E][\\uDC00-\\uDFFF]|[\\u2600-\\u27BF\\u2B50\\u2B55])\\uFE0F?'+SKIN;"
        "var RE=new RegExp('(?:\\uD83C[\\uDDE6-\\uDDFF]){2}|[0-9#*]\\uFE0F?\\u20E3|'+PIC+'\\uFE0F?'+SKIN+'(?:\\u200D'+JOINED+')*','g');"
        "function name(s){var out=[],zwj=s.indexOf('\\u200D')>=0;"
        "for(var i=0;i<s.length;i++){var c=s.charCodeAt(i);"
        "if(c>=0xD800&&c<=0xDBFF&&i+1<s.length){c=((c-0xD800)<<10)+(s.charCodeAt(++i)-0xDC00)+0x10000;}"
        "if(c===0xFE0F&&!zwj)continue;out.push(c.toString(16));}"
        "return out.join('-');}"
        "function restore(){if(this.parentNode)this.parentNode.replaceChild(document.createTextNode(this.alt),this);}"
        "function swap(node){var text=node.nodeValue;RE.lastIndex=0;if(!RE.test(text))return;RE.lastIndex=0;"
        "var frag=document.createDocumentFragment(),last=0,m;"
        "while((m=RE.exec(text))){"
        "if(m.index>last)frag.appendChild(document.createTextNode(text.slice(last,m.index)));"
        "var img=document.createElement('img');img.className='emoji';img.alt=m[0];"
        "img.style.cssText='display:inline;width:1.2em;height:1.2em;margin:0 0.05em;padding:0;border:0;"
        "vertical-align:-0.2em;background:none;box-shadow:none;max-width:none;';"
        "img.onerror=restore;img.src=BASE+name(m[0])+'.png';frag.appendChild(img);last=RE.lastIndex;}"
        "if(last<text.length)frag.appendChild(document.createTextNode(text.slice(last)));"
        "node.parentNode.replaceChild(frag,node);}"
        "function walk(node){"
        "if(node.nodeType===3){swap(node);return;}"
        "if(node.nodeType!==1||/^(PRE|CODE|SCRIPT|STYLE|TEXTAREA)$/.test(node.nodeName))return;"
        "for(var c=node.firstChild;c;){var next=c.nextSibling;walk(c);c=next;}}"
        "if(document.body)walk(document.body);"
        "},false);";
}

+ (NSString *)legacyOverflowScrollScript {
    return
        @"(function(){try{"
        "var st=document.documentElement.style;"
        "if(typeof st.webkitOverflowScrolling==='string'||typeof st.WebkitOverflowScrolling==='string')return;"
        "function contentChild(el){"
        "for(var c=el.firstChild;c;c=c.nextSibling){if(c.nodeType===1)return c;}"
        "return null;"
        "}"
        "function maxScrollX(el){"
        "var child=contentChild(el);"
        "var sw=Math.max(el._ghContentW||0,el.scrollWidth||0,child?(child.offsetWidth||0):0);"
        "return Math.max(0,sw-(el.clientWidth||0));"
        "}"
        "function hasClass(el,name){return(' '+(el.className||'')+' ').indexOf(' '+name+' ')>=0;}"
        "function isIOS2(){return hasClass(document.documentElement,'gh-ios2');}"
        "function useShift(el){return(hasClass(el,'table-scroll')&&!!contentChild(el))||!!el._ghUseShift;}"
        "function getX(el){return useShift(el)?(el._ghX||0):(el.scrollLeft||0);}"
        "function updateBar(el){"
        "var bar=el._ghBar;"
        "if(!bar)return;"
        "var mx=maxScrollX(el);"
        "var vw=el.clientWidth||0;"
        "var trackW=Math.max(60,vw-84);"
        "el._ghTrack.style.width=trackW+'px';"
        "if(mx<=1||vw<=0){bar.style.display='none';return;}"
        "bar.style.display='block';"
        "var thumbW=Math.max(24,Math.round(trackW*vw/(vw+mx)));"
        "if(thumbW>trackW)thumbW=trackW;"
        "var cur=getX(el);"
        "if(cur<0)cur=0;else if(cur>mx)cur=mx;"
        "var tx=Math.round((trackW-thumbW)*(cur/mx));"
        "el._ghThumb.style.width=thumbW+'px';"
        "el._ghThumb.style.left=tx+'px';"
        "}"
        "function setX(el,x){"
        "var mx=maxScrollX(el);"
        "if(x<0)x=0;else if(x>mx)x=mx;"
        "var child=contentChild(el);"
        "var lx=(-Math.round(x))+'px';"
        "if(useShift(el)&&child){"
        "if(!el._ghContentW){"
        "var cw=Math.max(el.scrollWidth||0,child.offsetWidth||0);"
        "if(cw>el.clientWidth){el._ghContentW=cw;el._ghViewportW=el.clientWidth;child.style.width=cw+'px';}"
        "}"
        "el.style.overflow='hidden';el.style.overflowX='hidden';el.style.overflowY='hidden';el.style.position='relative';"
        "child.style.position='relative';child.style.left=lx;child.offsetLeft;"
        "el._ghX=x;"
        "updateBar(el);"
        "return;"
        "}"
        "el.scrollLeft=x;"
        "if(x>2&&el.scrollLeft===0&&child){"
        "el._ghUseShift=true;"
        "var cw2=Math.max(el.scrollWidth||0,child.offsetWidth||0);"
        "if(cw2>el.clientWidth){el._ghContentW=cw2;el._ghViewportW=el.clientWidth;child.style.width=cw2+'px';}"
        "el.style.overflow='hidden';el.style.overflowX='hidden';el.style.overflowY='hidden';el.style.position='relative';"
        "child.style.position='relative';child.style.left=lx;child.offsetLeft;"
        "el._ghX=x;"
        "}"
        "updateBar(el);"
        "}"
        "function ensureBar(el){"
        "if(!isIOS2()||!hasClass(el,'table-scroll'))return;"
        "if(el._ghBar){updateBar(el);return;}"
        "if(maxScrollX(el)<=1||!el.parentNode)return;"
        "var bar=document.createElement('div');bar.className='gh-tbar';"
        "var prev=document.createElement('span');prev.className='gh-tbtn';prev.innerHTML='&lsaquo;';"
        "var track=document.createElement('span');track.className='gh-ttrack';"
        "var thumb=document.createElement('span');thumb.className='gh-tthumb';"
        "track.appendChild(thumb);"
        "var next=document.createElement('span');next.className='gh-tbtn';next.innerHTML='&rsaquo;';"
        "bar.appendChild(prev);bar.appendChild(track);bar.appendChild(next);"
        "if(el.nextSibling)el.parentNode.insertBefore(bar,el.nextSibling);"
        "else el.parentNode.appendChild(bar);"
        "el._ghBar=bar;el._ghTrack=track;el._ghThumb=thumb;"
        "function bindBtn(btn,delta){"
        "var lastTap=0;"
        "btn.ontouchend=function(e){"
        "lastTap=new Date().getTime();"
        "if(e&&e.preventDefault){e.preventDefault();e.stopPropagation();}"
        "setX(el,getX(el)+delta);return false;"
        "};"
        "btn.onclick=function(e){"
        "if(new Date().getTime()-lastTap<350)return false;"
        "if(e&&e.preventDefault){e.preventDefault();e.stopPropagation();}"
        "setX(el,getX(el)+delta);return false;"
        "};"
        "}"
        "bindBtn(prev,-140);bindBtn(next,140);"
        "function trackJump(clientX){"
        "var mx=maxScrollX(el);"
        "if(mx<=1)return;"
        "var left=docRect(track).left;"
        "var tw=track.offsetWidth||1;"
        "var ox=window.pageXOffset||(document.body?document.body.scrollLeft:0)||0;"
        "var ratio=(clientX+ox-left)/tw;"
        "if(ratio<0)ratio=0;else if(ratio>1)ratio=1;"
        "setX(el,mx*ratio);"
        "}"
        "var trackTap=0;"
        "track.ontouchend=function(e){"
        "trackTap=new Date().getTime();"
        "var t=e&&e.changedTouches&&e.changedTouches[0];"
        "if(e&&e.preventDefault){e.preventDefault();e.stopPropagation();}"
        "if(t)trackJump(t.pageX-(window.pageXOffset||0));return false;"
        "};"
        "track.onclick=function(e){"
        "if(new Date().getTime()-trackTap<350)return false;"
        "if(e&&e.preventDefault){e.preventDefault();e.stopPropagation();}"
        "if(e)trackJump(e.clientX);return false;"
        "};"
        "updateBar(el);"
        "}"
        "function docRect(el){"
        "var x=0,y=0,n=el;"
        "while(n){x+=n.offsetLeft||0;y+=n.offsetTop||0;n=n.offsetParent;}"
        "return{left:x,top:y,right:x+(el.offsetWidth||0),bottom:y+(el.offsetHeight||0)};"
        "}"
        "function collectScrollers(){"
        "var out=[];"
        "var ds=document.getElementsByTagName('div');"
        "for(var j=0;j<ds.length;j++){"
        "var d=ds[j];"
        "if(hasClass(d,'table-scroll')||hasClass(d,'code-area')||hasClass(d,'diff-code'))out.push(d);"
        "}"
        "var ps=document.getElementsByTagName('pre');"
        "for(var k=0;k<ps.length;k++)out.push(ps[k]);"
        "return out;"
        "}"
        "var lastTouchEl=null,lastTouchTime=0;"
        "var target=null,sx=0,sy=0,sl=0,mode=0,lx=0,lt=0,vel=0,glide=0;"
        "var nativeTarget=null,nativeStartX=0,suppressClickUntil=0;"
        "function bindElTouch(el){"
        "if(el._ghBound)return;"
        "el._ghBound=true;"
        "el.addEventListener('touchstart',function(e){"
        "lastTouchEl=el;lastTouchTime=new Date().getTime();"
        "glide++;"
        "if(nativeTarget||e.touches.length!==1)return;"
        "if(maxScrollX(el)<=1)return;"
        "var t=e.touches[0];"
        "target=el;sx=lx=t.pageX;sy=t.pageY;sl=getX(el);mode=0;lt=new Date().getTime();vel=0;"
        "},false);"
        "el.addEventListener('touchmove',function(e){"
        "if(nativeTarget||target!==el||e.touches.length!==1)return;"
        "var t=e.touches[0],dx=t.pageX-sx,dy=t.pageY-sy;"
        "if(mode===0){"
        "if(Math.abs(dx)<2&&Math.abs(dy)<2)return;"
        "mode=Math.abs(dx)>=Math.abs(dy)?1:2;"
        "}"
        "if(mode!==1)return;"
        "e.preventDefault();"
        "setX(el,sl-dx);"
        "var now=new Date().getTime();"
        "if(now>lt)vel=(t.pageX-lx)/(now-lt);"
        "lx=t.pageX;lt=now;"
        "},false);"
        "el.addEventListener('touchcancel',function(){if(target===el){target=null;mode=0;}},false);"
        "el.addEventListener('touchend',function(){"
        "if(target!==el)return;"
        "var v=vel*16;target=null;"
        "if(mode!==1)return;"
        "if(new Date().getTime()-lt>80)return;"
        "startGlide(el,v);"
        "},false);"
        "}"
        "function wrapBareTables(){"
        "var live=document.getElementsByTagName('table');"
        "var tbls=[];"
        "for(var i=0;i<live.length;i++)tbls.push(live[i]);"
        "for(var j=0;j<tbls.length;j++){"
        "var t=tbls[j],p=t.parentNode,skip=false;"
        "if(!p)continue;"
        "while(p&&p!==document.body&&p.nodeType===1){"
        "if(hasClass(p,'table-scroll')||hasClass(p,'table-stack')||hasClass(p,'code-area')||hasClass(p,'diff-code')){skip=true;break;}"
        "p=p.parentNode;"
        "}"
        "if(skip)continue;"
        "var outer=document.createElement('div');outer.className='table-scroll';"
        "var inner=document.createElement('div');inner.className='table-scroll-inner';"
        "t.parentNode.insertBefore(outer,t);"
        "outer.appendChild(inner);"
        "inner.appendChild(t);"
        "}"
        "}"
        "function prepareScrollers(){"
        "wrapBareTables();"
        "var nodes=collectScrollers();"
        "for(var n=0;n<nodes.length;n++){"
        "var el=nodes[n];"
        "el.ontouchstart=function(){lastTouchEl=this;lastTouchTime=new Date().getTime();};"
        "bindElTouch(el);"
        "if(hasClass(el,'table-scroll')){"
        "var inner=contentChild(el);"
        "var tbl=el.getElementsByTagName('table')[0];"
        "if(el._ghViewportW&&el._ghViewportW!==el.clientWidth){"
        "if(tbl)tbl.style.width='';"
        "if(inner){inner.style.width='';inner.style.left='0px';}"
        "el._ghX=0;el._ghContentW=0;el._ghViewportW=0;"
        "}"
        "if(tbl){"
        "var cols=0,rows=tbl.rows;"
        "if(rows){for(var ri=0;ri<rows.length&&ri<5;ri++){var c=rows[ri].cells?rows[ri].cells.length:0;if(c>cols)cols=c;}}"
        "var minW=cols>=3?cols*140:0;"
        "if(minW>el.clientWidth&&tbl.offsetWidth<minW){tbl.style.width=minW+'px';}"
        "}"
        "var cw=Math.max(el.scrollWidth||0,tbl?(tbl.offsetWidth||0):0,inner?(inner.offsetWidth||0):0);"
        "if(cw>el.clientWidth+1){"
        "el._ghContentW=cw;el._ghViewportW=el.clientWidth;"
        "el.style.overflow='hidden';el.style.overflowX='hidden';el.style.overflowY='hidden';el.style.position='relative';"
        "if(tbl)tbl.style.width=cw+'px';"
        "if(inner){inner.style.width=cw+'px';inner.style.position='relative';}"
        "ensureBar(el);"
        "}else if(el._ghBar){updateBar(el);}"
        "}"
        "}"
        "}"
        "window.__ghPrepareScrollers=prepareScrollers;"
        "if(document.addEventListener)document.addEventListener('DOMContentLoaded',prepareScrollers,false);"
        "if(window.addEventListener)window.addEventListener('load',prepareScrollers,false);"
        "if(document.body)prepareScrollers();"
        "setTimeout(prepareScrollers,150);"
        "setTimeout(prepareScrollers,600);"
        "function scroller(el){"
        "if(el&&el.nodeType===3)el=el.parentNode;"
        "while(el&&el.nodeType===1){"
        "var cs=window.getComputedStyle?window.getComputedStyle(el,null):null;"
        "var ox=cs?(cs.overflowX||cs.overflow):'';"
        "var scrollable=(ox==='auto'||ox==='scroll'||hasClass(el,'table-scroll')||el.nodeName==='PRE');"
        "if(scrollable&&maxScrollX(el)>1)return el;"
        "el=el.parentNode;"
        "}"
        "return null;"
        "}"
        "function startGlide(el,v){"
        "var id=++glide;"
        "(function step(){"
        "if(id!==glide||Math.abs(v)<0.5)return;"
        "var cur=getX(el);"
        "var next=cur-v;"
        "var mx=maxScrollX(el);"
        "if(next<=0){setX(el,0);return;}"
        "if(next>=mx){setX(el,mx);return;}"
        "setX(el,next);v*=0.92;"
        "setTimeout(step,16);"
        "})();"
        "}"
        "function findScrollerAtDocPoint(px,py){"
        "var list=collectScrollers();"
        "for(var i=list.length-1;i>=0;i--){"
        "var el=list[i];"
        "var r=docRect(el);"
        "if(px>=r.left&&px<=r.right&&py>=r.top-24&&py<=r.bottom+24&&maxScrollX(el)>1){"
        "return el;"
        "}"
        "}"
        "return null;"
        "}"
        "function findScrollerAtViewportRect(vx,vy){"
        "var list=collectScrollers();"
        "for(var i=list.length-1;i>=0;i--){"
        "var el=list[i];"
        "if(!el.getBoundingClientRect||maxScrollX(el)<=1)continue;"
        "var r=el.getBoundingClientRect();"
        "if(vx>=r.left&&vx<=r.right&&vy>=r.top-20&&vy<=r.bottom+20)return el;"
        "}"
        "return null;"
        "}"
        "window.__ghHScrollStart=function(dx,dy,vx,vy,offX,offY){"
        "prepareScrollers();"
        "var el=null;"
        "if(lastTouchEl&&(new Date().getTime()-lastTouchTime)<1500&&maxScrollX(lastTouchEl)>1){"
        "el=lastTouchEl;"
        "}"
        "if(!el)el=findScrollerAtDocPoint(dx,dy);"
        "if(!el&&offX!==undefined&&offY!==undefined&&vx!==undefined&&vy!==undefined){"
        "el=findScrollerAtDocPoint(vx+offX,vy+offY);"
        "if(!el)el=findScrollerAtDocPoint(vx-offX,vy-offY);"
        "}"
        "if(!el&&vx!==undefined&&vy!==undefined){"
        "var ox=window.pageXOffset||(document.body?document.body.scrollLeft:0)||0;"
        "var oy=window.pageYOffset||(document.body?document.body.scrollTop:0)||0;"
        "el=findScrollerAtDocPoint(vx+ox,vy+oy);"
        "}"
        "if(!el&&vx!==undefined&&vy!==undefined){"
        "el=findScrollerAtViewportRect(vx,vy);"
        "}"
        "if(!el&&document.elementFromPoint){"
        "if(vx!==undefined&&vy!==undefined)el=scroller(document.elementFromPoint(vx,vy));"
        "if(!el)el=scroller(document.elementFromPoint(dx,dy));"
        "}"
        "if(el){"
        "glide++;nativeTarget=el;nativeStartX=getX(el);"
        "return '1';"
        "}"
        "nativeTarget=null;"
        "return '0';"
        "};"
        "window.__ghHScrollMove=function(dx){"
        "if(!nativeTarget)return;"
        "setX(nativeTarget,nativeStartX-dx);"
        "};"
        "window.__ghHScrollEnd=function(velPxPerSec){"
        "var el=nativeTarget;nativeTarget=null;"
        "suppressClickUntil=new Date().getTime()+300;"
        "if(el&&Math.abs(velPxPerSec)>60)startGlide(el,velPxPerSec/60);"
        "};"
        "document.addEventListener('click',function(e){"
        "if(new Date().getTime()<suppressClickUntil){e.preventDefault();e.stopPropagation();}"
        "},true);"
        "document.addEventListener('touchstart',function(e){"
        "prepareScrollers();"
        "glide++;"
        "if(e.touches.length!==1){target=null;return;}"
        "var t=e.touches[0];"
        "target=scroller(e.target);"
        "if(target){lastTouchEl=target;lastTouchTime=new Date().getTime();}"
        "if(!target)return;"
        "sx=lx=t.pageX;sy=t.pageY;sl=getX(target);mode=0;lt=new Date().getTime();vel=0;"
        "},false);"
        "document.addEventListener('touchmove',function(e){"
        "if(nativeTarget||!target||e.touches.length!==1)return;"
        "var t=e.touches[0],dx=t.pageX-sx,dy=t.pageY-sy;"
        "if(mode===0){"
        "if(Math.abs(dx)<4&&Math.abs(dy)<4)return;"
        "mode=Math.abs(dx)>=Math.abs(dy)?1:2;"
        "}"
        "if(mode!==1)return;"
        "e.preventDefault();"
        "setX(target,sl-dx);"
        "var now=new Date().getTime();"
        "if(now>lt)vel=(t.pageX-lx)/(now-lt);"
        "lx=t.pageX;lt=now;"
        "},false);"
        "document.addEventListener('touchcancel',function(){target=null;mode=0;},false);"
        "document.addEventListener('touchend',function(){"
        "var el=target,v=vel*16;"
        "target=null;"
        "if(!el||mode!==1)return;"
        "if(new Date().getTime()-lt>80)return;"
        "startGlide(el,v);"
        "},false);"
        "}catch(e){}})();";
}

+ (NSString *)plainTextHTMLDocument:(NSString *)text {
    NSString *escaped = text ?: @"";
    escaped = [escaped stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    escaped = [escaped stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];

    NSString *css =
        @"body{font-family:-apple-system,Helvetica;font-size:14px;line-height:1.5;color:#000;margin:0;"
        "padding:12px 16px 16px 16px;word-wrap:break-word;overflow-wrap:break-word;}"
        "pre{white-space:pre-wrap;word-wrap:break-word;overflow-wrap:break-word;margin:0;"
        "font-family:-apple-system,Helvetica;font-size:14px;}"
        ".notice{background:#fff8db;border:1px solid #f0e2a4;color:#6b5900;padding:8px 10px;"
        "-webkit-border-radius:4px;border-radius:4px;font-size:12px;margin-bottom:12px;}";

    BOOL isDark = [GHThemeManager sharedManager].darkModeEnabled;
    NSString *darkCss = @"body{background:#121212;color:#e6e6e6;}";
    NSString *initialThemeJS = [self themeToggleScriptForDarkModeEnabled:isDark];

    NSString *notice = @"<div class=\"notice\">README слишком большой для форматированного отображения "
                         "на этом устройстве — показан как обычный текст.</div>";

    return [NSString stringWithFormat:
        @"<!DOCTYPE html><html><head>"
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no\"/>"
        "<style id=\"gh-base-style\">%@</style>"
        "<style id=\"gh-dark-style\">%@</style>"
        "<script>%@</script>"
        "</head><body>%@<pre>%@</pre></body></html>",
        css, darkCss, initialThemeJS, notice, escaped];
}

+ (NSString *)autoCloseUnclosedTagsInHTML:(NSString *)html {
    if (html.length == 0) return html;

    static NSSet *voidElements = nil;
    static NSRegularExpression *tagRegex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        voidElements = [NSSet setWithObjects:@"img", @"br", @"hr", @"input", @"meta",
                        @"link", @"source", @"col", @"area", @"base", @"embed", @"track", @"wbr", nil];
        tagRegex = [NSRegularExpression regularExpressionWithPattern:@"<(/?)([a-zA-Z][a-zA-Z0-9]*)([^<>]*)>"
                                                               options:0
                                                                 error:nil];
    });

    NSMutableArray *openStack = [NSMutableArray array];

    [tagRegex enumerateMatchesInString:html
                                options:0
                                  range:NSMakeRange(0, html.length)
                             usingBlock:^(NSTextCheckingResult *match, NSMatchingFlags flags, BOOL *stop) {
        BOOL isClosing = [match rangeAtIndex:1].length > 0;
        NSString *tagName = [[html substringWithRange:[match rangeAtIndex:2]] lowercaseString];
        NSString *attrs = [html substringWithRange:[match rangeAtIndex:3]];
        BOOL isSelfClosing = [attrs hasSuffix:@"/"] || [voidElements containsObject:tagName];

        if (isClosing) {

            for (NSInteger i = openStack.count - 1; i >= 0; i--) {
                if ([openStack[i] isEqualToString:tagName]) {
                    [openStack removeObjectsInRange:NSMakeRange(i, openStack.count - i)];
                    break;
                }
            }
        } else if (!isSelfClosing) {
            [openStack addObject:tagName];
        }
    }];

    if (openStack.count == 0) return html;

    NSMutableString *result = [html mutableCopy];
    for (NSInteger i = openStack.count - 1; i >= 0; i--) {
        [result appendFormat:@"</%@>", openStack[i]];
    }
    return result;
}

@end
