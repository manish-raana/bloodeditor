// Builds an edit and plays it. Preview and export are built by the same function, so what you see is
// what you get.
#import "be.h"
#import <Vision/Vision.h>

@implementation BELook
@end
@implementation BEEdit
@end

static CGSize render_size(BEClip *c, double shape, double max_short) {
    double w = c.size.width, h = c.size.height, sh = MIN(w, h);
    if (shape <= 0) { double k = MIN(1.0, max_short / sh); return CGSizeMake(2 * floor(w * k / 2), 2 * floor(h * k / 2)); }
    double s = MIN(max_short, MAX(sh, 1080));
    double W = shape >= 1 ? s * shape : s, H = shape >= 1 ? s : s / shape;
    return CGSizeMake(2 * round(W / 2), 2 * round(H / 2));
}

static BELook *look_of(NSDictionary *d, CGSize render) {
    BELook *k = [BELook new];
    NSMutableData *segs = [NSMutableData data];
    double at = 0, end = -1;
    for (NSArray *s in d[@"segs"]) {
        double a = be_num(s[0], 0), b = be_num(s[1], 0);
        if (b - a <= 0) continue;
        Seg o = { at, at + b - a, MIN(MAX(be_num(s[2], 1), 1), 4), be_num(s[3], 0.5), be_num(s[4], 0.5), fabs(a - end) < 1e-4 };
        at = o.b; end = b;
        [segs appendBytes:&o length:sizeof o];
    }
    k.segs = segs;
    k.text = [[BEText alloc] initWithEdit:d render:render];
    NSArray *f = d[@"frame"];
    k.fx = f.count == 2 ? be_num(f[0], 0.5) : 0.5; k.fy = f.count == 2 ? be_num(f[1], 0.5) : 0.5;
    k.fit = [d[@"fit"] boolValue];
    return k;
}

// The kept stretches of clip as [a, b] pairs; pieces that only differ in framing are one stretch.
static NSArray<NSArray<NSNumber *> *> *stretches(NSDictionary *d, BEClip *c) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *s in d[@"segs"]) {
        double a = MAX(0, be_num(s[0], 0)), b = MIN(c.duration, be_num(s[1], 0));
        if (b - a <= 0) continue;
        NSArray *last = out.lastObject;
        if (last && fabs([last[1] doubleValue] - a) < 1e-4) out[out.count - 1] = @[last[0], @(b)]; else [out addObject:@[@(a), @(b)]];
    }
    return out;
}

static BOOL evened(NSDictionary *d) { return be_num(d[@"even"], 0) < 0; } // its target loudness, or 0

static NSString *shape_of(NSDictionary *d, BEClip *c, CGSize render) {
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@|%.0fx%.0f|%d%d%d|%@", c.asset.URL.path, render.width, render.height, [d[@"clean"] boolValue], evened(d), evened(d) && [d[@"low"] boolValue], d[@"music"]];
    for (NSArray *r in stretches(d, c)) [s appendFormat:@"|%.5f-%.5f", [r[0] doubleValue], [r[1] doubleValue]];
    return s;
}

// Which motion sounds an edit has and when, so a change to them is noticed.
static NSString *hits_of(BELook *k) {
    NSMutableString *s = [NSMutableString string];
    for (BEPiece *p in k.text.pieces) {
        if (p->quiet) continue;
        [s appendFormat:@"|%@ %.3f-%.3f %d %@", p->kind, p->a, p->b, p->last, [p->kind isEqual:@"count"] ? p->rows.firstObject : @(p->rows.count)];
        if ([p->kind isEqual:@"list"]) for (NSNumber *m in p->marks) [s appendFormat:@" %.3f", m.doubleValue];
    }
    return s;
}

// Sets how the speech sounds and how loud everything is. The mix is made anew only when a volume
// changed; the rest reaches the filter that is already running. True when there is a new mix.
static BOOL set_sound(NSDictionary *d, BEEdit *e, NSArray *list, BEClip *c) {
    double vol = be_num(d[@"volume"], 1), lift = 0;
    BOOL low = [d[@"low"] boolValue], voice = e.clean != nil;
    BEToneState *s = [BEToneState new];
    s.strength = voice ? MIN(MAX(be_num(d[@"strength"], 1), 0), 1) : 0; s.low = low;
    if (e.speech && evened(d)) {
        // Music and motion sounds are added on top, so they get some room.
        NSData *l = be_levels(c, voice, low);
        if (l) s.gain = be_even(l, list, s.strength, be_num(d[@"even"], -14), vol, e.song || e.hits ? -3 : -2, &lift);
    }
    if (!e.tone) e.tone = [BETone new];
    e.tone.state = s;
    BOOL filtered = voice || low || s.gain;
    double hits = be_num(d[@"sounds"], 0) * be_sound_level(c, round(lift));
    NSString *key = [NSString stringWithFormat:@"%.4f %.4f %.4f %d", vol, be_num(d[@"music_volume"], 0.2), hits, filtered];
    if ([e.mix_key isEqual:key]) return NO;
    e.mix_key = key;
    NSMutableArray *ps = [NSMutableArray array];
    for (AVMutableCompositionTrack *track in [NSArray arrayWithObjects:e.speech, e.clean, nil]) {
        AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:track];
        if (filtered) be_tone_on(p, e.tone, track == e.clean);
        CMTime at = kCMTimeZero, f = CMTimeMakeWithSeconds(0.008, 48000);
        [p setVolume:vol atTime:kCMTimeZero];
        // Short fades hide the click at each cut.
        for (NSArray *r in list) {
            CMTime end = CMTimeAdd(at, CMTimeSubtract(CMTimeMakeWithSeconds([r[1] doubleValue], 48000), CMTimeMakeWithSeconds([r[0] doubleValue], 48000)));
            [p setVolumeRampFromStartVolume:0 toEndVolume:vol timeRange:CMTimeRangeMake(at, f)];
            [p setVolumeRampFromStartVolume:vol toEndVolume:0 timeRange:CMTimeRangeMake(CMTimeSubtract(end, f), f)];
            at = end;
        }
        [ps addObject:p];
    }
    if (e.song) {
        AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:e.song];
        double m = be_num(d[@"music_volume"], 0.2), fade = MIN(1.5, e.duration / 4);
        [p setVolume:m atTime:kCMTimeZero];
        [p setVolumeRampFromStartVolume:m toEndVolume:0 timeRange:CMTimeRangeMake(CMTimeMakeWithSeconds(e.duration - fade, 48000), CMTimeMakeWithSeconds(fade, 48000))];
        [ps addObject:p];
    }
    if (e.hits) {
        AVMutableAudioMixInputParameters *p = [AVMutableAudioMixInputParameters audioMixInputParametersWithTrack:e.hits];
        [p setVolume:hits atTime:kCMTimeZero];
        [ps addObject:p];
    }
    e.mix = ps.count ? [AVMutableAudioMix audioMix] : nil;
    e.mix.inputParameters = ps;
    return YES;
}

static AVAssetTrack *first_audio(AVURLAsset *a) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [a tracksWithMediaType:AVMediaTypeAudio].firstObject;
#pragma clang diagnostic pop
}

// The people in a picture, cut out of it. Nil when nobody could be found.
static CIImage *person(CIImage *im, BOOL fine) {
    CGSize e = im.extent.size;
    double k = MIN(1, (fine ? 1080 : 540) / MIN(e.width, e.height));
    CIImage *small = k < 1 ? [im imageByApplyingTransform:CGAffineTransformMakeScale(k, k)] : im;
    VNGeneratePersonSegmentationRequest *q = [VNGeneratePersonSegmentationRequest new];
    q.qualityLevel = fine ? VNGeneratePersonSegmentationRequestQualityLevelAccurate : VNGeneratePersonSegmentationRequestQualityLevelBalanced;
    q.outputPixelFormat = kCVPixelFormatType_OneComponent8;
    if (![[[VNImageRequestHandler alloc] initWithCIImage:small options:@{}] performRequests:@[q] error:nil]) return nil;
    CVPixelBufferRef m = q.results.firstObject.pixelBuffer;
    if (!m) return nil;
    CIImage *mask = [CIImage imageWithCVPixelBuffer:m options:@{kCIImageColorSpace: NSNull.null}];
    mask = [[mask imageByClampingToExtent] imageByApplyingTransform:CGAffineTransformMakeScale(e.width / mask.extent.size.width, e.height / mask.extent.size.height)];
    return [im imageByApplyingFilter:@"CIBlendWithRedMask" withInputParameters:@{kCIInputBackgroundImageKey: [CIImage emptyImage], kCIInputMaskImageKey: mask}];
}

static CIImage *frame_image(CIImage *im, double t, BELook *k, CGSize r) {
    const Seg *sg = k.segs.bytes; NSUInteger n = k.segs.length / sizeof(Seg), i = 0;
    while (i + 1 < n && t >= sg[i].b) i++;
    CGRect e = im.extent;
    // A frame that can't be decoded comes as a plain colour without end.
    if (CGRectIsInfinite(e)) { e = CGRectMake(0, 0, r.width, r.height); im = [im imageByCroppingToRect:e]; }
    im = [im imageByApplyingTransform:CGAffineTransformMakeTranslation(-e.origin.x, -e.origin.y)];
    double W = r.width, H = r.height, kx = W / e.size.width, ky = H / e.size.height;
    // Filling crops what sticks out; same-shape clips fill exactly either way.
    double base = k.fit ? MIN(kx, ky) : MAX(kx, ky);
    BOOL same = fabs(kx / ky - 1) < 0.004;
    double z = n ? sg[i].zoom : 1, cx = z > 1 ? sg[i].cx : k.fx, cy = z > 1 ? sg[i].cy : k.fy;
    // A zoom that starts or ends inside a shot glides; one at a cut is there at once.
    if (n && i > 0 && sg[i].joined && t - sg[i].a < 0.22) {
        double u = (t - sg[i].a) / 0.22, q = u * u * (3 - 2 * u), z0 = sg[i - 1].zoom;
        double x0 = z0 > 1 ? sg[i - 1].cx : (z > 1 ? cx : k.fx), y0 = z0 > 1 ? sg[i - 1].cy : (z > 1 ? cy : k.fy);
        if (z <= 1 && z0 > 1) { cx = x0; cy = y0; }
        z = z0 + (z - z0) * q; cx = x0 + (cx - x0) * q; cy = y0 + (cy - y0) * q;
    }
    double sx = (same ? kx : base) * z, sy = (same ? ky : base) * z, w = e.size.width * sx, h = e.size.height * sy;
    double tx = w <= W + 0.5 ? (W - w) / 2 : MIN(0, MAX(W - w, W / 2 - cx * w)), ty = h <= H + 0.5 ? (H - h) / 2 : MIN(0, MAX(H - h, H / 2 - (1 - cy) * h));
    CGAffineTransform place = CGAffineTransformMake(sx, 0, 0, sy, tx, ty);
    CIImage *shown = [im imageByApplyingTransform:place highQualityDownsample:YES];
    if (w < W - 1 || h < H - 1) {
        // The room around a fitted picture is a soft, dark copy of it.
        double q = MAX(kx, ky) / 8;
        CIImage *soft = [[[im imageByApplyingTransform:CGAffineTransformMakeScale(q, q)] imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:6];
        double ox = (W - e.size.width * q * 8) / 2, oy = (H - e.size.height * q * 8) / 2;
        soft = [[soft imageByApplyingTransform:CGAffineTransformMake(8, 0, 0, 8, ox, oy)] imageByApplyingFilter:@"CIColorControls" withInputParameters:@{@"inputBrightness": @(-0.18), @"inputSaturation": @0.9}];
        shown = [shown imageByCompositingOverImage:soft];
    }
    CIImage *back = [k.text behindAt:t];
    if (back) {
        shown = [back imageByCompositingOverImage:shown];
        CIImage *who = person(im, k.fine);
        if (who) shown = [[who imageByApplyingTransform:place highQualityDownsample:YES] imageByCompositingOverImage:shown];
    }
    CIImage *txt = [k.text imageAt:t];
    if (txt) shown = [txt imageByCompositingOverImage:shown];
    return [shown imageByCroppingToRect:CGRectMake(0, 0, W, H)];
}

BEEdit *be_build(NSDictionary *d, BEClip *c, double max_short, double fps, NSString **why) {
    if (![d isKindOfClass:NSDictionary.class] || !c) { *why = @"The edit could not be read."; return nil; }
    NSArray<NSArray<NSNumber *> *> *list = stretches(d, c);
    if (!list.count) { *why = @"Nothing is left after those cuts."; return nil; }
    BEEdit *out = [BEEdit new];
    AVMutableComposition *comp = [AVMutableComposition composition];
    AVMutableCompositionTrack *vt = [comp addMutableTrackWithMediaType:AVMediaTypeVideo preferredTrackID:kCMPersistentTrackID_Invalid];
    vt.preferredTransform = c.video.preferredTransform;
    AVAssetTrack *voice = nil; double voice_at = 0;
    if ([d[@"clean"] boolValue] && c.audio) {
        voice = first_audio(be_voice(c));
        if (!voice) { *why = @"This Mac couldn't separate the voice from the background."; return nil; }
        voice_at = CMTimeGetSeconds(c.audio.timeRange.start); // the saved voice starts at zero
    }
    if (c.audio) out.speech = [comp addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    if (voice) out.clean = [comp addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
    CMTime cursor = kCMTimeZero;
    for (NSArray<NSNumber *> *s in list) {
        CMTimeRange r = CMTimeRangeFromTimeToTime(CMTimeMakeWithSeconds(s[0].doubleValue, 48000), CMTimeMakeWithSeconds(s[1].doubleValue, 48000));
        NSError *e = nil;
        if (![vt insertTimeRange:r ofTrack:c.video atTime:cursor error:&e]) { *why = e.localizedDescription; return nil; }
        if (out.speech) {
            CMTimeRange ar = CMTimeRangeGetIntersection(r, c.audio.timeRange);
            if (CMTIMERANGE_IS_VALID(ar) && CMTimeGetSeconds(ar.duration) > 0) {
                CMTime at = CMTimeAdd(cursor, CMTimeSubtract(ar.start, r.start));
                [out.speech insertTimeRange:ar ofTrack:c.audio atTime:at error:nil];
                if (voice) {
                    ar.start = CMTimeSubtract(ar.start, CMTimeMakeWithSeconds(voice_at, 48000));
                    [out.clean insertTimeRange:CMTimeRangeGetIntersection(ar, voice.timeRange) ofTrack:voice atTime:at error:nil];
                }
            }
        }
        cursor = CMTimeAdd(cursor, r.duration);
    }
    out.comp = comp; out.duration = CMTimeGetSeconds(cursor);
    NSString *song = d[@"music"];
    if ([song isKindOfClass:NSString.class] && song.length) {
        AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:song] options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
        AVAssetTrack *t = first_audio(a);
        if (!t) { *why = [NSString stringWithFormat:@"The song %@ can't be found or read.", song.lastPathComponent]; return nil; }
        out.song = [comp addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
        for (CMTime at = kCMTimeZero; CMTimeCompare(at, cursor) < 0;) {
            CMTime left = CMTimeSubtract(cursor, at), len = CMTimeMinimum(left, t.timeRange.duration);
            if (CMTimeGetSeconds(len) < 0.01 || ![out.song insertTimeRange:CMTimeRangeMake(t.timeRange.start, len) ofTrack:t atTime:at error:nil]) break;
            at = CMTimeAdd(at, len);
        }
    }
    CGSize render = render_size(c, be_num(d[@"shape"], 0), max_short);
    out.render = render;
    out.look = look_of(d, render);
    out.look.fine = fps > 0;
    out.shape = shape_of(d, c, render);
    out.hits_key = hits_of(out.look);
    for (BEPiece *p in out.look.text.pieces) {
        AVURLAsset *a = p->quiet ? nil : be_piece_sound(p);
        AVAssetTrack *t = a ? first_audio(a) : nil;
        if (!t) continue; // a piece without its sound is better than no video
        if (!out.hits) out.hits = [comp addMutableTrackWithMediaType:AVMediaTypeAudio preferredTrackID:kCMPersistentTrackID_Invalid];
        CMTime at = CMTimeMakeWithSeconds(p->a, 48000);
        [out.hits insertTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMinimum(t.timeRange.duration, CMTimeSubtract(cursor, at))) ofTrack:t atTime:at error:nil];
    }
    set_sound(d, out, list, c);

    __block AVMutableVideoComposition *vc = nil; __block NSError *ve = nil;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __weak BEEdit *weak = out;
    [AVMutableVideoComposition videoCompositionWithAsset:comp applyingCIFiltersWithHandler:^(AVAsynchronousCIImageFilteringRequest *q) {
        BELook *k = weak.look;
        if (!k) { [q finishWithImage:q.sourceImage context:nil]; return; }
        [q finishWithImage:frame_image(q.sourceImage, CMTimeGetSeconds(q.compositionTime), k, render) context:nil];
    } completionHandler:^(AVMutableVideoComposition *v, NSError *e) { vc = v; ve = e; dispatch_semaphore_signal(sem); }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC));
    if (!vc) { *why = ve.localizedDescription ?: @"The preview could not be built."; return nil; }
    vc.renderSize = render;
    if (fps > 0) { // an even frame rate, whatever the clip's own frames do
        vc.frameDuration = CMTimeMake(1000, (int32_t)(fps * 1000 + 0.5));
        vc.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid;
    }
    vc.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2; // HDR clips come out as normal video
    vc.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2;
    vc.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2;
    out.video = vc;
    return out;
}

// MARK: Preview

static BEEdit *current;
static AVPlayer *player;
static AVPlayerItemVideoOutput *output;
static CVPixelBufferRef frame_buf;
static _Atomic int edit_state; // 0 none, 1 building, 2 ready, 3 failed
static _Atomic uint64_t edit_gen;
static double preview_short = 1080;
static double load_at; // where the edit being built will start; a seek meanwhile moves it
static double first_due; // since when the first frame of the edit in the player is awaited; 0 once it came
static double first_asked; static int first_asks; // when it was last asked for, and how often again
static BOOL first_lost;  // it was given up
BEEdit *be_current(void) { return current; }

void be_quality(double max_short) { preview_short = max_short; }

// Shows an edit. When only words, framing or volume changed, the playing edit is updated in place.
// With preview 0 it is only built, for stills without a window.
double be_time(void);
static void load_edit(NSData *json, double at, int32_t preview, BOOL anew) {
    @autoreleasepool {
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
        BEClip *c = be_clip();
        uint64_t gen = ++edit_gen;
        BEEdit *now = current;
        if (first_lost) anew = YES; // the player has nothing to show for the edit it has
        first_lost = NO;
        if (!anew && preview && now && c && player.currentItem && [d isKindOfClass:NSDictionary.class] && [now.shape isEqual:shape_of(d, c, render_size(c, be_num(d[@"shape"], 0), preview_short))]) {
            now.look = look_of(d, now.render);
            if (set_sound(d, now, stretches(d, c), c)) player.currentItem.audioMix = now.mix;
            // A new composition object makes a paused player draw its frame again.
            if (player.rate == 0) player.currentItem.videoComposition = [now.video copy];
            edit_state = 2;
            if (![now.hits_key isEqual:hits_of(now.look)]) {
                // A piece moved: its picture follows at once, and its sound once the dragging stops.
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                    if (gen == edit_gen) load_edit(json, be_time(), 1, YES);
                });
            }
            return;
        }
        edit_state = 1; load_at = at;
        double max = preview_short;
        dispatch_async(be_work(), ^{ @autoreleasepool {
            if (gen != edit_gen) return;
            NSString *why = nil;
            BEEdit *e = be_build(d, c, max, 0, &why);
            if (gen != edit_gen) return;
            if (!e) { be_set_error(why); edit_state = 3; return; }
            if (!preview) { current = e; edit_state = 2; return; }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (gen != edit_gen) return;
                current = e;
                float was = player.rate;
                AVPlayerItem *it = [AVPlayerItem playerItemWithAsset:e.comp];
                it.videoComposition = e.video; it.audioMix = e.mix;
                it.audioTimePitchAlgorithm = AVAudioTimePitchAlgorithmSpectral;
                output = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{
                    (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
                    (id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES}];
                [it addOutput:output];
                if (!player) { player = [AVPlayer new]; player.actionAtItemEnd = AVPlayerActionAtItemEndPause; }
                [player replaceCurrentItemWithPlayerItem:it];
                [player seekToTime:CMTimeMakeWithSeconds(MIN(MAX(load_at, 0), MAX(0, e.duration - 0.05)), 48000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
                if (was != 0) player.rate = was;
                first_due = first_asked = CACurrentMediaTime(); first_asks = 0;
                edit_state = 2;
            });
        }});
    }
}
void be_load_edit(const uint8_t *json, size_t n, double at, int32_t preview) { load_edit([NSData dataWithBytes:json length:n], at, preview, NO); }
int32_t be_edit_state(void) { return edit_state; }
double be_edit_duration(void) { return current.duration; }

void be_forget_clip(void);
void be_close_clip(void) {
    edit_gen++;
    [player pause]; [player replaceCurrentItemWithPlayerItem:nil];
    output = nil; current = nil; edit_state = 0;
    be_forget_clip();
}

double be_time(void) {
    if (!player.currentItem) return 0;
    double t = CMTimeGetSeconds(player.currentTime);
    return isfinite(t) ? MIN(MAX(t, 0), current.duration) : 0;
}
int32_t be_playing(void) { return player.rate != 0; }
// 0 pauses, 1 plays, 2 plays twice as fast, -1 backwards. Says whether it could.
int32_t be_rate(double rate) {
    AVPlayerItem *it = player.currentItem;
    if (!it) return 0;
    if (rate == 0) { [player pause]; return 1; }
    if (rate < 0 && !it.canPlayReverse) return 0;
    if (rate > 0 && be_time() > current.duration - 0.06) [player seekToTime:kCMTimeZero toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero];
    player.rate = (float)rate;
    return 1;
}
// Dragging asks for many seeks; only the newest one matters.
static double seek_want = -1; static BOOL seeking;
static void seek_pump(void) {
    if (seeking || seek_want < 0 || !player.currentItem) return;
    double t = seek_want; seek_want = -1; seeking = YES;
    [player seekToTime:CMTimeMakeWithSeconds(t, 48000) toleranceBefore:kCMTimeZero toleranceAfter:kCMTimeZero
     completionHandler:^(BOOL ok) { dispatch_async(dispatch_get_main_queue(), ^{ seeking = NO; seek_pump(); }); }];
}
void be_seek(double t) {
    if (edit_state == 1) load_at = t;
    if (!current) return;
    seek_want = MIN(MAX(t, 0), MAX(0, current.duration - 0.03)); seek_pump();
}

// Asks for a new edit's first frame again each second while it doesn't come, and fails the edit when there is none. A
// video that was cut off gives no error: the player says it is ready, ends every seek at once and shows nothing. With one
// that is only slow the seek takes long, so that one gets more time.
static void await_first(void) {
    double now = CACurrentMediaTime();
    if (!first_due || edit_state != 2 || now - first_asked < 1) return;
    first_asked = now;
    AVPlayerItem *it = player.currentItem;
    BOOL ready = it.status == AVPlayerItemStatusReadyToPlay && !seeking;
    if (it.status == AVPlayerItemStatusFailed || (ready && first_asks == 5) || now - first_due > 30) {
        NSString *said = it.error.localizedDescription;
        be_set_error(said ? [@"This video can't be shown. macOS said: " stringByAppendingString:said] : @"This video shows no picture. The file may be damaged.");
        edit_state = 3; first_lost = YES;
    } else if (ready) { first_asks++; be_seek(be_time() + 0.001); }
}

// The newest frame as a CVPixelBufferRef, or 0 when nothing changed. Valid until the next call.
uint64_t be_frame(void) {
    @autoreleasepool {
        if (!output) return 0;
        CMTime t = [output itemTimeForHostTime:CACurrentMediaTime()];
        CVPixelBufferRef p = [output hasNewPixelBufferForItemTime:t] ? [output copyPixelBufferForItemTime:t itemTimeForDisplay:NULL] : NULL;
        if (!p) { await_first(); return 0; }
        first_due = 0;
        if (first_lost) { first_lost = NO; edit_state = 2; } // it came after all
        if (frame_buf) CVPixelBufferRelease(frame_buf);
        frame_buf = p;
        return (uint64_t)(uintptr_t)p;
    }
}

// Where the caption and the title are at output time t: x, y, w, h of each as shares of the frame.
int32_t be_text_box(double t, double *out, size_t cap) {
    @autoreleasepool { return cap >= 8 && current ? [current.look.text boxAt:t into:out] : 0; }
}

// Saves the frame at output time t as a picture (JPEG, or PNG by its name), with the marked area
// (0..1, top left) outlined. No outline when x is below zero.
int32_t be_still(double t, double x, double y, double w, double h, const uint8_t *path, size_t n) {
    @autoreleasepool {
        BEEdit *e = current;
        if (!e) return -1;
        AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:e.comp];
        g.videoComposition = e.video; g.appliesPreferredTrackTransform = YES;
        NSString *name = be_str(path, n); BOOL png = [name.pathExtension isEqual:@"png"];
        if (!png) g.maximumSize = CGSizeMake(900, 900);
        g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = kCMTimeZero;
        CGImageRef im = be_picture(g, MIN(MAX(t, 0), MAX(0, e.duration - 0.04)));
        if (!im) return -2;
        size_t W = CGImageGetWidth(im), H = CGImageGetHeight(im);
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef c = CGBitmapContextCreate(NULL, W, H, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Host);
        CGColorSpaceRelease(cs);
        CGContextDrawImage(c, CGRectMake(0, 0, W, H), im);
        CGImageRelease(im);
        CGContextSetRGBStrokeColor(c, 1, 0.1, 0.15, 1); CGContextSetLineWidth(c, 5);
        if (w > 0 && h > 0) CGContextStrokeRect(c, CGRectMake(x * W, (1 - y - h) * H, w * W, h * H));
        else if (x >= 0) CGContextStrokeEllipseInRect(c, CGRectMake(x * W - 22, (1 - y) * H - 22, 44, 44));
        CGImageRef out = CGBitmapContextCreateImage(c);
        CGContextRelease(c);
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:out];
        CGImageRelease(out);
        NSData *data = [rep representationUsingType:png ? NSBitmapImageFileTypePNG : NSBitmapImageFileTypeJPEG properties:png ? @{} : @{NSImageCompressionFactor: @0.85}];
        return [data writeToFile:name atomically:YES] ? 0 : -3;
    }
}
