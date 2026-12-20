#import "GHRepoHeaderView.h"
#import <QuartzCore/QuartzCore.h>
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHIconRenderer.h"
#import "GHAvatarLoader.h"
#import "GHCompat.h"

static const CGFloat kGHRepoPadding = 16;
static const CGFloat kGHRepoIconSize = 16;
static const CGFloat kGHRepoRowHeight = 24;

static NSString *GHRepoPluralCaption(NSInteger count, NSString *ruOne, NSString *ruFew, NSString *ruMany, NSString *enOne, NSString *enMany) {
    if (![[GHLocalization sharedManager].languageCode isEqualToString:@"ru"]) {
        return count == 1 ? enOne : enMany;
    }
    NSInteger mod10 = count % 10;
    NSInteger mod100 = count % 100;
    if (mod10 == 1 && mod100 != 11) return ruOne;
    if (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14)) return ruFew;
    return ruMany;
}

static UIColor *GHRepoStarYellow(void) {
    return [UIColor colorWithRed:0.89 green:0.70 blue:0.16 alpha:1.0];
}

@interface GHRepoHeaderView ()
@property (nonatomic, strong) UIView *repoCard;
@property (nonatomic, strong) CAGradientLayer *identityPlate;
@property (nonatomic, strong) UIControl *ownerControl;
@property (nonatomic, strong) UIImageView *ownerAvatarView;
@property (nonatomic, strong) UILabel *ownerLabel;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *descriptionLabel;
@property (nonatomic, strong) UIControl *homepageControl;
@property (nonatomic, strong) UIImageView *homepageIconView;
@property (nonatomic, strong) UILabel *homepageLabel;
@property (nonatomic, strong) UIControl *parentControl;
@property (nonatomic, strong) UILabel *parentPrefixLabel;
@property (nonatomic, strong) UILabel *parentNameLabel;
@property (nonatomic, copy) NSString *parentFullName;
@property (nonatomic, strong) UIImageView *starsIconView;
@property (nonatomic, strong) UILabel *starsCountLabel;
@property (nonatomic, strong) UILabel *starsCaptionLabel;
@property (nonatomic, strong) UIControl *forksControl;
@property (nonatomic, strong) UIImageView *forksIconView;
@property (nonatomic, strong) UILabel *forksCountLabel;
@property (nonatomic, strong) UILabel *forksCaptionLabel;
@property (nonatomic, strong) UIButton *starButton;

@property (nonatomic, strong) NSDictionary *repo;
@property (nonatomic, strong) NSURL *homepageURL;
@property (nonatomic, assign) GHRepoStarState starState;
@property (nonatomic, copy) NSString *requestedAvatarURL;
@end

@implementation GHRepoHeaderView

- (UILabel *)makeLabelWithFont:(UIFont *)font {
    UILabel *label = [[UILabel alloc] init];
    label.backgroundColor = [UIColor clearColor];
    label.font = font;
    label.lineBreakMode = NSLineBreakByTruncatingTail;
    label.userInteractionEnabled = NO;
    return label;
}

- (id)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        if (GHUsesLegacyLook()) {
            _repoCard = [[UIView alloc] init];
            _repoCard.userInteractionEnabled = NO;
            _identityPlate = GHCreateGradientLayer();
            [_repoCard.layer addSublayer:_identityPlate];
            [self addSubview:_repoCard];
        }


        _ownerControl = [[UIControl alloc] init];
        [_ownerControl addTarget:self action:@selector(ownerTapped) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_ownerControl];

        _ownerAvatarView = [[UIImageView alloc] init];
        _ownerAvatarView.layer.cornerRadius = 12;
        _ownerAvatarView.layer.masksToBounds = YES;
        _ownerAvatarView.userInteractionEnabled = NO;
        [_ownerControl addSubview:_ownerAvatarView];

        _ownerLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:17]];
        [_ownerControl addSubview:_ownerLabel];

        _nameLabel = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:28]];
        _nameLabel.numberOfLines = 0;
        _nameLabel.lineBreakMode = NSLineBreakByWordWrapping;
        [self addSubview:_nameLabel];

        _parentControl = [[UIControl alloc] init];
        [_parentControl addTarget:self action:@selector(parentTapped) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_parentControl];

        _parentPrefixLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:14]];
        [_parentControl addSubview:_parentPrefixLabel];

        _parentNameLabel = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:14]];
        [_parentControl addSubview:_parentNameLabel];

        _descriptionLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:16]];
        _descriptionLabel.numberOfLines = 0;
        _descriptionLabel.lineBreakMode = NSLineBreakByWordWrapping;
        [self addSubview:_descriptionLabel];

        _homepageControl = [[UIControl alloc] init];
        [_homepageControl addTarget:self action:@selector(homepageTapped) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_homepageControl];

        _homepageIconView = [[UIImageView alloc] init];
        _homepageIconView.contentMode = UIViewContentModeCenter;
        _homepageIconView.userInteractionEnabled = NO;
        [_homepageControl addSubview:_homepageIconView];

        _homepageLabel = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:16]];
        [_homepageControl addSubview:_homepageLabel];

        _starsIconView = [[UIImageView alloc] init];
        _starsIconView.contentMode = UIViewContentModeCenter;
        [self addSubview:_starsIconView];

        _starsCountLabel = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:16]];
        [self addSubview:_starsCountLabel];

        _starsCaptionLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:16]];
        [self addSubview:_starsCaptionLabel];

        _forksControl = [[UIControl alloc] init];
        [_forksControl addTarget:self action:@selector(forksTapped) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_forksControl];

        _forksIconView = [[UIImageView alloc] init];
        _forksIconView.contentMode = UIViewContentModeCenter;
        _forksIconView.userInteractionEnabled = NO;
        [_forksControl addSubview:_forksIconView];

        _forksCountLabel = [self makeLabelWithFont:[UIFont boldSystemFontOfSize:16]];
        [_forksControl addSubview:_forksCountLabel];

        _forksCaptionLabel = [self makeLabelWithFont:[UIFont systemFontOfSize:16]];
        [_forksControl addSubview:_forksCaptionLabel];

        _starButton = [UIButton buttonWithType:UIButtonTypeCustom];
        _starButton.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        _starButton.layer.cornerRadius = 8;
        _starButton.layer.masksToBounds = YES;
        _starButton.layer.borderWidth = 1;
        _starButton.imageEdgeInsets = UIEdgeInsetsMake(0, -4, 0, 4);
        _starButton.titleEdgeInsets = UIEdgeInsetsMake(0, 4, 0, -4);
        [_starButton addTarget:self action:@selector(starButtonTapped) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:_starButton];

        _starState = GHRepoStarStateHidden;
        [self applyTheme];
    }
    return self;
}

- (NSString *)stringIn:(NSDictionary *)dict forKey:(NSString *)key {
    id value = [dict isKindOfClass:[NSDictionary class]] ? [dict objectForKey:key] : nil;
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSString *trimmed = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return trimmed.length > 0 ? trimmed : nil;
}

- (NSInteger)integerIn:(NSDictionary *)dict forKey:(NSString *)key {
    id value = [dict isKindOfClass:[NSDictionary class]] ? [dict objectForKey:key] : nil;
    return [value respondsToSelector:@selector(integerValue)] ? [value integerValue] : 0;
}

- (NSString *)formattedCount:(NSInteger)count {
    if (count >= 1000) return [NSString stringWithFormat:@"%.1fk", count / 1000.0];
    return [NSString stringWithFormat:@"%ld", (long)count];
}

- (void)configureWithRepo:(NSDictionary *)repo {
    self.repo = repo;
    [self reloadContent];
}

- (void)reloadContent {
    NSDictionary *owner = [[self.repo objectForKey:@"owner"] isKindOfClass:[NSDictionary class]] ? [self.repo objectForKey:@"owner"] : nil;
    self.ownerLabel.text = [self stringIn:owner forKey:@"login"] ?: @"";
    self.ownerControl.hidden = self.ownerLabel.text.length == 0;

    NSString *avatar = [self stringIn:owner forKey:@"avatar_url"];
    if (avatar.length > 0 && ![avatar isEqualToString:self.requestedAvatarURL]) {
        self.requestedAvatarURL = avatar;
        [[GHAvatarLoader sharedLoader] loadAvatarWithURLString:avatar intoImageView:self.ownerAvatarView];
    }

    self.nameLabel.text = [self stringIn:self.repo forKey:@"name"] ?: @"";
    self.descriptionLabel.text = [self stringIn:self.repo forKey:@"description"] ?: @"";

    NSDictionary *parent = [[self.repo objectForKey:@"parent"] isKindOfClass:[NSDictionary class]] ? [self.repo objectForKey:@"parent"] : nil;
    self.parentFullName = [self stringIn:parent forKey:@"full_name"];
    BOOL isRu = [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];
    self.parentPrefixLabel.text = isRu ? @"Форк от " : @"Forked from ";
    self.parentNameLabel.text = self.parentFullName ?: @"";
    self.parentControl.hidden = self.parentFullName.length == 0;

    NSString *homepage = [self stringIn:self.repo forKey:@"homepage"];
    self.homepageURL = nil;
    if (homepage) {
        NSString *lower = homepage.lowercaseString;
        NSString *full = ([lower hasPrefix:@"http://"] || [lower hasPrefix:@"https://"]) ? homepage : [@"http://" stringByAppendingString:homepage];
        self.homepageURL = [NSURL URLWithString:full] ?: [NSURL URLWithString:[full stringByAddingPercentEscapesUsingEncoding:NSUTF8StringEncoding]];
    }
    self.homepageLabel.text = homepage ?: @"";
    self.homepageControl.hidden = self.homepageURL == nil;

    NSInteger stars = [self integerIn:self.repo forKey:@"stargazers_count"];
    NSInteger forks = [self integerIn:self.repo forKey:@"forks_count"];
    self.starsCountLabel.text = [self formattedCount:stars];
    self.starsCaptionLabel.text = GHRepoPluralCaption(stars, @"звезда", @"звезды", @"звёзд", @"star", @"stars");
    self.forksCountLabel.text = [self formattedCount:forks];
    self.forksCaptionLabel.text = GHRepoPluralCaption(forks, @"форк", @"форка", @"форков", @"fork", @"forks");

    [self updateStarButton];
    [self setNeedsLayout];
}

- (void)setStarState:(GHRepoStarState)state {
    _starState = state;
    [self updateStarButton];
    [self setNeedsLayout];
}

- (void)updateStarButton {
    self.starButton.hidden = self.starState == GHRepoStarStateHidden;
    self.starButton.enabled = self.starState == GHRepoStarStateStarred || self.starState == GHRepoStarStateNotStarred || self.starState == GHRepoStarStateError;

    NSString *title = nil;
    UIImage *image = nil;
    UIColor *titleColor = GHPrimaryTextColor();
    switch (self.starState) {
        case GHRepoStarStateStarred:
            title = GHL(@"В избранном");
            image = [GHIconRenderer starIconWithColor:GHRepoStarYellow() size:18 filled:YES];
            break;
        case GHRepoStarStateNotStarred:
            title = GHL(@"В избранное");
            image = [GHIconRenderer starIconWithColor:GHSecondaryTextColor() size:18 filled:NO];
            break;
        case GHRepoStarStateError:
            title = GHL(@"Не удалось проверить");
            image = [GHIconRenderer starIconWithColor:GHSecondaryTextColor() size:18 filled:NO];
            titleColor = [UIColor colorWithRed:0.84 green:0.23 blue:0.23 alpha:1.0];
            break;
        default:
            title = @"…";
            image = [GHIconRenderer starIconWithColor:GHSecondaryTextColor() size:18 filled:NO];
            titleColor = GHSecondaryTextColor();
            break;
    }
    [self.starButton setTitle:title forState:UIControlStateNormal];
    [self.starButton setTitleColor:titleColor forState:UIControlStateNormal];
    [self.starButton setTitleColor:GHSecondaryTextColor() forState:UIControlStateDisabled];
    [self.starButton setImage:image forState:UIControlStateNormal];
    [self.starButton setImage:image forState:UIControlStateDisabled];
    if (GHUsesLegacyLook()) {
        GHStyleButton(self.starButton, GHButtonStyleSecondary);
        self.starButton.backgroundColor = [UIColor clearColor];
        self.starButton.layer.borderWidth = 0;
        if (self.starState == GHRepoStarStateError) [self.starButton setTitleColor:titleColor forState:UIControlStateNormal];
    }
    [self.starButton setNeedsLayout];
}

- (void)applyTheme {
    if (self.repoCard) GHStyleLegacyIdentityCard(self.repoCard, self.identityPlate);
    self.ownerAvatarView.backgroundColor = (kCFCoreFoundationVersionNumber < kCFCoreFoundationVersionNumber_iPhoneOS_3_0)
        ? [UIColor clearColor]
        : GHSeparatorColor();
    self.ownerLabel.textColor = GHSecondaryTextColor();
    self.nameLabel.textColor = GHPrimaryTextColor();
    self.descriptionLabel.textColor = GHSecondaryTextColor();
    self.parentPrefixLabel.textColor = GHSecondaryTextColor();
    self.parentNameLabel.textColor = GHPrimaryTextColor();
    self.starsCountLabel.textColor = GHPrimaryTextColor();
    self.starsCaptionLabel.textColor = GHSecondaryTextColor();
    self.forksCountLabel.textColor = GHPrimaryTextColor();
    self.forksCaptionLabel.textColor = GHSecondaryTextColor();
    self.homepageIconView.image = [GHIconRenderer linkIconWithColor:GHSecondaryTextColor() size:kGHRepoIconSize];
    self.homepageLabel.textColor = GHPrimaryTextColor();
    self.starsIconView.image = [GHIconRenderer starIconWithColor:GHSecondaryTextColor() size:kGHRepoIconSize filled:NO];
    self.forksIconView.image = [GHIconRenderer forkIconWithColor:GHSecondaryTextColor() size:kGHRepoIconSize];
    self.starButton.backgroundColor = GHCellBackgroundColor();
    self.starButton.layer.borderColor = GHSeparatorColor().CGColor;
    if (self.repo) [self reloadContent];
}

- (CGFloat)heightForWidth:(CGFloat)width {
    return [self layoutForWidth:width apply:NO];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self layoutForWidth:self.bounds.size.width apply:YES];
}

- (CGFloat)textHeight:(NSString *)text font:(UIFont *)font width:(CGFloat)width {
    if (text.length == 0) return 0;
    return ceil([text sizeWithFont:font constrainedToSize:CGSizeMake(width, CGFLOAT_MAX) lineBreakMode:NSLineBreakByWordWrapping].height);
}

- (CGFloat)layoutForWidth:(CGFloat)width apply:(BOOL)apply {
    CGFloat inset = GHLegacyGroupedInset(width);
    CGFloat padding = self.repoCard ? inset + 8 : kGHRepoPadding;
    CGFloat contentWidth = MAX(width - padding * 2, 100);
    CGFloat y = padding + 4;

    if (!self.ownerControl.hidden) {
        if (apply) {
            CGFloat labelWidth = MIN(ceil([self.ownerLabel.text sizeWithFont:self.ownerLabel.font].width), contentWidth - 32);
            self.ownerControl.frame = CGRectMake(padding, y, 32 + labelWidth, 24);
            self.ownerAvatarView.frame = CGRectMake(0, 0, 24, 24);
            self.ownerLabel.frame = CGRectMake(32, 0, labelWidth, 24);
        }
        y += 24 + 10;
    }

    CGFloat nameHeight = MAX([self textHeight:self.nameLabel.text font:self.nameLabel.font width:contentWidth], 34);
    if (apply) self.nameLabel.frame = CGRectMake(padding, y, contentWidth, nameHeight);
    y += nameHeight + 10;
    CGFloat identityHeight = y - 10;

    if (!self.parentControl.hidden) {
        y -= 6;
        if (apply) {
            CGFloat prefixWidth = ceil([self.parentPrefixLabel.text sizeWithFont:self.parentPrefixLabel.font].width);
            CGFloat nameWidth = MIN(ceil([self.parentNameLabel.text sizeWithFont:self.parentNameLabel.font].width), MAX(contentWidth - prefixWidth, 0));
            self.parentControl.frame = CGRectMake(padding, y, prefixWidth + nameWidth, 20);
            self.parentPrefixLabel.frame = CGRectMake(0, 0, prefixWidth, 20);
            self.parentNameLabel.frame = CGRectMake(prefixWidth, 0, nameWidth, 20);
        }
        y += 20 + 12;
    }

    CGFloat descriptionHeight = [self textHeight:self.descriptionLabel.text font:self.descriptionLabel.font width:contentWidth];
    if (apply) self.descriptionLabel.frame = CGRectMake(padding, y, contentWidth, descriptionHeight);
    if (descriptionHeight > 0) y += descriptionHeight + 16;

    if (!self.homepageControl.hidden) {
        if (apply) {
            CGFloat labelWidth = MIN(ceil([self.homepageLabel.text sizeWithFont:self.homepageLabel.font].width), contentWidth - kGHRepoIconSize - 10);
            self.homepageControl.frame = CGRectMake(padding, y, kGHRepoIconSize + 10 + labelWidth, kGHRepoRowHeight);
            self.homepageIconView.frame = CGRectMake(0, floor((kGHRepoRowHeight - kGHRepoIconSize) / 2.0), kGHRepoIconSize, kGHRepoIconSize);
            self.homepageLabel.frame = CGRectMake(kGHRepoIconSize + 10, 0, labelWidth, kGHRepoRowHeight);
        }
        y += kGHRepoRowHeight + 10;
    }

    if (apply) {
        CGFloat iconY = y + floor((kGHRepoRowHeight - kGHRepoIconSize) / 2.0);
        CGFloat x = padding;
        self.starsIconView.frame = CGRectMake(x, iconY, kGHRepoIconSize, kGHRepoIconSize);
        x += kGHRepoIconSize + 8;
        CGFloat w = ceil([self.starsCountLabel.text sizeWithFont:self.starsCountLabel.font].width);
        self.starsCountLabel.frame = CGRectMake(x, y, w, kGHRepoRowHeight);
        x += w + 5;
        w = ceil([self.starsCaptionLabel.text sizeWithFont:self.starsCaptionLabel.font].width);
        self.starsCaptionLabel.frame = CGRectMake(x, y, w, kGHRepoRowHeight);
        x += w + 22;

        CGFloat fx = 0;
        self.forksIconView.frame = CGRectMake(fx, iconY - y, kGHRepoIconSize, kGHRepoIconSize);
        fx += kGHRepoIconSize + 8;
        w = ceil([self.forksCountLabel.text sizeWithFont:self.forksCountLabel.font].width);
        self.forksCountLabel.frame = CGRectMake(fx, 0, w, kGHRepoRowHeight);
        fx += w + 5;
        w = MIN(ceil([self.forksCaptionLabel.text sizeWithFont:self.forksCaptionLabel.font].width), MAX(width - padding - x - fx, 20));
        self.forksCaptionLabel.frame = CGRectMake(fx, 0, w, kGHRepoRowHeight);
        fx += w;
        self.forksControl.frame = CGRectMake(x, y, fx, kGHRepoRowHeight);
    }
    y += kGHRepoRowHeight;

    if (!self.starButton.hidden) {
        y += 16;
        if (apply) self.starButton.frame = CGRectMake(padding, y, contentWidth, 40);
        y += 40;
    }

    if (apply && self.repoCard) {
        self.repoCard.frame = CGRectMake(inset, 8, MAX(0, width - inset * 2), y + 4);
        self.identityPlate.frame = CGRectMake(0, 0, self.repoCard.bounds.size.width, identityHeight);
    }
    y += 18;
    return y;
}

- (void)ownerTapped {
    if (self.onOwnerTapped) self.onOwnerTapped();
}

- (void)homepageTapped {
    if (self.homepageURL && self.onHomepageTapped) self.onHomepageTapped(self.homepageURL);
}

- (void)parentTapped {
    NSArray *parts = [self.parentFullName componentsSeparatedByString:@"/"];
    if (parts.count != 2 || !self.onParentTapped) return;
    self.onParentTapped(parts[0], parts[1]);
}

- (void)forksTapped {
    if (self.onForksTapped) self.onForksTapped();
}

- (void)starButtonTapped {
    if (self.onStarButtonTapped) self.onStarButtonTapped();
}

@end
