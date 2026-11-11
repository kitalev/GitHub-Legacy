#import <UIKit/UIKit.h>

@interface GHLegacyBezierPath : NSObject <NSCopying> {
    CGMutablePathRef _path;
    CGFloat _lineWidth;
    CGLineCap _lineCapStyle;
    CGLineJoin _lineJoinStyle;
    CGFloat _miterLimit;
    BOOL _usesEvenOddFillRule;
    CGFloat *_dashes;
    NSInteger _dashCount;
    CGFloat _dashPhase;
}
@end

static void GHAddRoundedRect(CGMutablePathRef path, CGRect rect, UIRectCorner corners, CGSize radii) {
    CGFloat rx = MIN(radii.width, rect.size.width / 2), ry = MIN(radii.height, rect.size.height / 2);
    CGFloat r = MIN(rx, ry);
    CGFloat minX = CGRectGetMinX(rect), maxX = CGRectGetMaxX(rect), minY = CGRectGetMinY(rect), maxY = CGRectGetMaxY(rect);
    CGFloat tl = (corners & UIRectCornerTopLeft) ? r : 0;
    CGFloat tr = (corners & UIRectCornerTopRight) ? r : 0;
    CGFloat br = (corners & UIRectCornerBottomRight) ? r : 0;
    CGFloat bl = (corners & UIRectCornerBottomLeft) ? r : 0;
    CGPathMoveToPoint(path, NULL, minX + tl, minY);
    CGPathAddLineToPoint(path, NULL, maxX - tr, minY);
    if (tr > 0) CGPathAddArc(path, NULL, maxX - tr, minY + tr, tr, -M_PI_2, 0, false);
    CGPathAddLineToPoint(path, NULL, maxX, maxY - br);
    if (br > 0) CGPathAddArc(path, NULL, maxX - br, maxY - br, br, 0, M_PI_2, false);
    CGPathAddLineToPoint(path, NULL, minX + bl, maxY);
    if (bl > 0) CGPathAddArc(path, NULL, minX + bl, maxY - bl, bl, M_PI_2, M_PI, false);
    CGPathAddLineToPoint(path, NULL, minX, minY + tl);
    if (tl > 0) CGPathAddArc(path, NULL, minX + tl, minY + tl, tl, M_PI, 3 * M_PI_2, false);
    CGPathCloseSubpath(path);
}

static void GHApplyPathElement(void *info, const CGPathElement *element) {
    CGMutablePathRef path = ((CGMutablePathRef *)info)[0];
    const CGAffineTransform *transform = (const CGAffineTransform *)((void **)info)[1];
    switch (element->type) {
        case kCGPathElementMoveToPoint:
            CGPathMoveToPoint(path, transform, element->points[0].x, element->points[0].y);
            break;
        case kCGPathElementAddLineToPoint:
            CGPathAddLineToPoint(path, transform, element->points[0].x, element->points[0].y);
            break;
        case kCGPathElementAddQuadCurveToPoint:
            CGPathAddQuadCurveToPoint(path, transform, element->points[0].x, element->points[0].y,
                                      element->points[1].x, element->points[1].y);
            break;
        case kCGPathElementAddCurveToPoint:
            CGPathAddCurveToPoint(path, transform, element->points[0].x, element->points[0].y,
                                  element->points[1].x, element->points[1].y, element->points[2].x, element->points[2].y);
            break;
        case kCGPathElementCloseSubpath:
            CGPathCloseSubpath(path);
            break;
    }
}

@implementation GHLegacyBezierPath

+ (id)bezierPath {
    return [[[self alloc] init] autorelease];
}

+ (id)bezierPathWithRect:(CGRect)rect {
    GHLegacyBezierPath *path = [self bezierPath];
    CGPathAddRect(path->_path, NULL, rect);
    return path;
}

+ (id)bezierPathWithOvalInRect:(CGRect)rect {
    GHLegacyBezierPath *path = [self bezierPath];
    CGPathAddEllipseInRect(path->_path, NULL, rect);
    return path;
}

+ (id)bezierPathWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)radius {
    GHLegacyBezierPath *path = [self bezierPath];
    GHAddRoundedRect(path->_path, rect, UIRectCornerAllCorners, CGSizeMake(radius, radius));
    return path;
}

+ (id)bezierPathWithRoundedRect:(CGRect)rect byRoundingCorners:(UIRectCorner)corners cornerRadii:(CGSize)radii {
    GHLegacyBezierPath *path = [self bezierPath];
    GHAddRoundedRect(path->_path, rect, corners, radii);
    return path;
}

+ (id)bezierPathWithArcCenter:(CGPoint)center radius:(CGFloat)radius startAngle:(CGFloat)start endAngle:(CGFloat)end clockwise:(BOOL)clockwise {
    GHLegacyBezierPath *path = [self bezierPath];
    [path addArcWithCenter:center radius:radius startAngle:start endAngle:end clockwise:clockwise];
    return path;
}

+ (id)bezierPathWithCGPath:(CGPathRef)cgPath {
    GHLegacyBezierPath *path = [self bezierPath];
    if (cgPath) CGPathAddPath(path->_path, NULL, cgPath);
    return path;
}

- (id)init {
    if ((self = [super init])) {
        _path = CGPathCreateMutable();
        _lineWidth = 1.0;
        _lineCapStyle = kCGLineCapButt;
        _lineJoinStyle = kCGLineJoinMiter;
        _miterLimit = 10.0;
    }
    return self;
}

- (void)dealloc {
    CGPathRelease(_path);
    free(_dashes);
    [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone {
    GHLegacyBezierPath *copy = [[[self class] alloc] init];
    CGPathAddPath(copy->_path, NULL, _path);
    copy->_lineWidth = _lineWidth;
    copy->_lineCapStyle = _lineCapStyle;
    copy->_lineJoinStyle = _lineJoinStyle;
    copy->_miterLimit = _miterLimit;
    copy->_usesEvenOddFillRule = _usesEvenOddFillRule;
    [copy setLineDash:_dashes count:_dashCount phase:_dashPhase];
    return copy;
}

- (CGPathRef)CGPath { return _path; }

- (void)setCGPath:(CGPathRef)cgPath {
    CGPathRelease(_path);
    _path = CGPathCreateMutable();
    if (cgPath) CGPathAddPath(_path, NULL, cgPath);
}

- (void)moveToPoint:(CGPoint)point { CGPathMoveToPoint(_path, NULL, point.x, point.y); }
- (void)addLineToPoint:(CGPoint)point { CGPathAddLineToPoint(_path, NULL, point.x, point.y); }

- (void)addCurveToPoint:(CGPoint)end controlPoint1:(CGPoint)c1 controlPoint2:(CGPoint)c2 {
    CGPathAddCurveToPoint(_path, NULL, c1.x, c1.y, c2.x, c2.y, end.x, end.y);
}

- (void)addQuadCurveToPoint:(CGPoint)end controlPoint:(CGPoint)control {
    CGPathAddQuadCurveToPoint(_path, NULL, control.x, control.y, end.x, end.y);
}

- (void)addArcWithCenter:(CGPoint)center radius:(CGFloat)radius startAngle:(CGFloat)start endAngle:(CGFloat)end clockwise:(BOOL)clockwise {
    CGPathAddArc(_path, NULL, center.x, center.y, radius, start, end, !clockwise);
}

- (void)closePath { CGPathCloseSubpath(_path); }

- (void)removeAllPoints {
    CGPathRelease(_path);
    _path = CGPathCreateMutable();
}

- (void)appendPath:(GHLegacyBezierPath *)other {
    if (other) CGPathAddPath(_path, NULL, [other CGPath]);
}

- (void)applyTransform:(CGAffineTransform)transform {
    CGMutablePathRef transformed = CGPathCreateMutable();
    void *info[2] = { transformed, &transform };
    CGPathApply(_path, info, GHApplyPathElement);
    CGPathRelease(_path);
    _path = transformed;
}

- (BOOL)isEmpty { return CGPathIsEmpty(_path); }
- (CGRect)bounds { return CGPathGetBoundingBox(_path); }
- (CGPoint)currentPoint { return CGPathGetCurrentPoint(_path); }

- (BOOL)containsPoint:(CGPoint)point {
    return CGPathContainsPoint(_path, NULL, point, _usesEvenOddFillRule);
}

- (CGFloat)lineWidth { return _lineWidth; }
- (void)setLineWidth:(CGFloat)width { _lineWidth = width; }
- (CGLineCap)lineCapStyle { return _lineCapStyle; }
- (void)setLineCapStyle:(CGLineCap)style { _lineCapStyle = style; }
- (CGLineJoin)lineJoinStyle { return _lineJoinStyle; }
- (void)setLineJoinStyle:(CGLineJoin)style { _lineJoinStyle = style; }
- (CGFloat)miterLimit { return _miterLimit; }
- (void)setMiterLimit:(CGFloat)limit { _miterLimit = limit; }
- (BOOL)usesEvenOddFillRule { return _usesEvenOddFillRule; }
- (void)setUsesEvenOddFillRule:(BOOL)evenOdd { _usesEvenOddFillRule = evenOdd; }

- (void)setLineDash:(const CGFloat *)pattern count:(NSInteger)count phase:(CGFloat)phase {
    free(_dashes);
    _dashes = NULL;
    _dashCount = 0;
    if (pattern != NULL && count > 0) {
        _dashes = malloc(sizeof(CGFloat) * count);
        memcpy(_dashes, pattern, sizeof(CGFloat) * count);
        _dashCount = count;
    }
    _dashPhase = phase;
}

- (void)getLineDash:(CGFloat *)pattern count:(NSInteger *)count phase:(CGFloat *)phase {
    if (pattern && _dashes) memcpy(pattern, _dashes, sizeof(CGFloat) * _dashCount);
    if (count) *count = _dashCount;
    if (phase) *phase = _dashPhase;
}

- (void)applyStrokeStateToContext:(CGContextRef)context {
    CGContextSetLineWidth(context, _lineWidth);
    CGContextSetLineCap(context, _lineCapStyle);
    CGContextSetLineJoin(context, _lineJoinStyle);
    CGContextSetMiterLimit(context, _miterLimit);
    CGContextSetLineDash(context, _dashPhase, _dashes, _dashCount);
}

- (void)fill {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) return;
    CGContextSaveGState(context);
    CGContextAddPath(context, _path);
    if (_usesEvenOddFillRule) CGContextEOFillPath(context); else CGContextFillPath(context);
    CGContextRestoreGState(context);
}

- (void)fillWithBlendMode:(CGBlendMode)mode alpha:(CGFloat)alpha {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) return;
    CGContextSaveGState(context);
    CGContextSetBlendMode(context, mode);
    CGContextSetAlpha(context, alpha);
    [self fill];
    CGContextRestoreGState(context);
}

- (void)stroke {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) return;
    CGContextSaveGState(context);
    [self applyStrokeStateToContext:context];
    CGContextAddPath(context, _path);
    CGContextStrokePath(context);
    CGContextRestoreGState(context);
}

- (void)strokeWithBlendMode:(CGBlendMode)mode alpha:(CGFloat)alpha {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) return;
    CGContextSaveGState(context);
    CGContextSetBlendMode(context, mode);
    CGContextSetAlpha(context, alpha);
    [self stroke];
    CGContextRestoreGState(context);
}

- (void)addClip {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) return;
    CGContextAddPath(context, _path);
    if (_usesEvenOddFillRule) CGContextEOClip(context); else CGContextClip(context);
}

@end

Class GHLegacyBezierPathClass(void) {
    return [GHLegacyBezierPath class];
}
