// The window around the app: files dropped on it, the bar across its top, and full screen.
#import "be.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSString *dropped; static _Atomic int hovering;
static NSURL *movie_in(id<NSDraggingInfo> info) {
    NSArray *u = [info.draggingPasteboard readObjectsForClasses:@[NSURL.class] options:@{
        NSPasteboardURLReadingFileURLsOnlyKey: @YES, NSPasteboardURLReadingContentsConformToTypesKey: @[@"public.movie", @"public.audio", @"public.image"]}];
    return u.firstObject;
}
static NSDragOperation drag_in(id self, SEL _c, id<NSDraggingInfo> i) { BOOL ok = movie_in(i) != nil; hovering = ok; return ok ? NSDragOperationCopy : NSDragOperationNone; }
static void drag_out(id self, SEL _c, id<NSDraggingInfo> i) { hovering = 0; }
static BOOL drag_drop(id self, SEL _c, id<NSDraggingInfo> i) { hovering = 0; dropped = movie_in(i).path; return dropped != nil; }

// AppKit forwards a window's drag messages to its delegate. Returns 1 once a window accepts files.
int32_t be_accept_drops(void) {
    @autoreleasepool {
        for (NSWindow *w in NSApp.windows) {
            id del = w.delegate;
            if (!del || !w.isVisible) continue;
            Class k = object_getClass(del);
            class_addMethod(k, @selector(draggingEntered:), (IMP)drag_in, "Q@:@");
            class_addMethod(k, @selector(draggingUpdated:), (IMP)drag_in, "Q@:@");
            class_addMethod(k, @selector(draggingExited:), (IMP)drag_out, "v@:@");
            class_addMethod(k, @selector(performDragOperation:), (IMP)drag_drop, "B@:@");
            [w registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
            return 1;
        }
        return 0;
    }
}
int32_t be_drop_hover(void) { return hovering; }
uint64_t be_take_drop(uint8_t *out, size_t cap) {
    @autoreleasepool { if (!dropped) return 0; size_t n = be_copy(dropped, out, cap); dropped = nil; return n; }
}

// MARK: Controls in the title bar

// macOS keeps clicks in the title bar for moving the window. From hole_a points on they go to the
// controls drawn there instead, except between drag_a and drag_b, which still moves the window.
static double hole_a, drag_a, drag_b;
static NSView *title_hit(NSView *self, SEL _c, NSPoint p) {
    CGFloat x = [self.superview convertPoint:p toView:nil].x;
    if (x >= hole_a && (x < drag_a || x >= drag_b)) return nil;
    struct objc_super sup = { self, class_getSuperclass(object_getClass(self)) };
    return ((NSView *(*)(struct objc_super *, SEL, NSPoint))objc_msgSendSuper)(&sup, _c, p);
}
static BOOL not_a_handle(id _s, SEL _c) { return NO; }
static NSWindow *main_window(void);
void be_title_hole(double a, double from, double to) {
    hole_a = a; drag_a = from; drag_b = to;
    // The window's buttons sit in the middle of the app's taller bar. AppKit puts them back on every resize.
    @autoreleasepool {
        NSWindow *w = main_window();
        if (w && !(w.styleMask & NSWindowStyleMaskFullScreen)) for (int i = 0; i < 3; i++) {
            NSButton *b = [w standardWindowButton:(NSWindowButton)i];
            CGFloat y = b.superview.frame.size.height - 22 - b.frame.size.height / 2;
            if (b && fabs(b.frame.origin.y - y) > 0.5) [b setFrameOrigin:NSMakePoint(b.frame.origin.x, y)];
        }
    }
    static BOOL done;
    if (done) return;
    @autoreleasepool {
        for (NSWindow *w in NSApp.windows) {
            NSView *bar = [w standardWindowButton:NSWindowCloseButton].superview.superview;
            if (!bar || !w.isVisible || !(w.styleMask & NSWindowStyleMaskFullSizeContentView)) continue;
            Class k = objc_allocateClassPair(object_getClass(bar), "BETitleBar", 0);
            if (!k) return;
            class_addMethod(k, @selector(hitTest:), (IMP)title_hit, "@@:{CGPoint=dd}");
            objc_registerClassPair(k);
            object_setClass(bar, k);
            // Without this a press on a tab still counts as dragging the window.
            for (NSView *v = [w.contentView hitTest:NSMakePoint(NSMidX(w.contentView.frame), NSMidY(w.contentView.frame))]; v && v.superview != w.contentView.superview.superview; v = v.superview) {
                if (NSClassFromString(@"UiMetalView") == object_getClass(v)) class_addMethod(object_getClass(v), @selector(mouseDownCanMoveWindow), (IMP)not_a_handle, "c@:");
            }
            done = YES;
            return;
        }
    }
}

static NSWindow *main_window(void) {
    for (NSWindow *w in NSApp.windows) if (w.isVisible && (w.styleMask & NSWindowStyleMaskFullSizeContentView)) return w;
    return nil;
}
int32_t be_is_full(void) { return (main_window().styleMask & NSWindowStyleMaskFullScreen) != 0; }
void be_full(int32_t on) {
    @autoreleasepool {
        NSWindow *w = main_window();
        if (w && ((w.styleMask & NSWindowStyleMaskFullScreen) != 0) != (on != 0)) { w.collectionBehavior |= NSWindowCollectionBehaviorFullScreenPrimary; [w toggleFullScreen:nil]; }
    }
}
int32_t be_open(const uint8_t *path, size_t n) { @autoreleasepool { return [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:be_str(path, n)]] ? 0 : -1; } }
