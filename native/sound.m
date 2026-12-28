// The sounds of motion pieces, made here from noise and sine waves. Each follows the same moments as
// the drawing in motion.m: air as the bar moves, a knock as words land, ticks as a number counts.
#import "be.h"

#define RATE 48000.0
typedef struct { float *l, *r; NSInteger n; } Tape;

static double clip01(double x) { return MIN(MAX(x, 0), 1); }
// The same noise every time, so the same piece always makes the same sound.
static double noise(uint32_t *s) { *s ^= *s << 13; *s ^= *s >> 17; *s ^= *s << 5; return *s / 2147483648.0 - 1; }
static void add(Tape t, NSInteger i, double v, double pan) {
    if (i < 0 || i >= t.n) return;
    t.l[i] += v * sqrt(0.5 * (1 - pan)) * M_SQRT2; t.r[i] += v * sqrt(0.5 * (1 + pan)) * M_SQRT2;
}

// Moving air: noise through a filter that slides from f0 to f1, loudest at `peak` of the way.
static void air(Tape t, double at, double dur, double f0, double f1, double peak, double gain, double p0, double p1) {
    uint32_t seed = 0x9E3779B9u ^ (uint32_t)(f0 * 7 + f1); double low = 0, band = 0, low2 = 0, band2 = 0;
    NSInteger from = at * RATE, n = dur * RATE;
    for (NSInteger i = 0; i < n; i++) {
        double x = (double)i / n, f = f0 * pow(f1 / f0, x), g = 2 * sin(M_PI * MIN(f, 7000) / RATE);
        double e = x < peak ? pow(sin(x / peak * M_PI_2), 2) : pow(cos((x - peak) / (1 - peak) * M_PI_2), 2);
        low += g * band; band += g * (noise(&seed) - low - 0.9 * band);
        low2 += g * band2; band2 += g * (band - low2 - 0.9 * band2);
        add(t, from + i, band2 * e * gain, p0 + (p1 - p0) * x);
    }
}
// Something soft and heavy landing. The overtones keep it audible on a phone.
static void knock(Tape t, double at, double pitch, double decay, double gain) {
    uint32_t seed = 77; double turn = 0, lp = 0; NSInteger from = at * RATE, n = decay * 6 * RATE;
    for (NSInteger i = 0; i < n; i++) {
        double s = i / RATE; turn += 2 * M_PI * pitch * (1 + 1.3 * exp(-s / 0.018)) / RATE;
        lp += 0.12 * (noise(&seed) - lp);
        double v = tanh(1.7 * sin(turn) + 0.35 * sin(2 * turn)) * exp(-s / decay) + lp * 0.9 * exp(-s / 0.007);
        add(t, from + i, v * MIN(1, s / 0.002) * gain, 0);
    }
}
// A struck bar of wood: one note and the two overtones that make it sound like wood.
static void wood(Tape t, double at, double pitch, double decay, double gain, double pan) {
    NSInteger from = at * RATE, n = decay * 7 * RATE;
    for (NSInteger i = 0; i < n; i++) {
        double s = i / RATE, w = 2 * M_PI * pitch * s;
        double v = sin(w) * exp(-s / decay) + 0.28 * sin(3.93 * w) * exp(-s / (decay * 0.3)) + 0.10 * sin(9.2 * w) * exp(-s / (decay * 0.1));
        add(t, from + i, v * MIN(1, s / 0.0012) * gain, pan);
    }
}

// A little room around it, so it doesn't sound pasted on.
static void room(Tape t, double wet) {
    static const int gaps[2][4] = {{1123, 1447, 1789, 2029}, {1187, 1511, 1709, 2131}};
    for (int c = 0; c < 2; c++) {
        float *x = c ? t.r : t.l; float *sum = calloc(t.n, 4), *line = malloc(t.n * 4);
        for (int k = 0; k < 4; k++) {
            int g = gaps[c][k]; double lp = 0;
            for (NSInteger i = 0; i < t.n; i++) { double back = i >= g ? line[i - g] : 0; lp += 0.45 * (back - lp); line[i] = x[i] + 0.62 * lp; sum[i] += back * 0.25; }
        }
        for (NSInteger i = 0; i < t.n; i++) x[i] += wet * sum[i];
        free(sum); free(line);
    }
}

// The number in a counter's first row decides how many ticks it gets.
static int steps_of(NSString *t) {
    NSRange r = [t rangeOfString:@"[0-9][0-9,]*(\\.[0-9]+)?" options:NSRegularExpressionSearch];
    if (r.location == NSNotFound) return 1;
    double v = [[t substringWithRange:r] stringByReplacingOccurrencesOfString:@"," withString:@""].doubleValue;
    return (int)MIN(MAX(v, 1), 16);
}

static void play(BEPiece *p, Tape t) {
    double len = p->b - p->a;
    if ([p->kind isEqual:@"behind"]) {
        air(t, 0, 0.42, 380, 2600, 0.45, 1.5, -0.45, 0.35);
        knock(t, 0.20, 62, 0.11, 0.62);
        if (p->rows.count > 1) knock(t, 0.31, 74, 0.09, 0.45);
        if (!p->last) air(t, len - 0.30, 0.28, 2200, 420, 0.4, 0.8, 0.3, -0.4);
    } else if ([p->kind isEqual:@"count"]) {
        double all = be_count_time(p), before = -1; int n = steps_of(p->rows[0]);
        air(t, 0, 0.30, 500, 1700, 0.4, 0.6, -0.2, 0.2);
        for (int i = 1; i < n; i++) {
            double at = be_count_at(p, (double)i / n);
            if (at - before < 0.028 || all - at < 0.05) continue;
            before = at; wood(t, at, 740 + 520.0 * i / n, 0.012, 0.30 + 0.12 * i / n, -0.25 + 0.5 * i / n);
        }
        wood(t, all, 587.33, 0.17, 0.50, 0); wood(t, all, 880, 0.13, 0.26, 0.1); knock(t, all, 82, 0.06, 0.34);
        if (!p->last) air(t, len - 0.28, 0.26, 1500, 380, 0.4, 0.5, 0.2, -0.2);
    } else if ([p->kind isEqual:@"list"]) {
        static const double notes[] = {440, 493.88, 587.33, 659.26, 739.99, 880, 987.77};
        NSUInteger n = p->rows.count - 1;
        // The plate has to be open before its first item can be seen.
        air(t, 0.02, 0.46, 420, 1900, 0.45, 0.9, -0.4, 0.2);
        knock(t, 0.24, 70, 0.07, 0.30);
        for (NSUInteger i = 0; i < n && i < 7; i++) wood(t, MAX(be_item_time(p, i) - p->a, 0.28), notes[i], 0.12, 0.46, -0.2);
        if (!p->last) air(t, len - 0.36, 0.34, 1700, 380, 0.45, 0.6, 0.2, -0.4);
    } else {
        // The bar rises, crosses the frame, and the name lands.
        air(t, 0, 0.72, 240, 3200, 0.62, 2.0, -0.7, 0.6);
        knock(t, 0.52, 52, 0.20, 0.72);
        wood(t, 0.54, 293.66, 0.42, 0.26, -0.15); wood(t, 0.54, 440, 0.36, 0.20, 0.15); wood(t, 0.62, 587.33, 0.40, 0.17, 0);
        if (!p->last) air(t, len - 0.46, 0.44, 2400, 300, 0.5, 1.0, 0.4, -0.6);
    }
}

// The loudest 50 ms of every piece comes out at this level, so none jumps out.
#define LOUD_DB (-14.0)

// The sound of one piece as a file. It is made once for each shape a piece can have.
AVURLAsset *be_piece_sound(BEPiece *p) {
    double len = p->b - p->a;
    if (len < 0.1 || !p->rows.count) return nil;
    NSMutableString *key = [NSMutableString stringWithFormat:@"2-%@-%.0f-%d-%lu", p->kind, len * 1000, p->last, (unsigned long)p->rows.count];
    if ([p->kind isEqual:@"count"]) [key appendFormat:@"-n%d", steps_of(p->rows[0])];
    if ([p->kind isEqual:@"list"]) for (NSUInteger i = 0; i + 1 < p->rows.count; i++) [key appendFormat:@"-%.0f", (be_item_time(p, i) - p->a) * 1000];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"BloodEditorSounds"];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSURL *done = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:[key stringByAppendingString:@".caf"]]];
    if (![NSFileManager.defaultManager fileExistsAtPath:done.path]) {
        AVAudioFormat *f = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:RATE channels:2];
        AVAudioFrameCount n = (AVAudioFrameCount)(len * RATE);
        AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:f frameCapacity:n];
        if (!b) return nil;
        b.frameLength = n;
        Tape t = { b.floatChannelData[0], b.floatChannelData[1], n };
        memset(t.l, 0, n * 4); memset(t.r, 0, n * 4);
        play(p, t); room(t, 0.22);
        double most = 0; NSInteger w = 0.05 * RATE;
        for (NSInteger i = 0; i + w <= n; i += w / 2) { double s = 0; for (NSInteger j = i; j < i + w; j++) s += t.l[j] * t.l[j] + t.r[j] * t.r[j]; most = MAX(most, s / (2 * w)); }
        double k = most > 0 ? pow(10, LOUD_DB / 20) / sqrt(most) : 0;
        for (NSInteger i = 0; i < n; i++) {
            double end = clip01((n - i) / (0.012 * RATE)); // never cut off with a click
            t.l[i] = tanh(t.l[i] * k * 1.1) / 1.1 * end; t.r[i] = tanh(t.r[i] * k * 1.1) / 1.1 * end;
        }
        NSURL *part = [NSURL fileURLWithPath:[dir stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".caf"]]];
        @autoreleasepool {
            NSDictionary *pcm = @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @(RATE), AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @16, AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO};
            AVAudioFile *file = [[AVAudioFile alloc] initForWriting:part settings:pcm commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:nil];
            if (![file writeFromBuffer:b error:nil]) return nil;
        }
        [NSFileManager.defaultManager moveItemAtURL:part toURL:done error:nil];
        [NSFileManager.defaultManager removeItemAtURL:part error:nil];
    }
    return [AVURLAsset URLAssetWithURL:done options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
}

// How loud those files should be for a clip, before the user's own volume: as loud as the speech, so
// they suit a quiet recording and a loud one alike. `lift` is how much louder the speech was made, in dB.
double be_sound_level(BEClip *c, double lift) {
    NSUInteger n = c.envelope.length / 4; const float *e = c.envelope.bytes;
    double loud = -20;
    if (n > ENV_PER_SECOND) {
        NSMutableArray<NSNumber *> *all = [NSMutableArray arrayWithCapacity:n];
        for (NSUInteger i = 0; i < n; i++) if (e[i] > -60) [all addObject:@(e[i])];
        if (all.count > ENV_PER_SECOND / 2) { [all sortUsingSelector:@selector(compare:)]; loud = all[(NSUInteger)(all.count * 0.85)].doubleValue; }
    }
    return pow(10, (MIN(MAX(loud + lift, -36), -12) - LOUD_DB) / 20);
}
