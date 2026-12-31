// Draws captions and titles. Preview, stills, style samples and export all use this one renderer.
#import "be.h"

@implementation BEStyle
@end

static NSColor *hex(id v, NSColor *fallback) {
    if (![v isKindOfClass:NSString.class]) return fallback;
    NSString *s = [(NSString *)v stringByReplacingOccurrencesOfString:@"#" withString:@""];
    unsigned x = 0;
    if (s.length != 6 || ![[NSScanner scannerWithString:s] scanHexInt:&x]) return fallback;
    return [NSColor colorWithSRGBRed:((x >> 16) & 255) / 255.0 green:((x >> 8) & 255) / 255.0 blue:(x & 255) / 255.0 alpha:1];
}
static NSString *text(id v, NSString *fallback) { return [v isKindOfClass:NSString.class] ? v : fallback; }

static BEStyle *style_of(NSDictionary *d) {
    BEStyle *s = [BEStyle new];
    s->x = be_num(d[@"x"], 0.5); s->y = be_num(d[@"y"], 0.74); s->size = be_num(d[@"size"], 0.075);
    s->outline = be_num(d[@"outline"], 0.16); s->shadow = be_num(d[@"shadow"], 0.5); s->back = be_num(d[@"back"], 0);
    s->leading = be_num(d[@"leading"], 1.18); s->spacing = be_num(d[@"spacing"], 0);
    s->weight = (NSInteger)be_num(d[@"weight"], 800); s->lines = MAX(1, (NSInteger)be_num(d[@"lines"], 2));
    s->color = hex(d[@"color"], NSColor.whiteColor); s->highlight = hex(d[@"highlight"], NSColor.yellowColor); s->back_color = hex(d[@"back_color"], NSColor.blackColor);
    s->font = text(d[@"font"], @""); s->align = text(d[@"align"], @"center"); s->anim = text(d[@"anim"], @"highlight");
    return s;
}

NSFont *be_font(BEStyle *s, CGFloat pt) {
    // 100..900 to AppKit's weights.
    static const CGFloat w[] = { -0.8, -0.6, -0.4, 0, 0.23, 0.3, 0.4, 0.56, 0.62 };
    NSInteger i = MIN(MAX(s->weight / 100 - 1, 0), 8);
    NSString *design = !s->font.length ? NSFontDescriptorSystemDesignRounded : [s->font isEqual:@"New York"] ? NSFontDescriptorSystemDesignSerif : [s->font isEqual:@"SF Pro"] ? NSFontDescriptorSystemDesignDefault : nil;
    NSFont *base = [NSFont systemFontOfSize:pt weight:w[i]];
    if ([s->font isEqual:@"SF Condensed"]) return [NSFont systemFontOfSize:pt weight:w[i] width:NSFontWidthCondensed];
    if ([s->font isEqual:@"SF Compressed"]) return [NSFont systemFontOfSize:pt weight:w[i] width:NSFontWidthCompressed];
    if (design) return [NSFont fontWithDescriptor:[base.fontDescriptor fontDescriptorWithDesign:design] ?: base.fontDescriptor size:pt] ?: base;
    NSFontDescriptor *d = [NSFontDescriptor fontDescriptorWithFontAttributes:@{NSFontFamilyAttribute: s->font, NSFontTraitsAttribute: @{NSFontWeightTrait: @(w[i])}}];
    return [NSFont fontWithDescriptor:d size:pt] ?: base;
}

// Words broken into lines, with every position in points from the block's top left.
@interface BELayout : NSObject {
@public
    NSFont *font; CGFloat pt, line_h, w, h, kern;
    NSArray<NSArray<NSNumber *> *> *lines; NSArray<NSNumber *> *widths, *wide;
    CGFloat x, y; // the block's top left in the frame
}
@end
@implementation BELayout
@end

static NSArray *break_lines(NSArray<NSNumber *> *wide, CGFloat space, CGFloat max) {
    NSMutableArray<NSMutableArray<NSNumber *> *> *out = [NSMutableArray arrayWithObject:[NSMutableArray array]];
    CGFloat cur = 0;
    for (NSUInteger i = 0; i < wide.count; i++) {
        CGFloat ww = wide[i].doubleValue;
        if (out.lastObject.count && cur + space + ww > max + 0.01) { [out addObject:[NSMutableArray array]]; cur = 0; }
        cur += (out.lastObject.count ? space : 0) + ww;
        [out.lastObject addObject:@(i)];
    }
    return out;
}

static BELayout *layout(NSArray<NSString *> *words, BEStyle *s, CGSize frame) {
    BELayout *l = [BELayout new];
    CGFloat pt = MAX(6, s->size * MIN(frame.width, frame.height)), max = frame.width * 0.88;
    NSArray *lines = nil; NSArray<NSNumber *> *wide = nil; CGFloat space = 0; NSFont *font = nil;
    // Smaller until the longest word fits and there are no more lines than asked for.
    for (int tries = 0; tries < 24; tries++, pt *= 0.94) {
        font = be_font(s, pt);
        NSDictionary *at = @{NSFontAttributeName: font, NSKernAttributeName: @(s->spacing * pt)};
        NSMutableArray *ws = [NSMutableArray array]; CGFloat longest = 0;
        for (NSString *w in words) { CGFloat ww = [w sizeWithAttributes:at].width; [ws addObject:@(ww)]; longest = MAX(longest, ww); }
        wide = ws; space = [@" " sizeWithAttributes:at].width;
        if (longest > max) { pt *= MIN(1, max / longest); if (longest > max * 1.02) continue; }
        lines = break_lines(wide, space, max);
        if ((NSInteger)lines.count <= s->lines) break;
    }
    if (!lines) lines = break_lines(wide, space, max);
    // The narrowest block with as many lines: even lines, and no word left alone on the last one.
    CGFloat lo = 0, hi = max;
    for (int i = 0; i < 12 && lines.count > 1; i++) { CGFloat m = (lo + hi) / 2; if (break_lines(wide, space, m).count <= lines.count) hi = m; else lo = m; }
    if (lines.count > 1) { NSArray *even = break_lines(wide, space, hi); if (even.count == lines.count) lines = even; }
    NSMutableArray *widths = [NSMutableArray array]; CGFloat w = 0;
    for (NSArray<NSNumber *> *line in lines) { CGFloat t = 0; for (NSNumber *n in line) t += wide[n.unsignedIntegerValue].doubleValue + (n == line.firstObject ? 0 : space); t -= s->spacing * pt; [widths addObject:@(t)]; w = MAX(w, t); }
    l->font = font; l->pt = font.pointSize; l->kern = s->spacing * pt; l->line_h = l->pt * s->leading; l->lines = lines; l->widths = widths; l->wide = wide;
    l->w = w; l->h = l->line_h * lines.count;
    // Stays inside the frame.
    CGFloat edge = frame.width * 0.03;
    l->x = MIN(MAX(s->x * frame.width - w / 2, edge), MAX(frame.width - w - edge, edge));
    l->y = MIN(MAX(s->y * frame.height - l->h / 2, l->pt * 0.2), MAX(frame.height - l->h - l->pt * 0.2, 0));
    return l;
}

// Draws at the layout's place in a context as big as `frame`, whose origin is `oy` points up from the frame's bottom.
static void draw_words(CGContextRef g, NSArray<NSString *> *words, NSInteger active, BEStyle *s, BELayout *l, CGSize frame, CGFloat oy) {
    CGFloat top = frame.height - l->y - oy; // the block's top edge, y up
    if (s->back > 0.01) {
        CGFloat px = l->pt * 0.42, py = l->pt * 0.2, r = l->pt * 0.28;
        CGPathRef p = CGPathCreateWithRoundedRect(CGRectMake(l->x - px, top - l->h - py, l->w + 2 * px, l->h + 2 * py), r, r, NULL);
        CGContextSetFillColorWithColor(g, [s->back_color colorWithAlphaComponent:MIN(s->back, 1)].CGColor);
        CGContextAddPath(g, p); CGContextFillPath(g); CGPathRelease(p);
    }
    BOOL fill = [s->anim isEqual:@"fill"], lit = fill || [s->anim isEqual:@"highlight"] || [s->anim isEqual:@"pop"] || [s->anim isEqual:@"word"];
    NSColor *shade = [NSColor colorWithWhite:0 alpha:MIN(s->shadow, 1)];
    CGContextSetLineJoin(g, kCGLineJoinRound);
    for (int pass = s->outline > 0.001 ? 0 : 1; pass < 2; pass++) { // outline first, so it never covers a neighbour's fill
        for (NSUInteger li = 0; li < l->lines.count; li++) {
            CGFloat room = l->w - l->widths[li].doubleValue;
            CGFloat x = l->x + ([s->align isEqual:@"left"] ? 0 : [s->align isEqual:@"right"] ? room : room / 2);
            CGFloat base = top - l->line_h * (li + 1) - l->font.descender + (l->line_h - l->pt) * 0.3;
            CGFloat space = [@" " sizeWithAttributes:@{NSFontAttributeName: l->font, NSKernAttributeName: @(l->kern)}].width;
            for (NSNumber *n in l->lines[li]) {
                NSInteger i = n.integerValue;
                NSColor *ink = pass == 0 ? NSColor.blackColor : (lit && (i == active || (fill && i <= active)) ? s->highlight : s->color);
                NSAttributedString *as = [[NSAttributedString alloc] initWithString:words[i] attributes:@{
                    NSFontAttributeName: l->font, NSKernAttributeName: @(l->kern), (id)kCTForegroundColorAttributeName: (id)ink.CGColor, (id)kCTStrokeColorAttributeName: (id)ink.CGColor}];
                CTLineRef line = CTLineCreateWithAttributedString((CFAttributedStringRef)as);
                CGContextSaveGState(g);
                BOOL first = pass == 0 || s->outline <= 0.001;
                if (first && s->shadow > 0.01) CGContextSetShadowWithColor(g, CGSizeMake(0, -l->pt * 0.04), l->pt * (s->outline > 0.001 ? 0.12 : 0.2), shade.CGColor);
                if (pass == 0) {
                    CGContextSetTextDrawingMode(g, kCGTextFillStroke);
                    CGContextSetStrokeColorWithColor(g, NSColor.blackColor.CGColor);
                    CGContextSetLineWidth(g, l->pt * s->outline);
                } else CGContextSetTextDrawingMode(g, kCGTextFill);
                CGContextSetTextPosition(g, x, base);
                CTLineDraw(line, g);
                CGContextRestoreGState(g);
                CFRelease(line);
                x += l->wide[i].doubleValue + space;
            }
        }
    }
}

@interface BECue : NSObject {
@public
    double a, b, from; NSArray<NSString *> *words; NSInteger active, style; BEPiece *piece;
}
@end
@implementation BECue
@end

@implementation BEText {
    NSArray<BECue *> *_cues, *_titles; NSArray<BEStyle *> *_styles; NSCache *_cache;
}
static NSArray<BECue *> *cues_of(NSArray *list, NSUInteger styles) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in list) {
        BECue *c = [BECue new];
        c->a = be_num(d[@"a"], 0); c->b = be_num(d[@"b"], 0); c->from = be_num(d[@"f"], c->a);
        c->words = d[@"w"]; c->active = (NSInteger)be_num(d[@"i"], 0); c->style = MIN((NSInteger)be_num(d[@"s"], 0), (NSInteger)styles - 1);
        if (c->words.count) [out addObject:c];
    }
    return out;
}
- (instancetype)initWithEdit:(NSDictionary *)d render:(CGSize)r {
    self = [super init];
    NSMutableArray *st = [NSMutableArray array];
    for (NSDictionary *s in d[@"styles"]) [st addObject:style_of(s)];
    if (!st.count) [st addObject:style_of(@{})];
    _styles = st; _render = r;
    _cues = cues_of(d[@"cues"], st.count); _titles = cues_of(d[@"titles"], st.count);
    double end = 0; // of the finished video
    for (NSArray *g in d[@"segs"]) end += MAX(0, be_num(g[1], 0) - be_num(g[0], 0));
    for (NSDictionary *t in d[@"titles"]) {
        NSString *kind = text(t[@"k"], @"");
        if (!kind.length) continue;
        for (BECue *c in _titles) if (c->a == be_num(t[@"a"], 0)) {
            BEPiece *p = [BEPiece new];
            p->kind = kind; p->rows = c->words; p->marks = [t[@"m"] isKindOfClass:NSArray.class] ? t[@"m"] : @[];
            p->style = st[c->style]; p->a = c->a; p->b = c->b; p->last = c->b > end - 0.12; p->quiet = [t[@"q"] boolValue];
            c->piece = p;
        }
    }
    _cache = [NSCache new]; _cache.countLimit = 24;
    return self;
}
- (NSArray<BEPiece *> *)pieces {
    NSMutableArray *out = [NSMutableArray array];
    for (BECue *c in _titles) if (c->piece) [out addObject:c->piece];
    return out;
}
static BECue *cue_at(NSArray<BECue *> *cues, double t) {
    NSInteger lo = 0, hi = (NSInteger)cues.count - 1;
    while (lo <= hi) {
        NSInteger m = (lo + hi) / 2; BECue *c = cues[m];
        if (t < c->a) hi = m - 1; else if (t >= c->b) lo = m + 1; else return c;
    }
    return nil;
}
static NSArray<NSString *> *shown(BECue *c, BEStyle *s) { return [s->anim isEqual:@"word"] ? @[c->words[MIN(c->active, (NSInteger)c->words.count - 1)]] : c->words; }
- (CIImage *)picture:(BECue *)c at:(double)t title:(BOOL)title {
    BEStyle *s = _styles[c->style];
    BOOL still = [s->anim isEqual:@"none"] || [s->anim isEqual:@"fade"];
    NSArray *words = shown(c, s);
    NSInteger active = words.count == c->words.count ? c->active : 0;
    NSString *key = [NSString stringWithFormat:@"%d|%.3f|%ld", title, c->from, (long)(still ? -1 : c->active)];
    NSArray *hit = [_cache objectForKey:key];
    CGFloat W = _render.width, H = _render.height;
    if (!hit) {
        BELayout *l = layout(words, s, _render);
        CGFloat margin = ceil(l->pt * 0.6), oy = floor(MAX(H - l->y - l->h - margin, -margin)), h = ceil(l->h + 2 * margin);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef g = CGBitmapContextCreate(NULL, (size_t)W, (size_t)h, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
        CGColorSpaceRelease(cs);
        if (!g) return nil;
        draw_words(g, words, active, s, l, _render, oy);
        CGImageRef im = CGBitmapContextCreateImage(g);
        CGContextRelease(g);
        CIImage *ci = [[CIImage imageWithCGImage:im] imageByApplyingTransform:CGAffineTransformMakeTranslation(0, oy)];
        CGImageRelease(im);
        hit = @[ci, [NSValue valueWithPoint:NSMakePoint(l->x + l->w / 2, H - l->y - l->h / 2)]];
        [_cache setObject:hit forKey:key];
    }
    CIImage *im = hit[0];
    double since = t - c->from;
    if ([s->anim isEqual:@"pop"] && since < 0.16) {
        CGPoint m = [hit[1] pointValue]; double k = MAX(since, 0) / 0.16, z = 0.78 + 0.22 * (1 - pow(1 - k, 3));
        im = [im imageByApplyingTransform:CGAffineTransformTranslate(CGAffineTransformScale(CGAffineTransformMakeTranslation(m.x, m.y), z, z), -m.x, -m.y)];
    }
    if ([s->anim isEqual:@"fade"]) {
        double in = title ? 0.35 : 0.18, v = MIN(1, MAX(since, 0) / in);
        if (title) v = MIN(v, MAX(0, (c->b - t) / 0.35));
        if (v < 0.999) im = [im imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{@"inputRVector": [CIVector vectorWithX:v Y:0 Z:0 W:0], @"inputGVector": [CIVector vectorWithX:0 Y:v Z:0 W:0], @"inputBVector": [CIVector vectorWithX:0 Y:0 Z:v W:0], @"inputAVector": [CIVector vectorWithX:0 Y:0 Z:0 W:v]}];
    }
    return im;
}
- (CIImage *)imageAt:(double)t {
    BECue *c = cue_at(_cues, t), *title = cue_at(_titles, t);
    CIImage *a = c ? [self picture:c at:t title:NO] : nil, *b = nil;
    if (title && !title->piece) b = [self picture:title at:t title:YES];
    else if (title && ![title->piece->kind isEqual:@"behind"]) b = be_piece(title->piece, t, _render);
    return a && b ? [b imageByCompositingOverImage:a] : (a ?: b);
}
- (CIImage *)behindAt:(double)t {
    BECue *title = cue_at(_titles, t);
    BEPiece *p = title ? title->piece : nil; // a plain title has none
    return p && [p->kind isEqual:@"behind"] ? be_piece(p, t, _render) : nil;
}
- (int)boxAt:(double)t into:(double *)o {
    BECue *c = cue_at(_cues, t), *title = cue_at(_titles, t);
    // out: caption x y w h, then title x y w h, as shares of the frame.
    memset(o, 0, 8 * sizeof(double));
    int bits = 0;
    for (int k = 0; k < 2; k++) {
        BECue *q = k ? title : c;
        if (!q) continue;
        double *r = o + 4 * k;
        if (q->piece) { CGRect f = be_piece_box(q->piece, _render); r[0] = f.origin.x; r[1] = f.origin.y; r[2] = f.size.width; r[3] = f.size.height; bits |= 1 << k; continue; }
        BEStyle *s = _styles[q->style];
        BELayout *l = layout(shown(q, s), s, _render);
        r[0] = l->x / _render.width; r[1] = l->y / _render.height; r[2] = l->w / _render.width; r[3] = l->h / _render.height;
        bits |= 1 << k;
    }
    return bits;
}
+ (CGImageRef)sample:(NSDictionary *)style size:(CGSize)size {
    BEStyle *s = style_of(style);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef g = CGBitmapContextCreate(NULL, (size_t)size.width, (size_t)size.height, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    // Sizes are for a whole frame; in a small tile they are drawn up so the letters can be told apart.
    s->x = 0.5; s->y = 0.5; s->size = 0.16 + s->size * 1.3; s->lines = 1;
    NSArray *words = [s->anim isEqual:@"word"] ? @[@"Hello"] : @[@"Say", @"it", @"well"];
    CGContextSetRGBFillColor(g, 0.20, 0.21, 0.24, 1); CGContextFillRect(g, CGRectMake(0, 0, size.width, size.height));
    draw_words(g, words, words.count > 1 ? 1 : 0, s, layout(words, s, size), size, 0);
    CGImageRef im = CGBitmapContextCreateImage(g);
    CGContextRelease(g);
    return im;
}
@end
