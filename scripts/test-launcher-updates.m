// Drive the actual launcher menu action. Stub only the network, onscreen
// presentation and browser in this test process, never the version comparison.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <assert.h>

typedef void (^Completion)(NSData *, NSURLResponse *, NSError *);

@interface TestUpdateTask : NSObject
@property(copy) Completion completion;
@property BOOL resumed, cancelled;
@end

@implementation TestUpdateTask
- (void)resume { self.resumed = YES; }
- (void)cancel { self.cancelled = YES; }
- (void)reply:(NSInteger)status body:(id)body
{
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/"];
    NSHTTPURLResponse *response = [[[NSHTTPURLResponse alloc] initWithURL:url statusCode:status
        HTTPVersion:nil headerFields:nil] autorelease];
    NSData *data = [NSJSONSerialization dataWithJSONObject:body options:0 error:NULL];
    NSError *error = status ? nil : [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
    self.completion(data, response, error);
    self.completion = nil;
    // Drain the result queued on the main thread, including a late reply after Cancel.
    dispatch_async(dispatch_get_main_queue(), ^{ CFRunLoopStop(CFRunLoopGetMain()); });
    assert(CFRunLoopRunInMode(kCFRunLoopDefaultMode, 2, false) == kCFRunLoopRunStopped);
}
@end

static TestUpdateTask *task;
static NSWindow *panel;
static NSAlert *alert;
static NSModalResponse choice;
static NSURL *opened;

static void start(NSMenuItem *item, NSModalResponse response)
{
    [alert release]; alert = nil;
    [opened release]; opened = nil;
    choice = response;
    assert([NSApp sendAction:item.action to:item.target from:item]);
    assert(task.resumed && !task.cancelled);
}

static NSDictionary *release(NSString *tag)
{
    return @{@"tag_name":tag, @"draft":@NO, @"prerelease":@NO, @"html_url":@"https://example.invalid"};
}

void testLauncherUpdates(NSMenuItem *item)
{
    setenv("WINE_MAC_LAUNCHER_VERSION", "1.9.3", 1);
    assert(class_addMethod(item.target, @selector(makeKeyAndOrderFront:),
        imp_implementationWithBlock(^(NSWindow *window, id sender) { panel = window; }), "v@:@"));
    method_setImplementation(class_getInstanceMethod(NSURLSession.sharedSession.class,
        @selector(dataTaskWithRequest:completionHandler:)), imp_implementationWithBlock(
        ^id(NSURLSession *session, NSURLRequest *request, Completion completion) {
            assert([request.URL.absoluteString isEqual:@"https://api.github.com/repos/lazuee/obsidian-games-on-mac/releases/latest"]);
            assert(!request.HTTPShouldHandleCookies && ![request valueForHTTPHeaderField:@"Authorization"]);
            task = [[[TestUpdateTask alloc] init] autorelease];
            task.completion = completion;
            return task;
        }));
    method_setImplementation(class_getInstanceMethod(NSAlert.class, @selector(runModal)),
        imp_implementationWithBlock(^NSModalResponse(NSAlert *result) {
            assert([NSThread isMainThread] && !alert);
            alert = [result retain];
            return choice;
        }));
    method_setImplementation(class_getInstanceMethod(NSWorkspace.sharedWorkspace.class, @selector(openURL:)),
        imp_implementationWithBlock(^BOOL(NSWorkspace *workspace, NSURL *url) {
            opened = [url retain];
            return YES;
        }));

    start(item, NSAlertFirstButtonReturn);
    assert([panel.title isEqual:@"Software Update"]);
    NSButton *cancel = nil;
    BOOL checking = NO, progress = NO, icon = NO;
    for (id view in panel.contentView.subviews)
    {
        if ([view isKindOfClass:NSButton.class]) cancel = view;
        if ([view isKindOfClass:NSTextField.class]) checking = [[view stringValue] isEqual:@"Checking for updates…"];
        if ([view isKindOfClass:NSProgressIndicator.class])
            progress = [view isIndeterminate] && [(NSProgressIndicator *)view style] == NSProgressIndicatorStyleBar;
        if ([view isKindOfClass:NSImageView.class]) icon = [view image] != nil;
    }
    assert(checking && progress && icon && [cancel.title isEqual:@"Cancel"] && [cancel.keyEquivalent isEqual:@"\e"]);
    TestUpdateTask *first = task;
    start(item, NSAlertFirstButtonReturn);
    assert(first == task);
    [cancel performClick:nil];
    assert(first.cancelled);
    start(item, NSAlertSecondButtonReturn);
    [first reply:200 body:release(@"v2.0.0")];
    assert(!alert && !opened);
    [task reply:200 body:release(@"v1.9.3")];
    assert([alert.messageText isEqual:@"You’re up to date!"]);
    assert([alert.informativeText isEqual:@"Obsidian Games 1.9.3 is currently the newest version available."]);
    assert([alert.buttons.firstObject.title isEqual:@"OK"] && [alert.buttons.lastObject.title isEqual:@"Version History"]);
    assert([opened.absoluteString isEqual:@"https://github.com/lazuee/obsidian-games-on-mac/releases"]);

    start(item, NSAlertFirstButtonReturn);
    [task reply:200 body:release(@"v1.10.0")];
    assert([alert.informativeText containsString:@"1.10.0"] && [alert.informativeText containsString:@"1.9.3"]);
    assert([opened.absoluteString isEqual:@"https://github.com/lazuee/obsidian-games-on-mac/releases/tag/v1.10.0"]);
    start(item, NSAlertSecondButtonReturn);
    [task reply:200 body:release(@"v2.0.0")];
    assert([alert.buttons[1].title isEqual:@"Not Now"] && !opened);
    start(item, NSAlertThirdButtonReturn);
    [task reply:200 body:release(@"v2.0.0")];
    assert([opened.absoluteString isEqual:@"https://github.com/lazuee/obsidian-games-on-mac/releases"]);
    start(item, NSAlertFirstButtonReturn);
    [task reply:200 body:release(@"v1.8.10")];
    assert([alert.messageText isEqual:@"You’re up to date!"] && !opened);

    for (NSNumber *status in @[@0, @404, @429, @500])
    {
        start(item, NSAlertFirstButtonReturn);
        [task reply:status.integerValue body:release(@"v1.9.3")];
        assert([alert.messageText isEqual:@"Couldn’t check for updates"] && !opened);
    }
    for (id bad in @[@[], release(@"v1.2.3/other"), release(@"v2.0.0-beta"),
                     @{@"tag_name":@"v2.0.0", @"draft":@YES, @"prerelease":@NO},
                     @{@"tag_name":@"v2.0.0", @"draft":@NO, @"prerelease":@YES}])
    {
        start(item, NSAlertFirstButtonReturn);
        [task reply:200 body:bad];
        assert([alert.messageText isEqual:@"Couldn’t check for updates"] && !opened);
    }
    unsetenv("WINE_MAC_LAUNCHER_VERSION");
    start(item, NSAlertFirstButtonReturn);
    [task reply:200 body:release(@"v1.9.3")];
    assert([alert.messageText isEqual:@"Couldn’t check for updates"] && !opened);
    [alert release];
}
