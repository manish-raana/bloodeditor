// Writes the finished video: any size, frame rate and quality, checked once it is on disk.
#import "be.h"

static _Atomic int export_state; // 0 idle, 1 running, 2 done, 3 failed, 4 cancelled
static _Atomic double export_done;
static _Atomic int export_stop;
static NSString *export_info = @"";

// Opens the file that was written and compares it with what was asked for.
static NSString *check(NSURL *u, double dur, CGSize size, BOOL sound) {
    AVURLAsset *a = [AVURLAsset URLAssetWithURL:u options:@{AVURLAssetPreferPreciseDurationAndTimingKey: @YES}];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    AVAssetTrack *v = [a tracksWithMediaType:AVMediaTypeVideo].firstObject, *s = [a tracksWithMediaType:AVMediaTypeAudio].firstObject;
    if (!v) return @"it has no picture";
    double vd = CMTimeGetSeconds(v.timeRange.duration);
    if (fabs(vd - dur) > 0.15) return [NSString stringWithFormat:@"it is %.2f s long instead of %.2f s", vd, dur];
    if (fabs(v.naturalSize.width - size.width) > 1 || fabs(v.naturalSize.height - size.height) > 1) return @"its size is wrong";
    if (sound && !s) return @"its sound is missing";
    if (sound && fabs(CMTimeGetSeconds(CMTimeRangeGetEnd(s.timeRange)) - vd) > 0.25) return @"its sound and picture don't end together";
#pragma clang diagnostic pop
    AVAssetImageGenerator *g = [AVAssetImageGenerator assetImageGeneratorWithAsset:a];
    g.maximumSize = CGSizeMake(64, 64);
    for (int i = 0; i < 3; i++) {
        CGImageRef im = be_picture(g, MAX(0, dur * i / 2.0 - (i == 2 ? 0.1 : 0)));
        if (!im) return @"part of it can't be played";
        CGImageRelease(im);
    }
    unsigned long long bytes = [[NSFileManager.defaultManager attributesOfItemAtPath:u.path error:nil][NSFileSize] unsignedLongLongValue];
    int whole = (int)(vd + 0.5);
    @synchronized([BEEdit class]) { export_info = [NSString stringWithFormat:@"%.0f × %.0f · %.4g fps · %d:%02d · %.1f MB", size.width, size.height, round(v.nominalFrameRate * 100) / 100, whole / 60, whole % 60, bytes / 1e6]; }
    return nil;
}

static NSString *write_video(BEEdit *e, NSDictionary *o, NSURL *to) {
    NSError *err = nil;
    NSString *codec = o[@"codec"]; BOOL prores = [codec isEqual:@"prores"];
    AVAssetReader *r = [AVAssetReader assetReaderWithAsset:e.comp error:&err];
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:to fileType:prores ? AVFileTypeQuickTimeMovie : AVFileTypeMPEG4 error:&err];
    if (!r || !w) return err.localizedDescription;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSArray *vts = [e.comp tracksWithMediaType:AVMediaTypeVideo];
    NSMutableArray *ats = [NSMutableArray array];
    for (AVAssetTrack *t in [e.comp tracksWithMediaType:AVMediaTypeAudio]) if (CMTimeGetSeconds(t.timeRange.duration) > 0) [ats addObject:t];
#pragma clang diagnostic pop
    AVAssetReaderVideoCompositionOutput *vo = [AVAssetReaderVideoCompositionOutput assetReaderVideoCompositionOutputWithVideoTracks:vts videoSettings:@{
        (id)kCVPixelBufferPixelFormatTypeKey: @(prores ? kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{}}];
    vo.videoComposition = e.video; vo.alwaysCopiesSampleData = NO;
    [r addOutput:vo];
    double fps = 1 / CMTimeGetSeconds(e.video.frameDuration);
    NSMutableDictionary *vs = [@{ AVVideoCodecKey: prores ? AVVideoCodecTypeAppleProRes422 : [codec isEqual:@"hevc"] ? AVVideoCodecTypeHEVC : AVVideoCodecTypeH264,
        AVVideoWidthKey: @(e.render.width), AVVideoHeightKey: @(e.render.height),
        AVVideoColorPropertiesKey: @{AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2}} mutableCopy];
    if (!prores) {
        NSMutableDictionary *c = [@{AVVideoAverageBitRateKey: @(MAX(be_num(o[@"mbps"], 12), 0.5) * 1e6), AVVideoExpectedSourceFrameRateKey: @(fps), AVVideoMaxKeyFrameIntervalDurationKey: @2} mutableCopy];
        if (![codec isEqual:@"hevc"]) c[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel;
        vs[AVVideoCompressionPropertiesKey] = c;
    }
    AVAssetWriterInput *vi = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:vs];
    vi.expectsMediaDataInRealTime = NO;
    if (![w canAddInput:vi]) return @"This Mac can't write that format.";
    [w addInput:vi];
    AVAssetReaderAudioMixOutput *ao = nil; AVAssetWriterInput *ai = nil;
    if (ats.count && [o[@"audio"] boolValue]) {
        ao = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:ats audioSettings:@{AVFormatIDKey: @(kAudioFormatLinearPCM), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVLinearPCMBitDepthKey: @32, AVLinearPCMIsFloatKey: @YES, AVLinearPCMIsNonInterleaved: @NO, AVLinearPCMIsBigEndianKey: @NO}];
        ao.audioMix = e.mix; ao.alwaysCopiesSampleData = NO;
        [r addOutput:ao];
        ai = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:@{AVFormatIDKey: @(kAudioFormatMPEG4AAC), AVSampleRateKey: @48000, AVNumberOfChannelsKey: @2, AVEncoderBitRateKey: @(MAX(be_num(o[@"kbps"], 192), 64) * 1000)}];
        ai.expectsMediaDataInRealTime = NO;
        [w addInput:ai];
    }
    w.shouldOptimizeForNetworkUse = YES;
    if (![w startWriting]) return w.error.localizedDescription;
    if (![r startReading]) { [w cancelWriting]; return r.error.localizedDescription; }
    [w startSessionAtSourceTime:kCMTimeZero];
    dispatch_group_t all = dispatch_group_create();
    void (^pump)(AVAssetWriterInput *, AVAssetReaderOutput *, BOOL) = ^(AVAssetWriterInput *in, AVAssetReaderOutput *out, BOOL picture) {
        dispatch_group_enter(all);
        dispatch_queue_t q = dispatch_queue_create("bloodeditor.export", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0));
        __block BOOL ended = NO;
        [in requestMediaDataWhenReadyOnQueue:q usingBlock:^{
            while (!ended && in.readyForMoreMediaData) @autoreleasepool {
                CMSampleBufferRef sb = export_stop ? NULL : [out copyNextSampleBuffer];
                BOOL ok = sb && [in appendSampleBuffer:sb];
                if (sb && picture) export_done = MIN(0.99, CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sb)) / e.duration);
                if (sb) CFRelease(sb);
                if (!ok) { ended = YES; [in markAsFinished]; dispatch_group_leave(all); }
            }
        }];
    };
    pump(vi, vo, YES);
    if (ai) pump(ai, ao, NO);
    dispatch_group_wait(all, DISPATCH_TIME_FOREVER);
    if (export_stop) { [r cancelReading]; [w cancelWriting]; return nil; }
    if (r.status == AVAssetReaderStatusFailed) { [w cancelWriting]; return r.error.localizedDescription; }
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [w endSessionAtSourceTime:CMTimeMakeWithSeconds(e.duration, 48000)];
    [w finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(sem); }];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    return w.status == AVAssetWriterStatusCompleted ? nil : w.error.localizedDescription;
}

// Writes `edit` with `options` (short, fps, codec, mbps, kbps, audio) to `path`.
int32_t be_export(const uint8_t *edit, size_t en, const uint8_t *options, size_t on, const uint8_t *path, size_t n) {
    @autoreleasepool {
        BEClip *c = be_clip();
        if (!c || export_state == 1) return -1;
        NSURL *dst = [NSURL fileURLWithPath:be_str(path, n)];
        if ([dst.URLByResolvingSymlinksInPath.path isEqualToString:c.asset.URL.URLByResolvingSymlinksInPath.path]) {
            be_set_error(@"Pick a different name, so your original clip isn't replaced."); export_state = 3; return -1;
        }
        NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:edit length:en] options:0 error:nil];
        NSDictionary *o = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:options length:on] options:0 error:nil];
        export_state = 1; export_done = 0; export_stop = 0;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{ @autoreleasepool {
            NSFileManager *fm = NSFileManager.defaultManager;
            // Written beside the target and moved into place, so a failed export leaves no broken file.
            NSURL *tmp = [dst.URLByDeletingLastPathComponent URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.partial.%@", NSUUID.UUID.UUIDString, dst.pathExtension]];
            NSString *why = nil;
            double fps = be_num(o[@"fps"], 0);
            BEEdit *e = be_build(d, c, MAX(be_num(o[@"short"], 1080), 240), fps > 0 ? fps : MIN(MAX(c.fps, 10), 60), &why);
            if (e) why = write_video(e, o, tmp);
            if (e && !why && !export_stop) {
                NSString *bad = check(tmp, e.duration, e.render, [o[@"audio"] boolValue] && (e.speech || e.song || e.hits));
                NSError *err = nil;
                if (bad) why = [NSString stringWithFormat:@"The exported file didn't pass its check: %@.", bad];
                else if (![fm replaceItemAtURL:dst withItemAtURL:tmp backupItemName:nil options:0 resultingItemURL:nil error:&err]) why = err.localizedDescription;
            }
            [fm removeItemAtURL:tmp error:nil];
            if (export_stop) export_state = 4; else if (why) { be_set_error(why); export_state = 3; } else { export_done = 1; export_state = 2; }
        }});
        return 0;
    }
}
int32_t be_export_state(void) { return export_state; }
double be_export_progress(void) { return export_done; }
void be_export_cancel(void) { export_stop = 1; }
void be_export_reset(void) { if (export_state != 1) export_state = 0; }
uint64_t be_export_info(uint8_t *out, size_t cap) { @autoreleasepool { @synchronized([BEEdit class]) { return be_copy(export_info, out, cap); } } }
