#import "GHExploreFeedCell.h"
#import "GHAvatarLoader.h"
#import "GHThemeManager.h"
#import "GHLocalization.h"
#import "GHEmojiShortcodes.h"
#import "GHCompat.h"
#import <QuartzCore/QuartzCore.h>

static const CGFloat kMargin = 16;
static const CGFloat kAvatarSize = 20;
static const CGFloat kUsernameRowHeight = 16;
static const CGFloat kCaptionRowHeight = 14;
static const CGFloat kHeaderRowSpacing = 1;
static const CGFloat kSectionSpacing = 6;
static const CGFloat kTitleRowHeight = 22;

static CGFloat GHExploreHeaderBlockHeight(void) {
    return kUsernameRowHeight + kHeaderRowSpacing + kCaptionRowHeight;
}

static CGFloat GHCardVerticalPadding(void) {
    return (GHUsesLegacyLook() && ![GHThemeManager sharedManager].darkModeEnabled) ? 9 : kMargin;
}

static CGFloat GHCardRowGap(void) {
    return (GHUsesLegacyLook() && ![GHThemeManager sharedManager].darkModeEnabled) ? 3 : kSectionSpacing;
}

@interface GHExploreFeedCell ()
@property (nonatomic, strong) UIImageView *avatarView;
@property (nonatomic, strong) UILabel *usernameLabel;
@property (nonatomic, strong) UILabel *captionLabel;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *repoLabel;
@property (nonatomic, strong) UIButton *profileLink;
@property (nonatomic, strong) UIButton *repoLink;
@end

@implementation GHExploreFeedCell

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleBlue;

        self.avatarView = [[UIImageView alloc] init];
        self.avatarView.contentMode = UIViewContentModeScaleAspectFit;
        [self.contentView addSubview:self.avatarView];

        self.usernameLabel = [[UILabel alloc] init];
        self.usernameLabel.font = [UIFont boldSystemFontOfSize:13];
        self.usernameLabel.numberOfLines = 1;
        self.usernameLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.usernameLabel];

        self.captionLabel = [[UILabel alloc] init];
        self.captionLabel.font = [UIFont systemFontOfSize:12];
        self.captionLabel.numberOfLines = 1;
        self.captionLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.captionLabel];

        self.dateLabel = [[UILabel alloc] init];
        self.dateLabel.font = [UIFont systemFontOfSize:12];
        self.dateLabel.textAlignment = NSTextAlignmentRight;
        self.dateLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.dateLabel];

        self.titleLabel = [[UILabel alloc] init];
        self.titleLabel.font = [UIFont boldSystemFontOfSize:15];
        self.titleLabel.numberOfLines = 1;
        self.titleLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.titleLabel];

        self.repoLabel = [[UILabel alloc] init];
        self.repoLabel.font = [UIFont boldSystemFontOfSize:13];
        self.repoLabel.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:self.repoLabel];
        self.profileLink = [UIButton buttonWithType:UIButtonTypeCustom];
        [self.profileLink addTarget:self action:@selector(profileTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:self.profileLink];
        self.repoLink = [UIButton buttonWithType:UIButtonTypeCustom];
        [self.repoLink addTarget:self action:@selector(repoTapped) forControlEvents:UIControlEventTouchUpInside];
        [self.contentView addSubview:self.repoLink];
    }
    return self;
}

+ (CGFloat)heightForEntryWithRepo:(NSDictionary *)repo release:(NSDictionary *)release width:(CGFloat)width {
    CGFloat height = GHCardVerticalPadding();
    height += GHExploreHeaderBlockHeight() + GHCardRowGap();
    height += kTitleRowHeight * 2;
    height += GHCardVerticalPadding();
    return height;
}

- (void)configureWithRepo:(NSDictionary *)repo release:(NSDictionary *)release relativeDate:(NSString *)relativeDate {
    NSDictionary *owner = [repo[@"owner"] isKindOfClass:[NSDictionary class]] ? repo[@"owner"] : nil;
    NSString *ownerLogin = [owner[@"login"] isKindOfClass:[NSString class]] ? owner[@"login"] : @"";
    NSString *avatarURL = owner[@"avatar_url"];
    NSString *repoName = [repo[@"name"] isKindOfClass:[NSString class]] ? repo[@"name"] : repo[@"full_name"];

    id nameValue = release[@"name"];
    id tagValue = release[@"tag_name"];
    NSString *releaseName = [nameValue isKindOfClass:[NSString class]] ? nameValue : nil;
    NSString *tagName = [tagValue isKindOfClass:[NSString class]] ? tagValue : nil;
    NSString *releaseTitle = releaseName.length > 0 ? releaseName : (tagName ?: GHL(@"новый релиз"));

    self.usernameLabel.text = ownerLogin;
    UIColor *link = GHUsesLegacyLook() ? GHLegacyAccentColor() : GHAccentColor();
    self.usernameLabel.textColor = ownerLogin.length > 0 ? link : GHPrimaryTextColor();
    self.profileLink.hidden = ownerLogin.length == 0;
    self.profileLink.accessibilityLabel = ownerLogin;

    self.captionLabel.text = GHL(@"опубликовал релиз");
    self.captionLabel.textColor = GHSecondaryTextColor();

    self.dateLabel.text = relativeDate;
    self.dateLabel.textColor = GHSecondaryTextColor();

    self.repoLabel.text = repoName;
    self.repoLabel.textColor = link;
    self.repoLink.hidden = repoName.length == 0;
    self.repoLink.accessibilityLabel = repoName;
    self.titleLabel.text = GHTextByReplacingEmojiShortcodes(releaseTitle);
    self.titleLabel.textColor = GHPrimaryTextColor();

    [[GHAvatarLoader sharedLoader] loadAvatarWithURLString:avatarURL intoImageView:self.avatarView];

    GHApplyDisclosureIndicator(self);

    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];

    CGFloat top = GHCardVerticalPadding();
    CGFloat width = self.contentView.bounds.size.width;
    CGFloat contentWidth = width - kMargin * 2;
    CGFloat headerBlockHeight = GHExploreHeaderBlockHeight();

    CGFloat avatarY = top + (headerBlockHeight - kAvatarSize) / 2.0;
    self.avatarView.frame = CGRectMake(kMargin, avatarY, kAvatarSize, kAvatarSize);

    CGFloat headerX = kMargin + kAvatarSize + 8;
    CGFloat dateWidth = 44;
    self.usernameLabel.frame = CGRectMake(headerX, top, width - headerX - kMargin - dateWidth - 6, kUsernameRowHeight);
    self.dateLabel.frame = CGRectMake(width - kMargin - dateWidth, top, dateWidth, kUsernameRowHeight);

    CGFloat captionY = top + kUsernameRowHeight + kHeaderRowSpacing;
    self.captionLabel.frame = CGRectMake(headerX, captionY, width - headerX - kMargin, kCaptionRowHeight);

    CGFloat titleY = top + headerBlockHeight + GHCardRowGap();
    self.repoLabel.frame = CGRectMake(kMargin, titleY, contentWidth, kTitleRowHeight);
    self.titleLabel.frame = CGRectMake(kMargin, titleY + kTitleRowHeight, contentWidth, kTitleRowHeight);

    CGFloat nameWidth = MIN(self.usernameLabel.frame.size.width, ceil(GHCachedTextSize(self.usernameLabel.text, self.usernameLabel.font, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NSLineBreakByClipping).width));
    self.profileLink.frame = CGRectMake(kMargin, top - 4, headerX - kMargin + nameWidth + 6, headerBlockHeight + 8);
    CGFloat repoWidth = MIN(contentWidth, ceil(GHCachedTextSize(self.repoLabel.text, self.repoLabel.font, CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX), NSLineBreakByClipping).width) + 8);
    self.repoLink.frame = CGRectMake(kMargin, titleY, repoWidth, kTitleRowHeight);
}

- (void)profileTapped { if (self.onProfileTapped) self.onProfileTapped(); }
- (void)repoTapped { if (self.onRepoTapped) self.onRepoTapped(); }

@end
