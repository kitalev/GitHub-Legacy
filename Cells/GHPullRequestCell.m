#import "GHPullRequestCell.h"
#import <QuartzCore/QuartzCore.h>
#import "GHIconRenderer.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHCompat.h"
#import "GHEmojiShortcodes.h"

static const CGFloat kMargin = 16;
static const CGFloat kVerticalMargin = 14;
static const CGFloat kIconSize = 20;
static const CGFloat kIconGap = 12;
static const CGFloat kTimeWidth = 46;
static const CGFloat kTitleFontSize = 16;
static const CGFloat kBadgeHSpacing = 6;
static const CGFloat kBadgeVSpacing = 6;
static const CGFloat kBadgePointSize = 12;
static const CGFloat kBadgesTopGap = 8;
static const NSInteger kTitleMaxLines = 3;

static NSString *GHSafeString(NSDictionary *dict, NSString *key) {
    id value = [dict isKindOfClass:[NSDictionary class]] ? dict[key] : nil;
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static NSString *GHRelativeDateString(NSString *isoString) {
    if (isoString.length == 0) return @"";

    NSDate *date = GHDateFromISO8601String(isoString);
    if (!date) return @"";

    NSTimeInterval seconds = MAX(0, -[date timeIntervalSinceNow]);
    NSInteger minutes = (NSInteger)(seconds / 60);
    NSInteger hours = minutes / 60;
    NSInteger days = hours / 24;
    BOOL russian = [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];

    if (minutes < 1) return russian ? @"сейчас" : @"now";
    if (minutes < 60) return [NSString stringWithFormat:russian ? @"%ldмин" : @"%ldm", (long)minutes];
    if (hours < 24) return [NSString stringWithFormat:russian ? @"%ldч" : @"%ldh", (long)hours];
    if (days < 30) return [NSString stringWithFormat:russian ? @"%ldд" : @"%ldd", (long)days];
    if (days < 365) return [NSString stringWithFormat:russian ? @"%ldмес" : @"%ldmo", (long)(days / 30)];
    return [NSString stringWithFormat:russian ? @"%ldг" : @"%ldy", (long)(days / 365)];
}

static NSArray *GHValidLabels(NSDictionary *pullRequest) {
    NSMutableArray *validLabels = [NSMutableArray array];
    NSArray *rawLabels = [pullRequest[@"labels"] isKindOfClass:[NSArray class]] ? pullRequest[@"labels"] : nil;
    for (NSDictionary *label in rawLabels) {
        if (![label isKindOfClass:[NSDictionary class]]) continue;
        if (GHSafeString(label, @"name").length > 0) [validLabels addObject:label];
    }
    return validLabels;
}

static NSInteger GHCommentCount(NSDictionary *pullRequest) {
    id value = pullRequest[@"comments"];
    return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
}

static UIImage *GHDrawCommentPillImage(NSInteger count, UIColor *textColor, UIColor *backgroundColor) {
    UIFont *font = [UIFont systemFontOfSize:kBadgePointSize + 1];
    NSString *text = [NSString stringWithFormat:@"%ld", (long)count];
    CGSize textSize = [text sizeWithFont:font];
    CGFloat iconSize = 13;
    CGFloat height = ceil(MAX(textSize.height, iconSize) + 6);
    CGFloat width = ceil(8 + iconSize + 5 + textSize.width + 9);

    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), NO, 0.0);
    UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, width, height) cornerRadius:height / 2.0];
    [backgroundColor setFill];
    [pill fill];
    if (GHUsesLegacyLook()) {
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSaveGState(context);
        [pill addClip];
        [[UIColor colorWithWhite:1.0 alpha:0.18] setFill];
        UIRectFillUsingBlendMode(CGRectMake(0, 0, width, floor(height / 2.0)), kCGBlendModeNormal);
        CGContextRestoreGState(context);
        UIBezierPath *rim = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, width - 1, height - 1) cornerRadius:height / 2.0 - 0.5];
        rim.lineWidth = 1;
        [[UIColor colorWithWhite:0.0 alpha:0.25] setStroke];
        [rim stroke];
    }
    UIImage *icon = [GHIconRenderer commentIconWithColor:textColor size:iconSize];
    [icon drawInRect:CGRectMake(8, floor((height - iconSize) / 2.0), iconSize, iconSize)];
    [textColor set];
    [text drawAtPoint:CGPointMake(8 + iconSize + 5, floor((height - textSize.height) / 2.0)) withFont:font];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

static UIImage *GHCommentPillImage(NSInteger count, UIColor *textColor, UIColor *backgroundColor) {
    NSString *textKey = [GHIconRenderer cacheKeyForColor:textColor];
    NSString *backgroundKey = [GHIconRenderer cacheKeyForColor:backgroundColor];
    NSString *key = (textKey && backgroundKey)
        ? [NSString stringWithFormat:@"pr-comment-pill|%ld|%@|%@", (long)count, textKey, backgroundKey]
        : nil;
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        return GHDrawCommentPillImage(count, textColor, backgroundColor);
    }];
}

static UIImage *GHLabelBadgeImage(NSDictionary *label) {
    NSString *name = GHSafeString(label, @"name");
    UIColor *labelColor = [GHIconRenderer colorFromHexString:GHSafeString(label, @"color")] ?: [UIColor colorWithWhite:0.85 alpha:1.0];
    UIColor *badgeColor = nil, *textColor = nil;
    [GHIconRenderer labelColorsForColor:labelColor dark:[GHThemeManager sharedManager].darkModeEnabled base:GHCellBackgroundColor()
                             background:&badgeColor text:&textColor rim:NULL];
    return [GHIconRenderer issueLabelBadgeWithText:name backgroundColor:badgeColor textColor:textColor pointSize:kBadgePointSize];
}

static BOOL GHIsMergedPullRequest(NSDictionary *pullRequest) {
    id mergedAt = pullRequest[@"merged_at"];
    if (mergedAt != nil && ![mergedAt isKindOfClass:[NSNull class]]) return YES;
    id nested = pullRequest[@"pull_request"];
    if ([nested isKindOfClass:[NSDictionary class]]) {
        id nestedMergedAt = nested[@"merged_at"];
        return nestedMergedAt != nil && ![nestedMergedAt isKindOfClass:[NSNull class]];
    }
    return NO;
}

static BOOL GHIsDraftPullRequest(NSDictionary *pullRequest) {
    id draft = pullRequest[@"draft"];
    return [draft respondsToSelector:@selector(boolValue)] && [draft boolValue];
}

static UIImage *GHStateIconForPullRequest(NSDictionary *pullRequest, BOOL merged) {
    if (merged) {
        return [GHIconRenderer pullRequestMergedIconWithColor:[UIColor colorWithRed:0.51 green:0.31 blue:0.87 alpha:1.0] size:kIconSize];
    }
    if ([GHSafeString(pullRequest, @"state") isEqualToString:@"closed"]) {
        return [GHIconRenderer pullRequestClosedIconWithColor:[UIColor colorWithRed:0.82 green:0.14 blue:0.18 alpha:1.0] size:kIconSize];
    }
    if (GHIsDraftPullRequest(pullRequest)) {
        return [GHIconRenderer pullRequestDraftIconWithColor:[UIColor colorWithRed:0.52 green:0.55 blue:0.59 alpha:1.0] size:kIconSize];
    }
    return [GHIconRenderer pullRequestIconWithColor:[UIColor colorWithRed:0.16 green:0.65 blue:0.27 alpha:1.0] size:kIconSize];
}

static UIImage *GHDrawDraftPillImage(NSString *text, UIColor *textColor, UIColor *backgroundColor);

static UIImage *GHDraftPillImage(UIColor *textColor, UIColor *backgroundColor) {
    NSString *text = GHL(@"Черновик");
    NSString *textKey = [GHIconRenderer cacheKeyForColor:textColor];
    NSString *backgroundKey = [GHIconRenderer cacheKeyForColor:backgroundColor];
    NSString *key = (textKey && backgroundKey)
        ? [NSString stringWithFormat:@"pr-draft-pill|%@|%@|%@", text, textKey, backgroundKey]
        : nil;
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        return GHDrawDraftPillImage(text, textColor, backgroundColor);
    }];
}

static UIImage *GHDrawDraftPillImage(NSString *text, UIColor *textColor, UIColor *backgroundColor) {
    UIFont *font = [UIFont systemFontOfSize:kBadgePointSize + 1];
    CGSize textSize = [text sizeWithFont:font];
    CGFloat height = ceil(MAX(textSize.height, 13) + 6);
    CGFloat width = ceil(textSize.width + 18);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(width, height), NO, 0.0);
    [backgroundColor setFill];
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, width, height) cornerRadius:height / 2.0] fill];
    [textColor set];
    [text drawAtPoint:CGPointMake(9, floor((height - textSize.height) / 2.0)) withFont:font];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

static NSString *GHTitleText(NSDictionary *pullRequest) {
    NSString *title = GHSafeString(pullRequest, @"title");
    if (title.length == 0) title = GHL(@"(без заголовка)");
    title = GHTextByReplacingEmojiShortcodes(title);
    id number = pullRequest[@"number"];
    if ([number respondsToSelector:@selector(integerValue)]) {
        return [NSString stringWithFormat:@"%@ #%ld", title, (long)[number integerValue]];
    }
    return title;
}

static CGFloat GHTitleHeight(NSString *text, CGFloat width) {
    UIFont *font = [UIFont systemFontOfSize:kTitleFontSize];
    CGSize size = GHCachedTextSize(text, font, CGSizeMake(width, CGFLOAT_MAX), NSLineBreakByWordWrapping);
    return MIN(ceil(size.height), ceil(font.lineHeight * kTitleMaxLines));
}

static CGFloat GHFlowHeight(NSArray *sizes, CGFloat maxWidth) {
    if (sizes.count == 0) return 0;
    CGFloat x = 0, y = 0, rowHeight = 0;
    for (NSValue *value in sizes) {
        CGSize size = [value CGSizeValue];
        if (x > 0 && x + size.width > maxWidth) {
            x = 0;
            y += rowHeight + kBadgeVSpacing;
            rowHeight = 0;
        }
        x += size.width + kBadgeHSpacing;
        rowHeight = MAX(rowHeight, size.height);
    }
    return y + rowHeight;
}

@interface GHPullRequestCell ()
@property (nonatomic, strong) UIImageView *stateIconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *timeLabel;
@property (nonatomic, strong) NSMutableArray *badgeImageViews;
@end

@implementation GHPullRequestCell

+ (CGFloat)titleWidthForWidth:(CGFloat)width {
    return MAX(60, width - kMargin - kIconSize - kIconGap - 8 - kTimeWidth - kMargin);
}

+ (CGFloat)badgesWidthForWidth:(CGFloat)width {
    return MAX(60, width - kMargin - kIconSize - kIconGap - kMargin);
}

+ (NSArray *)badgeSizesForPullRequest:(NSDictionary *)pullRequest {
    NSMutableArray *sizes = [NSMutableArray array];
    UIFont *labelFont = [UIFont boldSystemFontOfSize:kBadgePointSize];
    for (NSDictionary *label in GHValidLabels(pullRequest)) {
        CGSize textSize = GHCachedTextSize(GHSafeString(label, @"name"), labelFont, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NSLineBreakByClipping);
        [sizes addObject:[NSValue valueWithCGSize:CGSizeMake(textSize.width + 14.0, textSize.height + 6.0)]];
    }
    UIFont *pillFont = [UIFont systemFontOfSize:kBadgePointSize + 1];
    if (GHIsDraftPullRequest(pullRequest) && ![GHSafeString(pullRequest, @"state") isEqualToString:@"closed"]) {
        CGSize textSize = GHCachedTextSize(GHL(@"Черновик"), pillFont, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NSLineBreakByClipping);
        CGSize draftSize = CGSizeMake(ceil(textSize.width + 18), ceil(MAX(textSize.height, 13) + 6));
        [sizes addObject:[NSValue valueWithCGSize:draftSize]];
    }
    NSInteger comments = GHCommentCount(pullRequest);
    if (comments > 0) {
        NSString *text = [NSString stringWithFormat:@"%ld", (long)comments];
        CGSize textSize = GHCachedTextSize(text, pillFont, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NSLineBreakByClipping);
        CGSize pillSize = CGSizeMake(ceil(8 + 13 + 5 + textSize.width + 9), ceil(MAX(textSize.height, 13) + 6));
        [sizes addObject:[NSValue valueWithCGSize:pillSize]];
    }
    return sizes;
}

+ (CGFloat)heightForPullRequest:(NSDictionary *)pullRequest width:(CGFloat)width {
    CGFloat height = kVerticalMargin;
    height += MAX(GHTitleHeight(GHTitleText(pullRequest), [self titleWidthForWidth:width]), kIconSize);
    CGFloat badgesHeight = GHFlowHeight([self badgeSizesForPullRequest:pullRequest], [self badgesWidthForWidth:width]);
    if (badgesHeight > 0) height += kBadgesTopGap + badgesHeight;
    height += kVerticalMargin;
    return ceil(height);
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleBlue;

        _stateIconView = [[UIImageView alloc] init];
        [self.contentView addSubview:_stateIconView];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:kTitleFontSize];
        _titleLabel.numberOfLines = kTitleMaxLines;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _titleLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_titleLabel];

        _timeLabel = [[UILabel alloc] init];
        _timeLabel.font = [UIFont systemFontOfSize:14];
        _timeLabel.textAlignment = NSTextAlignmentRight;
        _timeLabel.backgroundColor = [UIColor clearColor];
        _timeLabel.adjustsFontSizeToFitWidth = YES;
        [self.contentView addSubview:_timeLabel];

        _badgeImageViews = [NSMutableArray array];
    }
    return self;
}

- (void)configureWithPullRequest:(NSDictionary *)pullRequest isMerged:(BOOL)isMerged {
    self.stateIconView.image = GHStateIconForPullRequest(pullRequest, isMerged || GHIsMergedPullRequest(pullRequest));

    NSString *titleText = GHTitleText(pullRequest);
    self.titleLabel.text = titleText;
    self.titleLabel.textColor = GHPrimaryTextColor();
    if ([self.titleLabel respondsToSelector:@selector(setAttributedText:)]) {
        NSRange hashRange = [titleText rangeOfString:@" #" options:NSBackwardsSearch];
        NSMutableAttributedString *attributed = [[NSMutableAttributedString alloc] initWithString:titleText];
        [attributed addAttribute:GHForegroundColorAttributeName() value:GHPrimaryTextColor() range:NSMakeRange(0, titleText.length)];
        [attributed addAttribute:GHFontAttributeName() value:[UIFont systemFontOfSize:kTitleFontSize] range:NSMakeRange(0, titleText.length)];
        if (hashRange.location != NSNotFound && pullRequest[@"number"]) {
            [attributed addAttribute:GHForegroundColorAttributeName()
                               value:GHSecondaryTextColor()
                               range:NSMakeRange(hashRange.location, titleText.length - hashRange.location)];
        }
        self.titleLabel.attributedText = attributed;
    }

    self.timeLabel.text = GHRelativeDateString(GHSafeString(pullRequest, @"created_at"));
    self.timeLabel.textColor = GHSecondaryTextColor();

    NSUInteger badgeIndex = 0;
    for (NSDictionary *label in GHValidLabels(pullRequest)) {
        UIImage *image = GHLabelBadgeImage(label);
        UIImageView *badgeView;
        if (badgeIndex < self.badgeImageViews.count) {
            badgeView = self.badgeImageViews[badgeIndex];
            badgeView.image = image;
            badgeView.hidden = NO;
        } else {
            badgeView = [[UIImageView alloc] initWithImage:image];
            [self.contentView addSubview:badgeView];
            [self.badgeImageViews addObject:badgeView];
        }
        badgeIndex++;
    }
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    UIColor *pillBackground = dark ? [UIColor colorWithWhite:1.0 alpha:0.10] : [UIColor colorWithWhite:0.0 alpha:0.06];
    if (GHIsDraftPullRequest(pullRequest) && ![GHSafeString(pullRequest, @"state") isEqualToString:@"closed"]) {
        UIImage *draftImage = GHDraftPillImage(GHSecondaryTextColor(), pillBackground);
        UIImageView *draftView;
        if (badgeIndex < self.badgeImageViews.count) {
            draftView = self.badgeImageViews[badgeIndex];
            draftView.image = draftImage;
            draftView.hidden = NO;
        } else {
            draftView = [[UIImageView alloc] initWithImage:draftImage];
            [self.contentView addSubview:draftView];
            [self.badgeImageViews addObject:draftView];
        }
        badgeIndex++;
    }
    NSInteger comments = GHCommentCount(pullRequest);
    if (comments > 0) {
        UIImage *pillImage = GHCommentPillImage(comments, GHSecondaryTextColor(), pillBackground);
        UIImageView *pillView;
        if (badgeIndex < self.badgeImageViews.count) {
            pillView = self.badgeImageViews[badgeIndex];
            pillView.image = pillImage;
            pillView.hidden = NO;
        } else {
            pillView = [[UIImageView alloc] initWithImage:pillImage];
            [self.contentView addSubview:pillView];
            [self.badgeImageViews addObject:pillView];
        }
        badgeIndex++;
    }
    for (NSUInteger i = badgeIndex; i < self.badgeImageViews.count; i++) {
        ((UIImageView *)self.badgeImageViews[i]).hidden = YES;
    }

    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat width = self.contentView.bounds.size.width;
    CGFloat textX = kMargin + kIconSize + kIconGap;
    CGFloat titleWidth = [[self class] titleWidthForWidth:width];
    CGFloat titleHeight = GHTitleHeight(self.titleLabel.text ?: @" ", titleWidth);
    CGFloat lineHeight = self.titleLabel.font.lineHeight;

    self.stateIconView.frame = CGRectMake(kMargin, kVerticalMargin + floor((lineHeight - kIconSize) / 2.0), kIconSize, kIconSize);
    self.titleLabel.frame = CGRectMake(textX, kVerticalMargin, titleWidth, titleHeight);
    self.timeLabel.frame = CGRectMake(width - kMargin - kTimeWidth, kVerticalMargin, kTimeWidth, ceil(lineHeight));

    CGFloat badgesY = kVerticalMargin + MAX(titleHeight, kIconSize) + kBadgesTopGap;
    CGFloat maxWidth = [[self class] badgesWidthForWidth:width];
    CGFloat x = 0, y = 0, rowHeight = 0;
    for (UIImageView *badgeView in self.badgeImageViews) {
        if (badgeView.hidden) continue;
        CGSize size = badgeView.image.size;
        if (x > 0 && x + size.width > maxWidth) {
            x = 0;
            y += rowHeight + kBadgeVSpacing;
            rowHeight = 0;
        }
        badgeView.frame = CGRectMake(textX + x, badgesY + y, size.width, size.height);
        x += size.width + kBadgeHSpacing;
        rowHeight = MAX(rowHeight, size.height);
    }
}

@end
