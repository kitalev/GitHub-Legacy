#import <Foundation/Foundation.h>
#import <dlfcn.h>

typedef struct URegularExpression URegularExpression;
typedef int32_t GHUErrorCode;
typedef struct {
    int32_t line;
    int32_t offset;
    unichar preContext[16];
    unichar postContext[16];
} GHUParseError;

static URegularExpression *(*gh_uregex_open)(const unichar *, int32_t, uint32_t, GHUParseError *, GHUErrorCode *);
static URegularExpression *(*gh_uregex_clone)(const URegularExpression *, GHUErrorCode *);
static void (*gh_uregex_close)(URegularExpression *);
static void (*gh_uregex_setText)(URegularExpression *, const unichar *, int32_t, GHUErrorCode *);
static int8_t (*gh_uregex_findNext)(URegularExpression *, GHUErrorCode *);
static int32_t (*gh_uregex_start)(URegularExpression *, int32_t, GHUErrorCode *);
static int32_t (*gh_uregex_end)(URegularExpression *, int32_t, GHUErrorCode *);
static int32_t (*gh_uregex_groupCount)(URegularExpression *, GHUErrorCode *);

static BOOL GHLoadICU(void) {
    static int loaded = 0;
    if (loaded) return loaded == 1;
    void *icu = dlopen("/usr/lib/libicucore.A.dylib", RTLD_LAZY);
    if (!icu && kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0) {
        loaded = 2;
        return NO;
    }
    void *scope = icu ?: RTLD_DEFAULT;
    gh_uregex_open = dlsym(scope, "uregex_open");
    gh_uregex_clone = dlsym(scope, "uregex_clone");
    gh_uregex_close = dlsym(scope, "uregex_close");
    gh_uregex_setText = dlsym(scope, "uregex_setText");
    gh_uregex_findNext = dlsym(scope, "uregex_findNext");
    gh_uregex_start = dlsym(scope, "uregex_start");
    gh_uregex_end = dlsym(scope, "uregex_end");
    gh_uregex_groupCount = dlsym(scope, "uregex_groupCount");
    BOOL ok = gh_uregex_open && gh_uregex_clone && gh_uregex_close && gh_uregex_setText
        && gh_uregex_findNext && gh_uregex_start && gh_uregex_end && gh_uregex_groupCount;
    loaded = ok ? 1 : 2;
    return ok;
}

static uint32_t GHICUFlagsForOptions(NSUInteger options) {
    uint32_t flags = 0;
    if (options & (1 << 0)) flags |= 2;
    if (options & (1 << 1)) flags |= 4;
    if (options & (1 << 2)) flags |= 16;
    if (options & (1 << 3)) flags |= 32;
    if (options & (1 << 4)) flags |= 8;
    if (options & (1 << 5)) flags |= 1;
    if (options & (1 << 6)) flags |= 256;
    return flags;
}

@class GHLegacyRegularExpression;

@interface GHLegacyTextCheckingResult : NSObject {
    NSRange *_ranges;
    NSUInteger _count;
    GHLegacyRegularExpression *_regularExpression;
}
@end

@implementation GHLegacyTextCheckingResult

- (id)initWithRanges:(const NSRange *)ranges count:(NSUInteger)count regularExpression:(GHLegacyRegularExpression *)regex {
    if ((self = [super init])) {
        _count = count;
        _ranges = malloc(sizeof(NSRange) * MAX(count, (NSUInteger)1));
        memcpy(_ranges, ranges, sizeof(NSRange) * count);
        _regularExpression = [regex retain];
    }
    return self;
}

- (void)dealloc {
    free(_ranges);
    [_regularExpression release];
    [super dealloc];
}

- (NSRange)range { return _count > 0 ? _ranges[0] : NSMakeRange(NSNotFound, 0); }
- (NSUInteger)numberOfRanges { return _count; }
- (NSRange)rangeAtIndex:(NSUInteger)index { return index < _count ? _ranges[index] : NSMakeRange(NSNotFound, 0); }
- (id)regularExpression { return _regularExpression; }
- (uint64_t)resultType { return 1ull << 10; }

@end

@interface GHLegacyRegularExpression : NSObject <NSCopying> {
    NSString *_pattern;
    NSUInteger _options;
    URegularExpression *_regex;
    NSUInteger _groupCount;
}
@end

@implementation GHLegacyRegularExpression

+ (id)regularExpressionWithPattern:(NSString *)pattern options:(NSUInteger)options error:(NSError **)error {
    return [[[self alloc] initWithPattern:pattern options:options error:error] autorelease];
}

+ (NSString *)escapedPatternForString:(NSString *)string {
    NSMutableString *escaped = [NSMutableString stringWithCapacity:string.length];
    NSCharacterSet *special = [NSCharacterSet characterSetWithCharactersInString:@"\\^$.|?*+()[]{}-"];
    for (NSUInteger i = 0; i < string.length; i++) {
        unichar c = [string characterAtIndex:i];
        if ([special characterIsMember:c]) [escaped appendString:@"\\"];
        [escaped appendFormat:@"%C", c];
    }
    return escaped;
}

+ (NSString *)escapedTemplateForString:(NSString *)string {
    NSString *escaped = [string stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    return [escaped stringByReplacingOccurrencesOfString:@"$" withString:@"\\$"];
}

- (id)initWithPattern:(NSString *)pattern options:(NSUInteger)options error:(NSError **)error {
    if ((self = [super init])) {
        _pattern = [pattern copy];
        _options = options;
        if (pattern != nil && GHLoadICU()) {
            NSUInteger length = pattern.length;
            unichar *buffer = malloc(sizeof(unichar) * MAX(length, (NSUInteger)1));
            [pattern getCharacters:buffer range:NSMakeRange(0, length)];
            GHUParseError parseError;
            GHUErrorCode status = 0;
            _regex = gh_uregex_open(buffer, (int32_t)length, GHICUFlagsForOptions(options), &parseError, &status);
            free(buffer);
            if (status > 0) {
                if (_regex) gh_uregex_close(_regex);
                _regex = NULL;
            } else {
                status = 0;
                _groupCount = (NSUInteger)gh_uregex_groupCount(_regex, &status);
            }
        }
        if (_regex == NULL) {
            if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:2048 userInfo:nil];
            [self release];
            return nil;
        }
    }
    return self;
}

- (void)dealloc {
    if (_regex) gh_uregex_close(_regex);
    [_pattern release];
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (NSString *)pattern { return _pattern; }
- (NSUInteger)options { return _options; }
- (NSUInteger)numberOfCaptureGroups { return _groupCount; }

- (void)enumerateMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range
                      usingBlock:(void (^)(GHLegacyTextCheckingResult *result, NSUInteger flags, BOOL *stop))block {
    if (string == nil || range.location == NSNotFound || NSMaxRange(range) > string.length) return;
    GHUErrorCode status = 0;
    URegularExpression *regex = gh_uregex_clone(_regex, &status);
    if (status > 0 || regex == NULL) return;

    unichar *buffer = malloc(sizeof(unichar) * MAX(range.length, (NSUInteger)1));
    [string getCharacters:buffer range:range];
    gh_uregex_setText(regex, buffer, (int32_t)range.length, &status);

    NSUInteger rangeCount = _groupCount + 1;
    NSRange *ranges = malloc(sizeof(NSRange) * rangeCount);
    BOOL anchored = (options & (1 << 2)) != 0;
    BOOL stop = NO;
    while (status <= 0 && !stop && gh_uregex_findNext(regex, &status) && status <= 0) {
        for (NSUInteger group = 0; group < rangeCount; group++) {
            int32_t start = gh_uregex_start(regex, (int32_t)group, &status);
            int32_t end = gh_uregex_end(regex, (int32_t)group, &status);
            ranges[group] = start < 0 ? NSMakeRange(NSNotFound, 0) : NSMakeRange(range.location + start, end - start);
        }
        if (anchored && ranges[0].location != range.location) break;
        NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
        GHLegacyTextCheckingResult *result = [[GHLegacyTextCheckingResult alloc] initWithRanges:ranges count:rangeCount regularExpression:self];
        block(result, 0, &stop);
        [result release];
        [pool drain];
        if (anchored) break;
    }
    free(ranges);
    free(buffer);
    gh_uregex_close(regex);
}

- (NSArray *)matchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    NSMutableArray *matches = [NSMutableArray array];
    [self enumerateMatchesInString:string options:options range:range usingBlock:^(GHLegacyTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
        [matches addObject:result];
    }];
    return matches;
}

- (NSUInteger)numberOfMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    __block NSUInteger count = 0;
    [self enumerateMatchesInString:string options:options range:range usingBlock:^(GHLegacyTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
        count++;
    }];
    return count;
}

- (GHLegacyTextCheckingResult *)firstMatchInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    __block GHLegacyTextCheckingResult *first = nil;
    [self enumerateMatchesInString:string options:options range:range usingBlock:^(GHLegacyTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
        first = [result retain];
        *stop = YES;
    }];
    return [first autorelease];
}

- (NSRange)rangeOfFirstMatchInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range {
    GHLegacyTextCheckingResult *first = [self firstMatchInString:string options:options range:range];
    return first ? first.range : NSMakeRange(NSNotFound, 0);
}

- (NSString *)replacementStringForResult:(GHLegacyTextCheckingResult *)result inString:(NSString *)string
                                  offset:(NSInteger)offset template:(NSString *)templ {
    NSMutableString *output = [NSMutableString string];
    NSUInteger length = templ.length;
    for (NSUInteger i = 0; i < length; i++) {
        unichar c = [templ characterAtIndex:i];
        if (c == '\\' && i + 1 < length) {
            [output appendFormat:@"%C", [templ characterAtIndex:++i]];
        } else if (c == '$' && i + 1 < length && [templ characterAtIndex:i + 1] >= '0' && [templ characterAtIndex:i + 1] <= '9') {
            NSUInteger group = 0;
            while (i + 1 < length) {
                unichar d = [templ characterAtIndex:i + 1];
                if (d < '0' || d > '9') break;
                NSUInteger next = group * 10 + (d - '0');
                if (next >= result.numberOfRanges && group != 0) break;
                group = next;
                i++;
            }
            NSRange groupRange = [result rangeAtIndex:group];
            if (groupRange.location != NSNotFound) {
                groupRange.location += offset;
                [output appendString:[string substringWithRange:groupRange]];
            }
        } else {
            [output appendFormat:@"%C", c];
        }
    }
    return output;
}

- (NSString *)stringByReplacingMatchesInString:(NSString *)string options:(NSUInteger)options range:(NSRange)range withTemplate:(NSString *)templ {
    NSMutableString *output = [NSMutableString string];
    __block NSUInteger cursor = 0;
    [self enumerateMatchesInString:string options:options range:range usingBlock:^(GHLegacyTextCheckingResult *result, NSUInteger flags, BOOL *stop) {
        NSRange match = result.range;
        [output appendString:[string substringWithRange:NSMakeRange(cursor, match.location - cursor)]];
        [output appendString:[self replacementStringForResult:result inString:string offset:0 template:templ]];
        cursor = NSMaxRange(match);
    }];
    [output appendString:[string substringFromIndex:cursor]];
    return output;
}

- (NSUInteger)replaceMatchesInString:(NSMutableString *)string options:(NSUInteger)options range:(NSRange)range withTemplate:(NSString *)templ {
    NSArray *matches = [self matchesInString:string options:options range:range];
    NSString *original = [[string copy] autorelease];
    for (GHLegacyTextCheckingResult *result in [matches reverseObjectEnumerator]) {
        [string replaceCharactersInRange:result.range withString:[self replacementStringForResult:result inString:original offset:0 template:templ]];
    }
    return matches.count;
}

@end

Class GHLegacyRegularExpressionClass(void) {
    return [GHLegacyRegularExpression class];
}
