// The Relay style: motion pieces that all hang on one coloured bar. A word rises out of it behind the
// speaker, a number pushes it along as it counts, a list hangs from it, and at the end it opens to
// fill the frame. Every picture depends only on the time, so preview and export draw the same thing.
#import "be.h"

@implementation BEPiece
@end

static double clip01(double x) { return MIN(MAX(x, 0), 1); }
static double out_expo(double x) { x = clip01(x); return x >= 1 ? 1 : 1 - pow(2, -10 * x); }
static double in_out(double x) { x = clip01(x); return x < 0.5 ? 8 * x * x * x * x : 1 - pow(-2 * x + 2, 4) / 2; }
static double in_cubic(double x) { x = clip01(x); return x * x * x; }

static double luma(NSColor *c) { c = [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; return 0.2126 * pow(c.redComponent, 2.2) + 0.7152 * pow(c.greenComponent, 2.2) + 0.0722 * pow(c.blueComponent, 2.2); }

// The big face is the style's own font. Its partner is the same family, quieter and wider.
static NSFont *big(BEStyle *s, CGFloat pt) { return be_font(s, pt); }
static NSFont *calm(BEStyle *s, CGFloat pt, NSInteger weight) {
    BEStyle *q = [BEStyle new];
    q->font = [s->font isEqual:@"SF Compressed"] ? @"SF Condensed" : s->font; q->weight = MIN(weight, s->weight);
    return be_font(q, pt);
}
static NSFont *even_digits(NSFont *f) {
    NSFontDescriptor *d = [f.fontDescriptor fontDescriptorByAddingAttributes:@{NSFontFeatureSettingsAttribute: @[@{NSFontFeatureTypeIdentifierKey: @(kNumberSpacingType), NSFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}]}];
    return [NSFont fontWithDescriptor:d size:f.pointSize] ?: f;
}
static CGFloat span_of(NSString *t, NSFont *f) { return [t sizeWithAttributes:@{NSFontAttributeName: f}].width; }
// The largest size, up to `pt`, at which `t` is no wider than `max`.
static CGFloat fitted(NSString *t, NSFont *(^font)(CGFloat), CGFloat pt, CGFloat max) { CGFloat w = span_of(t, font(pt)); return w > max ? pt * max / w : pt; }

static void put(CGContextRef g, NSString *t, NSFont *f, NSColor *c, CGFloat x, CGFloat base) {
    CTLineRef l = CTLineCreateWithAttributedString((CFAttributedStringRef)[[NSAttributedString alloc] initWithString:t attributes:@{NSFontAttributeName: f, (id)kCTForegroundColorAttributeName: (id)c.CGColor}]);
    CGContextSetTextPosition(g, x, base);
    CTLineDraw(l, g);
    CFRelease(l);
}
static void bar(CGContextRef g, NSColor *c, CGRect r) { if (r.size.width > 0 && r.size.height > 0) { CGContextSetFillColorWithColor(g, c.CGColor); CGContextFillRect(g, r); } }

// Draws into a picture that covers `r` of the frame (points, y up).
static CIImage *drawn(CGRect r, void (^body)(CGContextRef g)) {
    r = CGRectIntegral(r);
    if (r.size.width < 1 || r.size.height < 1 || r.size.width > 16384 || r.size.height > 16384) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef g = CGBitmapContextCreate(NULL, (size_t)r.size.width, (size_t)r.size.height, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
    CGColorSpaceRelease(cs);
    if (!g) return nil;
    CGContextTranslateCTM(g, -r.origin.x, -r.origin.y);
    CGContextSetTextMatrix(g, CGAffineTransformIdentity);
    body(g);
    CGImageRef im = CGBitmapContextCreateImage(g);
    CGContextRelease(g);
    CIImage *ci = [[CIImage imageWithCGImage:im] imageByApplyingTransform:CGAffineTransformMakeTranslation(r.origin.x, r.origin.y)];
    CGImageRelease(im);
    return ci;
}
// A wide, soft shade under a picture, so white letters read over anything.
static CIImage *shaded(CIImage *im, double alpha, double soft) {
    if (!im || alpha < 0.01) return im;
    CIImage *dark = [im imageByApplyingFilter:@"CIColorMatrix" withInputParameters:@{@"inputRVector": [CIVector vectorWithX:0 Y:0 Z:0 W:0], @"inputGVector": [CIVector vectorWithX:0 Y:0 Z:0 W:0], @"inputBVector": [CIVector vectorWithX:0 Y:0 Z:0 W:0], @"inputAVector": [CIVector vectorWithX:0 Y:0 Z:0 W:MIN(alpha, 1)]}];
    return [im imageByCompositingOverImage:[dark imageByApplyingGaussianBlurWithSigma:soft]];
}

// Where everything in a piece goes once it has settled: points, y up.
typedef struct { CGFloat unit, pt, small, thick, gap, line, pad; CGRect box; } Place;

static NSArray<NSString *> *items(BEPiece *p) { return p->rows.count > 1 ? [p->rows subarrayWithRange:NSMakeRange(1, p->rows.count - 1)] : @[]; }

static Place place_of(BEPiece *p, CGSize r) {
    BEStyle *s = p->style; Place o = {0};
    CGFloat W = r.width, H = r.height, k = s->size / 0.1; // every piece is drawn for a size of 0.1
    o.unit = MIN(W, H) * k; o.thick = MAX(3, o.unit * 0.014);
    CGFloat w = 0, h = 0;
    if ([p->kind isEqual:@"behind"]) {
        // As wide as the frame lets it be, but never taller than a third of it.
        CGFloat longest = 1, cap = big(s, 1000).capHeight / 1000;
        for (NSString *t in p->rows) longest = MAX(longest, span_of(t, big(s, 1000)));
        o.pt = MIN(1000 * W * MIN(0.92 * k, 0.98) / longest, H * 0.34 * k / (cap * p->rows.count * 1.12));
        o.line = cap * o.pt * 1.12; o.gap = cap * o.pt * 0.09;
        for (NSString *t in p->rows) w = MAX(w, span_of(t, big(s, o.pt)));
        h = o.line * p->rows.count - cap * o.pt * 0.12 + o.gap + o.thick;
    } else if ([p->kind isEqual:@"count"]) {
        NSString *label = p->rows.count > 1 ? p->rows[1] : nil;
        o.pt = fitted(p->rows[0], ^(CGFloat q) { return even_digits(big(s, q)); }, o.unit * 0.34, W * 0.86);
        o.small = label ? fitted(label, ^(CGFloat q) { return calm(s, q, 600); }, o.unit * 0.076, W * 0.86) : 0;
        o.gap = o.unit * 0.03;
        w = MAX(span_of(p->rows[0], even_digits(big(s, o.pt))), label ? span_of(label, calm(s, o.small, 600)) : 0);
        h = big(s, o.pt).capHeight + o.gap + o.thick + (label ? o.gap + o.small * 1.05 : 0);
    } else if ([p->kind isEqual:@"list"]) {
        CGFloat max = MIN(W * 0.88, o.unit * 1.1);
        o.pad = o.unit * 0.05; o.pt = fitted(p->rows[0], ^(CGFloat q) { return big(s, q); }, o.unit * 0.135, max - 2.4 * o.pad);
        o.small = o.unit * 0.072;
        CGFloat dash = o.unit * 0.06;
        for (NSString *t in items(p)) o.small = MIN(o.small, fitted(t, ^(CGFloat q) { return calm(s, q, 600); }, o.unit * 0.072, max - 2.4 * o.pad - dash));
        o.line = o.small * 1.5;
        w = span_of(p->rows[0], big(s, o.pt));
        for (NSString *t in items(p)) w = MAX(w, span_of(t, calm(s, o.small, 600)) + dash);
        w = MAX(w + 2.4 * o.pad, o.unit * 0.5);
        o.gap = o.unit * 0.035;
        h = o.pad * 2 + big(s, o.pt).capHeight + (p->rows.count > 1 ? o.gap + o.line * items(p).count - (o.line - o.small) * 0.5 : 0);
    } else { // the end card
        o.pt = fitted(p->rows[0], ^(CGFloat q) { return big(s, q); }, o.unit * 0.50, W * 0.84);
        o.small = o.unit * 0.074; o.gap = o.unit * 0.05; o.thick = o.unit * 0.02;
        for (NSUInteger i = 1; i < p->rows.count; i++) o.small = MIN(o.small, fitted(p->rows[i], ^(CGFloat q) { return calm(s, q, 600); }, o.small, W * 0.84));
        o.line = o.small * 1.36;
        w = span_of(p->rows[0], big(s, o.pt));
        for (NSUInteger i = 1; i < p->rows.count; i++) w = MAX(w, span_of(p->rows[i], calm(s, o.small, 600)));
        h = big(s, o.pt).capHeight + o.gap + o.thick + (p->rows.count > 1 ? o.gap * 0.7 + o.line * (p->rows.count - 1) : 0);
    }
    CGFloat edge = [p->kind isEqual:@"behind"] ? 0 : W * 0.04, x = s->x * W - w / 2, y = s->y * H - h / 2;
    if ([p->kind isEqual:@"end"]) x += (W * 0.08 + w / 2) - W / 2; // set from the left, not the middle
    x = MIN(MAX(x, edge), MAX(W - w - edge, edge)); y = MIN(MAX(y, H * 0.02), MAX(H - h - H * 0.02, 0));
    o.box = CGRectMake(x, H - y - h, w, h);
    return o;
}

CGRect be_piece_box(BEPiece *p, CGSize r) {
    CGRect b = place_of(p, r).box;
    return CGRectMake(b.origin.x / r.width, 1 - CGRectGetMaxY(b) / r.height, b.size.width / r.width, b.size.height / r.height);
}

// "$48,200 a year" has a number in it; `share` of the way there it reads "$31,330 a year".
static NSString *counted(NSString *t, double share) {
    NSRange r = [t rangeOfString:@"[0-9][0-9,]*(\\.[0-9]+)?" options:NSRegularExpressionSearch];
    if (r.location == NSNotFound || share >= 1) return t;
    NSString *n = [t substringWithRange:r]; NSRange dot = [n rangeOfString:@"."];
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.numberStyle = NSNumberFormatterDecimalStyle; f.usesGroupingSeparator = [n containsString:@","]; f.groupingSize = 3; f.groupingSeparator = @",";
    f.minimumFractionDigits = f.maximumFractionDigits = dot.location == NSNotFound ? 0 : n.length - dot.location - 1;
    f.roundingMode = NSNumberFormatterRoundDown;
    return [t stringByReplacingCharactersInRange:r withString:[f stringFromNumber:@([[n stringByReplacingOccurrencesOfString:@"," withString:@""] doubleValue] * share)]];
}

static CIImage *behind(BEPiece *p, double in, double left, CGSize r) {
    BEStyle *s = p->style; Place o = place_of(p, r); CGRect b = o.box;
    NSFont *f = big(s, o.pt); CGFloat cap = f.capHeight;
    double gone = p->last ? 0 : in_cubic(1 - left / 0.30), run = out_expo(in / 0.55), off = p->last ? 0 : in_out(1 - left / 0.22);
    CIImage *im = drawn(CGRectInset(b, -o.pt * 0.06, -o.pt * 0.12), ^(CGContextRef g) {
        CGFloat foot = b.origin.y + o.thick + o.gap;
        for (NSUInteger i = 0; i < p->rows.count; i++) {
            // Each line comes up out of the bar, the lowest first, and goes back down into it.
            NSUInteger up = p->rows.count - 1 - i;
            double here = out_expo((in - 0.14 - 0.09 * up) / 0.62) * (1 - gone);
            CGFloat base = foot + o.line * up, x = CGRectGetMidX(b) - span_of(p->rows[i], f) / 2;
            CGContextSaveGState(g);
            CGContextClipToRect(g, CGRectMake(b.origin.x - o.pt, base - o.gap * (up ? 0.5 : 1), b.size.width + 2 * o.pt, cap * 1.5));
            put(g, p->rows[i], f, s->color, x, base - (1 - here) * cap * 1.2);
            CGContextRestoreGState(g);
        }
        bar(g, s->highlight, CGRectMake(b.origin.x + b.size.width * off, b.origin.y, b.size.width * (run - off), o.thick));
    });
    // A slow push keeps it alive while it stands.
    double z = 1 + 0.035 * clip01(in / MAX(p->b - p->a, 0.1)); CGPoint m = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
    im = shaded(im, s->shadow * 0.7, o.pt * 0.05);
    return [im imageByApplyingTransform:CGAffineTransformTranslate(CGAffineTransformScale(CGAffineTransformMakeTranslation(m.x, m.y), z, z), -m.x, -m.y)];
}

double be_item_time(BEPiece *p, NSUInteger i) {
    NSUInteger n = items(p).count;
    return p->marks.count == n && i < n ? p->marks[i].doubleValue : p->a + 0.55 + i * MIN(0.8, MAX(p->b - p->a - 1.3, 0.2) / MAX(n, 1));
}
static double count_for(BEPiece *p) { return MIN(1.15, (p->b - p->a) * 0.5); }
double be_count_time(BEPiece *p) { return 0.08 + count_for(p); }
double be_count_at(BEPiece *p, double share) { return 0.08 - log2(1 - clip01(share) * out_expo(0.72)) / 10 / 0.72 * count_for(p); }

static CIImage *count(BEPiece *p, double in, double left, CGSize r) {
    BEStyle *s = p->style; Place o = place_of(p, r); CGRect b = o.box;
    NSFont *f = even_digits(big(s, o.pt)), *small = o.small > 0 ? calm(s, o.small, 600) : nil;
    double long_ = count_for(p), share = out_expo((in - 0.08) / long_ * 0.72) , gone = p->last ? 0 : in_cubic(1 - left / 0.28);
    if (in > long_ + 0.08) share = 1;
    share = MIN(1, share / out_expo(0.72));
    CGFloat full = span_of(p->rows[0], f), x0 = CGRectGetMidX(b) - full / 2, rule = b.origin.y + (small ? o.small * 1.05 + o.gap : 0);
    CIImage *im = drawn(CGRectInset(b, -o.pt * 0.08, -o.pt * 0.15), ^(CGContextRef g) {
        double here = out_expo(in / 0.4) * (1 - gone);
        CGContextSaveGState(g);
        CGContextClipToRect(g, CGRectMake(b.origin.x - o.pt, rule + o.thick, b.size.width + 2 * o.pt, o.pt * 2));
        NSString *now = counted(p->rows[0], share);
        put(g, now, f, s->color, x0, rule + o.thick + o.gap - (1 - here) * f.capHeight * 1.15);
        CGContextRestoreGState(g);
        double off = p->last ? 0 : in_out(1 - left / 0.22);
        bar(g, s->highlight, CGRectMake(x0 + full * off, rule, full * (MAX(share, 0.02) - off), o.thick));
        if (small) { // drops out from under the bar
            double down = out_expo((in - 0.34) / 0.5) * (1 - gone);
            CGContextSaveGState(g);
            CGContextClipToRect(g, CGRectMake(b.origin.x - o.pt, 0, b.size.width + 2 * o.pt, rule));
            put(g, p->rows[1], small, s->color, CGRectGetMidX(b) - span_of(p->rows[1], small) / 2, b.origin.y + o.small * 0.22 + (1 - down) * o.small * 1.6);
            CGContextRestoreGState(g);
        }
    });
    return shaded(im, s->shadow, o.unit * 0.02);
}

static CIImage *list(BEPiece *p, double in, double left, CGSize r) {
    BEStyle *s = p->style; Place o = place_of(p, r); CGRect b = o.box; NSArray<NSString *> *its = items(p); NSUInteger n = its.count;
    NSFont *f = big(s, o.pt), *small = calm(s, o.small, 600);
    double t = p->a + in;
    CGFloat dash = o.unit * 0.06, first = o.pad * 2 + f.capHeight, tall = 0; // the plate grows as items come
    double times[16], *at = times; if (n > 16) n = 16;
    for (NSUInteger i = 0; i < n; i++) {
        at[i] = be_item_time(p, i);
        tall += out_expo((t - at[i]) / 0.4) * o.line;
    }
    CGFloat h = MIN(first + (n ? MIN(1, tall / o.line) * (o.gap - (o.line - o.small) * 0.5) : 0) + tall, b.size.height), top = CGRectGetMaxY(b);
    double grow = out_expo(in / 0.4), open = in_out((in - 0.06) / 0.42) * (1 - in_out((1 - left / 0.34) * (p->last ? 0 : 1))), gone = p->last ? 0 : in_out(1 - left / 0.2);
    return drawn(CGRectInset(b, -2, -2), ^(CGContextRef g) {
        CGFloat x = b.origin.x, w = b.size.width;
        CGContextSaveGState(g);
        CGContextClipToRect(g, CGRectMake(x, b.origin.y - 2, w * open, b.size.height + 4));
        bar(g, [s->back_color colorWithAlphaComponent:s->back > 0.01 ? MIN(s->back, 1) : 1], CGRectMake(x, top - h, w, h));
        CGFloat tx = x + o.pad * 1.3, base = top - o.pad - f.capHeight;
        double head = out_expo((in - 0.2) / 0.55);
        CGContextSaveGState(g);
        CGContextClipToRect(g, CGRectMake(x, base - f.capHeight * 0.32, w, f.capHeight * 1.7));
        put(g, p->rows[0], f, s->color, tx, base - (1 - head) * f.capHeight * 1.4);
        CGContextRestoreGState(g);
        for (NSUInteger i = 0; i < n; i++) {
            double e = out_expo((t - at[i]) / 0.45);
            if (e <= 0) continue;
            CGFloat y = base - o.gap - o.line * i - o.small * 0.98;
            // The one being said is bright; the ones before it step back.
            double old = i + 1 < n ? clip01((t - at[i + 1]) / 0.25) : 0;
            bar(g, s->highlight, CGRectMake(x + o.thick, y + small.xHeight * 0.5 - o.thick * 0.4, (tx - x - o.thick + dash * 0.62) * e, o.thick * 0.8));
            put(g, its[i], small, [s->color colorWithAlphaComponent:e * (1 - 0.34 * old)], tx + dash + (1 - e) * o.unit * 0.05, y);
        }
        CGContextRestoreGState(g);
        CGFloat bh = h * grow * (1 - gone);
        bar(g, s->highlight, CGRectMake(x, top - bh, o.thick, bh));
    });
}

static CIImage *end_card(BEPiece *p, double in, double left, CGSize r) {
    BEStyle *s = p->style; Place o = place_of(p, r); CGRect b = o.box; CGFloat W = r.width, H = r.height;
    double rise = out_expo(in / 0.34), open = in_out((in - 0.12) / 0.55), shut = p->last ? 0 : in_out(1 - left / 0.45);
    // The bar grows up the left edge, then opens across the whole frame.
    CGFloat x0 = W * shut, x1 = o.thick + (W - o.thick) * open;
    CIImage *panel = [[CIImage imageWithColor:[[CIColor alloc] initWithColor:s->highlight]] imageByCroppingToRect:CGRectMake(x0, 0, MAX(x1 - x0, 0), H * rise)];
    NSColor *ink = luma(s->highlight) > 0.18 ? s->back_color : s->color; // whichever can be read on it
    NSFont *f = big(s, o.pt), *small = calm(s, o.small, 600);
    CIImage *words = drawn(CGRectIntersection(CGRectInset(b, -o.pt * 0.05, -o.pt * 0.25), CGRectMake(x0, 0, MAX(x1 - x0, 1), H)), ^(CGContextRef g) {
        CGFloat rule = CGRectGetMaxY(b) - f.capHeight - o.gap - o.thick;
        double up = out_expo((in - 0.42) / 0.65), run = out_expo((in - 0.34) / 0.6);
        CGContextSaveGState(g);
        CGContextClipToRect(g, CGRectMake(0, rule + o.thick, W, H));
        put(g, p->rows[0], f, ink, b.origin.x, rule + o.thick + o.gap - (1 - up) * f.capHeight * 1.3);
        CGContextRestoreGState(g);
        bar(g, ink, CGRectMake(b.origin.x, rule, MIN(o.unit * 0.22, b.size.width) * run, o.thick));
        CGContextClipToRect(g, CGRectMake(0, 0, W, rule));
        for (NSUInteger i = 1; i < p->rows.count; i++) {
            double down = out_expo((in - 0.56 - 0.08 * i) / 0.6);
            put(g, p->rows[i], small, [ink colorWithAlphaComponent:down], b.origin.x, rule - o.gap * 0.7 - o.line * (i - 1) - o.small + (1 - down) * o.small);
        }
    });
    return words ? [words imageByCompositingOverImage:panel] : panel;
}

CIImage *be_piece(BEPiece *p, double t, CGSize r) {
    if (!p->rows.count) return nil;
    double in = MAX(0, t - p->a), left = MAX(0, p->b - t);
    if ([p->kind isEqual:@"behind"]) return behind(p, in, left, r);
    if ([p->kind isEqual:@"count"]) return count(p, in, left, r);
    if ([p->kind isEqual:@"list"]) return list(p, in, left, r);
    return end_card(p, in, left, r);
}
