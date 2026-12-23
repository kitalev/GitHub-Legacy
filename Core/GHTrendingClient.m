#import "GHTrendingClient.h"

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

- (void)trendingRepositoriesSince:(NSString *)since completion:(void (^)(NSArray *repos, NSError *error))completion {
    NSString *period = since.length ? since : @"weekly";
    NSString *url = [NSString stringWithFormat:@"https://github.com/trending?since=%@", period];
    [self fetchTrendingURL:url completion:^(NSArray *repos, NSError *error) {
        if (repos.count || ![period isEqualToString:@"weekly"]) {
            if (repos.count && [period isEqualToString:@"weekly"]) [self saveWeeklyRepositories:repos];
            if (completion) completion(repos, error);
            return;
        }
        // GitHub also serves the same ranking with its spoken-language filter explicitly empty.
        [self fetchTrendingURL:[url stringByAppendingString:@"&spoken_language_code="] completion:^(NSArray *retry, NSError *retryError) {
            if (retry.count) [self saveWeeklyRepositories:retry];
            if (completion) completion(retry, retryError);
        }];
    }];
}

- (void)fetchTrendingURL:(NSString *)url completion:(void (^)(NSArray *, NSError *))completion {
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
                                                           cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                       timeoutInterval:25];
    [request setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36" forHTTPHeaderField:@"User-Agent"];
    [request setValue:@"text/html" forHTTPHeaderField:@"Accept"];
    [NSURLConnection sendAsynchronousRequest:request queue:[NSOperationQueue mainQueue]
        completionHandler:^(NSURLResponse *response, NSData *data, NSError *error) {
        NSInteger status = [(NSHTTPURLResponse *)response statusCode];
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            NSArray *repos = nil;
            if (!error && status == 200 && data.length) {
                NSString *html = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                if (html.length) repos = [self parseTrendingHTML:html];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                NSError *failure = error ?: [NSError errorWithDomain:@"GHTrendingClient" code:status userInfo:nil];
                completion(repos, repos.count ? nil : failure);
            });
        });
    }];
}

- (NSArray *)parseTrendingHTML:(NSString *)html {
    NSMutableArray *articles = [NSMutableArray array];
    NSUInteger searchLocation = 0;
    NSUInteger htmlLength = html.length;
    while (searchLocation < htmlLength) {
        NSRange openRange = [html rangeOfString:@"<article"
                                        options:0
                                          range:NSMakeRange(searchLocation, htmlLength - searchLocation)];
        if (openRange.location == NSNotFound) break;
        NSUInteger tagSearchStart = NSMaxRange(openRange);
        NSRange openEndRange = [html rangeOfString:@">"
                                           options:0
                                             range:NSMakeRange(tagSearchStart, htmlLength - tagSearchStart)];
        if (openEndRange.location == NSNotFound) break;
        NSUInteger bodyStart = NSMaxRange(openEndRange);
        NSRange closeRange = [html rangeOfString:@"</article"
                                         options:0
                                           range:NSMakeRange(bodyStart, htmlLength - bodyStart)];
        if (closeRange.location == NSNotFound) break;
        [articles addObject:[html substringWithRange:NSMakeRange(bodyStart, closeRange.location - bodyStart)]];
        searchLocation = NSMaxRange(closeRange);
    }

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

    for (NSString *article in articles) {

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
