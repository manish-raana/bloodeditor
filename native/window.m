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

// MARK: Right-clicks, files opened from the Finder, and the menu bar

// The toolkit only passes on the left button, so the others are caught before it sees them.
static NSPoint asked_at; static BOOL asked;
static NSMutableArray<NSString *> *opened;
static void open_urls(id self, SEL _c, NSApplication *app, NSArray<NSURL *> *urls) {
    for (NSURL *u in urls) if (u.isFileURL) [opened addObject:u.path];
}
// Before anything runs, because a file double-clicked in the Finder is handed over while the app starts.
__attribute__((constructor)) static void hear_files(void) {
    opened = [NSMutableArray array];
    Class c = objc_getClass("UiAppDelegate");
    if (c) class_replaceMethod(c, @selector(application:openURLs:), (IMP)open_urls, "v@:@@");
}
// Called until it says yes.
int32_t be_watch(void) {
    static BOOL watching;
    @autoreleasepool {
        if (!watching && NSApp) {
            watching = YES;
            static BOOL held;
            [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskRightMouseDown | NSEventMaskLeftMouseDown | NSEventMaskLeftMouseUp handler:^NSEvent *(NSEvent *e) {
                if (e.type == NSEventTypeLeftMouseUp) { BOOL mine = held; held = NO; return mine ? nil : e; }
                if (e.type == NSEventTypeLeftMouseDown && !(e.modifierFlags & NSEventModifierFlagControl)) return e;
                NSWindow *w = main_window();
                if (!w || e.window != w) return e;
                NSPoint p = [w.contentView convertPoint:e.locationInWindow fromView:nil];
                asked_at = NSMakePoint(p.x, w.contentView.isFlipped ? p.y : w.contentView.bounds.size.height - p.y);
                asked = YES;
                held = e.type == NSEventTypeLeftMouseDown;
                return nil;
            }];
        }
        return watching;
    }
}
int32_t be_right_click(double *out, size_t n) { if (!asked || n < 2) return 0; asked = NO; out[0] = asked_at.x; out[1] = asked_at.y; return 1; }
uint64_t be_take_opened(uint8_t *out, size_t cap) {
    @autoreleasepool { if (!opened.count) return 0; size_t n = be_copy(opened[0], out, cap); [opened removeObjectAtIndex:0]; return n; }
}

static uint64_t rows_on, rows_ticked; static int row_picked = -1;
@interface BEMenus : NSObject <NSMenuDelegate, NSMenuItemValidation>
@end
@implementation BEMenus
- (void)pick:(NSMenuItem *)i { row_picked = (int)i.tag; }
- (BOOL)validateMenuItem:(NSMenuItem *)i {
    i.state = (rows_ticked >> i.tag) & 1 ? NSControlStateValueOn : NSControlStateValueOff;
    return (rows_on >> i.tag) & 1;
}
// The menus only show the shortcuts. The window acts on them, because it knows whether text is being typed.
- (BOOL)menuHasKeyEquivalent:(NSMenu *)m forEvent:(NSEvent *)e target:(id *)to action:(SEL *)what {
    const NSEventModifierFlags all = NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagFunction;
    for (NSMenuItem *i in m.itemArray) {
        if (i.target == self || !i.keyEquivalent.length || !i.action) continue;
        if ([i.keyEquivalent isEqualToString:e.charactersIgnoringModifiers.lowercaseString] && (i.keyEquivalentModifierMask & all) == (e.modifierFlags & all)) { *to = i.target; *what = i.action; return YES; }
    }
    return NO;
}
@end

static void set_keys(NSMenuItem *i, NSString *k) {
    NSEventModifierFlags f = 0;
    while (k.length > 1) {
        unichar c = [k characterAtIndex:0];
        if (c == 0x2318) f |= NSEventModifierFlagCommand; else if (c == 0x21E7) f |= NSEventModifierFlagShift; else if (c == 0x2325) f |= NSEventModifierFlagOption; else break;
        k = [k substringFromIndex:1];
    }
    NSDictionary *named = @{@"Space": @" ", @"⌫": @"\b", @"↩": @"\r", @"−": @"-",
        @"←": [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey], @"→": [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey],
        @"↑": [NSString stringWithFormat:@"%C", (unichar)NSUpArrowFunctionKey], @"↓": [NSString stringWithFormat:@"%C", (unichar)NSDownArrowFunctionKey]};
    i.keyEquivalent = named[k] ?: k.lowercaseString;
    i.keyEquivalentModifierMask = f;
}

// Adds the menus described in `json` to the ones the toolkit made. Returns 1 once they are there.
int32_t be_menus(const uint8_t *json, size_t n) {
    static BEMenus *it;
    @autoreleasepool {
        NSMenu *bar = NSApp.mainMenu;
        if (it) return 1;
        if (bar.numberOfItems < 2) return 0;
        NSArray *all = [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:n] options:0 error:nil];
        if (![all isKindOfClass:NSArray.class]) return 0;
        it = [BEMenus new];
        int tag = 0;
        NSInteger at = 1; // after the app's own menu
        for (NSDictionary *d in all) {
            NSString *title = d[@"title"];
            NSMenuItem *top = [bar itemWithTitle:title];
            if (!top) for (NSMenuItem *i in bar.itemArray) if ([i.submenu.title isEqualToString:title]) top = i;
            NSMenu *menu = top.submenu;
            if (!menu) {
                menu = [[NSMenu alloc] initWithTitle:title];
                top = [[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""];
                top.submenu = menu;
                if ([title isEqualToString:@"Help"]) [bar addItem:top]; else [bar insertItem:top atIndex:MIN(at, bar.numberOfItems)];
            }
            at = MAX(at, [bar indexOfItem:top] + 1);
            // Edit stays right after File.
            if ([title isEqualToString:@"File"]) for (NSMenuItem *i in bar.itemArray) if ([i.submenu.title isEqualToString:@"Edit"]) at = MAX(at, [bar indexOfItem:i] + 1);
            for (NSDictionary *r in d[@"rows"]) {
                NSString *label = r[@"t"];
                if (!label.length) { if (menu.numberOfItems) [menu addItem:NSMenuItem.separatorItem]; tag++; continue; }
                NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:label action:@selector(pick:) keyEquivalent:@""];
                set_keys(i, r[@"k"]);
                i.target = it; i.tag = tag++;
                [menu addItem:i];
            }
            menu.delegate = it;
            if ([title isEqualToString:@"Help"]) NSApp.helpMenu = menu;
        }
        NSMenu *app = bar.itemArray[0].submenu;
        if (app && ![app.itemArray.firstObject.title hasPrefix:@"About"]) {
            [app insertItem:[[NSMenuItem alloc] initWithTitle:@"About Blood Editor" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""] atIndex:0];
            [app insertItem:NSMenuItem.separatorItem atIndex:1];
        }
        return 1;
    }
}
void be_menu_rows(uint64_t on, uint64_t ticked) { rows_on = on; rows_ticked = ticked; }
int32_t be_menu_take(void) { int n = row_picked; row_picked = -1; return n; }
