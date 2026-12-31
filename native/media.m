// Opening a clip: its tracks, its loudness, its faces and its voice on its own.
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
#import "be.h"
#import <Vision/Vision.h>
#import <AudioToolbox/AudioToolbox.h>

dispatch_queue_t be_work(void) {
    static dispatch_queue_t q; static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("bloodeditor.media", DISPATCH_QUEUE_SERIAL); });
    return q;
}
NSString *be_str(const uint8_t *p, size_t n) { return [[NSString alloc] initWithBytes:p length:n encoding:NSUTF8StringEncoding]; }
size_t be_copy(NSString *s, uint8_t *out, size_t cap) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (!d || d.length > cap) return 0;
    memcpy(out, d.bytes, d.length);
    return d.length;
}
double be_num(id v, double fallback) { return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : fallback; }

static NSString *last_error = @"";
void be_set_error(NSString *s) { @synchronized([NSFileManager class]) { last_error = [s copy] ?: @"Unknown error"; } }
uint64_t be_error(uint8_t *out, size_t cap) {
    @autoreleasepool { @synchronized([NSFileManager class]) { return be_copy(last_error, out, cap); } }
}
// The folder the program runs from, where its helper sits too.
uint64_t be_program_dir(uint8_t *out, size_t cap) {
    @autoreleasepool { return be_copy(NSBundle.mainBundle.executableURL.URLByResolvingSymlinksInPath.URLByDeletingLastPathComponent.path ?: @".", out, cap); }
}
// Lets queued work on the main thread run, for the command line, which has no event loop.
void be_pump(double seconds) { @autoreleasepool { [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; } }

CGImageRef be_picture(AVAssetImageGenerator *g, double t) {
    __block CGImageRef im = NULL;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [g generateCGImageAsynchronouslyForTime:CMTimeMakeWithSeconds(MAX(t, 0), 48000) completionHandler:^(CGImageRef r, CMTime at, NSError *err) { if (r) im = CGImageRetain(r); dispatch_semaphore_signal(sem); }];
    dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
    return im;
}

@implementation BEClip
@end

static BEClip *clip;
static _Atomic int import_state; // 0 idle, 1 loading, 2 ready, 3 failed
static _Atomic uint64_t import_gen;
BEClip *be_clip(void) { return clip; }

// A changed file gets a new key.
NSString *be_clip_key(NSString *p) {
    NSDictionary *a = [NSFileManager.defaultManager attributesOfItemAtPath:p error:nil];
    return [NSString stringWithFormat:@"%@|%f|%@", p, [a[NSFileModificationDate] timeIntervalSince1970], a[NSFileSize]];
}
NSString *be_cache_dir(void) {
    NSString *d = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"BloodEditor"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
// Clips opened lately, so going back to one is instant.
static NSCache<NSString *, BEClip *> *opened(void) {
    static NSCache *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; c.countLimit = 8; });
    return c;
}

static NSData *read_envelope(AVURLAsset *asset, AVAssetTrack *track) {
    NSMutableData *env = [NSMutableData data];
    if (!track) return env;
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:asset error:nil];
    // At the clip's own rate: converting it adds random noise, and the same clip would then be cut a little differently each time.
    AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:@{
        AVFormatIDKey: @(kAudioFormatLinearPCM),
        AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO,
    }];
    if (!r || ![r canAddOutput:o]) return env;
    [r addOutput:o];
    if (![r startReading]) return env;
    // Sound that starts after the picture is lined up with it.
    float silent = -120;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (NSInteger i = 0; i < (NSInteger)(CMTimeGetSeconds(track.timeRange.start) * ENV_PER_SECOND); i++) [env appendBytes:&silent length:4];
#pragma clang diagnostic pop
    double sum = 0; uint64_t have = 0, seen = 0, hops = 0;
    CMSampleBufferRef sb;
    while ((sb = [o copyNextSampleBuffer])) {
        const AudioStreamBasicDescription *f = CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(sb));
        CMBlockBufferRef bb = CMSampleBufferGetDataBuffer(sb);
        size_t len = bb ? CMBlockBufferGetDataLength(bb) : 0;
        float *buf = malloc(len + 4);
        if (f && f->mChannelsPerFrame > 0 && f->mSampleRate > 0 && len && CMBlockBufferCopyDataBytes(bb, 0, len, buf) == kCMBlockBufferNoErr) {
            size_t ch = f->mChannelsPerFrame;
            for (size_t i = 0; i + ch <= len / 4; i += ch) {
                double v = 0;
                for (size_t k = 0; k < ch; k++) v += buf[i + k];
                sum += v / ch * v / ch; have++; seen++;
                if (seen >= (hops + 1) * f->mSampleRate / ENV_PER_SECOND) {
                    float db = (float)(10.0 * log10(sum / have + 1e-12));
                    [env appendBytes:&db length:4];
                    sum = 0; have = 0; hops++;
                }
            }
        }
        free(buf);
        CFRelease(sb);
    }
    return env;
}

void be_import(const uint8_t *path, size_t n) {
    @autoreleasepool {
        NSString *p = be_str(path, n);
        uint64_t gen = ++import_gen;
        import_state = 1;
        dispatch_async(be_work(), ^{ @autoreleasepool {
            void (^fail)(NSString *) = ^(NSString *why) {
                if (gen == import_gen) { be_set_error(why); import_state = 3; }
            };
            if (![[NSFileManager defaultManager] isReadableFileAtPath:p]) { fail(@"I can't read that file."); return; }
            NSString *key = be_clip_key(p);
            BEClip *had = [opened() objectForKey:key];
            if (had) { if (gen == import_gen) { clip = had; import_state = 2; } return; }
            AVURLAsset *a = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:p]
                                                options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            [a loadValuesAsynchronouslyForKeys:@[@"tracks", @"duration"] completionHandler:^{ dispatch_semaphore_signal(sem); }];
            if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC))) { fail(@"The video took too long to open."); return; }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            AVAssetTrack *v = [a tracksWithMediaType:AVMediaTypeVideo].firstObject;
            AVAssetTrack *s = [a tracksWithMediaType:AVMediaTypeAudio].firstObject;
            if (!v) { fail(@"That file has no video I can open."); return; }
            CGRect r = CGRectApplyAffineTransform((CGRect){CGPointZero, v.naturalSize}, v.preferredTransform);
            BEClip *c = [BEClip new];
            c.asset = a; c.video = v; c.audio = s;
            c.duration = CMTimeGetSeconds(v.timeRange.duration);
            c.fps = v.nominalFrameRate;
#pragma clang diagnostic pop
            c.size = CGSizeMake(fabs(r.size.width), fabs(r.size.height));
            c.envelope = read_envelope(a, s);
            if (!(c.duration > 0) || c.size.width < 16 || c.size.height < 16) { fail(@"That video is empty."); return; }
            [opened() setObject:c forKey:key];
            if (gen == import_gen) { clip = c; import_state = 2; }
        }});
    }
}
int32_t be_import_state(void) { return import_state; }
double be_duration(void) { return import_state == 2 ? clip.duration : 0; }
double be_width(void) { return import_state == 2 ? clip.size.width : 0; }
double be_height(void) { return import_state == 2 ? clip.size.height : 0; }
double be_fps(void) { return import_state == 2 && clip.fps > 1 ? clip.fps : 30; }
uint64_t be_envelope(float *out, size_t cap) {
    if (import_state != 2) return 0;
    size_t n = MIN(clip.envelope.length / 4, cap);
    if (n && cap) memcpy(out, clip.envelope.bytes, n * 4);
    return clip.envelope.length / 4;
}
void be_forget_clip(void) { import_gen++; clip = nil; import_state = 0; }

// MARK: Faces

static NSData *faces; static _Atomic int faces_state; // 0 idle, 1 looking, 2 done

// Looks for the biggest face in up to 40 frames spread over the clip. All on this Mac.
void be_find_faces(void) {
    BEClip *c = clip;
    if (!c) return;
    faces_state = 1;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ @autoreleasepool {
        AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:c.asset];
        g.appliesPreferredTrackTransform = YES; g.maximumSize = CGSizeMake(640, 640);
        g.requestedTimeToleranceBefore = g.requestedTimeToleranceAfter = CMTimeMakeWithSeconds(0.4, 600);
        int n = (int)MIN(40, MAX(3, c.duration / 1.5));
        NSMutableData *out = [NSMutableData data];
        for (int i = 0; i < n && c == clip; i++) @autoreleasepool {
            double t = c.duration * (i + 0.5) / n;
            CGImageRef im = be_picture(g, t);
            if (!im) continue;
            VNDetectFaceRectanglesRequest *q = [VNDetectFaceRectanglesRequest new];
            [[[VNImageRequestHandler alloc] initWithCGImage:im options:@{}] performRequests:@[q] error:nil];
            CGImageRelease(im);
            CGRect best = CGRectZero;
            for (VNFaceObservation *f in q.results) if (f.confidence > 0.5 && f.boundingBox.size.height > best.size.height) best = f.boundingBox;
            if (best.size.height < 0.03) continue;
            double row[4] = { t, CGRectGetMidX(best), 1 - CGRectGetMidY(best), best.size.height };
            [out appendBytes:row length:sizeof row];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ if (c == clip) { faces = out; faces_state = 2; } });
    }});
}
int32_t be_faces_state(void) { return faces_state; }
uint64_t be_faces(double *out, size_t cap) {
    size_t n = faces.length / 8;
    if (cap >= n && n) memcpy(out, faces.bytes, faces.length);
    if (cap) faces_state = 0;
    return n;
}

// MARK: Voice

// Runs the clip's sound through Apple's voice isolation and saves it beside the other caches.
// Must be on the work queue. Returns nil when this Mac can't.
AVURLAsset *be_voice(BEClip *c) {
    if (c.voice || !c.audio) return c.voice;
    NSString *name = [NSString stringWithFormat:@"voice-%lx.caf", (unsigned long)be_clip_key(c.asset.URL.path).hash];
    NSURL *done = [NSURL fileURLWithPath:[be_cache_dir() stringByAppendingPathComponent:name]];
    if (![NSFileManager.defaultManager fileExistsAtPath:done.path]) {
        NSURL *raw = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".caf"]]];
        NSURL *part = [NSURL fileURLWithPath:[done.path stringByAppendingString:@".part.caf"]];
        AVAudioFormat *fmt = [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:1];
        NSDictionary *pcm = @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @1, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO};
        BOOL ok = NO;
        @autoreleasepool {
            AVAssetReader *r = [AVAssetReader assetReaderWithAsset:c.asset error:nil];
            AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:c.audio outputSettings:pcm];
            AVAudioFile *f = [[AVAudioFile alloc] initForWriting:raw settings:pcm commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:nil];
            if (r && f && [r canAddOutput:o]) {
                [r addOutput:o];
                ok = [r startReading];
                CMSampleBufferRef sb;
                while (ok && (sb = [o copyNextSampleBuffer])) {
                    AVAudioFrameCount n = (AVAudioFrameCount)CMSampleBufferGetNumSamples(sb);
                    AVAudioPCMBuffer *b = n ? [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:n] : nil;
                    if (b) { b.frameLength = n; CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, 0, (int32_t)n, b.mutableAudioBufferList); ok = [f writeFromBuffer:b error:nil]; }
                    CFRelease(sb);
                }
            }
        }
        if (ok) @autoreleasepool {
            AVAudioFile *in = [[AVAudioFile alloc] initForReading:raw error:nil];
            AVAudioEngine *e = [AVAudioEngine new];
            AVAudioPlayerNode *p = [AVAudioPlayerNode new];
            AudioComponentDescription d = { kAudioUnitType_Effect, kAudioUnitSubType_AUSoundIsolation, kAudioUnitManufacturer_Apple, 0, 0 };
            ok = AudioComponentFindNext(NULL, &d) != NULL && in.length > 0;
            if (ok) {
                AVAudioUnitEffect *fx = [[AVAudioUnitEffect alloc] initWithAudioComponentDescription:d];
                [e attachNode:p]; [e attachNode:fx];
                [e connect:p to:fx format:fmt]; [e connect:fx to:e.mainMixerNode format:fmt];
                ok = [e enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:fmt maximumFrameCount:4096 error:nil];
                // Apple's unit keeps its model in one temporary file for all programs, and replaces a file that another
                // program left there. A start in that very moment fails, so it is tried again a little later.
                for (int left = 8; ok && ![e startAndReturnError:nil]; left--) { if (left) usleep(50000 + arc4random_uniform(100000)); else ok = NO; }
                AudioUnitSetParameter(fx.audioUnit, kAUSoundIsolationParam_WetDryMixPercent, kAudioUnitScope_Global, 0, 100, 0);
                AudioUnitSetParameter(fx.audioUnit, kAUSoundIsolationParam_SoundToIsolate, kAudioUnitScope_Global, 0, kAUSoundIsolationSoundType_Voice, 0);
                AVAudioFramePosition late = (AVAudioFramePosition)(fx.AUAudioUnit.latency * 48000 + 0.5), want = in.length, seen = 0, wrote = 0;
                AVAudioFile *out = ok ? [[AVAudioFile alloc] initForWriting:part settings:pcm commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:nil] : nil;
                [p scheduleFile:in atTime:nil completionHandler:nil];
                if (ok) [p play];
                AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:fmt frameCapacity:4096];
                while (ok && out && wrote < want) {
                    AVAudioEngineManualRenderingStatus st = [e renderOffline:4096 toBuffer:b error:nil];
                    if (st != AVAudioEngineManualRenderingStatusSuccess && st != AVAudioEngineManualRenderingStatusInsufficientDataFromInputNode) { ok = NO; break; }
                    AVAudioFramePosition skip = MIN(MAX(late - seen, 0), b.frameLength), n = MIN(b.frameLength - skip, want - wrote);
                    seen += b.frameLength;
                    if (n <= 0) { if (!b.frameLength) { ok = NO; } continue; }
                    // The unit answers late by its latency; dropping that much keeps lips and sound together.
                    if (skip) memmove(b.floatChannelData[0], b.floatChannelData[0] + skip, n * 4);
                    b.frameLength = (AVAudioFrameCount)n;
                    ok = [out writeFromBuffer:b error:nil];
                    wrote += n;
                }
                ok = ok && out;
                [e stop];
            }
        }
        [NSFileManager.defaultManager removeItemAtURL:raw error:nil];
        if (ok) [NSFileManager.defaultManager moveItemAtURL:part toURL:done error:nil]; else [NSFileManager.defaultManager removeItemAtURL:part error:nil];
        if (!ok) return nil;
    }
    c.voice = [AVURLAsset URLAssetWithURL:done options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
    return c.voice;
}
