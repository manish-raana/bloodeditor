// Shared by the native files. Blood calls every be_* function from the main thread.
#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <CoreImage/CoreImage.h>
#import <CoreText/CoreText.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#include <math.h>
#include <stdatomic.h>
#include <stdint.h>

#define ENV_PER_SECOND 50 // one loudness value each 20 ms

@interface BEClip : NSObject
@property AVURLAsset *asset;
@property AVAssetTrack *video;
@property AVAssetTrack *audio;
@property AVURLAsset *voice; // the same sound with only the speaker in it, once made
@property double duration, fps;
@property CGSize size;       // upright
@property NSData *envelope;  // float dB, ENV_PER_SECOND of them
@property (atomic) NSDictionary<NSString *, NSData *> *levels; // see be_levels
@end

typedef struct { double a, b, zoom, cx, cy; int joined; } Seg; // finished-video time and framing

// How a caption, title or motion piece looks; see CaptionStyle in plan.blood.
@interface BEStyle : NSObject {
@public
    double x, y, size, outline, shadow, back, leading, spacing; NSInteger weight, lines;
    NSColor *color, *highlight, *back_color; NSString *font, *align, *anim;
}
@end
NSFont *be_font(BEStyle *s, CGFloat pt);

// A title that moves: a word behind the speaker, a counter, a list or an end card.
@interface BEPiece : NSObject {
@public
    NSString *kind; NSArray<NSString *> *rows; NSArray<NSNumber *> *marks; // when each list item comes in
    BEStyle *style; double a, b; BOOL last; // `last`: it runs to the end of the video
    BOOL quiet; // no sound for this one
}
@end
CIImage *be_piece(BEPiece *p, double t, CGSize r);
CGRect be_piece_box(BEPiece *p, CGSize r); // shares of the frame, from the top left
// The moments the drawing and the sound share.
double be_item_time(BEPiece *p, NSUInteger i);  // when list item i comes in, in the finished video
double be_count_time(BEPiece *p);               // seconds from the start until a counter has settled
double be_count_at(BEPiece *p, double share);   // seconds from the start until it is `share` of the way

// The words over the video: captions, titles and motion pieces.
@interface BEText : NSObject
@property CGSize render;
- (CIImage *)behindAt:(double)t; // what goes behind the person, if anything
- (instancetype)initWithEdit:(NSDictionary *)d render:(CGSize)r;
- (CIImage *)imageAt:(double)t;
- (NSArray<BEPiece *> *)pieces;
- (int)boxAt:(double)t into:(double *)out; // 0 none, 1 caption, 2 title
+ (CGImageRef)sample:(NSDictionary *)style size:(CGSize)size CF_RETURNS_RETAINED;
@end

// Everything about an edit that can change without rebuilding it: framing and words.
@interface BELook : NSObject
@property NSData *segs;
@property BEText *text;
@property double fx, fy;
@property BOOL fit;
@property BOOL fine; // for export: the most careful cut-out of the person
@end

// What the live sound filter reads. A new one is swapped in whole, so the sound thread never sees half.
@interface BEToneState : NSObject
@property NSData *gain;     // float for each 20 ms of the finished video, or nil for no change
@property double strength;  // 0 the original sound, 1 only the voice
@property double low;       // 1 takes out low rumble
@end
@interface BETone : NSObject
@property (atomic) BEToneState *state;
@end

@interface BEEdit : NSObject
@property BETone *tone;
@property NSString *mix_key; // which volumes the mix was made with
@property AVMutableComposition *comp;
@property AVMutableVideoComposition *video;
@property AVMutableAudioMix *mix;
@property double duration;
@property CGSize render;
@property (atomic) BELook *look;
@property NSString *shape; // changes when the edit has to be rebuilt
@property NSString *hits_key; // which motion sounds it was built with
@property AVMutableCompositionTrack *speech, *clean, *song, *hits; // `clean`: the voice alone, beside `speech`
@end

dispatch_queue_t be_work(void);
NSString *be_str(const uint8_t *p, size_t n);
CGImageRef be_board_still(NSString *board) CF_RETURNS_RETAINED; // a storyboard's first picture
size_t be_copy(NSString *s, uint8_t *out, size_t cap);
void be_set_error(NSString *s);
double be_num(id v, double fallback);
NSString *be_cache_dir(void);
NSString *be_clip_key(NSString *path);
BEClip *be_clip(void);
AVURLAsset *be_piece_sound(BEPiece *p);
double be_sound_level(BEClip *c, double lift);
AVURLAsset *be_voice(BEClip *c);
void be_tone_on(AVMutableAudioMixInputParameters *to, BETone *tone, BOOL voice);
NSData *be_levels(BEClip *c, BOOL voice, BOOL low);
NSData *be_even(NSData *levels, NSArray<NSArray<NSNumber *> *> *list, double strength, double target, double volume, double top_db, double *lift);
BEEdit *be_current(void);
BEEdit *be_build(NSDictionary *d, BEClip *c, double max_short, double fps, NSString **why);
CVPixelBufferRef be_pixels(size_t w, size_t h) CF_RETURNS_RETAINED;
CGContextRef be_pixels_context(CVPixelBufferRef px) CF_RETURNS_RETAINED;
CGImageRef be_picture(AVAssetImageGenerator *g, double t) CF_RETURNS_RETAINED;
