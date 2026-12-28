// The speech, cleaned up while it plays: how much of the background is taken out, low rumble, and one
// even loudness. The preview and the export run the same filter, and moving a slider only changes
// numbers it reads, so nothing is rebuilt.
#import "be.h"
#import <Accelerate/Accelerate.h>
#import <MediaToolbox/MediaToolbox.h>

#define RATE 48000.0
#define HOP 960 // 20 ms, one point of the gain curve
#define POINTS 50.0

typedef struct { double b0, b1, b2, a1, a2; } Quad;
typedef struct { double x1, x2; } Past;
static inline double pass(const Quad *q, Past *z, double x) {
    double y = q->b0 * x + z->x1;
    z->x1 = q->b1 * x - q->a1 * y + z->x2; z->x2 = q->b2 * x - q->a2 * y;
    return y;
}
// Two of these take out what is under 75 Hz, below any voice.
static Quad rumble(double rate, double q) {
    double w = 2 * M_PI * 75 / rate, c = cos(w), al = sin(w) / (2 * q), a0 = 1 + al;
    return (Quad){ (1 + c) / 2 / a0, -(1 + c) / a0, (1 + c) / 2 / a0, -2 * c / a0, (1 - al) / a0 };
}
#define Q1 0.54119610
#define Q2 1.30656296

// MARK: The live filter

@implementation BEToneState
@end
@implementation BETone
@end

typedef struct {
    void *tone; BOOL voice, flat; int channels; double rate;
    Quad q[2]; Past z[8][2]; double level, low, next; BOOL started;
} Tap;

static void tap_init(MTAudioProcessingTapRef t, void *info, void **store) { *store = info; }
static void tap_done(MTAudioProcessingTapRef t) { Tap *p = MTAudioProcessingTapGetStorage(t); CFRelease(p->tone); free(p); }
static void tap_ready(MTAudioProcessingTapRef t, CMItemCount most, const AudioStreamBasicDescription *f) {
    Tap *p = MTAudioProcessingTapGetStorage(t);
    p->rate = f->mSampleRate; p->channels = MIN((int)f->mChannelsPerFrame, 8);
    p->flat = f->mFormatID == kAudioFormatLinearPCM && (f->mFormatFlags & kAudioFormatFlagIsFloat) && f->mBitsPerChannel == 32;
    p->q[0] = rumble(p->rate, Q1); p->q[1] = rumble(p->rate, Q2);
    memset(p->z, 0, sizeof p->z); p->started = NO;
}
static void tap_rest(MTAudioProcessingTapRef t) {}
static void tap_run(MTAudioProcessingTapRef t, CMItemCount n, MTAudioProcessingTapFlags in, AudioBufferList *b, CMItemCount *got, MTAudioProcessingTapFlags *flags) {
    Tap *p = MTAudioProcessingTapGetStorage(t);
    CMTimeRange r = kCMTimeRangeInvalid;
    if (MTAudioProcessingTapGetSourceAudio(t, n, b, flags, &r, got) != noErr || !p->flat) return;
    BEToneState *s = ((__bridge BETone *)p->tone).state;
    double at = CMTIME_IS_NUMERIC(r.start) ? CMTimeGetSeconds(r.start) : p->next;
    // After a jump the filter starts clean, so nothing of the old place is heard.
    if (!p->started || (*flags & kMTAudioProcessingTapFlag_StartOfStream) || fabs(at - p->next) > 0.05) { memset(p->z, 0, sizeof p->z); p->started = NO; }
    p->next = at + *got / p->rate;
    const float *curve = s.gain.bytes; NSInteger points = s.gain.length / 4;
    double share = p->voice ? s.strength : 1 - s.strength, low = s.low, ease = 1 - exp(-1 / (0.004 * p->rate));
    if (!p->started) { p->level = -1; p->low = low; p->started = YES; }
    int wide = b->mNumberBuffers == 1 ? p->channels : 1;
    for (CMItemCount i = 0; i < *got; i++) {
        double g = share;
        if (points) {
            double x = MIN(MAX((at + i / p->rate) * POINTS, 0), points - 1); NSInteger k = MIN((NSInteger)x, MAX(points - 2, 0));
            g *= points > 1 ? curve[k] + (curve[k + 1] - curve[k]) * (x - k) : curve[0];
        }
        p->level = p->level < 0 ? g : p->level + (g - p->level) * ease; // a moved slider glides
        p->low += (low - p->low) * ease;
        for (int c = 0; c < p->channels; c++) {
            if (wide == 1 && c >= (int)b->mNumberBuffers) break;
            float *v = wide == 1 ? (float *)b->mBuffers[c].mData + i : (float *)b->mBuffers[0].mData + i * wide + c;
            double cut = pass(&p->q[1], &p->z[c][1], pass(&p->q[0], &p->z[c][0], *v));
            *v = (float)((*v + (cut - *v) * p->low) * p->level);
        }
    }
}

void be_tone_on(AVMutableAudioMixInputParameters *to, BETone *tone, BOOL voice) {
    Tap *p = calloc(1, sizeof *p);
    p->tone = (void *)CFBridgingRetain(tone); p->voice = voice;
    MTAudioProcessingTapCallbacks c = { kMTAudioProcessingTapCallbacksVersion_0, p, tap_init, tap_done, tap_ready, tap_rest, tap_run };
    MTAudioProcessingTapRef t = NULL;
    if (MTAudioProcessingTapCreate(NULL, &c, kMTAudioProcessingTapCreationFlag_PreEffects, &t) != noErr || !t) { CFRelease(p->tone); free(p); return; }
    to.audioTapProcessor = t;
    CFRelease(t);
}

// MARK: How loud the clip is

// Each 20 ms: the energy of the original, of the voice alone and of the two together as the ear
// weighs them, and their peaks. From these the loudness of any blend follows without the sound itself.
typedef struct { float all, voice, both, all_peak, voice_peak; } Level;

typedef struct { void *reader, *out; CMSampleBufferRef buf; CMBlockBufferRef block; const float *at; size_t left; } Source;
static BOOL source_open(Source *s, AVAsset *a, AVAssetTrack *t) {
    memset(s, 0, sizeof *s);
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:nil];
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:t outputSettings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO}];
    if (!r || ![r canAddOutput:o]) return NO;
    [r addOutput:o];
    if (![r startReading]) return NO;
    s->reader = (void *)CFBridgingRetain(r); s->out = (void *)CFBridgingRetain(o);
    return YES;
}
static void source_drop(Source *s) { if (s->block) CFRelease(s->block); if (s->buf) CFRelease(s->buf); s->block = NULL; s->buf = NULL; }
static void source_close(Source *s) { source_drop(s); if (s->out) CFRelease(s->out); if (s->reader) CFRelease(s->reader); }
// Fills `to` with n stereo frames, or fewer at the end.
static size_t source_read(Source *s, float *to, size_t n) {
    size_t done = 0;
    while (done < n) {
        if (!s->left) {
            source_drop(s);
            if (!s->out || !(s->buf = [(__bridge AVAssetReaderTrackOutput *)s->out copyNextSampleBuffer])) break;
            AudioBufferList l;
            if (CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(s->buf, NULL, &l, sizeof l, NULL, NULL, kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, &s->block) != noErr) break;
            s->at = l.mBuffers[0].mData; s->left = l.mBuffers[0].mDataByteSize / 8;
            continue;
        }
        size_t m = MIN(n - done, s->left);
        memcpy(to + done * 2, s->at, m * 8);
        s->at += m * 2; s->left -= m; done += m;
    }
    return done;
}

// Measured once for each clip and choice; called off the main thread, or for something measured before.
NSData *be_levels(BEClip *c, BOOL voice, BOOL low) {
    if (!c.audio) return nil;
    NSString *key = [NSString stringWithFormat:@"%d%d", voice, low];
    NSData *had = c.levels[key];
    if (had) return had;
    static const Quad ear[2] = { {1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585}, {1, -2, 1, -1.99004745483398, 0.99007225036621} };
    const Quad cut[2] = { rumble(RATE, Q1), rumble(RATE, Q2) };
    Source s[2] = {0};
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (!source_open(&s[0], c.asset, c.audio) || (voice && !source_open(&s[1], c.voice, [c.voice tracksWithMediaType:AVMediaTypeAudio].firstObject))) { source_close(&s[0]); source_close(&s[1]); return nil; }
#pragma clang diagnostic pop
    NSMutableData *out = [NSMutableData data];
    long lead = MAX(0, lround(CMTimeGetSeconds(c.audio.timeRange.start) * POINTS)); // sound that starts after the picture
    out.length = lead * sizeof(Level);
    float raw[2][HOP * 2]; Past z[2][2][4] = {0};
    for (;;) @autoreleasepool {
        size_t n = source_read(&s[0], raw[0], HOP);
        if (!n) break;
        size_t m = voice ? source_read(&s[1], raw[1], n) : 0;
        double e[3] = {0}, top[2] = {0};
        for (size_t i = 0; i < n; i++) for (int ch = 0; ch < 2; ch++) {
            double w[2] = {0};
            for (int k = 0; k < (voice ? 2 : 1); k++) {
                double x = k && i >= m ? 0 : raw[k][i * 2 + ch];
                if (low) x = pass(&cut[1], &z[k][ch][1], pass(&cut[0], &z[k][ch][0], x));
                top[k] = MAX(top[k], fabs(x));
                w[k] = pass(&ear[1], &z[k][ch][3], pass(&ear[0], &z[k][ch][2], x));
            }
            e[0] += w[0] * w[0]; e[1] += w[1] * w[1]; e[2] += w[0] * w[1];
        }
        Level v = { e[0] / HOP, e[1] / HOP, e[2] / HOP, top[0], top[1] };
        [out appendBytes:&v length:sizeof v];
        if (n < HOP) break;
    }
    source_close(&s[0]); source_close(&s[1]);
    NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:c.levels ?: @{}];
    all[key] = out; c.levels = all;
    return out;
}

// MARK: The gain that evens it out

static double loud_of(double energy) { return energy > 0 ? -0.691 + 10 * log10(energy) : -120; }
static double energy_of(double loud) { return pow(10, (loud + 0.691) / 10); }
// Loudness as broadcasters measure it (ITU-R BS.1770): pauses don't count.
static double loudness(const double *e, const float *g, NSInteger n) {
    NSInteger blocks = n >= 20 ? (n - 20) / 5 + 1 : 0;
    if (!blocks) return -120;
    double *b = malloc(blocks * 8), sum = 0, floor = energy_of(-70); NSInteger k = 0;
    for (NSInteger i = 0; i < blocks; i++) {
        double s = 0;
        for (NSInteger j = i * 5; j < i * 5 + 20; j++) s += e[j] * (g ? (double)g[j] * g[j] : 1);
        b[i] = s / 20;
        if (b[i] > floor) { sum += b[i]; k++; }
    }
    double gate = k ? MAX(floor, sum / k / 10) : 0, kept = 0; NSInteger m = 0;
    for (NSInteger i = 0; k && i < blocks; i++) if (b[i] > gate) { kept += b[i]; m++; }
    free(b);
    return m ? loud_of(kept / m) : -120;
}
// The average of `x` from r points before to r points after.
static void smooth(float *x, NSInteger n, NSInteger r) {
    double *s = malloc((n + 1) * 8); s[0] = 0;
    for (NSInteger i = 0; i < n; i++) s[i + 1] = s[i] + x[i];
    for (NSInteger i = 0; i < n; i++) { NSInteger a = MAX(0, i - r), b = MIN(n, i + r + 1); x[i] = (s[b] - s[a]) / (b - a); }
    free(s);
}
// Turns down what would go over `top`, starting just before each peak.
static void hold(float *out, const float *want, const float *peak, NSInteger n, double top) {
    float *g = malloc(n * 4);
    for (NSInteger i = 0; i < n; i++) {
        double most = 0;
        for (NSInteger j = MAX(0, i - 4), to = MIN(n - 1, i + 4); j <= to; j++) { double v = peak[j] * want[j]; if (v > most) most = v; }
        g[i] = most > top ? top / most : 1;
    }
    for (NSInteger i = 1; i < n; i++) g[i] = MIN(g[i], g[i - 1] + (1 - g[i - 1]) * 0.15); // and lets go slowly
    smooth(g, n, 2);
    for (NSInteger i = 0; i < n; i++) out[i] = want[i] * g[i];
    free(g);
}

// The gain for each 20 ms of the finished video that brings the speech to `target` LUFS, with quiet
// passages lifted and loud ones lowered. `lift` is the overall change in dB.
NSData *be_even(NSData *levels, NSArray<NSArray<NSNumber *> *> *list, double strength, double target, double volume, double top_db, double *lift) {
    const Level *l = levels.bytes; NSInteger have = levels.length / sizeof(Level);
    double length = 0; *lift = 0;
    for (NSArray<NSNumber *> *r in list) length += r[1].doubleValue - r[0].doubleValue;
    NSInteger n = (NSInteger)ceil(length * POINTS) + 1;
    if (!have || n < 21) return nil;
    double *e = calloc(n, 8), s = strength, start = 0; float *peak = calloc(n, 4); NSInteger i = 0;
    for (NSArray<NSNumber *> *r in list) {
        double a = r[0].doubleValue, len = r[1].doubleValue - a;
        for (; i < n && i / POINTS < start + len; i++) {
            NSInteger k = (NSInteger)((a + i / POINTS - start) * POINTS + 1e-6);
            if (k < 0 || k >= have) continue;
            e[i] = MAX(0, (1 - s) * (1 - s) * l[k].all + s * s * l[k].voice + 2 * s * (1 - s) * l[k].both);
            for (NSInteger j = k; j < MIN(k + 2, have); j++) peak[i] = MAX(peak[i], (1 - s) * l[j].all_peak + s * l[j].voice_peak);
        }
        start += len;
    }
    double now = loudness(e, NULL, n);
    if (now < -69) { free(e); free(peak); return nil; } // nothing to hear
    double base = MIN(target - now, 30), most = base + 4;
    // Three seconds around each point, counting what is close to the loudest there, so a quiet speaker
    // is lifted as a whole. Where nobody speaks it leans to the middle and the noise stays put.
    float *slow = malloc(n * 4), *want = malloc(n * 4), *near = malloc(n * 4), *sorted = malloc(n * 4);
    double middle = energy_of(now), run = 0;
    for (NSInteger j = 0; j < n; j++) { run += e[j] - (j >= 20 ? e[j - 20] : 0); near[j] = loud_of(MAX(run, 0) / MIN(j + 1, 20)); sorted[j] = e[j]; }
    vDSP_vsort(sorted, n, 1);
    double quiet = MAX(now - 28, loud_of(sorted[n / 10]) + 8); // the gaps between syllables show how loud the noise is
    for (NSInteger j = 0; j < n; j++) {
        NSInteger a = MAX(0, j - 75), b = MIN(n, j + 76), k = 0; float most_near; double sum = 0;
        vDSP_maxv(near + a, 1, &most_near, b - a);
        if (most_near > quiet) for (NSInteger q = a; q < b; q++) if (near[q] > most_near - 10) { sum += e[q]; k++; }
        slow[j] = MIN(MAX((now - loud_of((sum + middle * 3) / (k + 3))) * 0.8, -10), 12);
    }
    smooth(slow, n, 15);
    NSMutableData *out = [NSMutableData dataWithLength:n * 4]; float *g = out.mutableBytes;
    for (NSInteger j = 0; j < n; j++) slow[j] = pow(10, slow[j] / 20);
    double top = pow(10, top_db / 20);
    for (int turn = 0; turn < 5; turn++) {
        double by = pow(10, base / 20);
        for (NSInteger j = 0; j < n; j++) want[j] = by * slow[j];
        hold(g, want, peak, n, top);
        double off = target - loudness(e, g, n);
        if (fabs(off) < 0.05 || (off > 0 && base >= MIN(most, 30))) break;
        base = MIN(base + off, MIN(most, 30));
    }
    if (volume > 1) { for (NSInteger j = 0; j < n; j++) peak[j] *= volume; hold(g, want, peak, n, top); }
    *lift = base;
    free(e); free(peak); free(slow); free(want); free(near); free(sorted);
    return out;
}
