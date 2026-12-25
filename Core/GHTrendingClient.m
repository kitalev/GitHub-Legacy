#import "GHTrendingClient.h"
#import "GHAuthManager.h"
#import "GHJSONSerialization.h"
#import <dlfcn.h>
#import <zlib.h>

static NSData *GHGunzipDataIfNeeded(NSData *data) {
    if (data.length < 2) return data;
    const unsigned char *bytes = (const unsigned char *)data.bytes;
    BOOL isGzip = (bytes[0] == 0x1f && bytes[1] == 0x8b);
    BOOL isZlib = (bytes[0] == 0x78 && (bytes[1] == 0x01 || bytes[1] == 0x9c || bytes[1] == 0xda));
    if (!isGzip && !isZlib) return data;

    typedef int (*InflateInit2Fn)(z_streamp, int, const char *, int);
    typedef int (*InflateFn)(z_streamp, int);
    typedef int (*InflateEndFn)(z_streamp);

    static InflateInit2Fn fnInit2 = NULL;
    static InflateFn fnInflate = NULL;
    static InflateEndFn fnEnd = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/usr/lib/libz.1.dylib", RTLD_LAZY);
        if (handle) {
            fnInit2 = (InflateInit2Fn)dlsym(handle, "inflateInit2_");
            fnInflate = (InflateFn)dlsym(handle, "inflate");
            fnEnd = (InflateEndFn)dlsym(handle, "inflateEnd");
        }
    });
    if (!fnInit2 || !fnInflate || !fnEnd) return data;

    z_stream strm;
    memset(&strm, 0, sizeof(strm));
    strm.next_in = (Bytef *)data.bytes;
    strm.avail_in = (uInt)data.length;

    if (fnInit2(&strm, 15 + 32, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) {
        return data;
    }

    NSMutableData *decompressed = [NSMutableData dataWithLength:data.length * 3];
    int status = Z_OK;
    while (status == Z_OK) {
        if (strm.total_out >= decompressed.length) {
            [decompressed increaseLengthBy:MAX((NSUInteger)16384, data.length)];
        }
        strm.next_out = (Bytef *)((unsigned char *)decompressed.mutableBytes + strm.total_out);
        strm.avail_out = (uInt)(decompressed.length - strm.total_out);
        status = fnInflate(&strm, Z_NO_FLUSH);
    }
    fnEnd(&strm);
    if (status != Z_STREAM_END) return data;
    [decompressed setLength:strm.total_out];
    return decompressed;
}

@implementation GHTrendingRepo
@end

static const NSTimeInterval kGHTrendingMemoryCacheTTL = 600.0;

@interface GHTrendingClient ()
@property (nonatomic, strong) NSMutableDictionary *cachedPeriods;
@end

@implementation GHTrendingClient

+ (instancetype)sharedClient {
    static GHTrendingClient *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[GHTrendingClient alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _cachedPeriods = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)invalidateCache {
    @synchronized (self.cachedPeriods) {
        [self.cachedPeriods removeAllObjects];
    }
}

// A distinct key keeps old search-based fallback results out of the weekly chart.
static NSString * const GHWeeklySnapshotKey = @"GHWeeklyTrendingPageSnapshot";

- (NSArray *)savedWeeklyRepositoriesWithDate:(NSDate **)date {
    NSDictionary *snapshot = [[NSUserDefaults standardUserDefaults] dictionaryForKey:GHWeeklySnapshotKey];
    if (![snapshot[@"repos"] count]) {
        NSString *path = [[NSBundle mainBundle] pathForResource:@"WeeklyTrending" ofType:@"plist"];
        if (path) snapshot = [NSDictionary dictionaryWithContentsOfFile:path];
    }
    NSMutableArray *repos = [NSMutableArray array];
    for (NSDictionary *item in snapshot[@"repos"]) {
        GHTrendingRepo *repo = [[GHTrendingRepo alloc] init];
        [repo setValuesForKeysWithDictionary:item];
        [repos addObject:repo];
    }
    if (date) *date = snapshot[@"date"];
    return repos;
}

- (void)saveWeeklyRepositories:(NSArray *)repos {
    NSArray *keys = @[@"ownerLogin", @"repoName", @"language", @"repoDescription", @"totalStarsText", @"starsThisWeekText"];
    NSMutableArray *rows = [NSMutableArray array];
    for (GHTrendingRepo *repo in repos) {
        NSMutableDictionary *row = [NSMutableDictionary dictionary];
        for (NSString *key in keys) [row setValue:[repo valueForKey:key] forKey:key];
        [rows addObject:row];
        if (rows.count == 3) break;
    }
    [[NSUserDefaults standardUserDefaults] setObject:@{@"date": [NSDate date], @"repos": rows} forKey:GHWeeklySnapshotKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

static NSString *GHFormatStarsCount(NSInteger count) {
    if (count < 0) count = 0;
    NSString *digits = [NSString stringWithFormat:@"%ld", (long)count];
    if (digits.length <= 3) return digits;
    NSMutableString *out = [NSMutableString stringWithCapacity:digits.length + digits.length / 3];
    NSUInteger len = digits.length;
    for (NSUInteger i = 0; i < len; i++) {
        if (i > 0 && ((len - i) % 3) == 0) [out appendString:@","];
        [out appendFormat:@"%C", [digits characterAtIndex:i]];
    }
    return out;
}

- (void)trendingRepositoriesSince:(NSString *)since completion:(void (^)(NSArray *repos, NSError *error))completion {
    NSString *period = since.length ? since : @"weekly";
    NSArray *cachedRepos = nil;
    @synchronized (self.cachedPeriods) {
        NSDictionary *entry = self.cachedPeriods[period];
        if (entry) {
            NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - [entry[@"time"] doubleValue];
            if (age >= 0 && age < kGHTrendingMemoryCacheTTL) {
                cachedRepos = entry[@"repos"];
            }
        }
    }
    if (cachedRepos.count > 0) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(cachedRepos, nil);
        });
        return;
    }

    __weak typeof(self) weakSelf = self;
    void (^storeAndComplete)(NSArray *, NSError *) = ^(NSArray *repos, NSError *error) {
        if (!error && repos.count > 0) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf) {
                @synchronized (strongSelf.cachedPeriods) {
                    strongSelf.cachedPeriods[period] = @{
                        @"repos": repos,
                        @"time": @([NSDate timeIntervalSinceReferenceDate])
                    };
                }
            }
        }
        if (completion) completion(repos, error);
    };

    NSString *url = [NSString stringWithFormat:@"https://github.com/trending?since=%@", period];
    void (^fallbackToAPI)(NSError *) = ^(NSError *prevError) {
        [self fetchTrendingFromSearchAPISince:period completion:^(NSArray *fallbackRepos, NSError *apiError) {
            if (fallbackRepos.count && [period isEqualToString:@"weekly"]) {
                [self saveWeeklyRepositories:fallbackRepos];
            }
            storeAndComplete(fallbackRepos, fallbackRepos.count ? nil : (apiError ?: prevError));
        }];
    };
    void (^fallbackToMirror)(NSError *) = ^(NSError *scrapeError) {
        [self fetchTrendingFromJSONMirrorSince:period completion:^(NSArray *mirrorRepos, NSError *mirrorError) {
            if (mirrorRepos.count) {
                if ([period isEqualToString:@"weekly"]) [self saveWeeklyRepositories:mirrorRepos];
                storeAndComplete(mirrorRepos, nil);
                return;
            }
            fallbackToAPI(mirrorError ?: scrapeError);
        }];
    };
    [self fetchTrendingURL:url completion:^(NSArray *repos, NSError *error) {
        if (repos.count) {
            if ([period isEqualToString:@"weekly"]) [self saveWeeklyRepositories:repos];
            storeAndComplete(repos, nil);
            return;
        }
        if (![period isEqualToString:@"weekly"]) {
            fallbackToMirror(error);
            return;
        }
        // GitHub also serves the same ranking with its spoken-language filter explicitly empty.
        [self fetchTrendingURL:[url stringByAppendingString:@"&spoken_language_code="] completion:^(NSArray *retry, NSError *retryError) {
            if (retry.count) {
                [self saveWeeklyRepositories:retry];
                storeAndComplete(retry, nil);
                return;
            }
            fallbackToMirror(retryError ?: error);
        }];
    }];
}

- (void)fetchTrendingFromJSONMirrorSince:(NSString *)period completion:(void (^)(NSArray *repos, NSError *error))completion {
    NSString *safePeriod = [period isEqualToString:@"daily"] ? @"daily"
                         : ([period isEqualToString:@"monthly"] ? @"monthly" : @"weekly");
    NSString *urlString = [NSString stringWithFormat:
        @"https://raw.githubusercontent.com/isboyjc/github-trending-api/main/data/%@/all.json",
        safePeriod];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSURLResponse *response = nil;
        NSError *error = nil;
        NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:&error];
        BOOL isHTTP = [response isKindOfClass:[NSHTTPURLResponse class]];
        NSInteger status = isHTTP ? [(NSHTTPURLResponse *)response statusCode] : 0;
        BOOL okStatus = !isHTTP || status == 200;

        NSMutableArray *repos = [NSMutableArray array];
        if (!error && okStatus && data.length > 0) {
            data = GHGunzipDataIfNeeded(data);
            id json = [GHJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSArray *items = [json isKindOfClass:[NSDictionary class]] ? json[@"items"] : nil;
            if ([items isKindOfClass:[NSArray class]]) {
                for (id item in items) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    NSString *title = [item[@"title"] isKindOfClass:[NSString class]] ? item[@"title"] : nil;
                    NSArray *parts = [title componentsSeparatedByString:@"/"];
                    if (parts.count != 2) continue;
                    NSString *owner = [parts[0] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    NSString *name = [parts[1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
                    if (owner.length == 0 || name.length == 0) continue;

                    GHTrendingRepo *repo = [[GHTrendingRepo alloc] init];
                    repo.ownerLogin = owner;
                    repo.repoName = name;
                    if ([item[@"language"] isKindOfClass:[NSString class]] && [item[@"language"] length] > 0) {
                        repo.language = item[@"language"];
                    }
                    if ([item[@"description"] isKindOfClass:[NSString class]] && [item[@"description"] length] > 0) {
                        repo.repoDescription = item[@"description"];
                    }
                    if ([item[@"stars"] isKindOfClass:[NSString class]] && [item[@"stars"] length] > 0) {
                        repo.totalStarsText = item[@"stars"];
                    }
                    if ([item[@"addStars"] isKindOfClass:[NSString class]] && [item[@"addStars"] length] > 0) {
                        repo.starsThisWeekText = item[@"addStars"];
                    }
                    [repos addObject:repo];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *failure = error ?: [NSError errorWithDomain:@"GHTrendingClient" code:status userInfo:nil];
            if (completion) completion(repos, repos.count ? nil : failure);
        });
    });
}

- (void)fetchTrendingFromSearchAPISince:(NSString *)period completion:(void (^)(NSArray *repos, NSError *error))completion {
    NSInteger days = [period isEqualToString:@"daily"] ? 2 : ([period isEqualToString:@"monthly"] ? 30 : 7);
    NSDate *cutoff = [NSDate dateWithTimeIntervalSinceNow:-(NSTimeInterval)(days * 24 * 60 * 60)];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyy-MM-dd";
    NSString *dateString = [formatter stringFromDate:cutoff];

    NSString *urlString = [NSString stringWithFormat:
        @"https://api.github.com/search/repositories?q=created:%%3E%@&sort=stars&order=desc&per_page=10",
        dateString];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:20];
    [request setValue:@"application/vnd.github.v3+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    NSString *token = [GHAuthManager sharedManager].accessToken;
    if (token.length > 0) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    }

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSURLResponse *response = nil;
        NSError *error = nil;
        NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:&error];
        BOOL isHTTP = [response isKindOfClass:[NSHTTPURLResponse class]];
        NSInteger status = isHTTP ? [(NSHTTPURLResponse *)response statusCode] : 0;
        BOOL okStatus = !isHTTP || status == 200;

        NSMutableArray *repos = [NSMutableArray array];
        if (!error && okStatus && data.length > 0) {
            id json = [GHJSONSerialization JSONObjectWithData:data options:0 error:nil];
            NSArray *items = [json isKindOfClass:[NSDictionary class]] ? json[@"items"] : nil;
            if ([items isKindOfClass:[NSArray class]]) {
                for (id item in items) {
                    if (![item isKindOfClass:[NSDictionary class]]) continue;
                    NSDictionary *ownerDict = [item[@"owner"] isKindOfClass:[NSDictionary class]] ? item[@"owner"] : nil;
                    NSString *owner = [ownerDict[@"login"] isKindOfClass:[NSString class]] ? ownerDict[@"login"] : nil;
                    NSString *name = [item[@"name"] isKindOfClass:[NSString class]] ? item[@"name"] : nil;
                    if (owner.length == 0 || name.length == 0) continue;

                    GHTrendingRepo *repo = [[GHTrendingRepo alloc] init];
                    repo.ownerLogin = owner;
                    repo.repoName = name;
                    if ([item[@"language"] isKindOfClass:[NSString class]]) repo.language = item[@"language"];
                    if ([item[@"description"] isKindOfClass:[NSString class]]) repo.repoDescription = item[@"description"];
                    if ([item[@"stargazers_count"] respondsToSelector:@selector(integerValue)]) {
                        repo.totalStarsText = GHFormatStarsCount([item[@"stargazers_count"] integerValue]);
                    }
                    repo.starsThisWeekText = nil;
                    [repos addObject:repo];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *failure = error ?: [NSError errorWithDomain:@"GHTrendingClient" code:status userInfo:nil];
            if (completion) completion(repos, repos.count ? nil : failure);
        });
    });
}

- (void)fetchTrendingURL:(NSString *)url completion:(void (^)(NSArray *, NSError *))completion {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:30];
    [request setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"text/html" forHTTPHeaderField:@"Accept"];
    [request setValue:@"en-US,en;q=0.9" forHTTPHeaderField:@"Accept-Language"];

    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSURLResponse *response = nil;
        NSError *error = nil;
        NSData *data = [NSURLConnection sendSynchronousRequest:request returningResponse:&response error:&error];
        BOOL isHTTP = [response isKindOfClass:[NSHTTPURLResponse class]];
        NSInteger status = isHTTP ? [(NSHTTPURLResponse *)response statusCode] : 0;
        BOOL okStatus = !isHTTP || status == 200;

        NSArray *repos = nil;
        if (!error && okStatus && data.length > 0) {
            data = GHGunzipDataIfNeeded(data);
            NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (html.length == 0) {
                html = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
            }
            if (html.length > 0) {
                repos = [self parseTrendingHTML:html];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *failure = error ?: [NSError errorWithDomain:@"GHTrendingClient" code:status userInfo:nil];
            if (completion) completion(repos, repos.count ? nil : failure);
        });
    });
}

- (NSString *)stripHTMLTags:(NSString *)text {
    if (text.length == 0 || [text rangeOfString:@"<"].location == NSNotFound) return text;
    NSMutableString *out = [NSMutableString stringWithCapacity:text.length];
    NSUInteger len = text.length;
    NSUInteger idx = 0;
    while (idx < len) {
        NSRange lt = [text rangeOfString:@"<" options:0 range:NSMakeRange(idx, len - idx)];
        if (lt.location == NSNotFound) {
            [out appendString:[text substringFromIndex:idx]];
            break;
        }
        if (lt.location > idx) {
            [out appendString:[text substringWithRange:NSMakeRange(idx, lt.location - idx)]];
        }
        NSRange gt = [text rangeOfString:@">" options:0 range:NSMakeRange(lt.location + 1, len - lt.location - 1)];
        if (gt.location == NSNotFound) break;
        idx = gt.location + 1;
    }
    return out;
}

- (NSString *)extractCountTokenFromString:(NSString *)text {
    if (text.length == 0) return nil;
    NSUInteger len = text.length;
    NSUInteger start = 0;
    while (start < len) {
        unichar c = [text characterAtIndex:start];
        if (c >= '0' && c <= '9') break;
        start++;
    }
    if (start >= len) return nil;
    NSUInteger end = start;
    while (end < len) {
        unichar c = [text characterAtIndex:end];
        if ((c >= '0' && c <= '9') || c == ',') end++;
        else break;
    }
    return end > start ? [text substringWithRange:NSMakeRange(start, end - start)] : nil;
}

- (NSArray *)parseTrendingHTML:(NSString *)html {
    NSMutableArray *results = [NSMutableArray array];
    NSUInteger searchLocation = 0;
    NSUInteger htmlLength = html.length;
    NSCharacterSet *slashSet = [NSCharacterSet characterSetWithCharactersInString:@"/"];

    while (searchLocation < htmlLength) {
        NSRange openRange = [html rangeOfString:@"<article"
                                        options:NSCaseInsensitiveSearch
                                          range:NSMakeRange(searchLocation, htmlLength - searchLocation)];
        if (openRange.location == NSNotFound) break;
        NSUInteger tagSearchStart = NSMaxRange(openRange);
        NSRange openEndRange = [html rangeOfString:@">"
                                           options:0
                                             range:NSMakeRange(tagSearchStart, htmlLength - tagSearchStart)];
        if (openEndRange.location == NSNotFound) break;
        NSUInteger bodyStart = NSMaxRange(openEndRange);
        NSRange closeRange = [html rangeOfString:@"</article"
                                         options:NSCaseInsensitiveSearch
                                           range:NSMakeRange(bodyStart, htmlLength - bodyStart)];
        if (closeRange.location == NSNotFound) break;

        NSString *article = [html substringWithRange:NSMakeRange(bodyStart, closeRange.location - bodyStart)];
        searchLocation = NSMaxRange(closeRange);
        NSUInteger artLen = article.length;

        // Owner / repo from <h2 ... href="/owner/repo" ... </h2>
        NSRange h2Open = [article rangeOfString:@"<h2" options:NSCaseInsensitiveSearch];
        if (h2Open.location == NSNotFound) continue;
        NSRange h2Close = [article rangeOfString:@"</h2>"
                                         options:NSCaseInsensitiveSearch
                                           range:NSMakeRange(NSMaxRange(h2Open), artLen - NSMaxRange(h2Open))];
        if (h2Close.location == NSNotFound) continue;
        NSRange h2Range = NSMakeRange(h2Open.location, NSMaxRange(h2Close) - h2Open.location);
        NSRange hrefStart = [article rangeOfString:@"href=\"/" options:0 range:h2Range];
        if (hrefStart.location == NSNotFound) continue;
        NSUInteger slugStart = NSMaxRange(hrefStart);
        NSRange hrefQuote = [article rangeOfString:@"\"" options:0 range:NSMakeRange(slugStart, NSMaxRange(h2Range) - slugStart)];
        if (hrefQuote.location == NSNotFound) continue;
        NSString *slug = [article substringWithRange:NSMakeRange(slugStart, hrefQuote.location - slugStart)];
        NSRange queryRange = [slug rangeOfString:@"?"];
        if (queryRange.location != NSNotFound) slug = [slug substringToIndex:queryRange.location];
        NSRange hashRange = [slug rangeOfString:@"#"];
        if (hashRange.location != NSNotFound) slug = [slug substringToIndex:hashRange.location];
        slug = [slug stringByTrimmingCharactersInSet:slashSet];
        NSArray *parts = [slug componentsSeparatedByString:@"/"];
        if (parts.count != 2) continue;
        NSString *owner = [self htmlUnescape:parts[0]];
        NSString *repoName = [self htmlUnescape:parts[1]];
        if (owner.length == 0 || repoName.length == 0) continue;

        GHTrendingRepo *repo = [[GHTrendingRepo alloc] init];
        repo.ownerLogin = owner;
        repo.repoName = repoName;

        // Description from <p class="col-9 ...">...</p>
        NSRange descOpen = [article rangeOfString:@"<p class=\"col-9" options:0];
        if (descOpen.location != NSNotFound) {
            NSRange descGT = [article rangeOfString:@">" options:0 range:NSMakeRange(NSMaxRange(descOpen), artLen - NSMaxRange(descOpen))];
            if (descGT.location != NSNotFound) {
                NSUInteger textStart = NSMaxRange(descGT);
                NSRange descClose = [article rangeOfString:@"</p>" options:NSCaseInsensitiveSearch range:NSMakeRange(textStart, artLen - textStart)];
                if (descClose.location != NSNotFound) {
                    NSString *rawDesc = [article substringWithRange:NSMakeRange(textStart, descClose.location - textStart)];
                    repo.repoDescription = [self htmlUnescape:[self stripHTMLTags:rawDesc]];
                }
            }
        }

        // Language from itemprop="programmingLanguage">...<
        NSRange langMarker = [article rangeOfString:@"itemprop=\"programmingLanguage\">" options:0];
        if (langMarker.location != NSNotFound) {
            NSUInteger langStart = NSMaxRange(langMarker);
            NSRange langEnd = [article rangeOfString:@"<" options:0 range:NSMakeRange(langStart, artLen - langStart)];
            if (langEnd.location != NSNotFound) {
                repo.language = [self htmlUnescape:[article substringWithRange:NSMakeRange(langStart, langEnd.location - langStart)]];
            }
        }

        // Total stars from /stargazers" ... </svg> ... </a>
        NSRange starsMarker = [article rangeOfString:@"/stargazers\"" options:0];
        if (starsMarker.location != NSNotFound) {
            NSUInteger afterStars = NSMaxRange(starsMarker);
            NSRange svgEnd = [article rangeOfString:@"</svg>" options:NSCaseInsensitiveSearch range:NSMakeRange(afterStars, artLen - afterStars)];
            if (svgEnd.location != NSNotFound) {
                NSUInteger countStart = NSMaxRange(svgEnd);
                NSRange aEnd = [article rangeOfString:@"</a>" options:NSCaseInsensitiveSearch range:NSMakeRange(countStart, artLen - countStart)];
                if (aEnd.location != NSNotFound) {
                    NSString *starsRaw = [article substringWithRange:NSMakeRange(countStart, aEnd.location - countStart)];
                    repo.totalStarsText = [self extractCountTokenFromString:starsRaw];
                }
            }
        }

        // Period stars from float-sm-right"> ... </svg> ... <digits>
        NSRange weekMarker = [article rangeOfString:@"float-sm-right\">" options:0];
        if (weekMarker.location != NSNotFound) {
            NSUInteger afterWeek = NSMaxRange(weekMarker);
            NSRange svgEnd = [article rangeOfString:@"</svg>" options:NSCaseInsensitiveSearch range:NSMakeRange(afterWeek, artLen - afterWeek)];
            if (svgEnd.location != NSNotFound) {
                NSUInteger countStart = NSMaxRange(svgEnd);
                NSString *tail = [article substringWithRange:NSMakeRange(countStart, MIN((NSUInteger)64, artLen - countStart))];
                repo.starsThisWeekText = [self extractCountTokenFromString:tail];
            }
        }

        [results addObject:repo];
    }

    return results;
}

- (NSString *)htmlUnescape:(NSString *)text {
    if (text.length == 0) return text;
    NSString *result = text;
    result = [result stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
    result = [result stringByReplacingOccurrencesOfString:@"&quot;" withString:@"\""];
    result = [result stringByReplacingOccurrencesOfString:@"&#39;" withString:@"'"];
    result = [result stringByReplacingOccurrencesOfString:@"&lt;" withString:@"<"];
    result = [result stringByReplacingOccurrencesOfString:@"&gt;" withString:@">"];
    return [result stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

@end
