#import "GHEmojiShortcodes.h"
#import "GHAPIClient.h"
#import "GHCompat.h"
#import "GHDiskCache.h"
#import <UIKit/UIKit.h>

static NSDictionary *gGHEmojiTable = nil;

static NSString *GHEmojiTablePath(void) {
    return [GHDiskCacheDirectory(@"Emoji") stringByAppendingPathComponent:@"shortcodes.plist"];
}

static NSDictionary *GHEmojiTable(void) {
    @synchronized ([GHAPIClient class]) {
        if (gGHEmojiTable == nil) {
            gGHEmojiTable = [NSDictionary dictionaryWithContentsOfFile:GHEmojiTablePath()] ?: @{};
        }
        return gGHEmojiTable;
    }
}

static NSString *GHEmojiFromImageURL(NSString *urlString) {
    NSURL *url = [NSURL URLWithString:urlString];
    if ([url.path rangeOfString:@"/unicode/"].location == NSNotFound) return nil;
    NSString *name = url.path.lastPathComponent.stringByDeletingPathExtension;
    NSArray *parts = [name componentsSeparatedByString:@"-"];
    NSMutableString *emoji = [NSMutableString string];
    for (NSString *part in parts) {
        unsigned int codepoint = 0;
        if (![[NSScanner scannerWithString:part] scanHexInt:&codepoint] || codepoint == 0 || codepoint > 0x10FFFF) return nil;
        if (codepoint >= 0x10000) {
            codepoint -= 0x10000;
            unichar pair[2] = { (unichar)(0xD800 + (codepoint >> 10)), (unichar)(0xDC00 + (codepoint & 0x3FF)) };
            [emoji appendString:[NSString stringWithCharacters:pair length:2]];
        } else {
            unichar single = (unichar)codepoint;
            [emoji appendString:[NSString stringWithCharacters:&single length:1]];
        }
    }
    if (parts.count == 1 && emoji.length == 1) [emoji appendString:@"️"];
    return emoji.length > 0 ? emoji : nil;
}

void GHEmojiShortcodesRefresh(void) {
    static BOOL started = NO;
    if (started) return;
    started = YES;

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        (void)GHEmojiTable();
    });

    NSString *path = GHEmojiTablePath();
    NSDate *modified = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL][NSFileModificationDate];
    if (modified != nil && -[modified timeIntervalSinceNow] < 24 * 3600) {
        return;
    }

    [[GHAPIClient sharedClient] emojisWithCompletion:^(id jsonObject, NSError *error) {
        if (error || ![jsonObject isKindOfClass:[NSDictionary class]]) return;
        NSMutableDictionary *table = [NSMutableDictionary dictionary];
        NSDictionary *emojis = jsonObject;
        for (id name in emojis) {
            id urlString = emojis[name];
            if (![name isKindOfClass:[NSString class]] || ![urlString isKindOfClass:[NSString class]]) continue;
            NSString *emoji = GHEmojiFromImageURL(urlString);
            table[name] = emoji ?: urlString;
        }
        if (table.count == 0) return;
        @synchronized ([GHAPIClient class]) {
            gGHEmojiTable = [table copy];
        }
        NSDictionary *snapshot = [table copy];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
            [snapshot writeToFile:GHEmojiTablePath() atomically:YES];
        });
    }];
}

static BOOL GHIsShortcodeCharacter(unichar c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '+' || c == '-';
}

static BOOL GHIsWordCharacter(unichar c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == ':' || c == '/';
}

static BOOL GHSystemDrawsUnicodeEmoji(void) {
    static BOOL draws;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        draws = [[[UIDevice currentDevice] systemVersion] floatValue] >= 5.0f;
    });
    return draws;
}

static NSString *GHReplacementForShortcode(NSString *name, NSDictionary *table, BOOL html) {
    NSString *value = table[name];
    if (value.length == 0) return nil;

    if ([value hasPrefix:@"http"]) {
        if (!html) return nil;
        return [NSString stringWithFormat:
                @"<img class=\"emoji\" src=\"%@\" alt=\":%@:\" width=\"20\" height=\"20\" "
                "style=\"width:1.2em;height:1.2em;vertical-align:-0.2em\">", value, name];
    }
    if (html || GHSystemDrawsUnicodeEmoji()) return value;
    return GHSoftBankEmojiOrNil(value);
}

static NSString *GHReplaceShortcodes(NSString *text, BOOL html) {
    if (text.length < 3 || [text rangeOfString:@":"].location == NSNotFound) return text;
    NSDictionary *table = GHEmojiTable();
    if (table.count == 0) return text;

    NSUInteger length = text.length;
    unichar stackChars[256];
    unichar *chars = (length <= 256) ? stackChars : malloc(sizeof(unichar) * length);
    if (chars == NULL) return text;
    [text getCharacters:chars range:NSMakeRange(0, length)];

    NSMutableString *result = nil;
    NSUInteger copiedUpTo = 0;
    NSInteger codeDepth = 0;
    NSUInteger i = 0;
    while (i < length) {
        unichar c = chars[i];

        if (html && c == '<') {
            NSUInteger end = i + 1;
            while (end < length && chars[end] != '>') end++;
            NSString *tag = [[text substringWithRange:NSMakeRange(i + 1, MIN(end, length) - i - 1)] lowercaseString];
            BOOL closing = [tag hasPrefix:@"/"];
            NSString *tagName = closing ? [tag substringFromIndex:1] : tag;
            NSRange space = [tagName rangeOfCharacterFromSet:[NSCharacterSet whitespaceCharacterSet]];
            if (space.location != NSNotFound) tagName = [tagName substringToIndex:space.location];
            if ([tagName isEqualToString:@"code"] || [tagName isEqualToString:@"pre"]) {
                codeDepth = MAX((NSInteger)0, codeDepth + (closing ? -1 : 1));
            }
            i = end + 1;
            continue;
        }

        if (c != ':' || codeDepth > 0 || (i > 0 && GHIsWordCharacter(chars[i - 1]))) {
            i++;
            continue;
        }

        NSUInteger end = i + 1;
        while (end < length && end - i <= 64 && GHIsShortcodeCharacter(chars[end])) end++;
        BOOL closed = (end < length && chars[end] == ':' && end > i + 1);
        BOOL boundary = closed && (end + 1 >= length || !GHIsWordCharacter(chars[end + 1]) || chars[end + 1] == ':');
        NSString *replacement = nil;
        if (boundary) {
            NSString *name = [text substringWithRange:NSMakeRange(i + 1, end - i - 1)];
            replacement = GHReplacementForShortcode(name, table, html);
        }
        if (replacement == nil) {
            i++;
            continue;
        }

        if (result == nil) result = [NSMutableString stringWithCapacity:length];
        [result appendString:[text substringWithRange:NSMakeRange(copiedUpTo, i - copiedUpTo)]];
        [result appendString:replacement];
        i = end + 1;
        copiedUpTo = i;
    }
    if (chars != stackChars) free(chars);

    if (result == nil) return text;
    [result appendString:[text substringFromIndex:copiedUpTo]];
    return result;
}

NSString *GHTextByReplacingEmojiShortcodes(NSString *text) {
    return GHReplaceShortcodes(text, NO);
}

NSString *GHHTMLByReplacingEmojiShortcodes(NSString *html) {
    return GHReplaceShortcodes(html, YES);
}
