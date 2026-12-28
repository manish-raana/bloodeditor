// Pictures for the window: the timeline's filmstrip and sound, library pictures and caption samples.
// Only what is on screen is drawn, from frames and loudness that are kept.
#import "be.h"

#define THUMB_W 300
#define THUMB_H 400
#define SLOTS 65

CVPixelBufferRef be_pixels(size_t w, size_t h) {
    CVPixelBufferRef p = NULL;
    CVPixelBufferCreate(NULL, w, h, kCVPixelFormatType_32BGRA, (__bridge CFDictionaryRef)@{
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES}, &p);
    return p;
}
CGContextRef be_pixels_context(CVPixelBufferRef px) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef g = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(px), CVPixelBufferGetWidth(px), CVPixelBufferGetHeight(px), 8, CVPixelBufferGetBytesPerRow(px), cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(cs);
    return g;
}

typedef struct { double a, b, at; } Piece;
static NSData *pieces;
static struct { double from, pps; int w, vh, ah, muted; } view;
static BOOL dirty; static double drawn_at;
static CVPixelBufferRef strip_buf, wave_buf; static BOOL strip_new, wave_new;

static NSCache<NSString *, id> *frames(void) {
    static NSCache *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; c.countLimit = 900; });
    return c;
}
static NSMutableOrderedSet<NSNumber *> *wanted; static BOOL fetching;

// Reads the frames still missing, nearest to what is on screen first; scrolling away drops the rest.
static void fetch(void) {
    BEClip *c = be_clip();
    if (fetching || !wanted.count || !c) return;
    fetching = YES;
    NSNumber *t = wanted.firstObject; [wanted removeObjectAtIndex:0];
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("bloodeditor.frames", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
    static AVAssetImageGenerator *g; static __weak BEClip *of;
    if (of != c || !g) {
        g = [AVAssetImageGenerator assetImageGeneratorWithAsset:c.asset];
        g.appliesPreferredTrackTransform = YES; g.maximumSize = CGSizeMake(0, 160);
        g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = CMTimeMakeWithSeconds(0.12, 600);
        of = c;
    }
    AVAssetImageGenerator *gen = g;
    dispatch_async(q, ^{ @autoreleasepool {
        CGImageRef im = be_picture(gen, MIN(t.doubleValue, c.duration - 0.05));
        dispatch_async(dispatch_get_main_queue(), ^{
            fetching = NO;
            [frames() setObject:im ? (__bridge_transfer id)im : (id)NSNull.null forKey:[NSString stringWithFormat:@"%p|%@", c, t]];
            dirty = YES;
            fetch();
        });
    }});
}

static void draw_strip(void) {
    BEClip *c = be_clip();
    int W = view.w * 2, H = view.vh * 2;
    CVPixelBufferRef px = be_pixels(W, H);
    if (!px) return;
    CVPixelBufferLockBaseAddress(px, 0);
    CGContextRef g = be_pixels_context(px);
    CGContextClearRect(g, CGRectMake(0, 0, W, H));
    double cell = MAX(view.vh * c.size.width / c.size.height, 16); // points
    double q = exp2(floor(log2(cell / view.pps))); // seconds between kept frames at this zoom
    const Piece *ps = pieces.bytes; NSUInteger n = pieces.length / sizeof(Piece);
    [wanted removeAllObjects];
    for (NSUInteger i = 0; i < n; i++) {
        double x0 = (ps[i].at - view.from) * view.pps, x1 = x0 + (ps[i].b - ps[i].a) * view.pps;
        if (x1 < 0 || x0 > view.w) continue;
        CGContextSaveGState(g);
        CGRect r = CGRectMake(x0 * 2 + (i ? 1 : 0), 0, MAX((x1 - x0) * 2 - 2, 2), H);
        CGFloat rad = MIN(8, r.size.width / 2);
        CGPathRef path = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
        CGContextAddPath(g, path); CGContextClip(g); CGPathRelease(path);
        CGContextSetRGBFillColor(g, 0.165, 0.165, 0.18, 1); CGContextFillRect(g, r);
        for (int k = MAX(0, (int)floor(-x0 / cell)); x0 + k * cell < MIN(x1, view.w); k++) {
            double src = ps[i].a + (k + 0.5) * cell / view.pps, key = round(MIN(src, ps[i].b) / q) * q;
            id im = [frames() objectForKey:[NSString stringWithFormat:@"%p|%@", c, @(key)]];
            if (!im) {
                [wanted addObject:@(key)];
                // Until it arrives, the nearest frame kept from another zoom.
                for (int up = 1; up <= 5 && !im; up++) { double qq = q * (1 << up); im = [frames() objectForKey:[NSString stringWithFormat:@"%p|%@", c, @(round(key / qq) * qq)]]; }
            }
            if (!im || im == NSNull.null) continue;
            CGContextDrawImage(g, CGRectMake((x0 + k * cell) * 2, 0, cell * 2 + 0.5, H), (__bridge CGImageRef)im);
        }
        CGContextRestoreGState(g);
    }
    CGContextRelease(g);
    CVPixelBufferUnlockBaseAddress(px, 0);
    if (strip_buf) CVPixelBufferRelease(strip_buf);
    strip_buf = px; strip_new = YES;
    fetch();
}

static void draw_wave(void) {
    BEClip *c = be_clip();
    int W = view.w * 2, H = view.ah * 2;
    CVPixelBufferRef px = be_pixels(W, H);
    if (!px) return;
    CVPixelBufferLockBaseAddress(px, 0);
    CGContextRef g = be_pixels_context(px);
    CGContextClearRect(g, CGRectMake(0, 0, W, H));
    const float *env = c.envelope.bytes; NSInteger count = c.envelope.length / 4;
    static NSData *of; static float top;
    if (of != c.envelope) { of = c.envelope; top = -60; for (NSInteger i = 0; i < count; i++) top = MAX(top, env[i]); }
    const Piece *ps = pieces.bytes; NSUInteger n = pieces.length / sizeof(Piece);
    double step = 3; // points per bar
    for (NSUInteger i = 0; i < n; i++) {
        double x0 = (ps[i].at - view.from) * view.pps, x1 = x0 + (ps[i].b - ps[i].a) * view.pps;
        if (x1 < 0 || x0 > view.w) continue;
        CGRect r = CGRectMake(x0 * 2 + (i ? 1 : 0), 0, MAX((x1 - x0) * 2 - 2, 2), H);
        CGFloat rad = MIN(8, r.size.width / 2);
        CGPathRef path = CGPathCreateWithRoundedRect(r, rad, rad, NULL);
        CGContextSaveGState(g);
        CGContextAddPath(g, path); CGContextClip(g); CGPathRelease(path);
        if (view.muted) CGContextSetRGBFillColor(g, 0.14, 0.14, 0.155, 1); else CGContextSetRGBFillColor(g, 0.133, 0.161, 0.212, 1);
        CGContextFillRect(g, r);
        if (view.muted) CGContextSetRGBFillColor(g, 0.33, 0.33, 0.36, 1); else CGContextSetRGBFillColor(g, 0.455, 0.608, 0.859, 1);
        // Bars sit on a grid fixed to the clip, so they don't shimmer while scrolling.
        double per = step / view.pps;
        for (NSInteger b = MAX(0, (NSInteger)floor(-x0 / step)); x0 + b * step < MIN(x1, view.w); b++) {
            double s0 = ps[i].a + b * per, s1 = s0 + per;
            float db = -120;
            for (NSInteger k = MAX(0, (NSInteger)(s0 / 0.02)); k <= (NSInteger)(s1 / 0.02) && k < count; k++) db = MAX(db, env[k]);
            double v = MIN(MAX((db - top + 45) / 45, 0.03), 1), h = v * (H - 12);
            CGContextFillRect(g, CGRectMake((x0 + b * step) * 2 + 1, (H - h) / 2, 4, h));
        }
        CGContextRestoreGState(g);
    }
    CGContextRelease(g);
    CVPixelBufferUnlockBaseAddress(px, 0);
    if (wave_buf) CVPixelBufferRelease(wave_buf);
    wave_buf = px; wave_new = YES;
}

// The clips on the timeline (a, b and at for each), then the part of it that is on screen: `from`
// seconds at the left edge, `pps` points per second, and the tracks' sizes in points.
void be_timeline(const double *list, size_t n, double from, double pps, double w, double vh, double ah, int32_t muted) {
    @autoreleasepool {
        if (!be_clip() || w < 8 || vh < 8 || ah < 8 || pps <= 0) return;
        if (!wanted) wanted = [NSMutableOrderedSet orderedSet];
        pieces = [NSData dataWithBytes:list length:n * 8];
        view.from = from; view.pps = pps; view.w = (int)w; view.vh = (int)vh; view.ah = (int)ah; view.muted = muted;
        draw_strip(); draw_wave();
        dirty = NO; drawn_at = CACurrentMediaTime();
    }
}
uint64_t be_strip(void) {
    @autoreleasepool {
        if (dirty && be_clip() && CACurrentMediaTime() - drawn_at > 0.1) { dirty = NO; drawn_at = CACurrentMediaTime(); draw_strip(); }
        if (!strip_new) return 0;
        strip_new = NO;
        return (uint64_t)(uintptr_t)strip_buf;
    }
}
uint64_t be_wave(void) { if (!wave_new) return 0; wave_new = NO; return (uint64_t)(uintptr_t)wave_buf; }
int32_t be_strip_busy(void) { return fetching || dirty; }

// MARK: Slots

static CVPixelBufferRef thumb_buf[SLOTS], thumb_next[SLOTS];
static void put_slot(int32_t slot, CGImageRef im, size_t w, size_t h) {
    CVPixelBufferRef px = be_pixels(w, h);
    if (px) {
        CVPixelBufferLockBaseAddress(px, 0);
        CGContextRef c = be_pixels_context(px);
        CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
        CGFloat iw = CGImageGetWidth(im), ih = CGImageGetHeight(im), k = MAX(w / iw, h / ih);
        CGContextDrawImage(c, CGRectMake((w - iw * k) / 2, (h - ih * k) / 2, iw * k, ih * k), im);
        CGContextRelease(c);
        CVPixelBufferUnlockBaseAddress(px, 0);
    }
    CGImageRelease(im);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (thumb_next[slot]) CVPixelBufferRelease(thumb_next[slot]);
        thumb_next[slot] = px;
    });
}

// Makes a picture of the clip for image slot `slot`. be_thumb_ready says when it can be shown.
void be_thumb(int32_t slot, const uint8_t *path, size_t n) {
    if (slot < 1 || slot >= SLOTS) return;
    @autoreleasepool {
        static dispatch_queue_t q; static dispatch_once_t once;
        dispatch_once(&once, ^{ q = dispatch_queue_create("bloodeditor.thumbs", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); });
        NSString *p = be_str(path, n);
        dispatch_async(q, ^{ @autoreleasepool {
            AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p] options:nil]];
            g.appliesPreferredTrackTransform = YES;
            g.maximumSize = CGSizeMake(720, 720);
            CGImageRef im = be_picture(g, 1);
            if (im) put_slot(slot, im, THUMB_W, THUMB_H);
        }});
    }
}
// Draws a sample of a caption style for image slot `slot`.
void be_sample(int32_t slot, const uint8_t *json, size_t n) {
    if (slot < 1 || slot >= SLOTS) return;
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:nil];
        if ([d isKindOfClass:NSDictionary.class]) put_slot(slot, [BEText sample:d size:CGSizeMake(288, 144)], 288, 144);
    }
}
int32_t be_thumb_ready(void) {
    for (int32_t i = 1; i < SLOTS; i++) if (thumb_next[i]) return i;
    return 0;
}
uint64_t be_thumb_take(int32_t slot) {
    if (slot < 1 || slot >= SLOTS || !thumb_next[slot]) return 0;
    if (thumb_buf[slot]) CVPixelBufferRelease(thumb_buf[slot]);
    thumb_buf[slot] = thumb_next[slot]; thumb_next[slot] = NULL;
    return (uint64_t)(uintptr_t)thumb_buf[slot];
}
