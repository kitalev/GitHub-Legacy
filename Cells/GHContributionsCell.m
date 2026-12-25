#import "GHContributionsCell.h"
#import <QuartzCore/QuartzCore.h>
#import "GHThemeManager.h"
#import "GHIconRenderer.h"
#import "GHLocalization.h"

static const CGFloat kGHContribSquare = 11;
static const CGFloat kGHContribGap = 3;
static const CGFloat kGHContribStep = 14;
static const CGFloat kGHContribMonthHeight = 16;
static const CGFloat kGHContribPadding = 12;
static const CGFloat kGHContribDayLabelWidth = 30;
static const CGFloat kGHContribLegendHeight = 14;

static BOOL GHContribRussian(void) {
    return [[GHLocalization sharedManager].languageCode isEqualToString:@"ru"];
}

static UIColor *GHContribColorForLevel(NSInteger level) {
    static NSArray *lightColors = nil;
    static NSArray *darkColors = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        darkColors = @[
            [UIColor colorWithWhite:0.23 alpha:1.0],
            [UIColor colorWithRed:0.055 green:0.267 blue:0.161 alpha:1.0],
            [UIColor colorWithRed:0.0 green:0.427 blue:0.196 alpha:1.0],
            [UIColor colorWithRed:0.149 green:0.651 blue:0.255 alpha:1.0],
            [UIColor colorWithRed:0.224 green:0.827 blue:0.325 alpha:1.0]
        ];
        lightColors = @[
            [UIColor colorWithRed:0.922 green:0.929 blue:0.941 alpha:1.0],
            [UIColor colorWithRed:0.608 green:0.914 blue:0.659 alpha:1.0],
            [UIColor colorWithRed:0.251 green:0.769 blue:0.388 alpha:1.0],
            [UIColor colorWithRed:0.188 green:0.631 blue:0.306 alpha:1.0],
            [UIColor colorWithRed:0.129 green:0.431 blue:0.224 alpha:1.0]
        ];
    });
    NSInteger clamped = (level >= 1 && level <= 4) ? level : 0;
    return [GHThemeManager sharedManager].darkModeEnabled ? darkColors[clamped] : lightColors[clamped];
}

static UIImage *GHContribLegacySwatch(NSInteger level) {
    BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
    NSString *key = [NSString stringWithFormat:@"contribution-swatch-%ld-%d", (long)level, dark];
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        CGRect bounds = CGRectMake(0, 0, kGHContribSquare, kGHContribSquare);
        UIGraphicsBeginImageContextWithOptions(bounds.size, NO, 0);
        UIBezierPath *swatch = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:2];
        [GHContribColorForLevel(level) setFill];
        [swatch fill];
        [swatch addClip];

        // Empty days are recessed. Days with activity have a raised, glossy face.
        CGFloat highlight = dark ? 0.17 : 0.36;
        [[UIColor colorWithWhite:1 alpha:highlight] setFill];
        UIRectFillUsingBlendMode(CGRectMake(1, level ? 1 : kGHContribSquare - 2, kGHContribSquare - 2, 1),
                                 kCGBlendModeNormal);
        if (level) {
            [[UIColor colorWithWhite:1 alpha:highlight * 0.42] setFill];
            UIRectFillUsingBlendMode(CGRectMake(1, 2, kGHContribSquare - 2, 3), kCGBlendModeNormal);
        }
        [[UIColor colorWithWhite:0 alpha:dark ? 0.55 : 0.28] setStroke];
        UIBezierPath *rim = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5) cornerRadius:1.5];
        [rim stroke];
        UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return image;
    }];
}

static NSInteger GHContribLevel(id value) {
    if ([value isKindOfClass:[NSNumber class]]) return MAX(0, MIN(4, [value integerValue]));
    if (![value isKindOfClass:[NSString class]]) return 0;
    if ([value isEqualToString:@"FIRST_QUARTILE"]) return 1;
    if ([value isEqualToString:@"SECOND_QUARTILE"]) return 2;
    if ([value isEqualToString:@"THIRD_QUARTILE"]) return 3;
    if ([value isEqualToString:@"FOURTH_QUARTILE"]) return 4;
    return 0;
}

static NSInteger GHContribMonth(NSDictionary *week) {
    id firstDay = [week isKindOfClass:[NSDictionary class]] ? week[@"firstDay"] : nil;
    if (![firstDay isKindOfClass:[NSString class]] || [firstDay length] < 7) return 0;
    return [[firstDay substringWithRange:NSMakeRange(5, 2)] integerValue];
}

static NSString *GHContribMonthName(NSInteger month) {
    if (month < 1 || month > 12) return @"";
    NSArray *names = GHContribRussian()
        ? @[@"янв", @"фев", @"мар", @"апр", @"май", @"июн", @"июл", @"авг", @"сен", @"окт", @"ноя", @"дек"]
        : @[@"Jan", @"Feb", @"Mar", @"Apr", @"May", @"Jun", @"Jul", @"Aug", @"Sep", @"Oct", @"Nov", @"Dec"];
    return names[month - 1];
}

@interface GHContributionGridView : UIView
@property (nonatomic, copy) NSArray *weeks;
@end

@implementation GHContributionGridView

+ (CGSize)sizeForWeekCount:(NSUInteger)count {
    CGFloat width = count > 0 ? count * kGHContribStep - kGHContribGap : 0;
    return CGSizeMake(width, kGHContribMonthHeight + 7 * kGHContribStep - kGHContribGap);
}

- (void)drawRect:(CGRect)rect {
    BOOL legacy = GHUsesLegacyLook();
    UIFont *font = legacy ? [UIFont boldSystemFontOfSize:10] : [UIFont systemFontOfSize:10];
    [GHSecondaryTextColor() set];

    NSInteger previousMonth = 0;
    CGFloat lastLabelEnd = -CGFLOAT_MAX;
    for (NSUInteger i = 0; i < self.weeks.count; i++) {
        NSInteger month = GHContribMonth(self.weeks[i]);
        if (month == 0 || month == previousMonth) continue;
        BOOL first = previousMonth == 0;
        previousMonth = month;
        // The first column usually belongs to the tail of a month; label it only if it has room.
        if (first && i + 2 < self.weeks.count && GHContribMonth(self.weeks[i + 2]) != month) continue;
        CGFloat x = i * kGHContribStep;
        if (x < lastLabelEnd + 4) continue;
        NSString *name = GHContribMonthName(month);
        CGSize size = [name sizeWithFont:font];
        if (x + size.width > self.bounds.size.width) continue;
        [name drawAtPoint:CGPointMake(x, 0) withFont:font];
        lastLabelEnd = x + size.width;
    }

    UIImage *swatches[5] = {nil};
    if (legacy) {
        for (NSInteger level = 0; level < 5; level++) swatches[level] = GHContribLegacySwatch(level);
    }
    NSUInteger weekCount = self.weeks.count;
    NSInteger firstCol = (NSInteger)floor(MAX(0, CGRectGetMinX(rect)) / kGHContribStep);
    NSInteger lastCol = (NSInteger)ceil(CGRectGetMaxX(rect) / kGHContribStep);
    if (firstCol < 0) firstCol = 0;
    if (lastCol >= (NSInteger)weekCount) lastCol = (NSInteger)weekCount - 1;
    for (NSInteger i = firstCol; i <= lastCol; i++) {
        NSDictionary *week = [self.weeks[(NSUInteger)i] isKindOfClass:[NSDictionary class]] ? self.weeks[(NSUInteger)i] : nil;
        NSArray *days = [week[@"contributionDays"] isKindOfClass:[NSArray class]] ? week[@"contributionDays"] : nil;
        for (NSUInteger j = 0; j < days.count; j++) {
            NSDictionary *day = [days[j] isKindOfClass:[NSDictionary class]] ? days[j] : nil;
            if (day == nil) continue;
            id weekdayValue = day[@"weekday"];
            NSInteger weekday = [weekdayValue respondsToSelector:@selector(integerValue)] ? [weekdayValue integerValue] : (NSInteger)j;
            if (weekday < 0 || weekday > 6) continue;
            CGRect square = CGRectMake(i * kGHContribStep, kGHContribMonthHeight + weekday * kGHContribStep, kGHContribSquare, kGHContribSquare);
            NSInteger level = GHContribLevel(day[@"contributionLevel"]);
            if (legacy) {
                [swatches[level] drawAtPoint:square.origin];
            } else {
                [GHContribColorForLevel(level) setFill];
                [[UIBezierPath bezierPathWithRoundedRect:square cornerRadius:2] fill];
            }
        }
    }
}

@end

@interface GHContributionsCell ()
@property (nonatomic, strong) UIView *calendarPanel;
@property (nonatomic, strong) CAGradientLayer *calendarGradient;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) GHContributionGridView *gridView;
@property (nonatomic, strong) NSArray *dayLabels;
@property (nonatomic, strong) UILabel *lessLabel;
@property (nonatomic, strong) UILabel *moreLabel;
@property (nonatomic, strong) NSArray *legendSquares;
@property (nonatomic, assign) BOOL needsScrollToEnd;
@end

@implementation GHContributionsCell

+ (CGFloat)cellHeight {
    return kGHContribPadding + kGHContribMonthHeight + 7 * kGHContribStep - kGHContribGap + 10 + kGHContribLegendHeight + kGHContribPadding;
}

- (UILabel *)makeSmallLabel {
    UILabel *label = [[UILabel alloc] init];
    label.backgroundColor = [UIColor clearColor];
    label.font = GHUsesLegacyLook() ? [UIFont boldSystemFontOfSize:10] : [UIFont systemFontOfSize:10];
    [self.contentView addSubview:label];
    return label;
}

- (id)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        if (GHUsesLegacyLook()) {
            _calendarPanel = [[UIView alloc] init];
            _calendarPanel.userInteractionEnabled = NO;
            _calendarPanel.layer.cornerRadius = 6;
            _calendarPanel.layer.borderWidth = 1;
            _calendarPanel.layer.masksToBounds = YES;
            _calendarGradient = GHCreateGradientLayer();
            [_calendarPanel.layer addSublayer:_calendarGradient];
            [self.contentView addSubview:_calendarPanel];
        }

        _scrollView = [[UIScrollView alloc] init];
        _scrollView.showsHorizontalScrollIndicator = NO;
        _scrollView.showsVerticalScrollIndicator = NO;
        _scrollView.scrollsToTop = NO;
        _scrollView.backgroundColor = [UIColor clearColor];
        [self.contentView addSubview:_scrollView];

        _gridView = [[GHContributionGridView alloc] init];
        _gridView.backgroundColor = [UIColor clearColor];
        _gridView.opaque = NO;
        [_scrollView addSubview:_gridView];

        NSMutableArray *labels = [NSMutableArray array];
        for (NSUInteger i = 0; i < 3; i++) [labels addObject:[self makeSmallLabel]];
        _dayLabels = labels;

        _lessLabel = [self makeSmallLabel];
        _moreLabel = [self makeSmallLabel];
        NSMutableArray *squares = [NSMutableArray array];
        for (NSUInteger i = 0; i < 5; i++) {
            UIImageView *square = [[UIImageView alloc] init];
            square.layer.cornerRadius = 2;
            [self.contentView addSubview:square];
            [squares addObject:square];
        }
        _legendSquares = squares;
    }
    return self;
}

- (void)configureWithWeeks:(NSArray *)weeks {
    if (self.gridView.weeks != weeks && ![self.gridView.weeks isEqual:weeks]) self.needsScrollToEnd = YES;
    self.gridView.weeks = weeks;
    [self.gridView setNeedsDisplay];

    BOOL russian = GHContribRussian();
    BOOL legacy = GHUsesLegacyLook();
    if (legacy) {
        BOOL dark = [GHThemeManager sharedManager].darkModeEnabled;
        UIColor *top = dark ? [UIColor colorWithWhite:0.10 alpha:1] : [UIColor colorWithWhite:0.91 alpha:1];
        UIColor *bottom = dark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithWhite:0.98 alpha:1];
        self.calendarGradient.colors = @[(__bridge id)top.CGColor, (__bridge id)bottom.CGColor];
        self.calendarPanel.layer.borderColor = [UIColor colorWithWhite:dark ? 0.06 : 0.77 alpha:1].CGColor;
    }
    NSArray *dayNames = russian ? @[@"Пн", @"Ср", @"Пт"] : @[@"Mon", @"Wed", @"Fri"];
    for (NSUInteger i = 0; i < self.dayLabels.count; i++) {
        UILabel *label = self.dayLabels[i];
        label.text = dayNames[i];
        label.textColor = GHSecondaryTextColor();
        if (legacy) GHApplyEngravedText(label, NO);
    }
    self.lessLabel.text = russian ? @"Меньше" : @"Less";
    self.moreLabel.text = russian ? @"Больше" : @"More";
    self.lessLabel.textColor = GHSecondaryTextColor();
    self.moreLabel.textColor = GHSecondaryTextColor();
    if (legacy) {
        GHApplyEngravedText(self.lessLabel, NO);
        GHApplyEngravedText(self.moreLabel, NO);
    }
    for (NSUInteger i = 0; i < self.legendSquares.count; i++) {
        UIImageView *square = self.legendSquares[i];
        if (legacy) {
            square.image = GHContribLegacySwatch((NSInteger)i);
        } else {
            square.backgroundColor = GHContribColorForLevel((NSInteger)i);
        }
    }
    self.backgroundColor = GHCellBackgroundColor();
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.contentView.bounds.size.width;
    if (self.calendarPanel) {
        self.calendarPanel.frame = CGRectInset(self.contentView.bounds, 6, 6);
        self.calendarGradient.frame = self.calendarPanel.bounds;
    }
    CGSize gridSize = [GHContributionGridView sizeForWeekCount:self.gridView.weeks.count];

    CGFloat gridLeft = kGHContribPadding + kGHContribDayLabelWidth;
    CGFloat visibleWidth = MAX(0, width - gridLeft - kGHContribPadding);
    CGFloat previousWidth = self.scrollView.frame.size.width;
    // A wide screen shows the whole year: centre it instead of leaving a gap on the right.
    CGFloat slack = MAX(0, floor((visibleWidth - gridSize.width) / 2.0));
    self.scrollView.frame = CGRectMake(gridLeft + slack, kGHContribPadding, MIN(visibleWidth, gridSize.width), gridSize.height);
    self.gridView.frame = CGRectMake(0, 0, gridSize.width, gridSize.height);
    self.scrollView.contentSize = gridSize;
    if (self.needsScrollToEnd || fabs(previousWidth - self.scrollView.frame.size.width) > 0.5) {
        self.needsScrollToEnd = NO;
        self.scrollView.contentOffset = CGPointMake(MAX(0, gridSize.width - self.scrollView.frame.size.width), 0);
    }

    for (NSUInteger i = 0; i < self.dayLabels.count; i++) {
        NSUInteger row = 1 + i * 2;
        CGFloat y = kGHContribPadding + kGHContribMonthHeight + row * kGHContribStep - 1;
        [(UILabel *)self.dayLabels[i] setFrame:CGRectMake(kGHContribPadding + slack, y, kGHContribDayLabelWidth - 4, 13)];
    }

    CGFloat legendY = kGHContribPadding + gridSize.height + 10;
    CGFloat x = width - kGHContribPadding;
    CGSize moreSize = [self.moreLabel sizeThatFits:CGSizeMake(100, kGHContribLegendHeight)];
    x -= ceil(moreSize.width);
    self.moreLabel.frame = CGRectMake(x, legendY, ceil(moreSize.width), kGHContribLegendHeight);
    x -= 5;
    for (NSInteger i = (NSInteger)self.legendSquares.count - 1; i >= 0; i--) {
        x -= kGHContribSquare;
        [(UIView *)self.legendSquares[i] setFrame:CGRectMake(x, legendY + 2, kGHContribSquare, kGHContribSquare)];
        x -= kGHContribGap;
    }
    x -= 2;
    CGSize lessSize = [self.lessLabel sizeThatFits:CGSizeMake(100, kGHContribLegendHeight)];
    self.lessLabel.frame = CGRectMake(x - ceil(lessSize.width), legendY, ceil(lessSize.width), kGHContribLegendHeight);
}

@end
