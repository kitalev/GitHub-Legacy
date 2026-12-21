#import "GHPinnedReposCell.h"
#import <QuartzCore/QuartzCore.h>
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "GHAvatarLoader.h"
#import "GHStarredRepoCell.h"

extern BOOL GHLegacyNestedScrollRecentlyEnded(void);

static const CGFloat kGHPinnedCardHeight = 152;
static const CGFloat kGHPinnedCardPadding = 14;
static const CGFloat kGHPinnedCardSpacing = 12;
static const CGFloat kGHPinnedInset = 16;
static const CGFloat kGHPinnedVerticalInset = 6;

static void GHPinnedExtractRGBA(UIColor *color, CGFloat *out) {
    const CGFloat *source = CGColorGetComponents(color.CGColor);
    size_t count = CGColorGetNumberOfComponents(color.CGColor);
    if (count >= 4) {
        out[0] = source[0];
        out[1] = source[1];
        out[2] = source[2];
        out[3] = source[3];
    } else {
        out[0] = out[1] = out[2] = source[0];
        out[3] = count > 1 ? source[1] : 1.0;
    }
}

static void GHPinnedFillVerticalGradient(CGContextRef context, CGRect rect, UIColor *top, UIColor *bottom) {
    if (!top || !bottom) return;
    CGFloat components[8];
    GHPinnedExtractRGBA(top, components);
    GHPinnedExtractRGBA(bottom, components + 4);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, components, NULL, 2);
    CGColorSpaceRelease(space);
    if (!gradient) return;
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, CGRectGetMinY(rect)), CGPointMake(0, CGRectGetMaxY(rect)), 0);
    CGGradientRelease(gradient);
}

@interface GHPinnedLanguageDotView : UIView
@property (nonatomic, strong) UIColor *dotColor;
@end

@implementation GHPinnedLanguageDotView

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)setDotColor:(UIColor *)dotColor {
    if (_dotColor == dotColor) return;
    _dotColor = dotColor;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    if (!self.dotColor) return;
    CGContextRef context = UIGraphicsGetCurrentContext();
    [self.dotColor setFill];
    CGContextFillEllipseInRect(context, self.bounds);
}

@end

@interface GHPinnedReposScrollView : UIScrollView
@end

@implementation GHPinnedReposScrollView

- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    return YES;
}

@end

@interface GHPinnedRepoCardView : UIControl
@property (nonatomic, strong) NSDictionary *repo;
@property (nonatomic, strong) UIImageView *ownerAvatarView;
@property (nonatomic, strong) UILabel *ownerLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *descriptionLabel;
@property (nonatomic, strong) UIImageView *starView;
@property (nonatomic, strong) UILabel *starCountLabel;
@property (nonatomic, strong) GHPinnedLanguageDotView *languageDotView;
@property (nonatomic, strong) UILabel *languageLabel;
@property (nonatomic, strong) CAGradientLayer *paperGradient;
@property (nonatomic, strong) CAGradientLayer *ownerGradient;
@property (nonatomic, assign) BOOL drawsLegacyBackdrop;
@end

@implementation GHPinnedRepoCardView

- (UILabel *)makeLabelWithFont:(UIFont *)font {
    UILabel *label = [[UILabel alloc] init];
    label.backgroundColor = [UIColor clearColor];
    label.font = font;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.userInteractionEnabled = NO;
    [self addSubview:label];
    return label;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        BOOL preIOS3 = kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0;
        self.layer.cornerRadius = 12.0;
        self.layer.borderWidth = 1.0;
        if (GHUsesLegacyLook()) {
            if (preIOS3) {
                _drawsLegacyBackdrop = YES;
                self.opaque = NO;
                self.backgroundColor = [UIColor clearColor];
            } else {
                self.layer.cornerRadius = 9;
                self.layer.masksToBounds = YES;
                _paperGradient = GHCreateGradientLayer();
                _ownerGradient = GHCreateGradientLayer();
                [self.layer addSublayer:_paperGradient];
                [self.layer addSublayer:_ownerGradient];
            }
        }

        _ownerAvatarView = [[UIImageView alloc] init];
        _ownerAvatarView.userInteractionEnabled = NO;
        [self addSubview:_ownerAvatarView];

        _ownerLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:14]];
        _nameLabel = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:17]];
        _descriptionLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:14]];
        _descriptionLabel.numberOfLines = 2;

        _starView = [[UIImageView alloc] initWithImage:[GHIconRenderer starIconWithColor:[UIColor colorWithRed:0.98 green:0.76 blue:0.10 alpha:1.0]
                                                                                    size:16
                                                                                  filled:YES]];
        _starView.userInteractionEnabled = NO;
        [self addSubview:_starView];

        _starCountLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:14]];

        _languageDotView = [[GHPinnedLanguageDotView alloc] init];
        [self addSubview:_languageDotView];

        _languageLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:14]];
    }
    return self;
}

- (NSString *)formattedCount:(NSNumber *)number {
    double value = [number respondsToSelector:@selector(doubleValue)] ? number.doubleValue : 0;
    if (value >= 1000) return [NSString stringWithFormat:@"%.1fk", value / 1000.0];
    return [NSString stringWithFormat:@"%.0f", value];
}

- (void)configureWithRepo:(NSDictionary *)repo {
    self.repo = repo;
    NSDictionary *owner = [[repo objectForKey:@"owner"] isKindOfClass:[NSDictionary class]] ? [repo objectForKey:@"owner"] : nil;
    NSString *ownerLogin = [[owner objectForKey:@"login"] isKindOfClass:[NSString class]] ? [owner objectForKey:@"login"] : @"";
    NSString *avatarURL = [[owner objectForKey:@"avatar_url"] isKindOfClass:[NSString class]] ? [owner objectForKey:@"avatar_url"] : nil;
    NSString *description = [[repo objectForKey:@"description"] isKindOfClass:[NSString class]] ? [repo objectForKey:@"description"] : nil;
    NSString *language = [[repo objectForKey:@"language"] isKindOfClass:[NSString class]] ? [repo objectForKey:@"language"] : nil;

    self.ownerLabel.text = ownerLogin;
    self.ownerAvatarView.image = nil;
    if (avatarURL.length > 0) {
        [[GHAvatarLoader sharedLoader] loadAvatarWithURLString:avatarURL intoImageView:self.ownerAvatarView];
    }
    self.nameLabel.text = [repo objectForKey:@"name"];
    self.descriptionLabel.text = description ?: @"";
    self.starCountLabel.text = [self formattedCount:[repo objectForKey:@"stargazers_count"]];
    self.languageLabel.text = language ?: @"";
    self.languageDotView.hidden = language.length == 0;
    self.languageDotView.dotColor = GHColorForLanguage(language);
    [self applyTheme];
    [self setNeedsLayout];
}

- (void)applyTheme {
    self.backgroundColor = GHCellBackgroundColor();
    self.layer.borderColor = GHSeparatorColor().CGColor;
    self.ownerAvatarView.backgroundColor = [UIColor clearColor];
    self.ownerLabel.textColor = GHSecondaryTextColor();
    self.nameLabel.textColor = GHPrimaryTextColor();
    self.descriptionLabel.textColor = GHSecondaryTextColor();
    self.starCountLabel.textColor = GHSecondaryTextColor();
    self.languageLabel.textColor = GHSecondaryTextColor();
    if (self.drawsLegacyBackdrop) {
        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.ownerLabel.font = [UIFont boldSystemFontOfSize:14];
        GHApplyEngravedText(self.ownerLabel, YES);
        GHApplyEngravedText(self.nameLabel, YES);
        [self setNeedsDisplay];
    } else if (self.paperGradient) {
        BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
        UIColor *paperTop = [UIColor colorWithWhite:dark ? 0.22 : 1 alpha:1];
        UIColor *paperBottom = [UIColor colorWithWhite:dark ? 0.15 : 0.93 alpha:1];
        UIColor *ownerTop = [UIColor colorWithWhite:dark ? 0.35 : 0.98 alpha:1];
        UIColor *ownerBottom = [UIColor colorWithWhite:dark ? 0.21 : 0.82 alpha:1];
        UIColor *line = [UIColor colorWithWhite:dark ? 0.10 : 0.68 alpha:1];
        self.layer.borderColor = line.CGColor;
        self.paperGradient.colors = @[(__bridge id)paperTop.CGColor, (__bridge id)paperBottom.CGColor];
        self.ownerGradient.colors = @[(__bridge id)ownerTop.CGColor, (__bridge id)ownerBottom.CGColor, (__bridge id)line.CGColor];
        self.ownerGradient.locations = @[@0, @0.97, @1];
        self.ownerLabel.font = [UIFont boldSystemFontOfSize:14];
        GHApplyEngravedText(self.ownerLabel, YES);
        GHApplyEngravedText(self.nameLabel, YES);
    }
}

- (void)drawRect:(CGRect)rect {
    if (!self.drawsLegacyBackdrop) return;
    CGRect bounds = self.bounds;
    if (bounds.size.width <= 0 || bounds.size.height <= 0) return;
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    UIColor *paperTop = [UIColor colorWithWhite:dark ? 0.22 : 1 alpha:1];
    UIColor *paperBottom = [UIColor colorWithWhite:dark ? 0.15 : 0.93 alpha:1];
    UIColor *ownerTop = [UIColor colorWithWhite:dark ? 0.35 : 0.98 alpha:1];
    UIColor *ownerBottom = [UIColor colorWithWhite:dark ? 0.21 : 0.82 alpha:1];
    UIColor *line = [UIColor colorWithWhite:dark ? 0.10 : 0.68 alpha:1];
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGFloat radius = 9.0;
    UIBezierPath *clipPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:radius];
    CGContextSaveGState(context);
    [clipPath addClip];
    GHPinnedFillVerticalGradient(context, bounds, paperTop, paperBottom);
    CGRect ownerRect = CGRectMake(0, 0, bounds.size.width, 40.0);
    GHPinnedFillVerticalGradient(context, ownerRect, ownerTop, ownerBottom);
    [line setFill];
    UIRectFill(CGRectMake(0, 39.0, bounds.size.width, 1.0));
    CGContextRestoreGState(context);
    [line setStroke];
    UIBezierPath *borderPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5) cornerRadius:radius - 0.5];
    borderPath.lineWidth = 1.0;
    [borderPath stroke];
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.6 : 1.0;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width;
    CGFloat contentWidth = width - kGHPinnedCardPadding * 2;
    CGFloat y = kGHPinnedCardPadding;

    self.paperGradient.frame = self.bounds;
    self.ownerGradient.frame = CGRectMake(0, 0, width, 40);
    if (self.drawsLegacyBackdrop) [self setNeedsDisplay];
    self.ownerAvatarView.frame = CGRectMake(kGHPinnedCardPadding, y, 22, 22);
    self.ownerLabel.frame = CGRectMake(kGHPinnedCardPadding + 30, y, contentWidth - 30, 22);
    y += 22 + 8;

    self.nameLabel.frame = CGRectMake(kGHPinnedCardPadding, y, contentWidth, 22);
    y += 22 + 4;

    CGFloat statsY = self.bounds.size.height - kGHPinnedCardPadding - 20;
    CGFloat descriptionHeight = MAX(0, MIN(statsY - 6 - y, ceil(self.descriptionLabel.font.lineHeight * 2) + 2));
    self.descriptionLabel.frame = CGRectMake(kGHPinnedCardPadding, y, contentWidth, descriptionHeight);

    CGFloat x = kGHPinnedCardPadding;
    self.starView.frame = CGRectMake(x, statsY + 2, 16, 16);
    x += 16 + 6;
    CGSize starSize = [self.starCountLabel.text sizeWithFont:self.starCountLabel.font];
    self.starCountLabel.frame = CGRectMake(x, statsY, ceil(starSize.width), 20);
    x += ceil(starSize.width) + 16;

    self.languageDotView.frame = CGRectMake(x, statsY + 4, 12, 12);
    x += 12 + 6;
    self.languageLabel.frame = CGRectMake(x, statsY, MAX(0, width - kGHPinnedCardPadding - x), 20);
}

@end

@interface GHPinnedReposCell ()
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) NSMutableArray *cardViews;
@property (nonatomic, copy) NSString *reposSignature;
@end

@implementation GHPinnedReposCell

+ (CGFloat)cellHeight {
    return kGHPinnedCardHeight + kGHPinnedVerticalInset * 2;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.backgroundColor = [UIColor clearColor];
        UIView *clearBackground = [[UIView alloc] init];
        clearBackground.backgroundColor = [UIColor clearColor];
        self.backgroundView = clearBackground;

        _cardViews = [NSMutableArray array];

        _scrollView = [[GHPinnedReposScrollView alloc] init];
        _scrollView.showsHorizontalScrollIndicator = NO;
        _scrollView.showsVerticalScrollIndicator = NO;
        _scrollView.alwaysBounceHorizontal = YES;
        _scrollView.canCancelContentTouches = YES;
        _scrollView.delaysContentTouches = YES;
        _scrollView.directionalLockEnabled = YES;
        _scrollView.scrollsToTop = NO;
        _scrollView.backgroundColor = [UIColor clearColor];
        [self addSubview:_scrollView];
    }
    return self;
}

- (NSString *)signatureForRepos:(NSArray *)repos {
    NSMutableArray *parts = [NSMutableArray array];
    for (NSDictionary *repo in repos) {
        if (![repo isKindOfClass:[NSDictionary class]]) continue;
        id fullName = [repo objectForKey:@"full_name"];
        id stars = [repo objectForKey:@"stargazers_count"];
        [parts addObject:[NSString stringWithFormat:@"%@#%@", fullName, stars]];
    }
    return [parts componentsJoinedByString:@"|"];
}

- (void)configureWithRepos:(NSArray *)repos {
    NSString *signature = [self signatureForRepos:repos];
    if (self.cardViews.count > 0 && [signature isEqualToString:self.reposSignature]) {
        [self applyTheme];
        return;
    }
    self.reposSignature = signature;

    for (UIView *card in self.cardViews) [card removeFromSuperview];
    [self.cardViews removeAllObjects];

    for (NSDictionary *repo in repos) {
        if (![repo isKindOfClass:[NSDictionary class]]) continue;
        GHPinnedRepoCardView *card = [[GHPinnedRepoCardView alloc] initWithFrame:CGRectZero];
        [card configureWithRepo:repo];
        [card addTarget:self action:@selector(cardTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self.scrollView addSubview:card];
        [self.cardViews addObject:card];
    }
    self.scrollView.contentOffset = CGPointZero;
    [self setNeedsLayout];
}

- (void)applyTheme {
    for (GHPinnedRepoCardView *card in self.cardViews) [card applyTheme];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self bringSubviewToFront:self.scrollView];

    CGFloat width = self.bounds.size.width;
    self.scrollView.frame = CGRectMake(0, kGHPinnedVerticalInset, width, kGHPinnedCardHeight);

    NSUInteger count = self.cardViews.count;
    CGFloat inset = MAX(kGHPinnedInset, GHLegacyGroupedInset(width));
    CGFloat available = width - inset * 2;
    CGFloat cardWidth = count > 1 ? MIN(available - 36, 300) : MIN(available, 460);

    CGFloat x = inset;
    for (GHPinnedRepoCardView *card in self.cardViews) {
        card.frame = CGRectMake(x, 0, cardWidth, kGHPinnedCardHeight);
        x += cardWidth + kGHPinnedCardSpacing;
    }
    CGFloat contentWidth = count > 0 ? x - kGHPinnedCardSpacing + inset : width;
    self.scrollView.contentSize = CGSizeMake(MAX(contentWidth, width), kGHPinnedCardHeight);
}

- (void)cardTapped:(GHPinnedRepoCardView *)card {
    if (GHLegacyNestedScrollRecentlyEnded() || self.scrollView.dragging || self.scrollView.decelerating) return;
    if (card.repo && self.onRepoSelected) self.onRepoSelected(card.repo);
}

@end
