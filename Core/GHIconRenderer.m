#import "GHIconRenderer.h"
#import "GHThemeManager.h"
#import "GHCompat.h"
#import <math.h>
#import <objc/runtime.h>

static NSCache *gGHIconCache = nil;

@implementation GHIconRenderer

+ (UIImage *)gearIconWithColor:(UIColor *)color size:(CGFloat)size {
    CGRect canvas = CGRectMake(0, 0, size, size);

    UIGraphicsBeginImageContextWithOptions(canvas.size, NO, 0.0);

    CGPoint center = CGPointMake(size / 2.0, size / 2.0);

    NSInteger teeth = 8;
    CGFloat power = 2.4;
    NSInteger segments = 96;

    CGFloat baseRadius = size * 0.3855;
    CGFloat amplitude = size * 0.0483;
    CGFloat lineWidth = size * 0.0740;
    CGFloat holeRadius = size * 0.1395;

    UIBezierPath *gearPath = [UIBezierPath bezierPath];
    for (NSInteger i = 0; i <= segments; i++) {
        CGFloat theta = (2.0 * M_PI * i) / segments;
        CGFloat c = cos(teeth * theta);
        CGFloat shaped = copysign(pow(fabs(c), 1.0 / power), c);
        CGFloat r = baseRadius + amplitude * shaped;
        CGPoint point = CGPointMake(center.x + r * cos(theta), center.y + r * sin(theta));
        if (i == 0) {
            [gearPath moveToPoint:point];
        } else {
            [gearPath addLineToPoint:point];
        }
    }
    [gearPath closePath];

    gearPath.lineWidth = lineWidth;
    gearPath.lineJoinStyle = kCGLineJoinRound;
    gearPath.lineCapStyle = kCGLineCapRound;

    UIBezierPath *holePath = [UIBezierPath bezierPathWithArcCenter:center
                                                              radius:holeRadius
                                                          startAngle:0
                                                            endAngle:2.0 * M_PI
                                                           clockwise:YES];
    holePath.lineWidth = lineWidth;

    [color setStroke];
    [gearPath stroke];
    [holePath stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)disclosureChevronWithColor:(UIColor *)color size:(CGSize)size {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);

    CGFloat lineWidth = MAX(size.width, size.height) * 0.14;
    CGFloat inset = lineWidth;

    UIBezierPath *chevron = [UIBezierPath bezierPath];
    [chevron moveToPoint:CGPointMake(inset, inset)];
    [chevron addLineToPoint:CGPointMake(size.width - inset, size.height / 2.0)];
    [chevron addLineToPoint:CGPointMake(inset, size.height - inset)];

    chevron.lineWidth = lineWidth;
    chevron.lineJoinStyle = kCGLineJoinRound;
    chevron.lineCapStyle = kCGLineCapRound;

    [color setStroke];
    [chevron stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)personIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);

    CGFloat headRadius = size * 0.16;
    CGPoint headCenter = CGPointMake(size / 2.0, size * 0.28);
    UIBezierPath *head = [UIBezierPath bezierPathWithArcCenter:headCenter
                                                          radius:headRadius
                                                      startAngle:0
                                                        endAngle:2.0 * M_PI
                                                       clockwise:YES];
    [color setFill];
    [head fill];

    CGRect bodyRect = CGRectMake(size * 0.18, size * 0.48, size * 0.64, size * 0.62);
    UIBezierPath *body = [UIBezierPath bezierPathWithRoundedRect:bodyRect cornerRadius:bodyRect.size.width / 2.0];
    [body fill];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)starIconWithColor:(UIColor *)color size:(CGFloat)size filled:(BOOL)filled {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);

    CGPoint center = CGPointMake(size / 2.0, size / 2.0);
    CGFloat outerRadius = size * 0.48;
    CGFloat innerRadius = outerRadius * 0.42;
    NSInteger points = 5;

    UIBezierPath *star = [UIBezierPath bezierPath];
    for (NSInteger i = 0; i < points * 2; i++) {
        CGFloat radius = (i % 2 == 0) ? outerRadius : innerRadius;
        CGFloat angle = (M_PI / points) * i - M_PI_2;
        CGPoint point = CGPointMake(center.x + radius * cos(angle), center.y + radius * sin(angle));
        if (i == 0) {
            [star moveToPoint:point];
        } else {
            [star addLineToPoint:point];
        }
    }
    [star closePath];

    if (filled) {
        [color setFill];
        [star fill];
    } else {
        star.lineWidth = size * 0.06;
        star.lineJoinStyle = kCGLineJoinRound;
        [color setStroke];
        [star stroke];
    }

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)compassIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);

    CGPoint center = CGPointMake(size / 2.0, size / 2.0);
    CGFloat radius = size * 0.42;
    CGFloat lineWidth = size * 0.07;

    UIBezierPath *circle = [UIBezierPath bezierPathWithArcCenter:center
                                                            radius:radius
                                                        startAngle:0
                                                          endAngle:2.0 * M_PI
                                                         clockwise:YES];
    circle.lineWidth = lineWidth;
    [color setStroke];
    [circle stroke];

    CGFloat needleLength = radius * 1.15;
    CGFloat needleWidth = radius * 0.34;
    UIBezierPath *needle = [UIBezierPath bezierPath];
    [needle moveToPoint:CGPointMake(center.x - needleLength * 0.5, center.y + needleLength * 0.5)];
    [needle addLineToPoint:CGPointMake(center.x - needleWidth * 0.3, center.y - needleWidth * 0.3)];
    [needle addLineToPoint:CGPointMake(center.x + needleLength * 0.5, center.y - needleLength * 0.5)];
    [needle addLineToPoint:CGPointMake(center.x + needleWidth * 0.3, center.y + needleWidth * 0.3)];
    [needle closePath];
    [color setFill];
    [needle fill];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)searchIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);

    CGFloat lineWidth = size * 0.09;
    CGFloat glassRadius = size * 0.30;
    CGPoint glassCenter = CGPointMake(size * 0.42, size * 0.42);

    UIBezierPath *glass = [UIBezierPath bezierPathWithArcCenter:glassCenter
                                                           radius:glassRadius
                                                       startAngle:0
                                                         endAngle:2.0 * M_PI
                                                        clockwise:YES];
    glass.lineWidth = lineWidth;
    [color setStroke];
    [glass stroke];

    CGFloat handleStart = glassRadius + lineWidth * 0.5;
    CGPoint handleFrom = CGPointMake(glassCenter.x + handleStart * cos(M_PI_4),
                                      glassCenter.y + handleStart * sin(M_PI_4));
    CGPoint handleTo = CGPointMake(size * 0.92, size * 0.92);

    UIBezierPath *handle = [UIBezierPath bezierPath];
    [handle moveToPoint:handleFrom];
    [handle addLineToPoint:handleTo];
    handle.lineWidth = lineWidth;
    handle.lineCapStyle = kCGLineCapRound;
    [color setStroke];
    [handle stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)chevronUpIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);

    UIBezierPath *arrow = [UIBezierPath bezierPath];

    CGFloat headTopY = size * 0.10;
    CGFloat headBaseY = size * 0.54;
    CGFloat headHalfWidth = size * 0.34;
    CGPoint apex = CGPointMake(size / 2.0, headTopY);
    CGPoint leftBase = CGPointMake(size / 2.0 - headHalfWidth, headBaseY);
    CGPoint rightBase = CGPointMake(size / 2.0 + headHalfWidth, headBaseY);
    [arrow moveToPoint:apex];
    [arrow addLineToPoint:rightBase];
    [arrow addLineToPoint:leftBase];
    [arrow closePath];
    arrow.lineJoinStyle = kCGLineJoinRound;

    CGFloat stemWidth = size * 0.22;
    CGFloat stemTop = headBaseY - size * 0.06;
    CGFloat stemBottom = size * 0.90;
    CGRect stemRect = CGRectMake(size / 2.0 - stemWidth / 2.0, stemTop, stemWidth, stemBottom - stemTop);
    UIBezierPath *stem = [UIBezierPath bezierPathWithRoundedRect:stemRect cornerRadius:stemWidth * 0.3];
    [arrow appendPath:stem];

    [color setFill];
    [arrow fill];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)filledCircleWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();

    CGRect ovalRect = CGRectMake(0, 0, size, size);
    UIBezierPath *oval = [UIBezierPath bezierPathWithOvalInRect:ovalRect];
    CGContextAddPath(ctx, oval.CGPath);
    CGContextClip(ctx);

    CGFloat r, g, b, a;
    [color getRed:&r green:&g blue:&b alpha:&a];
    CGFloat topComponents[4] = {MIN(r * 1.18, 1.0), MIN(g * 1.18, 1.0), MIN(b * 1.18, 1.0), a};
    CGFloat bottomComponents[4] = {r * 0.82, g * 0.82, b * 0.82, a};

    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGFloat locations[2] = {0.0, 1.0};
    CGFloat allComponents[8];
    memcpy(allComponents, topComponents, sizeof(topComponents));
    memcpy(allComponents + 4, bottomComponents, sizeof(bottomComponents));
    CGGradientRef gradient = CGGradientCreateWithColorComponents(colorSpace, allComponents, locations, 2);

    CGContextDrawLinearGradient(ctx, gradient, CGPointMake(size / 2.0, 0), CGPointMake(size / 2.0, size), 0);

    CGGradientRelease(gradient);
    CGColorSpaceRelease(colorSpace);

    [[UIColor colorWithWhite:1.0 alpha:0.25] setStroke];
    UIBezierPath *rim = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(ovalRect, 0.75, 0.75)];
    rim.lineWidth = 1.0;
    [rim stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)dotIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)] fill];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)smileyIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setStroke];
    [color setFill];

    CGFloat lineWidth = MAX(1.0, size / 16.0);
    CGFloat inset = lineWidth / 2.0 + 1.0;
    CGRect circleRect = CGRectInset(CGRectMake(0, 0, size, size), inset, inset);

    UIBezierPath *outerCircle = [UIBezierPath bezierPathWithOvalInRect:circleRect];
    outerCircle.lineWidth = lineWidth;
    [outerCircle stroke];

    CGFloat eyeRadius = MAX(1.0, size / 16.0);
    CGFloat eyeY = size * 0.40;
    CGFloat leftEyeX = size * 0.36;
    CGFloat rightEyeX = size * 0.64;
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(leftEyeX - eyeRadius, eyeY - eyeRadius, eyeRadius * 2, eyeRadius * 2)] fill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(rightEyeX - eyeRadius, eyeY - eyeRadius, eyeRadius * 2, eyeRadius * 2)] fill];

    CGFloat mouthRadius = size * 0.22;
    CGPoint mouthCenter = CGPointMake(size / 2.0, size * 0.46);
    UIBezierPath *mouth = [UIBezierPath bezierPathWithArcCenter:mouthCenter
                                                           radius:mouthRadius
                                                       startAngle:20.0 * M_PI / 180.0
                                                         endAngle:160.0 * M_PI / 180.0
                                                        clockwise:YES];
    mouth.lineWidth = lineWidth;
    mouth.lineCapStyle = kCGLineCapRound;
    [mouth stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)issueLabelBadgeWithText:(NSString *)text
                       backgroundColor:(UIColor *)backgroundColor
                             textColor:(UIColor *)textColor
                             pointSize:(CGFloat)pointSize {
    UIFont *font = [UIFont boldSystemFontOfSize:pointSize];

    CGSize textSize = [text sizeWithFont:font];

    CGFloat horizontalPadding = 7.0;
    CGFloat verticalPadding = 3.0;
    CGSize badgeSize = CGSizeMake(textSize.width + horizontalPadding * 2,
                                   textSize.height + verticalPadding * 2);

    UIGraphicsBeginImageContextWithOptions(badgeSize, NO, 0.0);

    UIBezierPath *background = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, badgeSize.width, badgeSize.height)
                                                             cornerRadius:badgeSize.height / 2.0];
    [backgroundColor setFill];
    [background fill];
    BOOL darkLabel = [GHThemeManager sharedManager].darkModeEnabled;
    if (darkLabel) {
        UIBezierPath *rim = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(0, 0, badgeSize.width, badgeSize.height), 0.5, 0.5)
                                                       cornerRadius:badgeSize.height / 2.0 - 0.5];
        rim.lineWidth = 1;
        [[textColor colorWithAlphaComponent:0.45] setStroke];
        [rim stroke];
    }
    if (GHUsesLegacyLook() && !darkLabel) {
        // iOS 3-6: a lit upper half and a darker rim, like the badges of that era.
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSaveGState(context);
        [background addClip];
        [[UIColor colorWithWhite:1.0 alpha:0.28] setFill];
        UIRectFillUsingBlendMode(CGRectMake(0, 0, badgeSize.width, floor(badgeSize.height / 2.0)), kCGBlendModeNormal);
        CGContextRestoreGState(context);
        UIBezierPath *rim = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(CGRectMake(0, 0, badgeSize.width, badgeSize.height), 0.5, 0.5)
                                                       cornerRadius:badgeSize.height / 2.0 - 0.5];
        rim.lineWidth = 1;
        [[UIColor colorWithWhite:0.0 alpha:0.22] setStroke];
        [rim stroke];
    }

    [textColor setFill];
    [text drawAtPoint:CGPointMake(horizontalPadding, verticalPadding) withFont:font];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIColor *)colorFromHexString:(NSString *)hex {
    if (hex.length != 6) return nil;

    static NSCharacterSet *nonHex = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSMutableCharacterSet *hexSet = [NSMutableCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"];
        nonHex = [hexSet invertedSet];
    });
    if ([hex rangeOfCharacterFromSet:nonHex].location != NSNotFound) return nil;

    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:hex];
    if (![scanner scanHexInt:&value]) return nil;

    CGFloat r = ((value >> 16) & 0xFF) / 255.0;
    CGFloat g = ((value >> 8) & 0xFF) / 255.0;
    CGFloat b = (value & 0xFF) / 255.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0];
}

+ (UIColor *)readableTextColorOverColor:(UIColor *)backgroundColor {
    if (!backgroundColor) return [UIColor blackColor];

    CGFloat r = 0, g = 0, b = 0, a = 0;
    [backgroundColor getRed:&r green:&g blue:&b alpha:&a];
    CGFloat luma = (0.299 * r) + (0.587 * g) + (0.114 * b);
    // White unless the label is really pale: mid-tone pinks and greens read better with white.
    return luma > 0.75 ? [UIColor blackColor] : [UIColor whiteColor];
}

+ (UIImage *)successBadgeWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);

    UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)];
    [color setFill];
    [circle fill];

    UIBezierPath *check = [UIBezierPath bezierPath];
    [check moveToPoint:CGPointMake(size * 0.28, size * 0.52)];
    [check addLineToPoint:CGPointMake(size * 0.44, size * 0.67)];
    [check addLineToPoint:CGPointMake(size * 0.73, size * 0.36)];
    check.lineWidth = size * 0.08;
    check.lineCapStyle = kCGLineCapRound;
    check.lineJoinStyle = kCGLineJoinRound;
    [[UIColor whiteColor] setStroke];
    [check stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)devicesIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setStroke];
    [color setFill];

    CGFloat line = MAX(1.5, size * 0.06);

    CGRect screen = CGRectMake(size * 0.06, size * 0.18, size * 0.66, size * 0.46);
    UIBezierPath *monitor = [UIBezierPath bezierPathWithRoundedRect:screen cornerRadius:size * 0.05];
    monitor.lineWidth = line;
    [monitor stroke];

    UIBezierPath *stand = [UIBezierPath bezierPath];
    [stand moveToPoint:CGPointMake(size * 0.39, CGRectGetMaxY(screen))];
    [stand addLineToPoint:CGPointMake(size * 0.39, size * 0.76)];
    [stand moveToPoint:CGPointMake(size * 0.24, size * 0.78)];
    [stand addLineToPoint:CGPointMake(size * 0.54, size * 0.78)];
    stand.lineWidth = line;
    stand.lineCapStyle = kCGLineCapRound;
    [stand stroke];

    CGRect phoneRect = CGRectMake(size * 0.64, size * 0.40, size * 0.30, size * 0.50);
    [[UIColor clearColor] setFill];
    UIBezierPath *phoneBackground = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(phoneRect, -line, -line) cornerRadius:size * 0.07];
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSaveGState(ctx);
    CGContextSetBlendMode(ctx, kCGBlendModeClear);
    [phoneBackground fill];
    CGContextRestoreGState(ctx);

    UIBezierPath *phone = [UIBezierPath bezierPathWithRoundedRect:phoneRect cornerRadius:size * 0.06];
    phone.lineWidth = line;
    [color setStroke];
    [phone stroke];

    [color setFill];
    UIBezierPath *button = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(CGRectGetMidX(phoneRect) - size * 0.025,
                                                                            CGRectGetMaxY(phoneRect) - size * 0.09,
                                                                            size * 0.05, size * 0.05)];
    [button fill];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)keyIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setStroke];

    CGFloat line = MAX(1.5, size * 0.07);

    CGRect ringRect = CGRectMake(size * 0.10, size * 0.30, size * 0.38, size * 0.38);
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:ringRect];
    ring.lineWidth = line;
    [ring stroke];

    UIBezierPath *shaft = [UIBezierPath bezierPath];
    [shaft moveToPoint:CGPointMake(CGRectGetMaxX(ringRect), CGRectGetMidY(ringRect))];
    [shaft addLineToPoint:CGPointMake(size * 0.90, CGRectGetMidY(ringRect))];
    [shaft moveToPoint:CGPointMake(size * 0.78, CGRectGetMidY(ringRect))];
    [shaft addLineToPoint:CGPointMake(size * 0.78, CGRectGetMidY(ringRect) + size * 0.14)];
    [shaft moveToPoint:CGPointMake(size * 0.66, CGRectGetMidY(ringRect))];
    [shaft addLineToPoint:CGPointMake(size * 0.66, CGRectGetMidY(ringRect) + size * 0.10)];
    shaft.lineWidth = line;
    shaft.lineCapStyle = kCGLineCapRound;
    [shaft stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)linkIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextTranslateCTM(ctx, size / 2.0, size / 2.0);
    CGContextRotateCTM(ctx, -M_PI_4);

    CGFloat line = MAX(1.2, size * 0.09);
    CGFloat linkHeight = size * 0.34;
    CGFloat linkWidth = size * 0.52;
    [color setStroke];

    UIBezierPath *left = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(-linkWidth + size * 0.06, -linkHeight / 2.0, linkWidth, linkHeight)
                                                    cornerRadius:linkHeight / 2.0];
    left.lineWidth = line;
    [left stroke];

    UIBezierPath *right = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(-size * 0.06, -linkHeight / 2.0, linkWidth, linkHeight)
                                                     cornerRadius:linkHeight / 2.0];
    right.lineWidth = line;
    [right stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)externalLinkIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    CGFloat inset = line / 2.0 + size * 0.06;
    CGFloat top = inset;
    CGFloat right = size - inset;
    CGFloat boxTop = size * 0.24;
    CGFloat boxRight = size * 0.76;
    CGFloat bottom = size - inset;

    UIBezierPath *box = [UIBezierPath bezierPath];
    [box moveToPoint:CGPointMake(size * 0.46, boxTop)];
    [box addLineToPoint:CGPointMake(inset, boxTop)];
    [box addLineToPoint:CGPointMake(inset, bottom)];
    [box addLineToPoint:CGPointMake(boxRight, bottom)];
    [box addLineToPoint:CGPointMake(boxRight, size * 0.54)];

    UIBezierPath *arrow = [UIBezierPath bezierPath];
    [arrow moveToPoint:CGPointMake(size * 0.40, size * 0.60)];
    [arrow addLineToPoint:CGPointMake(right, top)];
    [arrow moveToPoint:CGPointMake(right - size * 0.34, top)];
    [arrow addLineToPoint:CGPointMake(right, top)];
    [arrow addLineToPoint:CGPointMake(right, top + size * 0.34)];

    [color setStroke];
    for (UIBezierPath *path in @[box, arrow]) {
        path.lineWidth = line;
        path.lineCapStyle = kCGLineCapRound;
        path.lineJoinStyle = kCGLineJoinRound;
        [path stroke];
    }

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)locationIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    CGPoint center = CGPointMake(size / 2.0, size * 0.40);
    CGFloat radius = size * 0.30;

    UIBezierPath *pin = [UIBezierPath bezierPath];
    [pin addArcWithCenter:center radius:radius startAngle:M_PI * 0.80 endAngle:M_PI * 0.20 clockwise:YES];
    [pin addLineToPoint:CGPointMake(size / 2.0, size * 0.92)];
    [pin closePath];
    pin.lineWidth = line;
    pin.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [pin stroke];

    UIBezierPath *dot = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(center.x - size * 0.09, center.y - size * 0.09, size * 0.18, size * 0.18)];
    dot.lineWidth = line;
    [dot stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)organizationIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];
    [color setFill];

    UIBezierPath *tower = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(size * 0.14, size * 0.10, size * 0.46, size * 0.80) cornerRadius:size * 0.04];
    tower.lineWidth = line;
    [tower stroke];

    UIBezierPath *wing = [UIBezierPath bezierPath];
    [wing moveToPoint:CGPointMake(size * 0.60, size * 0.40)];
    [wing addLineToPoint:CGPointMake(size * 0.86, size * 0.40)];
    [wing addLineToPoint:CGPointMake(size * 0.86, size * 0.90)];
    [wing addLineToPoint:CGPointMake(size * 0.60, size * 0.90)];
    wing.lineWidth = line;
    wing.lineJoinStyle = kCGLineJoinRound;
    [wing stroke];

    CGFloat window = size * 0.09;
    for (NSInteger row = 0; row < 3; row++) {
        for (NSInteger column = 0; column < 2; column++) {
            CGRect rect = CGRectMake(size * 0.24 + column * size * 0.16, size * 0.22 + row * size * 0.18, window, window);
            [[UIBezierPath bezierPathWithRect:rect] fill];
        }
    }

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)repoIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];
    [color setFill];

    UIBezierPath *book = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(size * 0.20, size * 0.08, size * 0.60, size * 0.70) cornerRadius:size * 0.06];
    book.lineWidth = line;
    [book stroke];

    UIBezierPath *spine = [UIBezierPath bezierPath];
    [spine moveToPoint:CGPointMake(size * 0.20, size * 0.62)];
    [spine addLineToPoint:CGPointMake(size * 0.80, size * 0.62)];
    spine.lineWidth = line;
    [spine stroke];

    UIBezierPath *ribbon = [UIBezierPath bezierPath];
    [ribbon moveToPoint:CGPointMake(size * 0.34, size * 0.70)];
    [ribbon addLineToPoint:CGPointMake(size * 0.34, size * 0.94)];
    [ribbon addLineToPoint:CGPointMake(size * 0.42, size * 0.87)];
    [ribbon addLineToPoint:CGPointMake(size * 0.50, size * 0.94)];
    [ribbon addLineToPoint:CGPointMake(size * 0.50, size * 0.70)];
    [ribbon closePath];
    [ribbon fill];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)pinIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextTranslateCTM(ctx, size / 2.0, size / 2.0);
    CGContextRotateCTM(ctx, M_PI_4);

    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];

    UIBezierPath *head = [UIBezierPath bezierPath];
    [head moveToPoint:CGPointMake(-size * 0.16, -size * 0.42)];
    [head addLineToPoint:CGPointMake(size * 0.16, -size * 0.42)];
    [head addLineToPoint:CGPointMake(size * 0.12, -size * 0.12)];
    [head addLineToPoint:CGPointMake(size * 0.28, size * 0.04)];
    [head addLineToPoint:CGPointMake(-size * 0.28, size * 0.04)];
    [head addLineToPoint:CGPointMake(-size * 0.12, -size * 0.12)];
    [head closePath];
    head.lineWidth = line;
    head.lineJoinStyle = kCGLineJoinRound;
    [head stroke];

    UIBezierPath *needle = [UIBezierPath bezierPath];
    [needle moveToPoint:CGPointMake(0, size * 0.04)];
    [needle addLineToPoint:CGPointMake(0, size * 0.44)];
    needle.lineWidth = line;
    needle.lineCapStyle = kCGLineCapRound;
    [needle stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)mailIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];

    CGRect body = CGRectMake(size * 0.10, size * 0.22, size * 0.80, size * 0.56);
    UIBezierPath *envelope = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:size * 0.06];
    envelope.lineWidth = line;
    [envelope stroke];

    UIBezierPath *flap = [UIBezierPath bezierPath];
    [flap moveToPoint:CGPointMake(CGRectGetMinX(body) + line, CGRectGetMinY(body) + line)];
    [flap addLineToPoint:CGPointMake(size / 2.0, size * 0.54)];
    [flap addLineToPoint:CGPointMake(CGRectGetMaxX(body) - line, CGRectGetMinY(body) + line)];
    flap.lineWidth = line;
    flap.lineJoinStyle = kCGLineJoinRound;
    [flap stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)personOutlineIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];

    UIBezierPath *head = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(size * 0.32, size * 0.10, size * 0.36, size * 0.36)];
    head.lineWidth = line;
    [head stroke];

    UIBezierPath *body = [UIBezierPath bezierPath];
    [body moveToPoint:CGPointMake(size * 0.14, size * 0.90)];
    [body addCurveToPoint:CGPointMake(size * 0.86, size * 0.90)
            controlPoint1:CGPointMake(size * 0.14, size * 0.52)
            controlPoint2:CGPointMake(size * 0.86, size * 0.52)];
    body.lineWidth = line;
    body.lineCapStyle = kCGLineCapRound;
    [body stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)filterIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setFill];
    UIBezierPath *funnel = [UIBezierPath bezierPath];
    [funnel moveToPoint:CGPointMake(size * 0.08, size * 0.14)];
    [funnel addLineToPoint:CGPointMake(size * 0.92, size * 0.14)];
    [funnel addLineToPoint:CGPointMake(size * 0.58, size * 0.54)];
    [funnel addLineToPoint:CGPointMake(size * 0.58, size * 0.88)];
    [funnel addLineToPoint:CGPointMake(size * 0.42, size * 0.78)];
    [funnel addLineToPoint:CGPointMake(size * 0.42, size * 0.54)];
    [funnel closePath];
    [funnel fill];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)busyStatusIconWithSize:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [[UIColor colorWithRed:0.86 green:0.20 blue:0.18 alpha:1.0] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)] fill];
    [[UIColor whiteColor] setFill];
    CGFloat barHeight = MAX(2, round(size * 0.18));
    [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(size * 0.22, (size - barHeight) / 2.0, size * 0.56, barHeight)
                                cornerRadius:barHeight / 2.0] fill];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)messageStatusIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setFill];
    UIBezierPath *bubble = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(size * 0.04, size * 0.08, size * 0.92, size * 0.66)
                                                      cornerRadius:size * 0.2];
    [bubble fill];
    UIBezierPath *tail = [UIBezierPath bezierPath];
    [tail moveToPoint:CGPointMake(size * 0.24, size * 0.70)];
    [tail addLineToPoint:CGPointMake(size * 0.22, size * 0.96)];
    [tail addLineToPoint:CGPointMake(size * 0.48, size * 0.70)];
    [tail closePath];
    [tail fill];
    [[UIColor whiteColor] setFill];
    CGFloat dot = size * 0.13;
    for (NSInteger i = 0; i < 3; i++) {
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(size * (0.24 + 0.2 * i) - dot / 2.0, size * 0.41 - dot / 2.0, dot, dot)] fill];
    }
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)tileWithIcon:(UIImage *)icon backgroundColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    UIBezierPath *tile = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size, size) cornerRadius:size * 0.24];
    [color setFill];
    [tile fill];
    if (GHUsesLegacyLook()) {
        // iOS 3-6 Settings-style icon: curved shine over the top and a darker rim.
        CGContextRef context = UIGraphicsGetCurrentContext();
        CGContextSaveGState(context);
        [tile addClip];
        [[UIColor colorWithWhite:1.0 alpha:0.30] setFill];
        CGContextFillEllipseInRect(context, CGRectMake(-size * 0.35, -size * 0.62, size * 1.7, size * 1.1));
        CGContextRestoreGState(context);
        UIBezierPath *rim = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0.5, 0.5, size - 1, size - 1) cornerRadius:size * 0.24 - 0.5];
        rim.lineWidth = 1;
        [[UIColor colorWithWhite:0.0 alpha:0.30] setStroke];
        [rim stroke];
    }
    if (icon) {
        [icon drawInRect:CGRectMake(floor((size - icon.size.width) / 2.0), floor((size - icon.size.height) / 2.0),
                                    icon.size.width, icon.size.height)];
    }
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)shareIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIColor *strokeColor = color ?: [UIColor whiteColor];
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.3, size * 0.08);
    [strokeColor setStroke];

    // Open box
    UIBezierPath *box = [UIBezierPath bezierPath];
    box.lineWidth = line;
    box.lineCapStyle = kCGLineCapRound;
    box.lineJoinStyle = kCGLineJoinRound;
    CGFloat left = size * 0.18;
    CGFloat right = size * 0.82;
    CGFloat top = size * 0.40;
    CGFloat bottom = size * 0.88;
    CGFloat gapLeft = size * 0.36;
    CGFloat gapRight = size * 0.64;
    [box moveToPoint:CGPointMake(gapLeft, top)];
    [box addLineToPoint:CGPointMake(left, top)];
    [box addLineToPoint:CGPointMake(left, bottom)];
    [box addLineToPoint:CGPointMake(right, bottom)];
    [box addLineToPoint:CGPointMake(right, top)];
    [box addLineToPoint:CGPointMake(gapRight, top)];
    [box stroke];

    // Straight upward arrow
    UIBezierPath *arrow = [UIBezierPath bezierPath];
    arrow.lineWidth = line;
    arrow.lineCapStyle = kCGLineCapRound;
    arrow.lineJoinStyle = kCGLineJoinRound;
    CGFloat midX = size * 0.50;
    [arrow moveToPoint:CGPointMake(midX, size * 0.64)];
    [arrow addLineToPoint:CGPointMake(midX, size * 0.12)];
    [arrow moveToPoint:CGPointMake(midX - size * 0.17, size * 0.28)];
    [arrow addLineToPoint:CGPointMake(midX, size * 0.11)];
    [arrow addLineToPoint:CGPointMake(midX + size * 0.17, size * 0.28)];
    [arrow stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)skeuomorphicShareIconWithSize:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();

    // Classic iOS 1-6 skeuomorphic share/action glyph: open rounded tray + curved arrow emerging right.
    CGFloat strokeW = MAX(1.5, size * 0.095);
    CGFloat r = size * 0.10;
    CGFloat boxL = size * 0.12;
    CGFloat boxR = size * 0.72;
    CGFloat boxT = size * 0.34;
    CGFloat boxB = size * 0.86;

    UIBezierPath *tray = [UIBezierPath bezierPath];
    // Start above top-left leaving a generous opening at the top for the arrow
    [tray moveToPoint:CGPointMake(boxL + size * 0.22, boxT)];
    [tray addLineToPoint:CGPointMake(boxL + r, boxT)];
    [tray addQuadCurveToPoint:CGPointMake(boxL, boxT + r) controlPoint:CGPointMake(boxL, boxT)];
    [tray addLineToPoint:CGPointMake(boxL, boxB - r)];
    [tray addQuadCurveToPoint:CGPointMake(boxL + r, boxB) controlPoint:CGPointMake(boxL, boxB)];
    [tray addLineToPoint:CGPointMake(boxR - r, boxB)];
    [tray addQuadCurveToPoint:CGPointMake(boxR, boxB - r) controlPoint:CGPointMake(boxR, boxB)];
    [tray addLineToPoint:CGPointMake(boxR, boxT + size * 0.22)];

    tray.lineWidth = strokeW;
    tray.lineCapStyle = kCGLineCapRound;
    tray.lineJoinStyle = kCGLineJoinRound;

    // Curved filled arrow rising out of the tray toward the upper-right
    UIBezierPath *arrow = [UIBezierPath bezierPath];
    CGPoint tip = CGPointMake(size * 0.93, size * 0.30);
    CGPoint headTop = CGPointMake(size * 0.63, size * 0.07);
    CGPoint neckTop = CGPointMake(size * 0.63, size * 0.20);
    CGPoint tailTip = CGPointMake(size * 0.31, size * 0.65);
    CGPoint neckBottom = CGPointMake(size * 0.63, size * 0.39);
    CGPoint headBottom = CGPointMake(size * 0.63, size * 0.53);

    [arrow moveToPoint:tip];
    [arrow addLineToPoint:headTop];
    [arrow addLineToPoint:neckTop];
    [arrow addCurveToPoint:tailTip
             controlPoint1:CGPointMake(size * 0.42, size * 0.20)
             controlPoint2:CGPointMake(size * 0.28, size * 0.38)];
    [arrow addCurveToPoint:neckBottom
             controlPoint1:CGPointMake(size * 0.40, size * 0.48)
             controlPoint2:CGPointMake(size * 0.49, size * 0.39)];
    [arrow addLineToPoint:headBottom];
    [arrow closePath];

    CGContextSaveGState(context);
    // Engraved dark shadow above the white/silver glyph matching native iOS 2-6 nav bar icons
    CGContextSetShadowWithColor(context, CGSizeMake(0.0, -1.0), 0.0, [UIColor colorWithWhite:0.0 alpha:0.55].CGColor);

    // Draw into a transparency layer so the vertical gradient covers both tray and arrow cleanly
    CGContextBeginTransparencyLayer(context, NULL);
    [[UIColor whiteColor] setStroke];
    [[UIColor whiteColor] setFill];
    [tray stroke];
    [arrow fill];

    // Apply subtle top-to-bottom glossy white-to-silver gradient inside the rendered glyph alpha
    CGContextSetBlendMode(context, kCGBlendModeSourceIn);
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGFloat components[8] = {
        1.0, 1.0, 1.0, 1.0,
        0.84, 0.87, 0.91, 1.0
    };
    CGFloat locations[2] = { 0.0, 1.0 };
    CGGradientRef gradient = CGGradientCreateWithColorComponents(colorSpace, components, locations, 2);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0.0, 0.0), CGPointMake(0.0, size), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(colorSpace);

    CGContextEndTransparencyLayer(context);
    CGContextRestoreGState(context);

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

static void GHStrokeRing(CGPoint center, CGFloat radius, CGFloat line) {
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(center.x - radius, center.y - radius, radius * 2, radius * 2)];
    ring.lineWidth = line;
    [ring stroke];
}

static void GHStrokeSegment(CGPoint from, CGPoint to, CGFloat line) {
    UIBezierPath *segment = [UIBezierPath bezierPath];
    [segment moveToPoint:from];
    [segment addLineToPoint:to];
    segment.lineWidth = line;
    segment.lineCapStyle = kCGLineCapRound;
    [segment stroke];
}

+ (UIImage *)issueOpenIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    [color setStroke];
    [color setFill];
    GHStrokeRing(CGPointMake(size / 2.0, size / 2.0), size * 0.40, line);
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(size * 0.40, size * 0.40, size * 0.20, size * 0.20)] fill];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)pullRequestIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    CGFloat r = size * 0.12;
    [color setStroke];
    [color setFill];

    CGPoint topLeft = CGPointMake(size * 0.26, size * 0.20);
    CGPoint bottomLeft = CGPointMake(size * 0.26, size * 0.80);
    CGPoint bottomRight = CGPointMake(size * 0.74, size * 0.80);
    GHStrokeRing(topLeft, r, line);
    GHStrokeRing(bottomLeft, r, line);
    GHStrokeRing(bottomRight, r, line);
    GHStrokeSegment(CGPointMake(topLeft.x, topLeft.y + r), CGPointMake(bottomLeft.x, bottomLeft.y - r), line);

    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(bottomRight.x, bottomRight.y - r)];
    [path addLineToPoint:CGPointMake(bottomRight.x, size * 0.34)];
    [path addQuadCurveToPoint:CGPointMake(size * 0.58, size * 0.20) controlPoint:CGPointMake(bottomRight.x, size * 0.20)];
    [path addLineToPoint:CGPointMake(size * 0.46, size * 0.20)];
    path.lineWidth = line;
    path.lineCapStyle = kCGLineCapRound;
    [path stroke];

    UIBezierPath *arrow = [UIBezierPath bezierPath];
    [arrow moveToPoint:CGPointMake(size * 0.54, size * 0.10)];
    [arrow addLineToPoint:CGPointMake(size * 0.44, size * 0.20)];
    [arrow addLineToPoint:CGPointMake(size * 0.54, size * 0.30)];
    arrow.lineWidth = line;
    arrow.lineCapStyle = kCGLineCapRound;
    arrow.lineJoinStyle = kCGLineJoinRound;
    [arrow stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)tagIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];

    UIBezierPath *tag = [UIBezierPath bezierPath];
    [tag moveToPoint:CGPointMake(size * 0.12, size * 0.14)];
    [tag addLineToPoint:CGPointMake(size * 0.50, size * 0.14)];
    [tag addLineToPoint:CGPointMake(size * 0.88, size * 0.52)];
    [tag addLineToPoint:CGPointMake(size * 0.52, size * 0.88)];
    [tag addLineToPoint:CGPointMake(size * 0.12, size * 0.50)];
    [tag closePath];
    tag.lineWidth = line;
    tag.lineJoinStyle = kCGLineJoinRound;
    [tag stroke];

    GHStrokeRing(CGPointMake(size * 0.32, size * 0.34), size * 0.07, line);

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)moreIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setFill];
    CGFloat dot = size * 0.16;
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat x = size * 0.14 + i * size * 0.28;
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x, (size - dot) / 2.0, dot, dot)] fill];
    }
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)codeIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    [color setStroke];

    UIBezierPath *left = [UIBezierPath bezierPath];
    [left moveToPoint:CGPointMake(size * 0.34, size * 0.24)];
    [left addLineToPoint:CGPointMake(size * 0.10, size * 0.50)];
    [left addLineToPoint:CGPointMake(size * 0.34, size * 0.76)];
    left.lineWidth = line;
    left.lineCapStyle = kCGLineCapRound;
    left.lineJoinStyle = kCGLineJoinRound;
    [left stroke];

    UIBezierPath *right = [UIBezierPath bezierPath];
    [right moveToPoint:CGPointMake(size * 0.66, size * 0.24)];
    [right addLineToPoint:CGPointMake(size * 0.90, size * 0.50)];
    [right addLineToPoint:CGPointMake(size * 0.66, size * 0.76)];
    right.lineWidth = line;
    right.lineCapStyle = kCGLineCapRound;
    right.lineJoinStyle = kCGLineJoinRound;
    [right stroke];

    GHStrokeSegment(CGPointMake(size * 0.56, size * 0.16), CGPointMake(size * 0.44, size * 0.84), line);

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)commitIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    CGFloat r = size * 0.18;
    [color setStroke];
    GHStrokeRing(CGPointMake(size / 2.0, size / 2.0), r, line);
    GHStrokeSegment(CGPointMake(size * 0.06, size / 2.0), CGPointMake(size / 2.0 - r, size / 2.0), line);
    GHStrokeSegment(CGPointMake(size / 2.0 + r, size / 2.0), CGPointMake(size * 0.94, size / 2.0), line);
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)forkIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    CGFloat r = size * 0.12;
    [color setStroke];

    CGPoint left = CGPointMake(size * 0.26, size * 0.20);
    CGPoint right = CGPointMake(size * 0.74, size * 0.20);
    CGPoint bottom = CGPointMake(size * 0.50, size * 0.80);
    GHStrokeRing(left, r, line);
    GHStrokeRing(right, r, line);
    GHStrokeRing(bottom, r, line);

    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(left.x, left.y + r)];
    [path addQuadCurveToPoint:CGPointMake(size * 0.50, size * 0.52) controlPoint:CGPointMake(left.x, size * 0.52)];
    [path addQuadCurveToPoint:CGPointMake(right.x, right.y + r) controlPoint:CGPointMake(right.x, size * 0.52)];
    [path moveToPoint:CGPointMake(size * 0.50, size * 0.52)];
    [path addLineToPoint:CGPointMake(bottom.x, bottom.y - r)];
    path.lineWidth = line;
    path.lineCapStyle = kCGLineCapRound;
    [path stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)branchIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    CGFloat r = size * 0.12;
    [color setStroke];

    CGPoint top = CGPointMake(size * 0.28, size * 0.20);
    CGPoint bottom = CGPointMake(size * 0.28, size * 0.80);
    CGPoint side = CGPointMake(size * 0.74, size * 0.26);
    GHStrokeRing(top, r, line);
    GHStrokeRing(bottom, r, line);
    GHStrokeRing(side, r, line);
    GHStrokeSegment(CGPointMake(top.x, top.y + r), CGPointMake(bottom.x, bottom.y - r), line);

    UIBezierPath *curve = [UIBezierPath bezierPath];
    [curve moveToPoint:CGPointMake(side.x, side.y + r)];
    [curve addQuadCurveToPoint:CGPointMake(top.x, size * 0.62) controlPoint:CGPointMake(side.x, size * 0.58)];
    curve.lineWidth = line;
    curve.lineCapStyle = kCGLineCapRound;
    [curve stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)lawIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];

    GHStrokeSegment(CGPointMake(size * 0.50, size * 0.10), CGPointMake(size * 0.50, size * 0.86), line);
    GHStrokeSegment(CGPointMake(size * 0.30, size * 0.86), CGPointMake(size * 0.70, size * 0.86), line);
    GHStrokeSegment(CGPointMake(size * 0.14, size * 0.24), CGPointMake(size * 0.86, size * 0.24), line);

    for (NSInteger i = 0; i < 2; i++) {
        CGFloat cx = i == 0 ? size * 0.22 : size * 0.78;
        UIBezierPath *pan = [UIBezierPath bezierPath];
        [pan moveToPoint:CGPointMake(cx, size * 0.26)];
        [pan addLineToPoint:CGPointMake(cx - size * 0.13, size * 0.54)];
        [pan addQuadCurveToPoint:CGPointMake(cx + size * 0.13, size * 0.54) controlPoint:CGPointMake(cx, size * 0.68)];
        [pan closePath];
        pan.lineWidth = line;
        pan.lineJoinStyle = kCGLineJoinRound;
        [pan stroke];
    }

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)infoIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];
    [color setFill];
    GHStrokeRing(CGPointMake(size / 2.0, size / 2.0), size * 0.42, line);
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(size * 0.44, size * 0.24, size * 0.12, size * 0.12)] fill];
    GHStrokeSegment(CGPointMake(size / 2.0, size * 0.46), CGPointMake(size / 2.0, size * 0.74), line * 1.2);
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)issueClosedIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    [color setStroke];
    GHStrokeRing(CGPointMake(size / 2.0, size / 2.0), size * 0.40, line);
    UIBezierPath *check = [UIBezierPath bezierPath];
    [check moveToPoint:CGPointMake(size * 0.32, size * 0.51)];
    [check addLineToPoint:CGPointMake(size * 0.45, size * 0.64)];
    [check addLineToPoint:CGPointMake(size * 0.69, size * 0.38)];
    check.lineWidth = line;
    check.lineCapStyle = kCGLineCapRound;
    check.lineJoinStyle = kCGLineJoinRound;
    [check stroke];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)issueNotPlannedIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    [color setStroke];
    GHStrokeRing(CGPointMake(size / 2.0, size / 2.0), size * 0.40, line);
    GHStrokeSegment(CGPointMake(size * 0.24, size * 0.76), CGPointMake(size * 0.76, size * 0.24), line);
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)commentIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    [color setStroke];
    UIBezierPath *bubble = [UIBezierPath bezierPath];
    CGFloat l = size * 0.10, r = size * 0.90, t = size * 0.14, b = size * 0.68, rad = size * 0.10;
    [bubble moveToPoint:CGPointMake(l + rad, t)];
    [bubble addLineToPoint:CGPointMake(r - rad, t)];
    [bubble addQuadCurveToPoint:CGPointMake(r, t + rad) controlPoint:CGPointMake(r, t)];
    [bubble addLineToPoint:CGPointMake(r, b - rad)];
    [bubble addQuadCurveToPoint:CGPointMake(r - rad, b) controlPoint:CGPointMake(r, b)];
    [bubble addLineToPoint:CGPointMake(size * 0.46, b)];
    [bubble addLineToPoint:CGPointMake(size * 0.28, size * 0.88)];
    [bubble addLineToPoint:CGPointMake(size * 0.28, b)];
    [bubble addLineToPoint:CGPointMake(l + rad, b)];
    [bubble addQuadCurveToPoint:CGPointMake(l, b - rad) controlPoint:CGPointMake(l, b)];
    [bubble addLineToPoint:CGPointMake(l, t + rad)];
    [bubble addQuadCurveToPoint:CGPointMake(l + rad, t) controlPoint:CGPointMake(l, t)];
    [bubble closePath];
    bubble.lineWidth = line;
    bubble.lineJoinStyle = kCGLineJoinRound;
    [bubble stroke];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)pullRequestMergedIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    CGFloat r = size * 0.12;
    [color setStroke];

    CGPoint top = CGPointMake(size * 0.28, size * 0.20);
    CGPoint bottom = CGPointMake(size * 0.28, size * 0.80);
    CGPoint side = CGPointMake(size * 0.74, size * 0.58);
    GHStrokeRing(top, r, line);
    GHStrokeRing(bottom, r, line);
    GHStrokeRing(side, r, line);
    GHStrokeSegment(CGPointMake(top.x, top.y + r), CGPointMake(bottom.x, bottom.y - r), line);

    UIBezierPath *curve = [UIBezierPath bezierPath];
    [curve moveToPoint:CGPointMake(top.x, top.y + r)];
    [curve addQuadCurveToPoint:CGPointMake(side.x - r, side.y) controlPoint:CGPointMake(top.x, side.y)];
    curve.lineWidth = line;
    curve.lineCapStyle = kCGLineCapRound;
    [curve stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)pullRequestClosedIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    CGFloat r = size * 0.12;
    [color setStroke];

    CGPoint topLeft = CGPointMake(size * 0.26, size * 0.20);
    CGPoint bottomLeft = CGPointMake(size * 0.26, size * 0.80);
    CGPoint bottomRight = CGPointMake(size * 0.74, size * 0.80);
    GHStrokeRing(topLeft, r, line);
    GHStrokeRing(bottomLeft, r, line);
    GHStrokeRing(bottomRight, r, line);
    GHStrokeSegment(CGPointMake(topLeft.x, topLeft.y + r), CGPointMake(bottomLeft.x, bottomLeft.y - r), line);
    GHStrokeSegment(CGPointMake(bottomRight.x, bottomRight.y - r), CGPointMake(bottomRight.x, size * 0.48), line);
    GHStrokeSegment(CGPointMake(size * 0.62, size * 0.10), CGPointMake(size * 0.86, size * 0.34), line);
    GHStrokeSegment(CGPointMake(size * 0.86, size * 0.10), CGPointMake(size * 0.62, size * 0.34), line);

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)pullRequestDraftIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    CGFloat r = size * 0.12;
    [color setStroke];
    [color setFill];

    CGPoint topLeft = CGPointMake(size * 0.26, size * 0.20);
    CGPoint bottomLeft = CGPointMake(size * 0.26, size * 0.80);
    CGPoint bottomRight = CGPointMake(size * 0.74, size * 0.80);
    GHStrokeRing(topLeft, r, line);
    GHStrokeRing(bottomLeft, r, line);
    GHStrokeRing(bottomRight, r, line);
    GHStrokeSegment(CGPointMake(topLeft.x, topLeft.y + r), CGPointMake(bottomLeft.x, bottomLeft.y - r), line);
    CGFloat dot = line * 1.3;
    for (NSInteger i = 0; i < 3; i++) {
        CGFloat y = size * 0.20 + i * size * 0.16;
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(bottomRight.x - dot / 2.0, y - dot / 2.0, dot, dot)] fill];
    }

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)bellIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextScaleCTM(UIGraphicsGetCurrentContext(), size / 24.0, size / 24.0);
    [color setStroke];
    [color setFill];

    UIBezierPath *bell = [UIBezierPath bezierPath];
    bell.lineWidth = 1.9;
    bell.lineJoinStyle = kCGLineJoinRound;
    [bell moveToPoint:CGPointMake(4, 17.5)];
    [bell addQuadCurveToPoint:CGPointMake(6.3, 11) controlPoint:CGPointMake(6.3, 15.3)];
    [bell addLineToPoint:CGPointMake(6.3, 9)];
    [bell addCurveToPoint:CGPointMake(17.7, 9) controlPoint1:CGPointMake(6.3, 1.4) controlPoint2:CGPointMake(17.7, 1.4)];
    [bell addLineToPoint:CGPointMake(17.7, 11)];
    [bell addQuadCurveToPoint:CGPointMake(20, 17.5) controlPoint:CGPointMake(17.7, 15.3)];
    [bell closePath];
    [bell stroke];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(10.5, 19.5, 3, 3)] fill];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)actionsIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.09);
    CGFloat inset = line / 2.0 + size * 0.06;
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(inset, inset, size - inset * 2, size - inset * 2)];
    ring.lineWidth = line;
    [color setStroke];
    [ring stroke];

    UIBezierPath *play = [UIBezierPath bezierPath];
    [play moveToPoint:CGPointMake(size * 0.41, size * 0.32)];
    [play addLineToPoint:CGPointMake(size * 0.69, size * 0.50)];
    [play addLineToPoint:CGPointMake(size * 0.41, size * 0.68)];
    [play closePath];
    play.lineJoinStyle = kCGLineJoinRound;
    play.lineWidth = line * 0.6;
    [color setFill];
    [play fill];
    [play stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)sidebarIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.4, size * 0.08);
    [color setStroke];
    CGRect box = CGRectMake(size * 0.08, size * 0.18, size * 0.84, size * 0.64);
    UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:size * 0.10];
    frame.lineWidth = line;
    [frame stroke];
    GHStrokeSegment(CGPointMake(size * 0.38, box.origin.y), CGPointMake(size * 0.38, CGRectGetMaxY(box)), line);
    GHStrokeSegment(CGPointMake(size * 0.17, size * 0.34), CGPointMake(size * 0.28, size * 0.34), line);
    GHStrokeSegment(CGPointMake(size * 0.17, size * 0.46), CGPointMake(size * 0.28, size * 0.46), line);
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)stopwatchIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];
    CGPoint center = CGPointMake(size * 0.50, size * 0.56);
    CGFloat r = size * 0.34;
    GHStrokeRing(center, r, line);
    GHStrokeSegment(CGPointMake(size * 0.38, size * 0.08), CGPointMake(size * 0.62, size * 0.08), line);
    GHStrokeSegment(CGPointMake(size * 0.50, size * 0.08), CGPointMake(size * 0.50, center.y - r), line);
    GHStrokeSegment(center, CGPointMake(size * 0.62, size * 0.42), line);
    GHStrokeSegment(CGPointMake(size * 0.80, size * 0.20), CGPointMake(size * 0.86, size * 0.26), line);
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)clockIconWithColor:(UIColor *)color size:(CGFloat)size {
    NSString *key = [NSString stringWithFormat:@"clock|%@|%.1f", [self cacheKeyForColor:color], (double)size];
    return [self cachedImageForKey:key drawing:^UIImage *{
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
        CGFloat line = MAX(1.2, size * 0.085);
        [color setStroke];
        CGPoint center = CGPointMake(size * 0.50, size * 0.50);
        CGFloat r = size * 0.40;
        GHStrokeRing(center, r, line);
        GHStrokeSegment(center, CGPointMake(center.x, center.y - r * 0.56), line);
        GHStrokeSegment(center, CGPointMake(center.x + r * 0.44, center.y + r * 0.24), line);
        UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return result;
    }];
}

+ (UIImage *)calendarIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];
    CGRect box = CGRectMake(size * 0.12, size * 0.18, size * 0.76, size * 0.70);
    UIBezierPath *frame = [UIBezierPath bezierPathWithRoundedRect:box cornerRadius:size * 0.10];
    frame.lineWidth = line;
    [frame stroke];
    GHStrokeSegment(CGPointMake(box.origin.x, size * 0.40), CGPointMake(CGRectGetMaxX(box), size * 0.40), line);
    GHStrokeSegment(CGPointMake(size * 0.34, size * 0.08), CGPointMake(size * 0.34, size * 0.26), line);
    GHStrokeSegment(CGPointMake(size * 0.66, size * 0.08), CGPointMake(size * 0.66, size * 0.26), line);
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)failureBadgeWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    [color setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, size, size)] fill];

    UIBezierPath *cross = [UIBezierPath bezierPath];
    [cross moveToPoint:CGPointMake(size * 0.34, size * 0.34)];
    [cross addLineToPoint:CGPointMake(size * 0.66, size * 0.66)];
    [cross moveToPoint:CGPointMake(size * 0.66, size * 0.34)];
    [cross addLineToPoint:CGPointMake(size * 0.34, size * 0.66)];
    cross.lineWidth = size * 0.09;
    cross.lineCapStyle = kCGLineCapRound;
    [[UIColor whiteColor] setStroke];
    [cross stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)pendingBadgeWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.0, size * 0.12);
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(line / 2.0, line / 2.0, size - line, size - line)];
    ring.lineWidth = line;
    [color setStroke];
    [ring stroke];

    CGFloat dot = size * 0.30;
    [color setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake((size - dot) / 2.0, (size - dot) / 2.0, dot, dot)] fill];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)skippedBadgeWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.0, size * 0.12);
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(line / 2.0, line / 2.0, size - line, size - line)];
    ring.lineWidth = line;
    [color setStroke];
    [ring stroke];

    UIBezierPath *slash = [UIBezierPath bezierPath];
    [slash moveToPoint:CGPointMake(size * 0.30, size * 0.70)];
    [slash addLineToPoint:CGPointMake(size * 0.70, size * 0.30)];
    slash.lineWidth = line;
    slash.lineCapStyle = kCGLineCapRound;
    [slash stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)checkStatusIconForState:(NSString *)state size:(CGFloat)size {
    NSString *value = [state isKindOfClass:[NSString class]] ? state.lowercaseString : @"";
    if ([value isEqualToString:@"success"]) {
        return [self successBadgeWithColor:[UIColor colorWithRed:0.16 green:0.65 blue:0.27 alpha:1.0] size:size];
    }
    if ([value isEqualToString:@"failure"] || [value isEqualToString:@"error"] || [value isEqualToString:@"timed_out"] ||
        [value isEqualToString:@"startup_failure"] || [value isEqualToString:@"action_required"]) {
        return [self failureBadgeWithColor:[UIColor colorWithRed:0.82 green:0.21 blue:0.20 alpha:1.0] size:size];
    }
    if ([value isEqualToString:@"cancelled"] || [value isEqualToString:@"skipped"] || [value isEqualToString:@"neutral"] ||
        [value isEqualToString:@"stale"]) {
        return [self skippedBadgeWithColor:[UIColor colorWithRed:0.55 green:0.58 blue:0.62 alpha:1.0] size:size];
    }
    return [self pendingBadgeWithColor:[UIColor colorWithRed:0.86 green:0.62 blue:0.05 alpha:1.0] size:size];
}

static void GHRGBComponents(UIColor *color, CGFloat *rgb) {
    CGColorRef cg = color.CGColor;
    size_t count = CGColorGetNumberOfComponents(cg);
    const CGFloat *c = CGColorGetComponents(cg);
    if (count >= 3) { rgb[0] = c[0]; rgb[1] = c[1]; rgb[2] = c[2]; }
    else { rgb[0] = rgb[1] = rgb[2] = count > 0 ? c[0] : 0; }
}

+ (void)labelColorsForColor:(UIColor *)color dark:(BOOL)dark base:(UIColor *)base
                 background:(UIColor **)background text:(UIColor **)text rim:(UIColor **)rim {
    if (!dark) {
        if (background) *background = color;
        if (text) *text = [self readableTextColorOverColor:color];
        if (rim) *rim = nil;
        return;
    }
    CGFloat rgb[3], under[3];
    GHRGBComponents(color, rgb);
    GHRGBComponents(base ?: [UIColor colorWithWhite:0.15 alpha:1.0], under);
    CGFloat tint = 0.22;
    if (background) {
        *background = [UIColor colorWithRed:under[0] + (rgb[0] - under[0]) * tint
                                      green:under[1] + (rgb[1] - under[1]) * tint
                                       blue:under[2] + (rgb[2] - under[2]) * tint
                                      alpha:1.0];
    }
    // Lift dark label colours until they read on the dark pill.
    CGFloat luminance = 0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2];
    CGFloat lift = luminance < 0.68 ? (0.68 - luminance) / MAX(1.0 - luminance, 0.01) : 0;
    UIColor *lifted = [UIColor colorWithRed:rgb[0] + (1 - rgb[0]) * lift
                                      green:rgb[1] + (1 - rgb[1]) * lift
                                       blue:rgb[2] + (1 - rgb[2]) * lift
                                      alpha:1.0];
    if (text) *text = lifted;
    if (rim) *rim = [lifted colorWithAlphaComponent:0.45];
}

+ (UIImage *)checkmarkIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    UIBezierPath *check = [UIBezierPath bezierPath];
    [check moveToPoint:CGPointMake(size * 0.14, size * 0.54)];
    [check addLineToPoint:CGPointMake(size * 0.40, size * 0.80)];
    [check addLineToPoint:CGPointMake(size * 0.88, size * 0.24)];
    check.lineWidth = size * 0.15;
    check.lineCapStyle = kCGLineCapRound;
    check.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [check stroke];
    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (UIImage *)folderIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGFloat left = size * 0.06, right = size * 0.94;
    CGFloat top = size * 0.18, bottom = size * 0.86;
    CGFloat tabWidth = size * 0.38, tabHeight = size * 0.10;
    CGFloat radius = size * 0.07;

    UIBezierPath *back = [UIBezierPath bezierPath];
    [back moveToPoint:CGPointMake(left, top + radius)];
    [back addQuadCurveToPoint:CGPointMake(left + radius, top) controlPoint:CGPointMake(left, top)];
    [back addLineToPoint:CGPointMake(left + tabWidth - radius, top)];
    [back addLineToPoint:CGPointMake(left + tabWidth, top + tabHeight)];
    [back addLineToPoint:CGPointMake(right - radius, top + tabHeight)];
    [back addQuadCurveToPoint:CGPointMake(right, top + tabHeight + radius) controlPoint:CGPointMake(right, top + tabHeight)];
    [back addLineToPoint:CGPointMake(right, bottom - radius)];
    [back addQuadCurveToPoint:CGPointMake(right - radius, bottom) controlPoint:CGPointMake(right, bottom)];
    [back addLineToPoint:CGPointMake(left + radius, bottom)];
    [back addQuadCurveToPoint:CGPointMake(left, bottom - radius) controlPoint:CGPointMake(left, bottom)];
    [back closePath];
    [color setFill];
    [back fill];

    // Lighter front flap gives the folder some depth.
    CGRect flap = CGRectMake(left, top + tabHeight + size * 0.10, right - left, bottom - top - tabHeight - size * 0.10);
    [[UIColor colorWithWhite:1.0 alpha:0.22] setFill];
    CGContextSaveGState(context);
    [back addClip];
    UIRectFillUsingBlendMode(flap, kCGBlendModeNormal);
    [[UIColor colorWithWhite:1.0 alpha:0.35] setFill];
    UIRectFillUsingBlendMode(CGRectMake(flap.origin.x, flap.origin.y, flap.size.width, MAX(1, size * 0.04)), kCGBlendModeNormal);
    CGContextRestoreGState(context);

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (UIImage *)fileIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    CGFloat left = size * 0.20, right = size * 0.80;
    CGFloat top = size * 0.08, bottom = size * 0.92;
    CGFloat fold = size * 0.24;

    UIBezierPath *page = [UIBezierPath bezierPath];
    [page moveToPoint:CGPointMake(left, top)];
    [page addLineToPoint:CGPointMake(right - fold, top)];
    [page addLineToPoint:CGPointMake(right, top + fold)];
    [page addLineToPoint:CGPointMake(right, bottom)];
    [page addLineToPoint:CGPointMake(left, bottom)];
    [page closePath];
    [[UIColor whiteColor] setFill];
    [page fill];
    page.lineWidth = line;
    page.lineJoinStyle = kCGLineJoinRound;
    [color setStroke];
    [page stroke];

    UIBezierPath *corner = [UIBezierPath bezierPath];
    [corner moveToPoint:CGPointMake(right - fold, top)];
    [corner addLineToPoint:CGPointMake(right - fold, top + fold)];
    [corner addLineToPoint:CGPointMake(right, top + fold)];
    corner.lineWidth = line;
    corner.lineJoinStyle = kCGLineJoinRound;
    [corner stroke];

    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

+ (UIImage *)fileZipIconWithColor:(UIColor *)color size:(CGFloat)size {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0.0);
    CGFloat line = MAX(1.2, size * 0.08);
    [color setStroke];
    [color setFill];

    CGFloat left = size * 0.18;
    CGFloat right = size * 0.82;
    CGFloat top = size * 0.08;
    CGFloat bottom = size * 0.92;
    CGFloat fold = size * 0.22;

    UIBezierPath *page = [UIBezierPath bezierPath];
    [page moveToPoint:CGPointMake(left, top)];
    [page addLineToPoint:CGPointMake(right - fold, top)];
    [page addLineToPoint:CGPointMake(right, top + fold)];
    [page addLineToPoint:CGPointMake(right, bottom)];
    [page addLineToPoint:CGPointMake(left, bottom)];
    [page closePath];
    page.lineWidth = line;
    page.lineJoinStyle = kCGLineJoinRound;
    [page stroke];

    UIBezierPath *corner = [UIBezierPath bezierPath];
    [corner moveToPoint:CGPointMake(right - fold, top)];
    [corner addLineToPoint:CGPointMake(right - fold, top + fold)];
    [corner addLineToPoint:CGPointMake(right, top + fold)];
    corner.lineWidth = line;
    corner.lineJoinStyle = kCGLineJoinRound;
    [corner stroke];

    CGFloat zipX = size * 0.40;
    CGFloat tooth = size * 0.08;
    for (NSInteger i = 0; i < 4; i++) {
        CGFloat y = top + size * 0.06 + i * tooth * 1.5;
        CGFloat x = (i % 2 == 0) ? zipX : zipX + tooth;
        [[UIBezierPath bezierPathWithRect:CGRectMake(x, y, tooth, tooth)] fill];
    }
    UIBezierPath *pull = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(zipX - tooth * 0.25, size * 0.62, tooth * 2.5, tooth * 2.2)
                                                    cornerRadius:tooth * 0.5];
    pull.lineWidth = line * 0.9;
    [pull stroke];

    UIImage *result = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return result;
}

+ (NSString *)cacheKeyForColor:(UIColor *)color {
    if (color == nil) return @"nil";
    CGColorRef cgColor = color.CGColor;
    if (cgColor == NULL || CGColorGetPattern(cgColor) != NULL) return nil;

    size_t count = CGColorGetNumberOfComponents(cgColor);
    const CGFloat *components = CGColorGetComponents(cgColor);
    NSMutableString *key = [NSMutableString stringWithFormat:@"%d", (int)CGColorSpaceGetModel(CGColorGetColorSpace(cgColor))];
    for (size_t i = 0; i < count; i++) [key appendFormat:@",%.4f", components[i]];
    return key;
}

+ (UIImage *)cachedImageForKey:(NSString *)key drawing:(UIImage *(^)(void))drawing {
    if (key == nil) return drawing ? drawing() : nil;

    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gGHIconCache = [[NSCache alloc] init];
        gGHIconCache.countLimit = GHIsLowMemoryDevice() ? 150 : 600;
    });

    UIImage *image = [gGHIconCache objectForKey:key];
    if (image == nil && drawing) {
        image = drawing();
        if (image) [gGHIconCache setObject:image forKey:key];
    }
    return image;
}

+ (void)clearCache {
    [gGHIconCache removeAllObjects];
}

typedef UIImage *(*GHIconColorSizeIMP)(id, SEL, UIColor *, CGFloat);
typedef UIImage *(*GHIconColorRectSizeIMP)(id, SEL, UIColor *, CGSize);
typedef UIImage *(*GHIconStarIMP)(id, SEL, UIColor *, CGFloat, BOOL);
typedef UIImage *(*GHIconSizeIMP)(id, SEL, CGFloat);
typedef UIImage *(*GHIconBadgeIMP)(id, SEL, NSString *, UIColor *, UIColor *, CGFloat);

static CFMutableDictionaryRef GHIconOriginalImplementations = NULL;

static IMP GHIconOriginalIMP(SEL selector) {
    return (IMP)CFDictionaryGetValue(GHIconOriginalImplementations, (const void *)selector);
}

static UIImage *GHCachedColorSizeIcon(id self, SEL _cmd, UIColor *color, CGFloat size) {
    GHIconColorSizeIMP original = (GHIconColorSizeIMP)GHIconOriginalIMP(_cmd);
    NSString *colorKey = [GHIconRenderer cacheKeyForColor:color];
    NSString *key = colorKey ? [NSString stringWithFormat:@"%s|%@|%.2f", sel_getName(_cmd), colorKey, size] : nil;
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        return original(self, _cmd, color, size);
    }];
}

static UIImage *GHCachedColorRectSizeIcon(id self, SEL _cmd, UIColor *color, CGSize size) {
    GHIconColorRectSizeIMP original = (GHIconColorRectSizeIMP)GHIconOriginalIMP(_cmd);
    NSString *colorKey = [GHIconRenderer cacheKeyForColor:color];
    NSString *key = colorKey ? [NSString stringWithFormat:@"%s|%@|%.2fx%.2f", sel_getName(_cmd), colorKey, size.width, size.height] : nil;
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        return original(self, _cmd, color, size);
    }];
}

static UIImage *GHCachedStarIcon(id self, SEL _cmd, UIColor *color, CGFloat size, BOOL filled) {
    GHIconStarIMP original = (GHIconStarIMP)GHIconOriginalIMP(_cmd);
    NSString *colorKey = [GHIconRenderer cacheKeyForColor:color];
    NSString *key = colorKey ? [NSString stringWithFormat:@"%s|%@|%.2f|%d", sel_getName(_cmd), colorKey, size, filled ? 1 : 0] : nil;
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        return original(self, _cmd, color, size, filled);
    }];
}

static UIImage *GHCachedSizeIcon(id self, SEL _cmd, CGFloat size) {
    GHIconSizeIMP original = (GHIconSizeIMP)GHIconOriginalIMP(_cmd);
    NSString *key = [NSString stringWithFormat:@"%s|%.2f", sel_getName(_cmd), size];
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        return original(self, _cmd, size);
    }];
}

static UIImage *GHCachedLabelBadge(id self, SEL _cmd, NSString *text, UIColor *backgroundColor, UIColor *textColor, CGFloat pointSize) {
    GHIconBadgeIMP original = (GHIconBadgeIMP)GHIconOriginalIMP(_cmd);
    NSString *backgroundKey = [GHIconRenderer cacheKeyForColor:backgroundColor];
    NSString *textKey = [GHIconRenderer cacheKeyForColor:textColor];
    NSString *key = (backgroundKey && textKey && text)
        ? [NSString stringWithFormat:@"%s|%@|%@|%.2f|%d|%d|%@", sel_getName(_cmd), backgroundKey, textKey,
                          pointSize, GHUsesLegacyLook(), [GHThemeManager sharedManager].darkModeEnabled, text]
        : nil;
    return [GHIconRenderer cachedImageForKey:key drawing:^UIImage *{
        return original(self, _cmd, text, backgroundColor, textColor, pointSize);
    }];
}

static BOOL GHIconArgumentIs(Method method, unsigned int index, const char *encoding) {
    char *type = method_copyArgumentType(method, index);
    BOOL matches = type != NULL && strcmp(type, encoding) == 0;
    free(type);
    return matches;
}

static IMP GHIconCachingIMPForMethod(Method method) {
    char *returnType = method_copyReturnType(method);
    BOOL returnsObject = returnType != NULL && returnType[0] == '@';
    free(returnType);
    if (!returnsObject) return NULL;

    SEL selector = method_getName(method);
    if (selector == @selector(starIconWithColor:size:filled:)) return (IMP)GHCachedStarIcon;
    if (selector == @selector(disclosureChevronWithColor:size:)) return (IMP)GHCachedColorRectSizeIcon;
    if (selector == @selector(busyStatusIconWithSize:)) return (IMP)GHCachedSizeIcon;
    if (selector == @selector(issueLabelBadgeWithText:backgroundColor:textColor:pointSize:)) return (IMP)GHCachedLabelBadge;

    const char *name = sel_getName(selector);
    const char *suffix = "WithColor:size:";
    size_t nameLength = strlen(name), suffixLength = strlen(suffix);
    if (nameLength <= suffixLength || strcmp(name + nameLength - suffixLength, suffix) != 0) return NULL;
    if (method_getNumberOfArguments(method) != 4) return NULL;
    if (!GHIconArgumentIs(method, 2, @encode(id)) || !GHIconArgumentIs(method, 3, @encode(CGFloat))) return NULL;
    return (IMP)GHCachedColorSizeIcon;
}

void GHInstallIconCache(void) {
    CFMutableDictionaryRef originals = CFDictionaryCreateMutable(NULL, 0, NULL, NULL);
    unsigned int count = 0;
    Method *methods = class_copyMethodList(object_getClass([GHIconRenderer class]), &count);
    for (unsigned int i = 0; i < count; i++) {
        IMP replacement = GHIconCachingIMPForMethod(methods[i]);
        if (replacement == NULL) continue;
        CFDictionarySetValue(originals, (const void *)method_getName(methods[i]), (const void *)method_getImplementation(methods[i]));
        method_setImplementation(methods[i], replacement);
    }
    free(methods);
    GHIconOriginalImplementations = originals;
}

+ (void)load {
    if (kCFCoreFoundationVersionNumber >= kCFCoreFoundationVersionNumber_iPhoneOS_3_0) GHInstallIconCache();
}

@end
