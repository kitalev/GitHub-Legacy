#import "GHAPIClient.h"
#import "GHJSONSerialization.h"
#import "GHAuthManager.h"
#import "GHLocalization.h"
#import "GHDiskCache.h"
#import "GHCompat.h"

NSString * const kGHStarredReposDidChangeNotification = @"GHStarredReposDidChangeNotification";

static NSString * const kGHBaseURL = @"https://api.github.com";
static const NSTimeInterval kGHAPIMemoryCacheTTL = 30.0;

static NSOperationQueue *GHAPIResponseQueue(void) {
    static NSOperationQueue *queue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = GHIsLowMemoryDevice() ? 2 : 4;
    });
    return queue;
}

static NSOperationQueue *GHAPIDiskWriteQueue(void) {
    static NSOperationQueue *queue = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = [[NSOperationQueue alloc] init];
        queue.maxConcurrentOperationCount = 1;
    });
    return queue;
}

static GHJSONCompletionBlock GHJSONCompletionOnMain(GHJSONCompletionBlock completion) {
    if (completion == nil) return nil;
    return ^(id jsonObject, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(jsonObject, error);
        });
    };
}

static GHTextCompletionBlock GHTextCompletionOnMain(GHTextCompletionBlock completion) {
    if (completion == nil) return nil;
    return ^(NSString *text, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(text, error);
        });
    };
}

static GHStatusCompletionBlock GHStatusCompletionOnMain(GHStatusCompletionBlock completion) {
    if (completion == nil) return nil;
    return ^(NSInteger statusCode, NSString *message, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(statusCode, message, error);
        });
    };
}

@interface GHAPIClient ()
@property (atomic, assign) NSTimeInterval serverNotificationPollInterval;
@property (nonatomic, strong) NSCache *memoryCache;
@property (nonatomic, strong) NSMutableDictionary *inFlightGETs;
@end

@implementation GHAPIClient

+ (instancetype)sharedClient {
    static GHAPIClient *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[GHAPIClient alloc] init];
    });
    return instance;
}

- (id)init {
    self = [super init];
    if (self) {
        _memoryCache = [[NSCache alloc] init];
        _memoryCache.countLimit = GHIsLowMemoryDevice() ? 40 : 120;
        _inFlightGETs = [NSMutableDictionary dictionary];
    }
    return self;
}

- (void)clearMemoryCache {
    [self.memoryCache removeAllObjects];
}

- (void)getJSONFromPath:(NSString *)path completion:(GHJSONCompletionBlock)completion {
    [self getJSONFromPath:path accept:@"application/vnd.github.v3+json" completion:completion];
}

- (void)getJSONFromPath:(NSString *)path accept:(NSString *)accept completion:(GHJSONCompletionBlock)completion {
    [self getJSONFromPath:path accept:accept revalidate:YES completion:GHJSONCompletionOnMain(completion)];
}

static NSString *GHAPICacheDirectory(void) {
    static NSString *directory = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        directory = GHDiskCacheDirectory(@"APIResponses");
        GHDiskCachePruneInBackground(directory, 10 * 1024 * 1024);
    });
    return directory;
}

// Without a token GitHub allows 60 requests an hour, and there even a "not modified"
// answer counts. So signed-out users get recent answers straight from disk.
static const NSTimeInterval kGHAnonymousCacheLifetime = 10 * 60;

static NSString *GHAPIHeader(NSHTTPURLResponse *response, NSString *name) {
    NSDictionary *headers = response.allHeaderFields;
    for (id key in headers) {
        if ([key isKindOfClass:[NSString class]] && [key caseInsensitiveCompare:name] == NSOrderedSame) {
            return [headers[key] description];
        }
    }
    return nil;
}

static BOOL GHAPIIsRateLimited(NSHTTPURLResponse *response) {
    if (response.statusCode != 403 && response.statusCode != 429) return NO;
    return [GHAPIHeader(response, @"X-RateLimit-Remaining") isEqualToString:@"0"];
}

static NSError *GHAPIRateLimitError(NSHTTPURLResponse *response, BOOL signedIn) {
    NSString *when = @"";
    NSTimeInterval reset = [GHAPIHeader(response, @"X-RateLimit-Reset") doubleValue];
    if (reset > 0) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterNoStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        when = [formatter stringFromDate:[NSDate dateWithTimeIntervalSince1970:reset]];
    }
    NSString *message;
    if (signedIn) {
        message = when.length > 0
            ? [NSString stringWithFormat:GHL(@"Лимит запросов GitHub исчерпан. Он обновится в %@."), when]
            : GHL(@"Лимит запросов GitHub исчерпан. Попробуйте позже.");
    } else {
        message = when.length > 0
            ? [NSString stringWithFormat:GHL(@"Без входа GitHub даёт 60 запросов в час, и они закончились. Лимит обновится в %@. Войдите в аккаунт в настройках, чтобы получить 5000 запросов в час."), when]
            : GHL(@"Без входа GitHub даёт 60 запросов в час, и они закончились. Войдите в аккаунт в настройках, чтобы получить 5000 запросов в час.");
    }
    return [NSError errorWithDomain:@"GHAPIClient"
                               code:response.statusCode
                           userInfo:@{NSLocalizedDescriptionKey: message, @"GHRateLimited": @YES}];
}

- (void)getJSONFromPath:(NSString *)path
                 accept:(NSString *)accept
             revalidate:(BOOL)revalidate
             completion:(GHJSONCompletionBlock)mainCompletion {
    NSString *urlString = [NSString stringWithFormat:@"%@%@", kGHBaseURL, path];
    NSURL *url = [NSURL URLWithString:urlString];
    BOOL fetchingNotifications = [path hasPrefix:@"/notifications?"];
    NSString *token = [GHAuthManager sharedManager].accessToken;

    NSString *identity = [NSString stringWithFormat:@"%@\n%@\n%@", urlString, accept ?: @"", token ?: @""];
    NSString *cacheKey = GHDiskCacheKey(identity);

    if (revalidate && !fetchingNotifications) {
        NSDictionary *entry = [self.memoryCache objectForKey:cacheKey];
        if (entry) {
            NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - [entry[@"time"] doubleValue];
            if (age >= 0 && age < kGHAPIMemoryCacheTTL) {
                if (mainCompletion) mainCompletion(entry[@"data"], nil);
                return;
            }
        }
    }

    if (revalidate) {
        @synchronized (self.inFlightGETs) {
            NSMutableArray *waiters = self.inFlightGETs[cacheKey];
            if (waiters) {
                if (mainCompletion) [waiters addObject:[mainCompletion copy]];
                return;
            }
            waiters = [NSMutableArray array];
            if (mainCompletion) [waiters addObject:[mainCompletion copy]];
            self.inFlightGETs[cacheKey] = waiters;
        }
    }

    __weak typeof(self) weakSelf = self;
    void (^deliver)(id, NSError *) = ^(id jsonObject, NSError *error) {
        if (!revalidate) {
            if (mainCompletion) mainCompletion(jsonObject, error);
            return;
        }
        __strong typeof(weakSelf) strongSelf = weakSelf;
        NSArray *waiters = nil;
        if (strongSelf) {
            @synchronized (strongSelf.inFlightGETs) {
                waiters = strongSelf.inFlightGETs[cacheKey];
                [strongSelf.inFlightGETs removeObjectForKey:cacheKey];
            }
        } else if (mainCompletion) {
            mainCompletion(jsonObject, error);
            return;
        }
        for (GHJSONCompletionBlock waiter in waiters) {
            waiter(jsonObject, error);
        }
    };

    [GHAPIResponseQueue() addOperationWithBlock:^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            deliver(nil, nil);
            return;
        }

        NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
        [request setValue:accept forHTTPHeaderField:@"Accept"];
        [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
        [request setTimeoutInterval:15.0];
        request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;

        if (token.length > 0) {
            [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
        }

        NSString *cacheBase = [GHAPICacheDirectory() stringByAppendingPathComponent:cacheKey];
        NSString *bodyPath = [cacheBase stringByAppendingPathExtension:@"json"];
        NSString *etagPath = [cacheBase stringByAppendingPathExtension:@"etag"];
        NSString *modifiedPath = fetchingNotifications ? [cacheBase stringByAppendingPathExtension:@"modified"] : nil;
        NSFileManager *fileManager = [NSFileManager defaultManager];
        if (revalidate && [fileManager fileExistsAtPath:bodyPath]) {
            NSString *etag = [NSString stringWithContentsOfFile:etagPath encoding:NSUTF8StringEncoding error:NULL];
            NSString *modified = modifiedPath ? [NSString stringWithContentsOfFile:modifiedPath encoding:NSUTF8StringEncoding error:NULL] : nil;
            if (modified.length > 0) {
                [request setValue:modified forHTTPHeaderField:@"If-Modified-Since"];
            } else if (etag.length > 0) {
                [request setValue:etag forHTTPHeaderField:@"If-None-Match"];
            }
        }
        BOOL conditional = [request valueForHTTPHeaderField:@"If-None-Match"] != nil ||
            [request valueForHTTPHeaderField:@"If-Modified-Since"] != nil;

        if (conditional && token.length == 0) {
            NSDate *saved = [fileManager attributesOfItemAtPath:bodyPath error:NULL][NSFileModificationDate];
            NSTimeInterval age = saved ? -[saved timeIntervalSinceNow] : -1;
            if (age >= 0 && age < kGHAnonymousCacheLifetime) {
                NSData *cached = [NSData dataWithContentsOfFile:bodyPath];
                id jsonObject = cached.length > 0 ? [GHJSONSerialization JSONObjectWithData:cached options:0 error:nil] : nil;
                if (jsonObject == nil) {
                    [fileManager removeItemAtPath:bodyPath error:NULL];
                    [strongSelf getJSONFromPath:path accept:accept revalidate:NO completion:deliver];
                    return;
                }
                if (!fetchingNotifications) {
                    [strongSelf.memoryCache setObject:@{@"data": jsonObject, @"time": @([NSDate timeIntervalSinceReferenceDate])} forKey:cacheKey];
                }
                deliver(jsonObject, nil);
                return;
            }
        }

        [NSURLConnection sendAsynchronousRequest:request
                                            queue:GHAPIResponseQueue()
                                completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
            __strong typeof(weakSelf) innerSelf = weakSelf;
            if (!innerSelf) {
                deliver(nil, connectionError);
                return;
            }
            if (connectionError) {
                deliver(nil, connectionError);
                return;
            }

            NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
            NSString *lastModified = nil;
            if (fetchingNotifications) {
                NSDictionary *headers = httpResponse.allHeaderFields;
                for (NSString *name in headers) {
                    if ([name caseInsensitiveCompare:@"X-Poll-Interval"] == NSOrderedSame) {
                        innerSelf.serverNotificationPollInterval = [[headers[name] description] doubleValue];
                    } else if ([name caseInsensitiveCompare:@"Last-Modified"] == NSOrderedSame) {
                        lastModified = [headers[name] description];
                    }
                }
            }
            if (httpResponse.statusCode == 304 || (conditional && httpResponse.statusCode == 200 && data.length == 0)) {
                NSData *cached = [NSData dataWithContentsOfFile:bodyPath];
                if (cached.length == 0) {
                    [innerSelf getJSONFromPath:path accept:accept revalidate:NO completion:deliver];
                    return;
                }
                NSError *jsonError = nil;
                id jsonObject = [GHJSONSerialization JSONObjectWithData:cached options:0 error:&jsonError];
                if (!jsonError && jsonObject != nil && !fetchingNotifications) {
                    [innerSelf.memoryCache setObject:@{@"data": jsonObject, @"time": @([NSDate timeIntervalSinceReferenceDate])} forKey:cacheKey];
                }
                deliver(jsonObject, jsonError);
                GHDiskCacheTouch(bodyPath);
                return;
            }

            if (GHAPIIsRateLimited(httpResponse)) {
                // Out of requests: an older saved answer is better than an error.
                NSData *cached = fetchingNotifications ? nil : [NSData dataWithContentsOfFile:bodyPath];
                id staleObject = cached.length > 0 ? [GHJSONSerialization JSONObjectWithData:cached options:0 error:nil] : nil;
                if (staleObject != nil && !fetchingNotifications) {
                    [innerSelf.memoryCache setObject:@{@"data": staleObject, @"time": @([NSDate timeIntervalSinceReferenceDate])} forKey:cacheKey];
                }
                deliver(staleObject, staleObject ? nil : GHAPIRateLimitError(httpResponse, token.length > 0));
                return;
            }

            if (httpResponse.statusCode >= 400) {
                NSString *githubMessage = nil;
                id errorJSON = data.length > 0 ? [GHJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
                if ([errorJSON isKindOfClass:[NSDictionary class]]) {
                    id msg = errorJSON[@"message"];
                    if ([msg isKindOfClass:[NSString class]]) githubMessage = msg;
                }
                NSString *acceptedPermissions = [httpResponse.allHeaderFields[@"X-Accepted-GitHub-Permissions"] description];

                NSString *description = githubMessage.length > 0
                    ? [NSString stringWithFormat:@"HTTP %ld: %@", (long)httpResponse.statusCode, githubMessage]
                    : [NSString stringWithFormat:@"HTTP %ld", (long)httpResponse.statusCode];

                NSMutableDictionary *userInfo = [NSMutableDictionary dictionaryWithObject:description forKey:NSLocalizedDescriptionKey];
                if (acceptedPermissions.length > 0) userInfo[@"GHAcceptedPermissions"] = acceptedPermissions;

                NSError *httpError = [NSError errorWithDomain:@"GHAPIClient"
                                                           code:httpResponse.statusCode
                                                       userInfo:userInfo];
                deliver(nil, httpError);
                return;
            }

            NSError *jsonError = nil;
            id jsonObject = [GHJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];
            if (!jsonError && jsonObject != nil && !fetchingNotifications) {
                [innerSelf.memoryCache setObject:@{@"data": jsonObject, @"time": @([NSDate timeIntervalSinceReferenceDate])} forKey:cacheKey];
            }

            deliver(jsonObject, jsonError);

            if (httpResponse.statusCode == 200 && data.length > 0) {
                NSString *etag = [httpResponse.allHeaderFields[@"Etag"] description];
                if (etag.length == 0) etag = [httpResponse.allHeaderFields[@"ETag"] description];
                if (etag.length > 0 || lastModified.length > 0) {
                    NSData *dataCopy = [data copy];
                    NSString *etagCopy = [etag copy];
                    NSString *modifiedCopy = [lastModified copy];
                    [GHAPIDiskWriteQueue() addOperationWithBlock:^{
                        NSFileManager *fm = [NSFileManager defaultManager];
                        [fm removeItemAtPath:etagPath error:NULL];
                        if (modifiedPath) [fm removeItemAtPath:modifiedPath error:NULL];
                        if ([dataCopy writeToFile:bodyPath atomically:YES]) {
                            if (etagCopy.length > 0) [etagCopy writeToFile:etagPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                            if (modifiedCopy.length > 0) {
                                [modifiedCopy writeToFile:modifiedPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                            }
                        }
                    }];
                }
            }
        }];
    }];
}

- (void)searchRepositoriesWithQuery:(NSString *)query completion:(GHJSONCompletionBlock)completion {
    NSString *escapedQuery = [query stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];

    NSString *path = [NSString stringWithFormat:@"/search/repositories?q=%@", escapedQuery];
    [self getJSONFromPath:path completion:completion];
}

- (void)searchIssuesAndPullRequestsWithQuery:(NSString *)query completion:(GHJSONCompletionBlock)completion {
    NSString *escapedQuery = [query stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSString *path = [NSString stringWithFormat:@"/search/issues?q=%@&per_page=50", escapedQuery];
    [self getJSONFromPath:path completion:completion];
}

- (void)labelsForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/labels?per_page=100", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

- (void)searchUsersWithQuery:(NSString *)query completion:(GHJSONCompletionBlock)completion {
    NSString *escapedQuery = [query stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSString *path = [NSString stringWithFormat:@"/search/users?q=%@", escapedQuery];
    [self getJSONFromPath:path completion:completion];
}

- (void)releasesForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

- (void)releasesForOwner:(NSString *)owner repo:(NSString *)repo page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:[NSString stringWithFormat:@"/repos/%@/%@/releases", owner, repo] page:page completion:completion];
}

static NSString *GHEscapedComparisonRef(NSString *ref) {
    return CFBridgingRelease(CFURLCreateStringByAddingPercentEscapes(NULL, (__bridge CFStringRef)ref, NULL,
                                                                    CFSTR("/:?#[]@!$&'()*+,;=%"), kCFStringEncodingUTF8));
}

- (void)compareRefsForRepositoryPath:(NSString *)repository base:(NSString *)base head:(NSString *)head
                                page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"%@/compare/%@...%@?per_page=30&page=%ld", repository,
                      GHEscapedComparisonRef(base), GHEscapedComparisonRef(head), (long)page];
    [self getJSONFromPath:path completion:completion];
}

- (void)resolveTagObject:(id)object repositoryPath:(NSString *)repository remainingDepth:(NSUInteger)remainingDepth
              completion:(GHTextCompletionBlock)completion {
    NSString *sha = [object isKindOfClass:[NSDictionary class]] && [object[@"sha"] isKindOfClass:[NSString class]]
        ? object[@"sha"] : nil;
    NSString *type = sha.length > 0 && [object[@"type"] isKindOfClass:[NSString class]] ? object[@"type"] : nil;
    if ([type isEqualToString:@"commit"]) {
        completion(sha, nil);
    } else if (remainingDepth > 0 && [type isEqualToString:@"tag"]) {
        NSString *path = [NSString stringWithFormat:@"%@/git/tags/%@", repository, GHEscapedComparisonRef(sha)];
        [self getJSONFromPath:path completion:^(id result, NSError *error) {
            if (error) {
                completion(nil, error);
            } else {
                id target = [result isKindOfClass:[NSDictionary class]] ? result[@"object"] : nil;
                [self resolveTagObject:target repositoryPath:repository remainingDepth:remainingDepth - 1 completion:completion];
            }
        }];
    } else {
        completion(nil, nil);
    }
}

- (void)commitForReleaseTag:(NSString *)tag repositoryPath:(NSString *)repository completion:(GHTextCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"%@/git/ref/tags/%@", repository, GHEscapedComparisonRef(tag)];
    [self getJSONFromPath:path completion:^(id result, NSError *error) {
        if (error) {
            completion(nil, error);
        } else {
            id object = [result isKindOfClass:[NSDictionary class]] ? result[@"object"] : nil;
            [self resolveTagObject:object repositoryPath:repository remainingDepth:8 completion:completion];
        }
    }];
}

- (void)compareReleaseTagsForOwner:(NSString *)owner repo:(NSString *)repo base:(NSString *)base head:(NSString *)head
                             page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    if (!completion) return;
    NSString *repository = [NSString stringWithFormat:@"/repos/%@/%@", owner, repo];
    [self compareRefsForRepositoryPath:repository base:[@"tags/" stringByAppendingString:base]
                                  head:[@"tags/" stringByAppendingString:head] page:page completion:^(id result, NSError *error) {
        BOOL rejectedTag = [error.domain isEqualToString:@"GHAPIClient"] && (error.code == 404 || error.code == 422);
        if (!rejectedTag) {
            completion(result, error);
            return;
        }
        [self commitForReleaseTag:base repositoryPath:repository completion:^(NSString *baseSHA, NSError *baseError) {
            if (baseSHA.length == 0) {
                completion(nil, [self comparisonErrorForTag:base underlyingError:baseError ?: error]);
                return;
            }
            [self commitForReleaseTag:head repositoryPath:repository completion:^(NSString *headSHA, NSError *headError) {
                if (headSHA.length == 0) {
                    completion(nil, [self comparisonErrorForTag:head underlyingError:headError ?: error]);
                    return;
                }
                [self compareRefsForRepositoryPath:repository base:baseSHA head:headSHA page:page completion:completion];
            }];
        }];
    }];
}

- (NSError *)comparisonErrorForTag:(NSString *)tag underlyingError:(NSError *)error {
    if (![error.domain isEqualToString:@"GHAPIClient"] || (error.code != 404 && error.code != 422)) return error;
    NSString *message = [NSString stringWithFormat:GHL(@"Не удалось найти коммит для тега %@."), tag];
    return [NSError errorWithDomain:error.domain code:error.code
                           userInfo:@{NSLocalizedDescriptionKey: message, NSUnderlyingErrorKey: error}];
}

- (void)releaseForOwner:(NSString *)owner repo:(NSString *)repo releaseID:(long long)releaseID completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases/%lld", owner, repo, releaseID];
    [self getJSONFromPath:path completion:completion];
}

- (void)latestReleaseForUpdateCheckForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases/latest", owner, repo];
    [self getJSONFromPath:path accept:@"application/vnd.github.v3+json" revalidate:NO completion:GHJSONCompletionOnMain(completion)];
}

- (void)latestReleaseForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases/latest", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

- (void)releaseForOwner:(NSString *)owner repo:(NSString *)repo tag:(NSString *)tag completion:(GHJSONCompletionBlock)completion {
    NSString *escapedTag = [tag stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases/tags/%@", owner, repo, escapedTag];
    [self getJSONFromPath:path completion:completion];
}

- (void)currentUserWithCompletion:(GHJSONCompletionBlock)completion {
    [self getJSONFromPath:@"/user" completion:completion];
}

- (void)repoDetailForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

- (void)starredRepositoriesWithCompletion:(GHJSONCompletionBlock)completion {
    [self starredRepositoriesPage:1 completion:completion];
}

- (void)starredCountForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    NSString *path = login.length > 0 ? [NSString stringWithFormat:@"/users/%@/starred", login] : @"/user/starred";
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@?per_page=1", kGHBaseURL, path]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:15];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"application/vnd.github.v3+json" forHTTPHeaderField:@"Accept"];
    NSString *token = [GHAuthManager sharedManager].accessToken;
    if (token.length > 0) [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    GHJSONCompletionBlock onMain = GHJSONCompletionOnMain(completion);
    [NSURLConnection sendAsynchronousRequest:request queue:GHAPIResponseQueue()
                           completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
        if (!error && http.statusCode != 200) error = [self errorForHTTPResponse:http data:data];
        id result = error ? nil : [GHJSONSerialization JSONObjectWithData:data options:0 error:&error];
        if (![result isKindOfClass:[NSArray class]]) {
            if (onMain) onMain(nil, error);
            return;
        }

        // The final page number is the exact count when each page contains one entry.
        NSString *link = GHAPIHeader(http, @"Link") ?: @"";
        static NSRegularExpression *lastPagePattern;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            lastPagePattern = [NSRegularExpression regularExpressionWithPattern:@"<[^>]*[?&]page=([0-9]+)[^>]*>;\\s*rel=\"last\""
                                                                           options:0 error:nil];
        });
        NSTextCheckingResult *match = [lastPagePattern firstMatchInString:link options:0 range:NSMakeRange(0, link.length)];
        if (match) {
            if (onMain) onMain(@([[link substringWithRange:[match rangeAtIndex:1]] integerValue]), nil);
        } else if ([link rangeOfString:@"rel=\"next\""].location == NSNotFound) {
            if (onMain) onMain(@([(NSArray *)result count]), nil);
        } else {
            [self countStarredAtPath:path page:1 total:0 completion:onMain];
        }
    }];
}

- (void)countStarredAtPath:(NSString *)path page:(NSInteger)page total:(NSUInteger)total completion:(GHJSONCompletionBlock)completion {
    NSString *paged = [NSString stringWithFormat:@"%@?per_page=100&page=%ld", path, (long)page];
    [self getJSONFromPath:paged completion:^(id result, NSError *error) {
        if (error || ![result isKindOfClass:[NSArray class]]) {
            if (completion) completion(nil, error);
            return;
        }
        NSUInteger count = [(NSArray *)result count];
        if (count == 100) {
            [self countStarredAtPath:path page:page + 1 total:total + count completion:completion];
        } else if (completion) {
            completion(@(total + count), nil);
        }
    }];
}

- (void)emojisWithCompletion:(GHJSONCompletionBlock)completion {
    [self getJSONFromPath:@"/emojis" completion:completion];
}

- (NSTimeInterval)notificationPollInterval {
    return MAX(60.0, self.serverNotificationPollInterval);
}

- (void)notificationsShowingAll:(BOOL)all page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/notifications?all=%@&participating=false", all ? @"true" : @"false"];
    [self getListFromPath:path page:page completion:completion];
}

- (void)markNotificationThreadRead:(NSString *)threadID completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/notifications/threads/%@", threadID];
    [self performStatusRequestWithMethod:@"PATCH" path:path completion:completion];
}

- (void)markAllNotificationsReadWithCompletion:(GHStatusCompletionBlock)completion {
    [self performStatusRequestWithMethod:@"PUT" path:@"/notifications" completion:completion];
}

- (void)createCommentForOwner:(NSString *)owner
                         repo:(NSString *)repo
                       number:(NSInteger)number
                         body:(NSString *)body
                   completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/issues/%ld/comments", owner, repo, (long)number];
    [self postJSONToPath:path parameters:@{@"body": body ?: @""} completion:completion];
}

- (void)workflowRunsForOwner:(NSString *)owner repo:(NSString *)repo page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/actions/runs", owner, repo];
    [self getListFromPath:path page:page completion:completion];
}

- (void)workflowsForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/actions/workflows?per_page=1", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

- (void)workflowRunForOwner:(NSString *)owner repo:(NSString *)repo runID:(long long)runID completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/actions/runs/%lld", owner, repo, runID];
    [self getJSONFromPath:path completion:completion];
}

- (void)jobsForOwner:(NSString *)owner repo:(NSString *)repo runID:(long long)runID completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/actions/runs/%lld/jobs?per_page=100", owner, repo, runID];
    [self getJSONFromPath:path completion:completion];
}

- (void)checkStatesForOwner:(NSString *)owner repo:(NSString *)repo shas:(NSArray *)shas completion:(GHJSONCompletionBlock)completion {
    NSMutableString *fields = [NSMutableString string];
    NSMutableArray *requested = [NSMutableArray array];
    NSCharacterSet *hex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
    for (NSString *sha in shas) {
        if (![sha isKindOfClass:[NSString class]] || sha.length == 0 || [sha rangeOfCharacterFromSet:hex].location != NSNotFound) continue;
        [fields appendFormat:@"c%lu: object(oid: \"%@\") { ... on Commit { statusCheckRollup { state } } } ",
                             (unsigned long)requested.count, sha];
        [requested addObject:sha];
    }
    if (requested.count == 0) {
        if (completion) completion(@{}, nil);
        return;
    }
    NSString *safeOwner = [owner stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *safeRepo = [repo stringByReplacingOccurrencesOfString:@"\"" withString:@""];
    NSString *query = [NSString stringWithFormat:@"query { repository(owner: \"%@\", name: \"%@\") { %@} }", safeOwner, safeRepo, fields];
    [self graphQLQuery:query completion:^(id jsonObject, NSError *error) {
        if (error) {
            if (completion) completion(nil, error);
            return;
        }
        NSDictionary *data = [jsonObject isKindOfClass:[NSDictionary class]] ? jsonObject[@"data"] : nil;
        if (![data isKindOfClass:[NSDictionary class]] && [jsonObject isKindOfClass:[NSDictionary class]]) data = jsonObject;
        NSDictionary *repository = [data isKindOfClass:[NSDictionary class]] ? data[@"repository"] : nil;
        NSMutableDictionary *states = [NSMutableDictionary dictionary];
        if ([repository isKindOfClass:[NSDictionary class]]) {
            for (NSUInteger i = 0; i < requested.count; i++) {
                NSDictionary *commit = repository[[NSString stringWithFormat:@"c%lu", (unsigned long)i]];
                NSDictionary *rollup = [commit isKindOfClass:[NSDictionary class]] ? commit[@"statusCheckRollup"] : nil;
                NSString *state = [rollup isKindOfClass:[NSDictionary class]] ? rollup[@"state"] : nil;
                if ([state isKindOfClass:[NSString class]]) states[requested[i]] = state;
            }
        }
        if (completion) completion(states, nil);
    }];
}

- (void)postJSONToPath:(NSString *)path parameters:(NSDictionary *)parameters completion:(GHJSONCompletionBlock)completion {
    [self sendJSONWithMethod:@"POST" path:path parameters:parameters completion:completion];
}

- (void)setState:(NSString *)state forIssueNumber:(NSInteger)number owner:(NSString *)owner repo:(NSString *)repo
      completion:(GHJSONCompletionBlock)completion {
    // The issues endpoint closes and reopens pull requests too.
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/issues/%ld", owner, repo, (long)number];
    [self sendJSONWithMethod:@"PATCH" path:path parameters:@{@"state": state ?: @"closed"} completion:completion];
}

- (void)sendJSONWithMethod:(NSString *)method path:(NSString *)path parameters:(NSDictionary *)parameters completion:(GHJSONCompletionBlock)completion {
    if ([GHAuthManager sharedManager].accessToken.length == 0) {
        NSError *authError = [NSError errorWithDomain:@"GHAPIClient"
                                                   code:401
                                               userInfo:@{NSLocalizedDescriptionKey: GHL(@"Войдите в аккаунт в настройках.")}];
        if (completion) completion(nil, authError);
        return;
    }

    NSMutableURLRequest *request = [self requestWithMethod:method path:path accept:@"application/vnd.github.v3+json"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setTimeoutInterval:30.0];

    NSError *encodeError = nil;
    NSData *bodyData = [GHJSONSerialization dataWithJSONObject:parameters ?: @{} options:0 error:&encodeError];
    if (encodeError) {
        if (completion) completion(nil, encodeError);
        return;
    }
    request.HTTPBody = bodyData;

    GHJSONCompletionBlock mainCompletion = GHJSONCompletionOnMain(completion);
    [NSURLConnection sendAsynchronousRequest:request
                                        queue:GHAPIResponseQueue()
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        if (connectionError) {
            if (mainCompletion) mainCompletion(nil, connectionError);
            return;
        }
        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        if (httpResponse.statusCode >= 400) {
            if (mainCompletion) mainCompletion(nil, [self errorForHTTPResponse:httpResponse data:data]);
            return;
        }
        [self clearMemoryCache];
        NSError *jsonError = nil;
        id jsonObject = data.length > 0 ? [GHJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        if (mainCompletion) mainCompletion(jsonObject, jsonError);
    }];
}

const NSInteger GHAPIListPageSize = 50;

- (void)getListFromPath:(NSString *)path page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSString *separator = [path rangeOfString:@"?"].location == NSNotFound ? @"?" : @"&";
    NSString *pagedPath = [NSString stringWithFormat:@"%@%@per_page=%ld&page=%ld",
                           path, separator, (long)GHAPIListPageSize, (long)MAX(page, (NSInteger)1)];
    [self getJSONFromPath:pagedPath completion:completion];
}

- (void)starredRepositoriesPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:@"/user/starred" page:page completion:completion];
}

- (void)starredRepositoriesForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:[NSString stringWithFormat:@"/users/%@/starred", login] page:page completion:completion];
}

- (void)repositoriesForCurrentUserPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:@"/user/repos?sort=updated&affiliation=owner,collaborator" page:page completion:completion];
}

- (void)repositoriesForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:[NSString stringWithFormat:@"/users/%@/repos?sort=updated", login] page:page completion:completion];
}

- (void)followersForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:[NSString stringWithFormat:@"/users/%@/followers", login] page:page completion:completion];
}

- (void)followingForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:[NSString stringWithFormat:@"/users/%@/following", login] page:page completion:completion];
}

- (void)organizationsForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self getListFromPath:[NSString stringWithFormat:@"/users/%@/orgs", login] page:page completion:completion];
}

- (void)starredRepositoriesByRecentPushWithCompletion:(GHJSONCompletionBlock)completion {
    [self getJSONFromPath:@"/user/starred?per_page=50&sort=updated&direction=desc" completion:completion];
}

- (void)newestReleaseForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases?per_page=1", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

static NSString *GHBase64Encode(NSData *data) {
    static const char table[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    const uint8_t *bytes = data.bytes;
    NSUInteger length = data.length;
    NSMutableData *output = [NSMutableData dataWithLength:((length + 2) / 3) * 4];
    char *out = output.mutableBytes;
    NSUInteger o = 0;
    for (NSUInteger i = 0; i < length; i += 3) {
        uint32_t value = (uint32_t)bytes[i] << 16;
        if (i + 1 < length) value |= (uint32_t)bytes[i + 1] << 8;
        if (i + 2 < length) value |= bytes[i + 2];
        out[o++] = table[(value >> 18) & 63];
        out[o++] = table[(value >> 12) & 63];
        out[o++] = i + 1 < length ? table[(value >> 6) & 63] : '=';
        out[o++] = i + 2 < length ? table[value & 63] : '=';
    }
    return [[NSString alloc] initWithData:output encoding:NSASCIIStringEncoding];
}

static NSString *GHRawPathEncode(NSString *path) {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *component in [path componentsSeparatedByString:@"/"]) {
        [parts addObject:[component stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: component];
    }
    return [parts componentsJoinedByString:@"/"];
}

// Fetches owner/repo/HEAD/path from raw.githubusercontent.com. Calls back on the main thread
// with a contents-API-shaped dictionary, or nil when the file is not there.
- (void)rawContentsForOwner:(NSString *)owner repo:(NSString *)repo path:(NSString *)path
                 completion:(void (^)(NSDictionary *contents))completion {
    NSString *urlString = [NSString stringWithFormat:@"https://raw.githubusercontent.com/%@/%@/HEAD/%@",
                           owner, repo, GHRawPathEncode(path)];
    NSString *cacheKey = GHDiskCacheKey([@"raw\n" stringByAppendingString:urlString]);
    NSDictionary *cachedEntry = [self.memoryCache objectForKey:cacheKey];
    if (cachedEntry) {
        NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - [cachedEntry[@"time"] doubleValue];
        if (age >= 0 && age < kGHAPIMemoryCacheTTL) {
            NSDictionary *cachedContents = cachedEntry[@"data"];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (completion) completion(cachedContents);
            });
            return;
        }
    }

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    [request setTimeoutInterval:15.0];
    __weak typeof(self) weakSelf = self;
    [NSURLConnection sendAsynchronousRequest:request
                                        queue:GHAPIResponseQueue()
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        NSDictionary *contents = nil;
        if (!connectionError && status == 200 && data != nil) {
            contents = @{@"type": @"file",
                         @"encoding": @"base64",
                         @"name": [path lastPathComponent],
                         @"path": path,
                         @"size": @(data.length),
                         @"download_url": urlString,
                         @"content": GHBase64Encode(data) ?: @""};
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf) {
                [strongSelf.memoryCache setObject:@{@"data": contents, @"time": @([NSDate timeIntervalSinceReferenceDate])} forKey:cacheKey];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) completion(contents);
        });
    }];
}

- (void)fileForOwner:(NSString *)owner repo:(NSString *)repo path:(NSString *)path completion:(GHJSONCompletionBlock)completion {
    if ([GHAuthManager sharedManager].accessToken.length > 0 || path.length == 0) {
        [self fileContentsForOwner:owner repo:repo path:path completion:completion];
        return;
    }
    [self rawContentsForOwner:owner repo:repo path:path completion:^(NSDictionary *contents) {
        if (contents) {
            if (completion) completion(contents, nil);
            return;
        }
        [self fileContentsForOwner:owner repo:repo path:path completion:completion];
    }];
}

- (void)publicProfileReadmeForLogin:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    [self rawContentsForOwner:login repo:login path:@"README.md" completion:^(NSDictionary *contents) {
        if (contents) {
            completion(contents, nil);
            return;
        }
        [self repoDetailForOwner:login repo:login completion:^(id repo, NSError *error) {
            if (error || ![repo isKindOfClass:[NSDictionary class]] || ![repo[@"private"] isEqual:@NO]) {
                completion(nil, error);
                return;
            }
            NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/readme", login, login];
            [self getJSONFromPath:path completion:completion];
        }];
    }];
}

- (void)readmeForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    [self readmeForOwner:owner repo:repo ref:nil completion:completion];
}

- (void)readmeForOwner:(NSString *)owner repo:(NSString *)repo ref:(NSString *)ref completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/readme", owner, repo];
    if (ref.length > 0) {
        NSString *encodedRef = [ref stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
        path = [path stringByAppendingFormat:@"?ref=%@", encodedRef ?: ref];
        [self getJSONFromPath:path completion:completion];
        return;
    }
    if ([GHAuthManager sharedManager].accessToken.length > 0) {
        [self getJSONFromPath:path completion:completion];
        return;
    }
    // Signed out: the usual README.md costs no API request. Other names still go through the API.
    [self rawContentsForOwner:owner repo:repo path:@"README.md" completion:^(NSDictionary *contents) {
        if (contents) {
            if (completion) completion(contents, nil);
            return;
        }
        [self getJSONFromPath:path completion:completion];
    }];
}

- (void)branchesForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/branches?per_page=100", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

- (NSString *)contentsAPIPathForOwner:(NSString *)owner repo:(NSString *)repo path:(NSString *)path {
    if (path.length == 0) return [NSString stringWithFormat:@"/repos/%@/%@/contents", owner, repo];

    NSMutableArray *encodedComponents = [NSMutableArray array];
    for (NSString *component in [path componentsSeparatedByString:@"/"]) {

        NSString *encoded = [component stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding] ?: component;
        [encodedComponents addObject:encoded];
    }
    NSString *encodedPath = [encodedComponents componentsJoinedByString:@"/"];
    return [NSString stringWithFormat:@"/repos/%@/%@/contents/%@", owner, repo, encodedPath];
}

- (void)fileContentsForOwner:(NSString *)owner repo:(NSString *)repo path:(NSString *)path completion:(GHJSONCompletionBlock)completion {
    [self fileContentsForOwner:owner repo:repo path:path ref:nil completion:completion];
}

- (void)fileContentsForOwner:(NSString *)owner repo:(NSString *)repo path:(NSString *)path ref:(NSString *)ref completion:(GHJSONCompletionBlock)completion {
    NSString *apiPath = [self contentsAPIPathForOwner:owner repo:repo path:path];
    if (ref.length > 0) {
        NSString *encodedRef = [ref stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
        apiPath = [apiPath stringByAppendingFormat:@"?ref=%@", encodedRef ?: ref];
    }
    [self getJSONFromPath:apiPath completion:completion];
}

- (NSMutableURLRequest *)requestWithMethod:(NSString *)method path:(NSString *)path accept:(NSString *)accept {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%@", kGHBaseURL, path]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    [request setValue:accept forHTTPHeaderField:@"Accept"];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    [request setTimeoutInterval:15.0];

    NSString *token = [GHAuthManager sharedManager].accessToken;
    if (token.length > 0) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    }
    return request;
}

- (NSError *)errorForHTTPResponse:(NSHTTPURLResponse *)httpResponse data:(NSData *)data {
    if (GHAPIIsRateLimited(httpResponse)) {
        return GHAPIRateLimitError(httpResponse, [GHAuthManager sharedManager].accessToken.length > 0);
    }
    NSString *githubMessage = nil;
    NSMutableArray *details = [NSMutableArray array];
    id errorJSON = data.length > 0 ? [GHJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if ([errorJSON isKindOfClass:[NSDictionary class]]) {
        id msg = errorJSON[@"message"];
        if ([msg isKindOfClass:[NSString class]]) githubMessage = msg;

        id errors = errorJSON[@"errors"];
        for (id entry in [errors isKindOfClass:[NSArray class]] ? errors : @[]) {
            if ([entry isKindOfClass:[NSString class]]) {
                [details addObject:entry];
                continue;
            }
            if (![entry isKindOfClass:[NSDictionary class]]) continue;
            id entryMessage = entry[@"message"];
            id field = entry[@"field"];
            id code = entry[@"code"];
            if ([entryMessage isKindOfClass:[NSString class]] && [entryMessage length] > 0) {
                [details addObject:entryMessage];
            } else if ([field isKindOfClass:[NSString class]] && [code isKindOfClass:[NSString class]]) {
                [details addObject:[NSString stringWithFormat:@"%@: %@", field, code]];
            }
        }
    }
    if (details.count > 0) {
        NSString *joined = [details componentsJoinedByString:@"; "];
        githubMessage = githubMessage.length > 0 ? [NSString stringWithFormat:@"%@ (%@)", githubMessage, joined] : joined;
    }

    NSString *description = githubMessage.length > 0
        ? [NSString stringWithFormat:@"HTTP %ld: %@", (long)httpResponse.statusCode, githubMessage]
        : [NSString stringWithFormat:@"HTTP %ld", (long)httpResponse.statusCode];
    return [NSError errorWithDomain:@"GHAPIClient"
                               code:httpResponse.statusCode
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

- (void)rawFileForOwner:(NSString *)owner repo:(NSString *)repo path:(NSString *)path completion:(GHTextCompletionBlock)completion {
    NSString *apiPath = [self contentsAPIPathForOwner:owner repo:repo path:path];
    NSMutableURLRequest *request = [self requestWithMethod:@"GET" path:apiPath accept:@"application/vnd.github.raw"];

    GHTextCompletionBlock mainCompletion = GHTextCompletionOnMain(completion);
    [NSURLConnection sendAsynchronousRequest:request
                                        queue:GHAPIResponseQueue()
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        if (connectionError) {
            if (mainCompletion) mainCompletion(nil, connectionError);
            return;
        }
        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        if (httpResponse.statusCode >= 400) {
            if (mainCompletion) mainCompletion(nil, [self errorForHTTPResponse:httpResponse data:data]);
            return;
        }
        NSString *text = [[NSString alloc] initWithData:data ?: [NSData data] encoding:NSUTF8StringEncoding];
        if (text == nil) text = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
        if (mainCompletion) mainCompletion(text ?: @"", nil);
    }];
}

- (void)createIssueForOwner:(NSString *)owner repo:(NSString *)repo parameters:(NSDictionary *)parameters completion:(GHJSONCompletionBlock)completion {
    if ([GHAuthManager sharedManager].accessToken.length == 0) {
        NSError *authError = [NSError errorWithDomain:@"GHAPIClient"
                                                   code:401
                                               userInfo:@{NSLocalizedDescriptionKey: GHL(@"Чтобы создать задачу, войдите в аккаунт в настройках.")}];
        if (completion) completion(nil, authError);
        return;
    }

    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/issues", owner, repo];
    NSMutableURLRequest *request = [self requestWithMethod:@"POST" path:path accept:@"application/vnd.github.v3+json"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setTimeoutInterval:30.0];

    NSError *encodeError = nil;
    NSData *bodyData = [GHJSONSerialization dataWithJSONObject:parameters ?: @{} options:0 error:&encodeError];
    if (encodeError) {
        if (completion) completion(nil, encodeError);
        return;
    }
    request.HTTPBody = bodyData;

    GHJSONCompletionBlock mainCompletion = GHJSONCompletionOnMain(completion);
    [NSURLConnection sendAsynchronousRequest:request
                                        queue:GHAPIResponseQueue()
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        if (connectionError) {
            if (mainCompletion) mainCompletion(nil, connectionError);
            return;
        }
        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        if (httpResponse.statusCode >= 400) {
            if (mainCompletion) mainCompletion(nil, [self errorForHTTPResponse:httpResponse data:data]);
            return;
        }
        [self clearMemoryCache];
        NSError *jsonError = nil;
        id jsonObject = data.length > 0 ? [GHJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
        if (mainCompletion) mainCompletion(jsonObject, jsonError);
    }];
}

- (void)commitsForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    [self commitsForOwner:owner repo:repo page:1 completion:completion];
}

- (void)forksForOwner:(NSString *)owner repo:(NSString *)repo sort:(NSString *)sort page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSInteger safePage = page > 0 ? page : 1;
    NSString *safeSort = sort.length > 0 ? sort : @"newest";
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/forks?sort=%@&per_page=30&page=%ld", owner, repo, safeSort, (long)safePage];
    [self getJSONFromPath:path completion:completion];
}

- (void)commitsForOwner:(NSString *)owner repo:(NSString *)repo page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    [self commitsForOwner:owner repo:repo sha:nil page:page completion:completion];
}

- (void)commitsForOwner:(NSString *)owner repo:(NSString *)repo sha:(NSString *)sha page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSInteger safePage = page > 0 ? page : 1;
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/commits?per_page=30&page=%ld", owner, repo, (long)safePage];
    if (sha.length > 0) {
        NSString *encodedSHA = [sha stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding];
        path = [path stringByAppendingFormat:@"&sha=%@", encodedSHA ?: sha];
    }
    [self getJSONFromPath:path completion:completion];
}

- (void)commitDetailForOwner:(NSString *)owner repo:(NSString *)repo sha:(NSString *)sha completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/commits/%@", owner, repo, sha];
    [self getJSONFromPath:path completion:completion];
}

- (void)issuesForOwner:(NSString *)owner repo:(NSString *)repo state:(NSString *)state page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSString *safeState = state.length > 0 ? state : @"open";
    NSInteger safePage = page > 0 ? page : 1;
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/issues?state=%@&per_page=50&page=%ld&sort=created&direction=desc", owner, repo, safeState, (long)safePage];
    [self getJSONFromPath:path completion:completion];
}

- (void)issueForOwner:(NSString *)owner repo:(NSString *)repo number:(NSInteger)number completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/issues/%ld", owner, repo, (long)number];
    [self getJSONFromPath:path completion:completion];
}

- (void)commentsForOwner:(NSString *)owner repo:(NSString *)repo number:(NSInteger)number completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/issues/%ld/comments?per_page=100", owner, repo, (long)number];
    [self getJSONFromPath:path completion:completion];
}

- (void)timelineForOwner:(NSString *)owner repo:(NSString *)repo number:(NSInteger)number completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/issues/%ld/timeline?per_page=100", owner, repo, (long)number];
    [self getJSONFromPath:path completion:completion];
}

- (void)checkRunsForOwner:(NSString *)owner repo:(NSString *)repo ref:(NSString *)ref completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/commits/%@/check-runs?per_page=100", owner, repo, ref];
    [self getJSONFromPath:path completion:completion];
}

- (void)pullRequestsForOwner:(NSString *)owner repo:(NSString *)repo state:(NSString *)state page:(NSInteger)page completion:(GHJSONCompletionBlock)completion {
    NSString *safeState = state.length > 0 ? state : @"open";
    NSInteger safePage = page > 0 ? page : 1;
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/pulls?state=%@&per_page=50&page=%ld&sort=created&direction=desc", owner, repo, safeState, (long)safePage];
    [self getJSONFromPath:path completion:completion];
}

- (void)latestPullRequestForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/pulls?state=all&per_page=1", owner, repo];
    [self getJSONFromPath:path completion:completion];
}

- (void)pullRequestForOwner:(NSString *)owner repo:(NSString *)repo number:(NSInteger)number completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/pulls/%ld", owner, repo, (long)number];
    [self getJSONFromPath:path completion:completion];
}

- (void)repositoriesForCurrentUserWithCompletion:(GHJSONCompletionBlock)completion {
    [self repositoriesForCurrentUserPage:1 completion:completion];
}

- (void)followersForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    [self followersForUser:login page:1 completion:completion];
}

- (void)followingForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    [self followingForUser:login page:1 completion:completion];
}

- (void)organizationsForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    [self organizationsForUser:login page:1 completion:completion];
}

- (void)checkFollowingUser:(NSString *)login completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/user/following/%@", login];
    [self performStatusRequestWithMethod:@"GET" path:path completion:completion];
}

- (void)followUser:(NSString *)login completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/user/following/%@", login];
    [self performStatusRequestWithMethod:@"PUT" path:path completion:completion];
}

- (void)unfollowUser:(NSString *)login completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/user/following/%@", login];
    [self performStatusRequestWithMethod:@"DELETE" path:path completion:completion];
}

- (void)publicProfileForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/users/%@", login];
    [self getJSONFromPath:path completion:completion];
}

- (void)repositoriesForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    [self repositoriesForUser:login page:1 completion:completion];
}

- (void)starredRepositoriesForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion {
    [self starredRepositoriesForUser:login page:1 completion:completion];
}

- (void)performStatusRequestWithMethod:(NSString *)method path:(NSString *)path completion:(GHStatusCompletionBlock)completion {
    NSString *urlString = [NSString stringWithFormat:@"%@%@", kGHBaseURL, path];
    NSURL *url = [NSURL URLWithString:urlString];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = method;
    [request setValue:@"application/vnd.github.v3+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"0" forHTTPHeaderField:@"Content-Length"];
    [request setTimeoutInterval:15.0];

    NSString *token = [GHAuthManager sharedManager].accessToken;
    if (token.length > 0) {
        [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    }

    GHStatusCompletionBlock mainCompletion = GHStatusCompletionOnMain(completion);
    [NSURLConnection sendAsynchronousRequest:request
                                        queue:GHAPIResponseQueue()
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        if (connectionError) {
            if (mainCompletion) mainCompletion(0, nil, connectionError);
            return;
        }
        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;

        NSString *message = nil;
        if (data.length > 0) {
            id json = [GHJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([json isKindOfClass:[NSDictionary class]]) {
                id msg = json[@"message"];
                if ([msg isKindOfClass:[NSString class]]) message = msg;
            }
        }

        if (![method isEqualToString:@"GET"] && httpResponse.statusCode >= 200 && httpResponse.statusCode < 300) {
            [self clearMemoryCache];
            if ([path hasPrefix:@"/user/starred/"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [[NSNotificationCenter defaultCenter] postNotificationName:kGHStarredReposDidChangeNotification object:nil];
                });
            }
        }

        if (mainCompletion) mainCompletion(httpResponse.statusCode, message, nil);
    }];
}

- (void)checkStarredForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/user/starred/%@/%@", owner, repo];
    [self performStatusRequestWithMethod:@"GET" path:path completion:completion];
}

- (void)starRepoForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/user/starred/%@/%@", owner, repo];
    [self performStatusRequestWithMethod:@"PUT" path:path completion:completion];
}

- (void)unstarRepoForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/user/starred/%@/%@", owner, repo];
    [self performStatusRequestWithMethod:@"DELETE" path:path completion:completion];
}

- (void)graphQLQuery:(NSString *)query completion:(GHJSONCompletionBlock)completion {
    NSString *token = [GHAuthManager sharedManager].accessToken;
    if (token.length == 0) {
        NSError *authError = [NSError errorWithDomain:@"GHAPIClient"
                                                   code:401
                                               userInfo:@{NSLocalizedDescriptionKey: GHL(@"GraphQL API требует авторизации.")}];
        if (completion) completion(nil, authError);
        return;
    }

    NSURL *url = [NSURL URLWithString:@"https://api.github.com/graphql"];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    [request setTimeoutInterval:15.0];

    NSError *encodeError = nil;
    NSData *bodyData = [GHJSONSerialization dataWithJSONObject:@{@"query": query ?: @""} options:0 error:&encodeError];
    if (encodeError) {
        if (completion) completion(nil, encodeError);
        return;
    }
    request.HTTPBody = bodyData;

    GHJSONCompletionBlock mainCompletion = GHJSONCompletionOnMain(completion);
    [NSURLConnection sendAsynchronousRequest:request
                                        queue:GHAPIResponseQueue()
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        if (connectionError) {
            if (mainCompletion) mainCompletion(nil, connectionError);
            return;
        }

        NSError *jsonError = nil;
        id jsonObject = [GHJSONSerialization JSONObjectWithData:data options:0 error:&jsonError];

        if (!jsonError && [jsonObject isKindOfClass:[NSDictionary class]] && jsonObject[@"errors"]) {
            NSArray *errors = [jsonObject[@"errors"] isKindOfClass:[NSArray class]] ? jsonObject[@"errors"] : @[];
            NSString *message = GHL(@"Ошибка GraphQL-запроса.");
            if (errors.count > 0 && [errors[0] isKindOfClass:[NSDictionary class]]) {
                id firstMessage = ((NSDictionary *)errors[0])[@"message"];
                if ([firstMessage isKindOfClass:[NSString class]]) message = firstMessage;
            }
            NSError *gqlError = [NSError errorWithDomain:@"GHAPIClient"
                                                       code:422
                                                   userInfo:@{NSLocalizedDescriptionKey: message}];
            if (mainCompletion) mainCompletion(nil, gqlError);
            return;
        }

        if (mainCompletion) mainCompletion(jsonObject, jsonError);
    }];
}

- (void)reactionsForOwner:(NSString *)owner
                      repo:(NSString *)repo
                 releaseID:(long long)releaseID
                completion:(GHJSONCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases/%lld/reactions?per_page=100", owner, repo, releaseID];
    [self getJSONFromPath:path completion:completion];
}

- (void)addReactionForOwner:(NSString *)owner
                         repo:(NSString *)repo
                    releaseID:(long long)releaseID
                      content:(NSString *)content
                   completion:(GHJSONCompletionBlock)completion {
    NSString *token = [GHAuthManager sharedManager].accessToken;
    if (token.length == 0) {
        NSError *authError = [NSError errorWithDomain:@"GHAPIClient"
                                                   code:401
                                               userInfo:@{NSLocalizedDescriptionKey: GHL(@"Чтобы оставить реакцию, нужно войти в аккаунт.")}];
        if (completion) completion(nil, authError);
        return;
    }

    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases/%lld/reactions", owner, repo, releaseID];
    NSString *urlString = [NSString stringWithFormat:@"%@%@", kGHBaseURL, path];
    NSURL *url = [NSURL URLWithString:urlString];

    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/vnd.github.v3+json" forHTTPHeaderField:@"Accept"];
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:@"GitHubLegacy-iOS6" forHTTPHeaderField:@"User-Agent"];
    [request setValue:[NSString stringWithFormat:@"Bearer %@", token] forHTTPHeaderField:@"Authorization"];
    [request setTimeoutInterval:15.0];

    NSData *bodyData = [GHJSONSerialization dataWithJSONObject:@{@"content": content ?: @""} options:0 error:nil];
    request.HTTPBody = bodyData;

    GHJSONCompletionBlock mainCompletion = GHJSONCompletionOnMain(completion);
    [NSURLConnection sendAsynchronousRequest:request
                                        queue:GHAPIResponseQueue()
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        if (connectionError) {
            if (mainCompletion) mainCompletion(nil, connectionError);
            return;
        }

        NSHTTPURLResponse *httpResponse = (NSHTTPURLResponse *)response;
        if (httpResponse.statusCode >= 400) {

            NSString *githubMessage = nil;
            id errorJSON = data.length > 0 ? [GHJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if ([errorJSON isKindOfClass:[NSDictionary class]]) {
                id msg = errorJSON[@"message"];
                if ([msg isKindOfClass:[NSString class]]) githubMessage = msg;
            }
            NSString *description = githubMessage.length > 0
                ? [NSString stringWithFormat:@"HTTP %ld: %@", (long)httpResponse.statusCode, githubMessage]
                : [NSString stringWithFormat:@"HTTP %ld", (long)httpResponse.statusCode];
            NSError *httpError = [NSError errorWithDomain:@"GHAPIClient"
                                                       code:httpResponse.statusCode
                                                   userInfo:@{NSLocalizedDescriptionKey: description}];
            if (mainCompletion) mainCompletion(nil, httpError);
            return;
        }

        [self clearMemoryCache];
        id jsonObject = data.length > 0 ? [GHJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (mainCompletion) mainCompletion(jsonObject, nil);
    }];
}

- (void)deleteReactionForOwner:(NSString *)owner
                            repo:(NSString *)repo
                       releaseID:(long long)releaseID
                      reactionID:(long long)reactionID
                      completion:(GHStatusCompletionBlock)completion {
    NSString *path = [NSString stringWithFormat:@"/repos/%@/%@/releases/%lld/reactions/%lld", owner, repo, releaseID, reactionID];
    [self performStatusRequestWithMethod:@"DELETE" path:path completion:completion];
}

@end
