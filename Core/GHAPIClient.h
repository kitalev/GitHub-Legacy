#import <Foundation/Foundation.h>

typedef void (^GHJSONCompletionBlock)(id jsonObject, NSError *error);

typedef void (^GHStatusCompletionBlock)(NSInteger statusCode, NSString *message, NSError *error);

typedef void (^GHTextCompletionBlock)(NSString *text, NSError *error);

FOUNDATION_EXTERN NSString * const kGHStarredReposDidChangeNotification;

@interface GHAPIClient : NSObject

+ (instancetype)sharedClient;

- (void)clearMemoryCache;

- (NSError *)errorForHTTPResponse:(NSHTTPURLResponse *)httpResponse data:(NSData *)data;

- (void)searchRepositoriesWithQuery:(NSString *)query
                          completion:(GHJSONCompletionBlock)completion;

- (void)searchIssuesAndPullRequestsWithQuery:(NSString *)query
                                    completion:(GHJSONCompletionBlock)completion;

- (void)getJSONFromPath:(NSString *)path completion:(GHJSONCompletionBlock)completion;
- (void)searchUsersWithQuery:(NSString *)query
                    completion:(GHJSONCompletionBlock)completion;

- (void)labelsForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion;

- (void)releasesForOwner:(NSString *)owner
                     repo:(NSString *)repo
               completion:(GHJSONCompletionBlock)completion;
- (void)releasesForOwner:(NSString *)owner repo:(NSString *)repo page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)compareReleaseTagsForOwner:(NSString *)owner repo:(NSString *)repo base:(NSString *)base head:(NSString *)head
                             page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;

- (void)releaseForOwner:(NSString *)owner
                    repo:(NSString *)repo
               releaseID:(long long)releaseID
              completion:(GHJSONCompletionBlock)completion;

- (void)latestReleaseForUpdateCheckForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion;

- (void)latestReleaseForOwner:(NSString *)owner
                          repo:(NSString *)repo
                    completion:(GHJSONCompletionBlock)completion;

- (void)releaseForOwner:(NSString *)owner
                    repo:(NSString *)repo
                     tag:(NSString *)tag
              completion:(GHJSONCompletionBlock)completion;

- (void)forksForOwner:(NSString *)owner
                   repo:(NSString *)repo
                   sort:(NSString *)sort
                   page:(NSInteger)page
             completion:(GHJSONCompletionBlock)completion;

- (void)currentUserWithCompletion:(GHJSONCompletionBlock)completion;

- (void)repoDetailForOwner:(NSString *)owner
                       repo:(NSString *)repo
                 completion:(GHJSONCompletionBlock)completion;

- (void)starredRepositoriesWithCompletion:(GHJSONCompletionBlock)completion;
- (void)starredCountForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)emojisWithCompletion:(GHJSONCompletionBlock)completion;

@property (atomic, readonly) NSTimeInterval notificationPollInterval;
- (void)notificationsShowingAll:(BOOL)all page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)markNotificationThreadRead:(NSString *)threadID completion:(GHStatusCompletionBlock)completion;
- (void)markAllNotificationsReadWithCompletion:(GHStatusCompletionBlock)completion;

- (void)createCommentForOwner:(NSString *)owner
                         repo:(NSString *)repo
                       number:(NSInteger)number
                         body:(NSString *)body
                   completion:(GHJSONCompletionBlock)completion;

- (void)workflowRunsForOwner:(NSString *)owner repo:(NSString *)repo page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)workflowsForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion;
- (void)workflowRunForOwner:(NSString *)owner repo:(NSString *)repo runID:(long long)runID completion:(GHJSONCompletionBlock)completion;
- (void)jobsForOwner:(NSString *)owner repo:(NSString *)repo runID:(long long)runID completion:(GHJSONCompletionBlock)completion;
- (void)checkStatesForOwner:(NSString *)owner repo:(NSString *)repo shas:(NSArray *)shas completion:(GHJSONCompletionBlock)completion;

FOUNDATION_EXTERN const NSInteger GHAPIListPageSize;

- (void)starredRepositoriesPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)starredRepositoriesForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)repositoriesForCurrentUserPage:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)repositoriesForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)followersForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)followingForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)organizationsForUser:(NSString *)login page:(NSInteger)page completion:(GHJSONCompletionBlock)completion;
- (void)starredRepositoriesByRecentPushWithCompletion:(GHJSONCompletionBlock)completion;
- (void)newestReleaseForOwner:(NSString *)owner repo:(NSString *)repo completion:(GHJSONCompletionBlock)completion;

- (void)publicProfileReadmeForLogin:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)readmeForOwner:(NSString *)owner
                   repo:(NSString *)repo
             completion:(GHJSONCompletionBlock)completion;

- (void)readmeForOwner:(NSString *)owner
                   repo:(NSString *)repo
                    ref:(NSString *)ref
             completion:(GHJSONCompletionBlock)completion;

- (void)branchesForOwner:(NSString *)owner
                    repo:(NSString *)repo
              completion:(GHJSONCompletionBlock)completion;

- (void)fileContentsForOwner:(NSString *)owner
                          repo:(NSString *)repo
                          path:(NSString *)path
                    completion:(GHJSONCompletionBlock)completion;

- (void)fileContentsForOwner:(NSString *)owner
                          repo:(NSString *)repo
                          path:(NSString *)path
                           ref:(NSString *)ref
                    completion:(GHJSONCompletionBlock)completion;

// Close ("closed") or reopen ("open") an issue or a pull request.
- (void)setState:(NSString *)state forIssueNumber:(NSInteger)number owner:(NSString *)owner repo:(NSString *)repo
      completion:(GHJSONCompletionBlock)completion;

// A single file (not a directory). Signed out, it is read from raw.githubusercontent.com,
// which does not count against the 60-requests-an-hour limit; the answer has the same
// shape as the contents API (base64 "content").
- (void)fileForOwner:(NSString *)owner
                repo:(NSString *)repo
                path:(NSString *)path
          completion:(GHJSONCompletionBlock)completion;

- (void)rawFileForOwner:(NSString *)owner
                    repo:(NSString *)repo
                    path:(NSString *)path
              completion:(GHTextCompletionBlock)completion;

- (void)commitsForOwner:(NSString *)owner
                    repo:(NSString *)repo
              completion:(GHJSONCompletionBlock)completion;

- (void)commitsForOwner:(NSString *)owner
                    repo:(NSString *)repo
                    page:(NSInteger)page
              completion:(GHJSONCompletionBlock)completion;

- (void)commitsForOwner:(NSString *)owner
                    repo:(NSString *)repo
                     sha:(NSString *)sha
                    page:(NSInteger)page
              completion:(GHJSONCompletionBlock)completion;

- (void)commitDetailForOwner:(NSString *)owner
                         repo:(NSString *)repo
                          sha:(NSString *)sha
                   completion:(GHJSONCompletionBlock)completion;

- (void)issuesForOwner:(NSString *)owner
                    repo:(NSString *)repo
                   state:(NSString *)state
                    page:(NSInteger)page
              completion:(GHJSONCompletionBlock)completion;

- (void)issueForOwner:(NSString *)owner
                    repo:(NSString *)repo
                  number:(NSInteger)number
              completion:(GHJSONCompletionBlock)completion;

- (void)createIssueForOwner:(NSString *)owner
                         repo:(NSString *)repo
                   parameters:(NSDictionary *)parameters
                   completion:(GHJSONCompletionBlock)completion;

- (void)commentsForOwner:(NSString *)owner
                      repo:(NSString *)repo
                    number:(NSInteger)number
                completion:(GHJSONCompletionBlock)completion;

- (void)timelineForOwner:(NSString *)owner
                      repo:(NSString *)repo
                    number:(NSInteger)number
                completion:(GHJSONCompletionBlock)completion;

- (void)checkRunsForOwner:(NSString *)owner
                      repo:(NSString *)repo
                       ref:(NSString *)ref
                completion:(GHJSONCompletionBlock)completion;

- (void)repositoriesForCurrentUserWithCompletion:(GHJSONCompletionBlock)completion;

- (void)followersForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)followingForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)organizationsForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)checkFollowingUser:(NSString *)login completion:(GHStatusCompletionBlock)completion;

- (void)followUser:(NSString *)login completion:(GHStatusCompletionBlock)completion;

- (void)unfollowUser:(NSString *)login completion:(GHStatusCompletionBlock)completion;

- (void)publicProfileForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)repositoriesForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)starredRepositoriesForUser:(NSString *)login completion:(GHJSONCompletionBlock)completion;

- (void)pullRequestsForOwner:(NSString *)owner
                          repo:(NSString *)repo
                         state:(NSString *)state
                          page:(NSInteger)page
                    completion:(GHJSONCompletionBlock)completion;

- (void)latestPullRequestForOwner:(NSString *)owner
                              repo:(NSString *)repo
                        completion:(GHJSONCompletionBlock)completion;

- (void)pullRequestForOwner:(NSString *)owner
                        repo:(NSString *)repo
                      number:(NSInteger)number
                  completion:(GHJSONCompletionBlock)completion;

- (void)checkStarredForOwner:(NSString *)owner
                          repo:(NSString *)repo
                    completion:(GHStatusCompletionBlock)completion;

- (void)starRepoForOwner:(NSString *)owner
                     repo:(NSString *)repo
               completion:(GHStatusCompletionBlock)completion;

- (void)unstarRepoForOwner:(NSString *)owner
                       repo:(NSString *)repo
                 completion:(GHStatusCompletionBlock)completion;

- (void)graphQLQuery:(NSString *)query completion:(GHJSONCompletionBlock)completion;

- (void)reactionsForOwner:(NSString *)owner
                      repo:(NSString *)repo
                 releaseID:(long long)releaseID
                completion:(GHJSONCompletionBlock)completion;

- (void)addReactionForOwner:(NSString *)owner
                         repo:(NSString *)repo
                    releaseID:(long long)releaseID
                      content:(NSString *)content
                   completion:(GHJSONCompletionBlock)completion;

- (void)deleteReactionForOwner:(NSString *)owner
                            repo:(NSString *)repo
                       releaseID:(long long)releaseID
                      reactionID:(long long)reactionID
                      completion:(GHStatusCompletionBlock)completion;

@end
