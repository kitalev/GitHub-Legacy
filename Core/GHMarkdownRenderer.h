#import <Foundation/Foundation.h>

@interface GHMarkdownRenderer : NSObject

+ (NSString *)htmlDocumentFromMarkdown:(NSString *)markdown;

+ (NSString *)htmlDocumentFromMarkdown:(NSString *)markdown pixelWidth:(CGFloat)pixelWidth;

+ (NSString *)escapeHTML:(NSString *)text;
+ (NSString *)markdownFromBase64Content:(NSString *)content;

+ (NSString *)escapeHTMLAttribute:(NSString *)text;

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown
                            progress:(void (^)(NSString *stepName))progressBlock;

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown;

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown
                          repoOwner:(NSString *)repoOwner
                           repoName:(NSString *)repoName;
+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown
                          repoOwner:(NSString *)repoOwner
                           repoName:(NSString *)repoName
                           progress:(void (^)(NSString *stepName))progressBlock;

+ (NSString *)bodyHTMLFromMarkdown:(NSString *)markdown
                          repoOwner:(NSString *)repoOwner
                           repoName:(NSString *)repoName
                  repoDefaultBranch:(NSString *)repoDefaultBranch
                           progress:(void (^)(NSString *stepName))progressBlock;

+ (NSString *)htmlDocumentWrappingBody:(NSString *)bodyHTML;

+ (void)registerInlineImageProtocolIfNeeded;

+ (NSString *)inlineUserAttachmentImagesInHTML:(NSString *)html
                                     ownerLogin:(NSString *)ownerLogin
                                       repoName:(NSString *)repoName;

+ (NSDictionary *)cachedRenderedReadmeForKey:(NSString *)key;
+ (void)cacheRenderedReadme:(NSDictionary *)entry forKey:(NSString *)key;
+ (void)clearCaches;

+ (NSString *)downscaleRemoteImagesInHTML:(NSString *)html;

+ (NSString *)htmlDocumentWrappingBody:(NSString *)bodyHTML pixelWidth:(CGFloat)pixelWidth;

+ (NSString *)profileBodyByResolvingStatsImages:(NSString *)body login:(NSString *)login;
+ (NSString *)readmePreviewBodyWithFullLink:(NSString *)body;
+ (NSString *)htmlDocumentForProfileReadmeBody:(NSString *)bodyHTML pixelWidth:(CGFloat)pixelWidth;

+ (NSString *)autoCloseUnclosedTagsInHTML:(NSString *)html;

+ (NSString *)plainTextHTMLDocument:(NSString *)text;

+ (NSString *)themeToggleScriptForDarkModeEnabled:(BOOL)darkModeEnabled;

+ (NSString *)legacyOverflowScrollScript;
+ (NSString *)legacyEmojiScript;

@end
