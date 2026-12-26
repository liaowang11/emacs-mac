/* Emacs module that posts AppKit events to the Emacs it is loaded into, for
   events.el.  This needs no permission, unlike posting events from outside.  */
#import <AppKit/AppKit.h>
#include "emacs-module.h"
int plugin_is_GPL_compatible;
static long I (emacs_env *e, emacs_value v) { return e->extract_integer (e, v); }
static NSWindow *win (void)
{ __block NSWindow *w = nil; w = NSApp.keyWindow; if (!w) for (NSWindow *x in NSApp.orderedWindows) if (x.visible && [NSStringFromClass (x.class) hasPrefix:@"EmacsWindow"]) { w = x; break; } return w; }
/* (evt-mouse TYPE X Y CLICKS) */
static emacs_value mouse (emacs_env *e, ptrdiff_t n, emacs_value *a, void *d)
{
  long t = I (e, a[0]), x = I (e, a[1]), y = I (e, a[2]);
  dispatch_async (dispatch_get_main_queue (), ^{
    NSWindow *w = win (); if (!w) return;
    NSEvent *ev = [NSEvent mouseEventWithType:t location:NSMakePoint (x, w.frame.size.height - y) modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    [NSApp postEvent:ev atStart:NO]; });
  return e->intern (e, "t");
}
/* (evt-key CODE CHAR MODS) */
static emacs_value key (emacs_env *e, ptrdiff_t n, emacs_value *a, void *d)
{
  long code = I (e, a[0]), ch = I (e, a[1]), m = I (e, a[2]);
  dispatch_async (dispatch_get_main_queue (), ^{
    NSWindow *w = win (); NSString *s = [NSString stringWithFormat:@"%C", (unichar) ch];
    for (int i = 0; i < 2; i++)
      [NSApp postEvent:[NSEvent keyEventWithType:(i ? NSEventTypeKeyUp : NSEventTypeKeyDown) location:NSZeroPoint modifierFlags:m timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil characters:s charactersIgnoringModifiers:s isARepeat:NO keyCode:code] atStart:NO]; });
  return e->intern (e, "t");
}
/* (evt-scroll DY X Y) */
static emacs_value scroll (emacs_env *e, ptrdiff_t n, emacs_value *a, void *d)
{
  long dy = I (e, a[0]), x = I (e, a[1]), y = I (e, a[2]);
  dispatch_async (dispatch_get_main_queue (), ^{
    NSWindow *w = win (); if (!w) return;
    CGEventRef c = CGEventCreateScrollWheelEvent (NULL, kCGScrollEventUnitPixel, 1, (int) dy);
    NSPoint p = [w convertPointToScreen:NSMakePoint (x, w.frame.size.height - y)];
    CGEventSetLocation (c, CGPointMake (p.x, NSScreen.screens[0].frame.size.height - p.y));
    CGEventSetIntegerValueField (c, 51 /* window */, w.windowNumber);
    [NSApp postEvent:[NSEvent eventWithCGEvent:c] atStart:NO]; CFRelease (c); });
  return e->intern (e, "t");
}
/* (evt-ax): read the accessibility attributes of the key window's views, as VoiceOver does */
static void walk (id o, int depth, long *cnt)
{
  if (depth > 6 || !o) return;
  for (NSString *k in @[NSAccessibilityRoleAttribute, NSAccessibilityValueAttribute, NSAccessibilitySelectedTextRangeAttribute, NSAccessibilityNumberOfCharactersAttribute, NSAccessibilityVisibleCharacterRangeAttribute, NSAccessibilitySelectedTextAttribute])
    @try { if ([[o accessibilityAttributeNames] containsObject:k]) { [o accessibilityAttributeValue:k]; ++*cnt; } } @catch (id x) {}
  @try { if ([[o accessibilityParameterizedAttributeNames] containsObject:NSAccessibilityBoundsForRangeParameterizedAttribute]) { [o accessibilityAttributeValue:NSAccessibilityBoundsForRangeParameterizedAttribute forParameter:[NSValue valueWithRange:NSMakeRange (0, 5)]]; [o accessibilityAttributeValue:NSAccessibilityStringForRangeParameterizedAttribute forParameter:[NSValue valueWithRange:NSMakeRange (0, 50)]]; } } @catch (id x) {}
  if ([o isKindOfClass:NSView.class]) for (NSView *s in [o subviews]) walk (s, depth + 1, cnt);
}
static long axn;
static emacs_value ax (emacs_env *e, ptrdiff_t n, emacs_value *a, void *d)
{ dispatch_async (dispatch_get_main_queue (), ^{ walk (win ().contentView, 0, &axn); }); return e->make_integer (e, axn); }
static void def (emacs_env *e, const char *nm, int ar, emacs_function f)
{ emacs_value v[2] = { e->intern (e, nm), e->make_function (e, ar, ar, f, "", NULL) }; e->funcall (e, e->intern (e, "defalias"), 2, v); }
int emacs_module_init (struct emacs_runtime *rt)
{ emacs_env *e = rt->get_environment (rt); def (e, "evt-mouse", 3, mouse); def (e, "evt-key", 3, key); def (e, "evt-scroll", 3, scroll); def (e, "evt-ax", 0, ax);
  /* A drag that starts in a title bar waits for a mouse-up in a nested loop.  */
  dispatch_source_t t = dispatch_source_create (DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue ()); static dispatch_source_t keep; keep = t;
  dispatch_source_set_timer (t, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, 0);
  dispatch_source_set_event_handler (t, ^{ NSWindow *w = win (); if (w) [NSApp postEvent:[NSEvent mouseEventWithType:2 location:NSMakePoint (50, 50) modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0] atStart:NO]; });
  dispatch_resume (t);
  /* In the active app, menus take no notice of posted keys: close them.  */
  [NSNotificationCenter.defaultCenter addObserverForName:NSMenuDidBeginTrackingNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
      NSMenu *menu = n.object;
      NSTimer *c = [NSTimer timerWithTimeInterval:0.4 repeats:NO block:^(NSTimer *x) { [menu cancelTracking]; }];
      [NSRunLoop.mainRunLoop addTimer:c forMode:NSRunLoopCommonModes]; [NSRunLoop.mainRunLoop addTimer:c forMode:NSEventTrackingRunLoopMode]; }];
  return 0; }
