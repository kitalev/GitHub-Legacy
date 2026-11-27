#import "GHTrendingClient.h"
#import "GHAPIClient.h"

static NSString * const kGHTrendingCacheKey = @"GHTrendingReposCache";

@implementation GHTrendingRepo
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

- (void)trendingRepositoriesSince:(NSString *)since completion:(void (^)(NSArray *repos, NSError *error))completion {
    NSString *period = since.length > 0 ? since : @"weekly";
    NSString *urlString = [NSString stringWithFormat:@"https://github.com/trending?since=%@", period];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    [request setValue:@"Mozilla/5.0 (iPhone; CPU iPhone OS 9_3_6 like Mac OS X) AppleWebKit/601.1"
        forHTTPHeaderField:@"User-Agent"];
    [request setTimeoutInterval:15.0];

    [NSURLConnection sendAsynchronousRequest:request queue:[NSOperationQueue mainQueue]
                            completionHandler:^(NSURLResponse *response, NSData *data, NSError *connectionError) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        if (connectionError || status != 200 || !data.length) {
            [self loadPopularRepositoriesForPeriod:period completion:completion];
            return;
        }

        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            NSArray *repos = html.length ? [self parseTrendingHTML:html] : @[];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (repos.count > 0) {
                    [self cacheRepositories:repos period:period];
                    if (completion) completion(repos, nil);
                } else {
                    [self loadPopularRepositoriesForPeriod:period completion:completion];
                }
            });
        });
    }];
}

- (NSString *)cacheKeyForPeriod:(NSString *)period {
    return [kGHTrendingCacheKey stringByAppendingString:period];
}

- (NSString *)stringFromRecord:(NSDictionary *)record key:(NSString *)key {
    id value = record[key];
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

- (void)cacheRepositories:(NSArray *)repos period:(NSString *)period {
    NSMutableArray *items = [NSMutableArray array];
    for (GHTrendingRepo *repo in repos) {
        [items addObject:@{@"owner": repo.ownerLogin, @"name": repo.repoName, @"desc": repo.repoDescription ?: @"",
            @"language": repo.language ?: @"", @"total": repo.totalStarsText ?: @"", @"growth": repo.starsThisWeekText ?: @""}];
        if (items.count >= 10) break;
    }
    [[NSUserDefaults standardUserDefaults] setObject:@{@"date": [NSDate date], @"items": items}
        forKey:[self cacheKeyForPeriod:period]];
}

- (NSArray *)cachedRepositoriesForPeriod:(NSString *)period {
    NSDictionary *cache = [[NSUserDefaults standardUserDefaults] dictionaryForKey:[self cacheKeyForPeriod:period]];
    NSDate *date = cache[@"date"];
    if (![date isKindOfClass:[NSDate class]] || fabs([date timeIntervalSinceNow]) > 7 * 24 * 60 * 60) return @[];
    NSArray *items = [cache[@"items"] isKindOfClass:[NSArray class]] ? cache[@"items"] : nil;
    NSMutableArray *repos = [NSMutableArray array];
    for (id item in items) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        GHTrendingRepo *repo = [[GHTrendingRepo alloc] init];
        repo.ownerLogin = [self stringFromRecord:item key:@"owner"];
        repo.repoName = [self stringFromRecord:item key:@"name"];
        if (repo.ownerLogin.length == 0 || repo.repoName.length == 0) continue;
        repo.repoDescription = [self stringFromRecord:item key:@"desc"];
        repo.language = [self stringFromRecord:item key:@"language"];
        repo.totalStarsText = [self stringFromRecord:item key:@"total"];
        repo.starsThisWeekText = [self stringFromRecord:item key:@"growth"];
        [repos addObject:repo];
    }
    return repos;
}

- (void)loadPopularRepositoriesForPeriod:(NSString *)period completion:(void (^)(NSArray *, NSError *))completion {
    // Keep the real Trending results when GitHub's HTML route is temporarily unavailable.
    NSArray *cached = [self cachedRepositoriesForPeriod:period];
    if (cached.count > 0) {
        if (completion) completion(cached, nil);
        return;
    }

    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    formatter.dateFormat = @"yyyy-MM-dd";
    NSInteger days = [period isEqualToString:@"daily"] ? 3 : ([period isEqualToString:@"monthly"] ? 30 : 7);
    NSString *date = [formatter stringFromDate:[NSDate dateWithTimeIntervalSinceNow:-days * 86400]];
    NSString *path = [NSString stringWithFormat:@"/search/repositories?q=created:%%3E%%3D%@+stars:%%3E%%3D5+fork:false+is:public&sort=stars&order=desc&per_page=10", date];
    [[GHAPIClient sharedClient] getJSONFromPath:path completion:^(id response, NSError *error) {
        id items = [response isKindOfClass:[NSDictionary class]] ? response[@"items"] : nil;
        NSMutableArray *repos = [NSMutableArray array];
        NSArray *results = [items isKindOfClass:[NSArray class]] ? items : nil;
        for (id item in results) {
            if (![item isKindOfClass:[NSDictionary class]] || [item[@"private"] isEqual:@YES]) continue;
            NSDictionary *owner = [item[@"owner"] isKindOfClass:[NSDictionary class]] ? item[@"owner"] : nil;
            GHTrendingRepo *repo = [[GHTrendingRepo alloc] init];
            repo.ownerLogin = [self stringFromRecord:owner key:@"login"];
            repo.repoName = [self stringFromRecord:item key:@"name"];
            if (repo.ownerLogin.length == 0 || repo.repoName.length == 0) continue;
            repo.repoDescription = [self stringFromRecord:item key:@"description"];
            repo.language = [self stringFromRecord:item key:@"language"];
            NSNumber *stars = [item[@"stargazers_count"] isKindOfClass:[NSNumber class]] ? item[@"stargazers_count"] : nil;
            repo.totalStarsText = stars.stringValue;
            [repos addObject:repo];
        }
        if (repos.count > 0) [self cacheRepositories:repos period:period];
        if (completion) completion(repos, repos.count > 0 ? nil : (error ?: [NSError errorWithDomain:@"GHTrendingClient" code:2 userInfo:nil]));
    }];
}

- (NSArray *)parseTrendingHTML:(NSString *)html {
    NSRegularExpression *articleRegex = [NSRegularExpression regularExpressionWithPattern:
        @"<article\\b[^>]*>([\\s\\S]*?)</article\\s*>"
                                                                                    options:0
                                                                                      error:nil];
    NSArray *articleMatches = [articleRegex matchesInString:html options:0 range:NSMakeRange(0, html.length)];

    NSRegularExpression *ownerRepoRegex = [NSRegularExpression regularExpressionWithPattern:
        @"<h2\\b[^>]*>[\\s\\S]*?<a\\b[^>]*\\shref=\"/([A-Za-z0-9_.-]+)/([A-Za-z0-9_.-]+)/?\""
                                                                                      options:0
                                                                                        error:nil];
    NSRegularExpression *descriptionRegex = [NSRegularExpression regularExpressionWithPattern:
        @"<p class=\"col-9 color-fg-muted my-1[^\"]*\">\\s*([\\s\\S]*?)\\s*</p>"
                                                                                        options:0
                                                                                          error:nil];
    NSRegularExpression *languageRegex = [NSRegularExpression regularExpressionWithPattern:
        @"itemprop=\"programmingLanguage\">([^<]*)<"
                                                                                     options:0
                                                                                       error:nil];
    NSRegularExpression *totalStarsRegex = [NSRegularExpression regularExpressionWithPattern:
        @"/stargazers\"[^>]*>[\\s\\S]*?</svg>\\s*([\\d,]+)</a>"
                                                                                       options:0
                                                                                         error:nil];
    NSRegularExpression *weekStarsRegex = [NSRegularExpression regularExpressionWithPattern:
        @"float-sm-right\">\\s*<svg[\\s\\S]*?</svg>\\s*([\\d,]+) stars this (?:week|month|today)"
                                                                                      options:0
                                                                                        error:nil];

    NSMutableArray *results = [NSMutableArray array];

    for (NSTextCheckingResult *articleMatch in articleMatches) {
        NSString *article = [html substringWithRange:[articleMatch rangeAtIndex:1]];

        NSTextCheckingResult *ownerRepoMatch = [ownerRepoRegex firstMatchInString:article options:0 range:NSMakeRange(0, article.length)];
        if (ownerRepoMatch == nil) continue;

        GHTrendingRepo *repo = [[GHTrendingRepo alloc] init];
        repo.ownerLogin = [self htmlUnescape:[article substringWithRange:[ownerRepoMatch rangeAtIndex:1]]];
        repo.repoName = [self htmlUnescape:[article substringWithRange:[ownerRepoMatch rangeAtIndex:2]]];

        NSTextCheckingResult *descMatch = [descriptionRegex firstMatchInString:article options:0 range:NSMakeRange(0, article.length)];
        if (descMatch) {
            repo.repoDescription = [self htmlUnescape:[article substringWithRange:[descMatch rangeAtIndex:1]]];
        }

        NSTextCheckingResult *langMatch = [languageRegex firstMatchInString:article options:0 range:NSMakeRange(0, article.length)];
        if (langMatch) {
            repo.language = [self htmlUnescape:[article substringWithRange:[langMatch rangeAtIndex:1]]];
        }

        NSTextCheckingResult *totalMatch = [totalStarsRegex firstMatchInString:article options:0 range:NSMakeRange(0, article.length)];
        if (totalMatch) {
            repo.totalStarsText = [article substringWithRange:[totalMatch rangeAtIndex:1]];
        }

        NSTextCheckingResult *weekMatch = [weekStarsRegex firstMatchInString:article options:0 range:NSMakeRange(0, article.length)];
        if (weekMatch) {
            repo.starsThisWeekText = [article substringWithRange:[weekMatch rangeAtIndex:1]];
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
