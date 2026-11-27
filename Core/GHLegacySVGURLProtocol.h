#import <Foundation/Foundation.h>

@class UIWebView;

@interface GHLegacySVGURLProtocol : NSURLProtocol
+ (void)registerIfNeeded;
+ (NSString *)bitmapOverlayScript;
+ (void)updateBitmapOverlaysInWebView:(UIWebView *)webView;
@end
