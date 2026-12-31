// A storyboard's clip: each still drifting slowly for as long as its shot lasts, one after the other.
// Every shot is a small file of its own, kept, so changing one only makes that one again. A shot
// whose picture isn't drawn yet is a card with its number and what will be seen.
#import "be.h"
#import <CommonCrypto/CommonDigest.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <VideoToolbox/VideoToolbox.h>

#define BOARD_FPS 30
#ifndef KEPT
#define KEPT 1e9 // bytes of made shots and clips to keep
#endif

static _Atomic int board_state; // 0 idle, 1 working, 2 done, 3 failed
static _Atomic uint64_t board_gen;
static NSString *board_path;

static NSString *hashed(NSString *s) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(d.bytes, (CC_LONG)d.length, h);
    NSMutableString *out = [NSMutableString string];
    for (int i = 0; i < 16; i++) [out appendFormat:@"%02x", h[i]];
    return out;
}
static NSString *board_dir(void) {
    NSString *d = [be_cache_dir() stringByAppendingPathComponent:@"boards"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

static void draw_text(CGContextRef g, NSString *s, NSFont *f, NSColor *c, CGRect box) {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.lineHeightMultiple = 1.12;
    NSAttributedString *a = [[NSAttributedString alloc] initWithString:s attributes:@{NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: p}];
    CTFramesetterRef fs = CTFramesetterCreateWithAttributedString((CFAttributedStringRef)a);
    CGPathRef path = CGPathCreateWithRect(box, NULL);
    CTFrameRef fr = CTFramesetterCreateFrame(fs, CFRangeMake(0, 0), path, NULL);
    CTFrameDraw(fr, g);
    CFRelease(fr); CGPathRelease(path); CFRelease(fs);
}
// The card that stands in for a picture.
static CGImageRef blank_card(int w, int h, int n, NSString *name, NSString *see) CF_RETURNS_RETAINED {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef g = CGBitmapContextCreate(NULL, w, h, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    double s = MIN(w, h), m = s * 0.09;
    // A slightly different blue for each, so a cut between two cards shows.
    double k = (n % 2) * 0.03;
    CGContextSetRGBFillColor(g, 0.105 + k, 0.11 + k, 0.16 + k, 1); CGContextFillRect(g, CGRectMake(0, 0, w, h));
    CGContextSetRGBStrokeColor(g, 0.42, 0.54, 0.99, 0.45); CGContextSetLineWidth(g, s * 0.004);
    CGFloat dash[2] = {s * 0.02, s * 0.014}; CGContextSetLineDash(g, 0, dash, 2);
    CGContextStrokeRect(g, CGRectInset(CGRectMake(0, 0, w, h), m * 0.45, m * 0.45));
    double top = h - m;
    draw_text(g, [NSString stringWithFormat:@"%d", n], [NSFont systemFontOfSize:s * 0.15 weight:NSFontWeightBold], [NSColor colorWithSRGBRed:0.42 green:0.54 blue:0.99 alpha:1], CGRectMake(m, top - s * 0.2, w - 2 * m, s * 0.2));
    top -= s * 0.21;
    draw_text(g, name, [NSFont systemFontOfSize:s * 0.055 weight:NSFontWeightSemibold], NSColor.whiteColor, CGRectMake(m, top - s * 0.085, w - 2 * m, s * 0.085));
    top -= s * 0.1;
    double low = h * 0.2; // captions go there
    if (top > low) draw_text(g, see, [NSFont systemFontOfSize:s * 0.04], [NSColor colorWithWhite:0.78 alpha:1], CGRectMake(m, low, MIN(w - 2 * m, s * 1.3), top - low));
    CGImageRef im = CGBitmapContextCreateImage(g);
    CGContextRelease(g); CGColorSpaceRelease(cs);
    return im;
}

static CGImageRef load_picture(NSString *file, int most) CF_RETURNS_RETAINED {
    CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:file], NULL);
    if (!s) return NULL;
    CGImageRef im = CGImageSourceCreateThumbnailAtIndex(s, 0, (__bridge CFDictionaryRef)@{
        (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
        (id)kCGImageSourceThumbnailMaxPixelSize: @(most), (id)kCGImageSourceShouldCacheImmediately: @YES});
    CFRelease(s);
    return im;
}

// The first shot's picture, or its card.
CGImageRef be_board_still(NSString *board) {
    NSData *raw = [NSData dataWithContentsOfFile:board];
    NSDictionary *d = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil, *plan = [d isKindOfClass:NSDictionary.class] ? d[@"plan"] : nil;
    NSArray<NSDictionary *> *shots = [plan isKindOfClass:NSDictionary.class] ? plan[@"shots"] : nil;
    if (![shots isKindOfClass:NSArray.class] || !shots.count || ![shots[0] isKindOfClass:NSDictionary.class]) return NULL;
    for (NSDictionary *s in shots) {
        NSString *art = [s isKindOfClass:NSDictionary.class] ? s[@"art"] : nil;
        CGImageRef im = [art isKindOfClass:NSString.class] ? load_picture([board.stringByDeletingLastPathComponent stringByAppendingPathComponent:art.lastPathComponent], 1600) : NULL;
        if (im) return im;
    }
    NSString *name = shots[0][@"name"], *see = shots[0][@"see"];
    return blank_card(600, 800, 1, [name isKindOfClass:NSString.class] ? name : @"", [see isKindOfClass:NSString.class] ? see : @"");
}

// Writes one shot. The drift is worked out here, so it never jumps when the shot's length changes.
static NSString *write_shot(NSURL *to, CGImageRef im, int w, int h, int frames, NSString *glide, uint64_t gen) {
    NSError *err = nil;
    AVAssetWriter *wr = [AVAssetWriter assetWriterWithURL:to fileType:AVFileTypeMPEG4 error:&err];
    if (!wr) return err.localizedDescription;
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @(w), AVVideoHeightKey: @(h),
        AVVideoColorPropertiesKey: @{AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2},
        AVVideoCompressionPropertiesKey: @{AVVideoAverageBitRateKey: @(20000000), AVVideoMaxKeyFrameIntervalKey: @(BOARD_FPS), AVVideoAllowFrameReorderingKey: @NO, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel}}];
    in.expectsMediaDataInRealTime = NO; in.mediaTimeScale = 30000;
    wr.movieTimeScale = 30000;
    AVAssetWriterInputPixelBufferAdaptor *ad = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in sourcePixelBufferAttributes:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @(w), (id)kCVPixelBufferHeightKey: @(h),
        (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES}];
    [wr addInput:in];
    if (![wr startWriting]) return wr.error.localizedDescription;
    [wr startSessionAtSourceTime:kCMTimeZero];
    static CIContext *ci; static dispatch_once_t once;
    dispatch_once(&once, ^{ ci = [CIContext contextWithOptions:@{kCIContextWorkingFormat: @(kCIFormatRGBAh), kCIContextCacheIntermediates: @NO}]; });
    // Sized once a little larger than it will ever be shown, so each frame is a small, cheap change.
    double iw = CGImageGetWidth(im), ih = CGImageGetHeight(im), fill = MAX(w / iw, h / ih) * 1.1;
    CIImage *src = [[CIImage imageWithCGImage:im] imageByApplyingTransform:CGAffineTransformMakeScale(fill, fill) highQualityDownsample:YES];
    size_t bw = (size_t)ceil(iw * fill), bh = (size_t)ceil(ih * fill);
    CVPixelBufferRef big = be_pixels(bw, bh);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    [ci render:src toCVPixelBuffer:big bounds:CGRectMake(0, 0, bw, bh) colorSpace:cs];
    CIImage *base = [CIImage imageWithCVPixelBuffer:big options:@{kCIImageColorSpace: (__bridge id)cs}];
    BOOL still = [glide isEqual:@"still"], out = [glide isEqual:@"out"], left = [glide isEqual:@"left"], right = [glide isEqual:@"right"];
    NSString *why = nil;
    for (int i = 0; i < frames && !why; i++) @autoreleasepool {
        if (gen != board_gen) { why = @"stopped"; break; }
        while (!in.readyForMoreMediaData && wr.status == AVAssetWriterStatusWriting) usleep(300);
        double u = frames > 1 ? (double)i / (frames - 1) : 0;
        double z = still ? 1 : left || right ? 1.08 : out ? 1.08 - 0.08 * u : 1 + 0.08 * u, k = z / 1.1;
        double pw = bw * k, ph = bh * k, room = pw - w, x = -room / 2, y = (h - ph) / 2;
        // Sideways it stays inside the picture, however wide that is.
        double way = MIN(room, w * 0.08) / 2;
        if (left) x += way - 2 * way * (1 - u); else if (right) x += way - 2 * way * u;
        CIImage *f = [[base imageByClampingToExtent] imageByApplyingTransform:CGAffineTransformMake(k, 0, 0, k, x, y)];
        CVPixelBufferRef px = NULL;
        CVPixelBufferPoolCreatePixelBuffer(NULL, ad.pixelBufferPool, &px);
        if (!px) { why = wr.error.localizedDescription ?: @"There isn't enough memory for the storyboard."; break; }
        [ci render:f toCVPixelBuffer:px bounds:CGRectMake(0, 0, w, h) colorSpace:cs];
        CVBufferSetAttachment(px, kCVImageBufferCGColorSpaceKey, cs, kCVAttachmentMode_ShouldPropagate);
        if (![ad appendPixelBuffer:px withPresentationTime:CMTimeMake((int64_t)i * 1000, 30000)]) why = wr.error.localizedDescription ?: @"A shot couldn't be written.";
        CVPixelBufferRelease(px);
    }
    CGColorSpaceRelease(cs); CVPixelBufferRelease(big);
    if (why) { [wr cancelWriting]; return why; }
    [wr endSessionAtSourceTime:CMTimeMake((int64_t)frames * 1000, 30000)];
    [in markAsFinished];
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [wr finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(sem); }];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return wr.status == AVAssetWriterStatusCompleted ? nil : wr.error.localizedDescription ?: @"A shot couldn't be written.";
}

// The shots' files one after the other, copied as they are.
static NSString *join_shots(NSArray<NSURL *> *parts, NSArray<NSNumber *> *frames, NSURL *to) {
    AVMutableComposition *c = [AVMutableComposition composition];
    AVMutableCompositionTrack *t = [c addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
    CMTime at = kCMTimeZero;
    for (NSUInteger i = 0; i < parts.count; i++) {
        AVURLAsset *a = [AVURLAsset URLAssetWithURL:parts[i] options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        AVAssetTrack *v = [a tracksWithMediaType:AVMediaTypeVideo].firstObject;
#pragma clang diagnostic pop
        NSError *e = nil;
        CMTime d = CMTimeMake(frames[i].longLongValue * 1000, 30000);
        if (!v || ![t insertTimeRange:CMTimeRangeMake(kCMTimeZero, d) ofTrack:v atTime:at error:&e]) return e.localizedDescription ?: @"A shot couldn't be read back.";
        at = CMTimeAdd(at, d);
    }
    AVAssetExportSession *x = [AVAssetExportSession exportSessionWithAsset:c presetName:AVAssetExportPresetPassthrough];
    __block NSString *why = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    x.outputURL = to; x.outputFileType = AVFileTypeQuickTimeMovie;
    [x exportAsynchronouslyWithCompletionHandler:^{ if (x.status != AVAssetExportSessionStatusCompleted) why = x.error.localizedDescription ?: @"The storyboard couldn't be put together."; dispatch_semaphore_signal(sem); }];
#pragma clang diagnostic pop
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return why;
}

// Clears out the files used longest ago once there is too much.
static void prune(NSSet<NSString *> *keep) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray<NSURLResourceKey> *keys = @[NSURLContentModificationDateKey, NSURLFileSizeKey];
    NSMutableArray<NSDictionary *> *all = [NSMutableArray array];
    double size = 0;
    for (NSURL *u in [fm contentsOfDirectoryAtURL:[NSURL fileURLWithPath:board_dir()] includingPropertiesForKeys:keys options:0 error:nil]) {
        NSDictionary *d = [u resourceValuesForKeys:keys error:nil];
        size += [d[NSURLFileSizeKey] doubleValue];
        [all addObject:@{@"url": u, @"size": d[NSURLFileSizeKey] ?: @0, @"used": d[NSURLContentModificationDateKey] ?: NSDate.distantPast}];
    }
    [all sortUsingComparator:^(NSDictionary *a, NSDictionary *b) { return [(NSDate *)a[@"used"] compare:b[@"used"]]; }];
    for (NSDictionary *d in all) {
        if (size <= KEPT) return;
        if (![keep containsObject:[d[@"url"] lastPathComponent]] && [fm removeItemAtURL:d[@"url"] error:nil]) size -= [d[@"size"] doubleValue];
    }
}

// Makes the clip of {w, h, shots: [{file, secs, glide, n, name, see}]}. A newer call replaces this one.
void be_board(const uint8_t *json, size_t len) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:len] options:0 error:nil];
        uint64_t gen = ++board_gen;
        board_state = 1;
        static dispatch_queue_t q; static dispatch_once_t once;
        dispatch_once(&once, ^{ q = dispatch_queue_create("bloodeditor.board", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0)); });
        dispatch_async(q, ^{ @autoreleasepool {
            if (gen != board_gen) return;
            NSFileManager *fm = NSFileManager.defaultManager;
            NSString *dir = board_dir();
            int w = (int)be_num(d[@"w"], 0), h = (int)be_num(d[@"h"], 0);
            NSArray<NSDictionary *> *shots = d[@"shots"];
            NSMutableArray<NSURL *> *parts = [NSMutableArray array]; NSMutableArray<NSNumber *> *lens = [NSMutableArray array];
            NSMutableArray<NSString *> *names = [NSMutableArray array]; NSMutableSet *keep = [NSMutableSet set];
            __block NSString *why = w < 16 || h < 16 || !shots.count ? @"The storyboard is empty." : nil;
            for (NSDictionary *s in shots) {
                BOOL drawn = [fm isReadableFileAtPath:s[@"file"]];
                int frames = MAX(1, (int)lround(be_num(s[@"secs"], 1) * BOARD_FPS));
                NSString *of = drawn ? [NSString stringWithFormat:@"%@|%@", be_clip_key(s[@"file"]), s[@"glide"]] : [NSString stringWithFormat:@"card|%@|%@|%@", s[@"n"], s[@"name"], s[@"see"]];
                NSString *name = [hashed([NSString stringWithFormat:@"1|%dx%d|%d|%@", w, h, frames, of]) stringByAppendingString:@".mp4"];
                [parts addObject:[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:name]]]; [lens addObject:@(frames)]; [names addObject:name]; [keep addObject:name];
            }
            NSString *whole = [hashed([names componentsJoinedByString:@"|"]) stringByAppendingString:@".mov"];
            NSURL *to = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:whole]];
            [keep addObject:whole];
            if (!why && ![fm fileExistsAtPath:to.path]) {
                NSURL *(^tmp)(NSString *) = ^(NSString *ext) { return [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@".%@.%@", NSUUID.UUID.UUIDString, ext]]]; };
                NSObject *lock = [NSObject new];
                // The same shot twice in one list is made once.
                NSMutableIndexSet *todo = [NSMutableIndexSet indexSet]; NSMutableSet *seen = [NSMutableSet set];
                for (NSUInteger i = 0; i < parts.count; i++) if (![seen containsObject:names[i]] && ![fm fileExistsAtPath:parts[i].path]) { [todo addIndex:i]; [seen addObject:names[i]]; }
                NSMutableArray<NSNumber *> *list = [NSMutableArray array];
                [todo enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { [list addObject:@(i)]; }];
                NSOperationQueue *work = [NSOperationQueue new]; work.maxConcurrentOperationCount = 3;
                for (NSNumber *n in list) [work addOperationWithBlock:^{ @autoreleasepool {
                    @synchronized(lock) { if (why) return; }
                    NSDictionary *s = shots[n.unsignedIntegerValue];
                    CGImageRef im = [fm isReadableFileAtPath:s[@"file"]] ? load_picture(s[@"file"], 3840) : NULL;
                    NSString *glide = im ? s[@"glide"] : @"still";
                    if (!im) im = blank_card(w, h, [s[@"n"] intValue], s[@"name"], s[@"see"]);
                    NSURL *t = tmp(@"mp4");
                    NSString *bad = im ? write_shot(t, im, w, h, lens[n.unsignedIntegerValue].intValue, glide, gen) : @"A picture couldn't be read.";
                    if (im) CGImageRelease(im);
                    if (!bad && ![fm moveItemAtURL:t toURL:parts[n.unsignedIntegerValue] error:nil] && ![fm fileExistsAtPath:parts[n.unsignedIntegerValue].path]) bad = @"The storyboard couldn't be saved. Is the disk full?";
                    [fm removeItemAtURL:t error:nil];
                    if (bad) @synchronized(lock) { if (!why) why = bad; }
                }}];
                [work waitUntilAllOperationsAreFinished];
                if (!why && gen == board_gen) {
                    NSURL *t = tmp(@"mov");
                    why = join_shots(parts, lens, t);
                    if (!why && ![fm moveItemAtURL:t toURL:to error:nil] && ![fm fileExistsAtPath:to.path]) why = @"The storyboard couldn't be saved. Is the disk full?";
                    [fm removeItemAtURL:t error:nil];
                }
                // A shot that was used again counts as new.
                for (NSURL *u in parts) [fm setAttributes:@{NSFileModificationDate: NSDate.date} ofItemAtPath:u.path error:nil];
                prune(keep);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gen != board_gen) return;
                if (why) { be_set_error(why); board_state = 3; } else { board_path = to.path; board_state = 2; }
            });
        }});
    }
}
int32_t be_board_state(void) { return board_state; }
uint64_t be_board_path(uint8_t *out, size_t cap) { @autoreleasepool { return be_copy(board_path ?: @"", out, cap); } }

// MARK: The media panel

#define CARD_W 320
#define CARD_H 200
static NSMutableArray<NSArray *> *cards; // [path, pixels, width, height], only touched on the main thread

// Makes a picture of a video or picture file for the window. At 0 by 0 it is a card, where a tall one is
// shown whole, on black. Any other size is filled, as it would be in the video.
void be_card(const uint8_t *path, size_t n, int32_t w, int32_t h) {
    @autoreleasepool {
        static dispatch_queue_t q; static dispatch_once_t once;
        dispatch_once(&once, ^{ q = dispatch_queue_create("bloodeditor.cards", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0)); cards = [NSMutableArray array]; });
        NSString *p = be_str(path, n);
        BOOL big = w > 0 && h > 0;
        size_t W = big ? w : CARD_W, H = big ? h : CARD_H;
        dispatch_async(q, ^{ @autoreleasepool {
            CGImageRef im = NULL;
            UTType *type = [UTType typeWithFilenameExtension:p.pathExtension];
            if ([type conformsToType:UTTypeImage]) im = load_picture(p, big ? 2400 : 700);
            else {
                AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p] options:nil]];
                g.appliesPreferredTrackTransform = YES; g.maximumSize = CGSizeMake(700, 700);
                im = be_picture(g, 1);
            }
            if (!im) return;
            NSMutableData *px = [NSMutableData dataWithLength:W * H * 4];
            CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGContextRef c = CGBitmapContextCreate(px.mutableBytes, W, H, 8, W * 4, cs, (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
            CGColorSpaceRelease(cs);
            CGFloat iw = CGImageGetWidth(im), ih = CGImageGetHeight(im), k = ih > iw && !big ? H / ih : MAX(W / iw, H / ih);
            CGContextSetInterpolationQuality(c, kCGInterpolationHigh);
            CGContextSetRGBFillColor(c, 0, 0, 0, 1); CGContextFillRect(c, CGRectMake(0, 0, W, H));
            CGContextDrawImage(c, CGRectMake((W - iw * k) / 2, (H - ih * k) / 2, iw * k, ih * k), im);
            CGContextRelease(c); CGImageRelease(im);
            uint8_t *b = px.mutableBytes;
            for (size_t i = 3; i < px.length; i += 4) b[i] = 255;
            dispatch_async(dispatch_get_main_queue(), ^{ [cards addObject:@[p, px, @(W), @(H)]]; });
        }});
    }
}
uint64_t be_card_next(uint8_t *out, size_t cap) { @autoreleasepool { return cards.count ? be_copy(cards[0][0], out, cap) : 0; } }
uint64_t be_card_size(void) { return cards.count ? [cards[0][2] unsignedLongLongValue] << 32 | [cards[0][3] unsignedLongLongValue] : 0; }
int32_t be_card_take(uint8_t *out, size_t cap) {
    @autoreleasepool {
        if (!cards.count) return 0;
        NSData *px = cards[0][1];
        BOOL ok = cap >= px.length;
        if (ok) memcpy(out, px.bytes, px.length);
        [cards removeObjectAtIndex:0];
        return ok;
    }
}

// Copies any kind of picture to `to` as a PNG, the right way up. Returns 0 when it is there.
int32_t be_keep_picture(const uint8_t *from, size_t n, const uint8_t *to, size_t m) {
    @autoreleasepool {
        // Pictures never replace one another.
        if ([NSFileManager.defaultManager fileExistsAtPath:be_str(to, m)]) return -3;
        CGImageRef im = load_picture(be_str(from, n), 3840);
        if (!im) return -1;
        NSMutableData *data = [NSMutableData data];
        CGImageDestinationRef d = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)data, (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
        CGImageDestinationAddImage(d, im, NULL);
        BOOL ok = CGImageDestinationFinalize(d);
        CFRelease(d); CGImageRelease(im);
        return ok && [data writeToFile:be_str(to, m) options:NSDataWritingAtomic error:nil] ? 0 : -2;
    }
}
