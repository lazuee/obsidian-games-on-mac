// Drive the actual Check for Updates… flow. Stub only the network, the alert's answer, the browser,
// the process quit and the helper's launch. The download, extraction and install use the real
// ditto and sh, on temporary folders that stand in for /Applications.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <assert.h>

typedef void (^Completion)(id, NSURLResponse *, NSError *);

@interface TestUpdateTask : NSObject
@property(copy) Completion completion;
@property BOOL resumed, cancelled;
@property int64_t countOfBytesReceived, countOfBytesExpectedToReceive;
@end

@implementation TestUpdateTask
- (void)resume { self.resumed = YES; }
- (void)cancel { self.cancelled = YES; }

- (void)deliver:(id)payload status:(NSInteger)status
{
    NSURL *url = [NSURL URLWithString:@"https://api.github.com/"];
    NSHTTPURLResponse *response = [[[NSHTTPURLResponse alloc] initWithURL:url statusCode:status
        HTTPVersion:nil headerFields:nil] autorelease];
    NSError *error = status ? nil : [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorTimedOut userInfo:nil];
    Completion completion = self.completion;
    self.completion = nil;
    completion(payload, response, error);
}

- (void)reply:(NSInteger)status body:(id)body
{
    [self deliver:[NSJSONSerialization dataWithJSONObject:body options:0 error:NULL] status:status];
}
@end

static TestUpdateTask *checkTask, *downloadTask;
static NSString *downloadURL;
static NSWindow *panel;
static NSAlert *alert;
static NSModalResponse choice;
static NSURL *opened;
static NSInteger downloads, quitRequests;
static BOOL interceptHelper;
static NSArray *helperArguments;
static BOOL (*launchTask)(id, SEL, NSError **);

// Lets queued main-queue work and the progress timer run.
static void drain(void)
{
    for (int i = 0; i < 4; i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.02, false);
}

static void pump(BOOL (^done)(void))
{
    for (int i = 0; i < 400 && !done(); i++) CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
    assert(done());
}

static NSView *find(NSView *root, Class cls, NSString *text)
{
    for (NSView *view in root.subviews)
    {
        NSString *value = [view isKindOfClass:NSButton.class] ? [(NSButton *)view title] :
            [view isKindOfClass:NSTextField.class] ? [(NSTextField *)view stringValue] : nil;
        if ([view isKindOfClass:cls] && (!text || [value isEqual:text])) return view;
        NSView *inside = find(view, cls, text);
        if (inside) return inside;
    }
    return nil;
}

static id linkAt(NSTextView *view, NSString *text)
{
    NSRange range = [view.string rangeOfString:text];
    assert(range.location != NSNotFound);
    return [view.textStorage attribute:NSLinkAttributeName atIndex:range.location effectiveRange:NULL];
}

static NSString *version(NSString *app)
{
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]];
    return info[@"CFBundleShortVersionString"];
}

static void makeApp(NSString *app, NSString *appVersion)
{
    NSString *contents = [app stringByAppendingPathComponent:@"Contents"];
    assert([[NSFileManager defaultManager] createDirectoryAtPath:contents withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSDictionary *info = @{@"CFBundleIdentifier": @"dev.lazuee.ObsidianGamesInstaller",
                           @"CFBundleShortVersionString": appVersion};
    assert([info writeToFile:[contents stringByAppendingPathComponent:@"Info.plist"] atomically:NO]);
}

static BOOL runTool(NSString *tool, NSArray *arguments)
{
    NSTask *task = [[[NSTask alloc] init] autorelease];
    task.executableURL = [NSURL fileURLWithPath:tool];
    task.arguments = arguments;
    if (![task launchAndReturnError:NULL]) return NO;
    [task waitUntilExit];
    return task.terminationStatus == 0;
}

static BOOL shows(NSView *root, NSString *fragment)
{
    for (NSView *view in root.subviews)
    {
        if ([view isKindOfClass:NSTextField.class] && [[(NSTextField *)view stringValue] containsString:fragment]) return YES;
        if (shows(view, fragment)) return YES;
    }
    return NO;
}

static NSDictionary *release(NSString *tag, NSString *body)
{
    return @{@"tag_name": tag, @"draft": @NO, @"prerelease": @NO, @"body": body};
}

static void start(NSMenuItem *item, NSModalResponse response)
{
    [alert release];
    alert = nil;
    [opened release];
    opened = nil;
    choice = response;
    assert([NSApp sendAction:item.action to:item.target from:item]);
    assert(checkTask.resumed && !checkTask.cancelled);
}

void testLauncherUpdates(NSMenuItem *item)
{
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *root = [NSTemporaryDirectory() stringByAppendingPathComponent:
        [@"obsidian-update-test-" stringByAppendingString:[[NSUUID UUID] UUIDString]]];
    NSString *installed = [root stringByAppendingPathComponent:@"Applications/Obsidian Games.app"];
    NSString *staged = [root stringByAppendingPathComponent:@"staged/Obsidian Games.app"];
    NSString *zip = [root stringByAppendingPathComponent:@"download/Obsidian-Games-2.0.0.zip"];
    NSString *bogus = [root stringByAppendingPathComponent:@"download/bogus.zip"];
    assert([fm createDirectoryAtPath:[root stringByAppendingPathComponent:@"download"] withIntermediateDirectories:YES attributes:nil error:NULL]);
    makeApp(installed, @"1.9.3");
    makeApp(staged, @"2.0.0");
    // The new app's own scripts sync the bottle: a stub records each call, the copies are real.
    NSString *newRes = [staged stringByAppendingPathComponent:@"Contents/Resources"];
    NSString *newScripts = [newRes stringByAppendingPathComponent:@"scripts"];
    NSString *newPrebuilt = [newRes stringByAppendingPathComponent:@"prebuilt"];
    assert([fm createDirectoryAtPath:newScripts withIntermediateDirectories:YES attributes:nil error:NULL]);
    assert([fm createDirectoryAtPath:newPrebuilt withIntermediateDirectories:YES attributes:nil error:NULL]);
    assert([@"#!/bin/sh\necho \"$1\" >> \"$OG_STUB_LOG\"\nif [ \"$1\" = copy-scripts ]; then cat >/dev/null; fi\n" writeToFile:[newScripts stringByAppendingPathComponent:@"build.sh"]
        atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
    assert([@"new winemac" writeToFile:[newPrebuilt stringByAppendingPathComponent:@"winemac.so"] atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
    assert([@"new car" writeToFile:[newRes stringByAppendingPathComponent:@"Assets.car"] atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
    assert(runTool(@"/usr/bin/ditto", @[@"-c", @"-k", @"--keepParent", staged, zip]));
    assert([@"not a zip" writeToFile:bogus atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
    setenv("WINE_MAC_LAUNCHER_VERSION", "1.9.3", 1);
    setenv("WINE_MAC_UPDATE_APP", installed.UTF8String, 1);

    assert(class_addMethod(item.target, @selector(makeKeyAndOrderFront:),
        imp_implementationWithBlock(^(NSWindow *window, id sender) { panel = window; }), "v@:@"));
    method_setImplementation(class_getInstanceMethod(NSURLSession.sharedSession.class,
        @selector(dataTaskWithRequest:completionHandler:)), imp_implementationWithBlock(
        ^id(NSURLSession *session, NSURLRequest *request, Completion completion) {
            assert([request.URL.absoluteString isEqual:@"https://api.github.com/repos/lazuee/obsidian-games-on-mac/releases/latest"]);
            assert(!request.HTTPShouldHandleCookies && ![request valueForHTTPHeaderField:@"Authorization"]);
            checkTask = [[[TestUpdateTask alloc] init] autorelease];
            checkTask.completion = completion;
            return checkTask;
        }));
    method_setImplementation(class_getInstanceMethod(NSURLSession.sharedSession.class,
        @selector(downloadTaskWithRequest:completionHandler:)), imp_implementationWithBlock(
        ^id(NSURLSession *session, NSURLRequest *request, Completion completion) {
            downloads++;
            downloadURL = [request.URL.absoluteString copy];
            downloadTask = [[[TestUpdateTask alloc] init] autorelease];
            downloadTask.completion = completion;
            return downloadTask;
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
    method_setImplementation(class_getInstanceMethod(NSApp.class, @selector(terminate:)),
        imp_implementationWithBlock(^(id app, id sender) { quitRequests++; }));
    // Only the helper is held back: it would wait for this process and open an app. Every other
    // task launches for real.
    interceptHelper = YES;
    // NSTask hands out a private subclass, which is where launchAndReturnError: lives.
    Class taskClass = [[[NSTask alloc] init] autorelease].class;
    launchTask = (BOOL (*)(id, SEL, NSError **))method_getImplementation(
        class_getInstanceMethod(taskClass, @selector(launchAndReturnError:)));
    method_setImplementation(class_getInstanceMethod(taskClass, @selector(launchAndReturnError:)),
        imp_implementationWithBlock(^BOOL(NSTask *task, NSError **error) {
            if (interceptHelper && [task.executableURL.path isEqual:@"/bin/sh"])
            {
                helperArguments = [task.arguments copy];
                return YES;
            }
            return launchTask(task, @selector(launchAndReturnError:), error);
        }));

    // Up to date: the alert keeps its buttons and Version History opens the releases.
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v1.9.3", @"")];
    drain();
    assert([alert.messageText isEqual:@"You’re up to date!"]);
    assert([alert.informativeText isEqual:@"Obsidian Games 1.9.3 is currently the newest version available."]);
    assert([alert.buttons.firstObject.title isEqual:@"OK"] && [alert.buttons.lastObject.title isEqual:@"Version History"]);
    assert(!opened);
    start(item, NSAlertSecondButtonReturn);
    [checkTask reply:200 body:release(@"v1.9.3", @"")];
    drain();
    assert([opened.absoluteString isEqual:@"https://github.com/lazuee/obsidian-games-on-mac/releases"]);

    // Newer release: the Sparkle-style window with rendered notes, not an alert. Skip closes it.
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v2.0.0", @"## Fixed\n\n* Fixed **bold** [#12](https://example.invalid) by @lazuee\nand more text https://example.invalid/x now, see https://github.com/lazuee/obsidian-games-on-mac/pull/1 and https://github.com/lazuee/obsidian-games-on-mac/issues/2 here")];
    drain();
    assert(!alert && !downloads);
    NSView *content = panel.contentView;
    assert(find(content, NSTextField.class, @"A new version of Obsidian Games is available!"));
    assert(find(content, NSTextField.class, @"Obsidian Games 2.0.0 is now available—you have 1.9.3. Would you like to download it now?"));
    NSTextView *notes = (NSTextView *)find(content, NSTextView.class, nil);
    assert([notes.string isEqual:@"Fixed\n\n•  Fixed bold #12 by @lazuee\nand more text https://example.invalid/x now, see PR#1 and ISSUE#2 here"]);
    assert([[linkAt(notes, @"#12") absoluteString] isEqual:@"https://example.invalid"]);
    assert([[linkAt(notes, @"@lazuee") absoluteString] isEqual:@"https://github.com/lazuee"]);
    assert([[linkAt(notes, @"https://example.invalid/x") absoluteString] isEqual:@"https://example.invalid/x"]);
    assert([[linkAt(notes, @"PR#1") absoluteString] isEqual:@"https://github.com/lazuee/obsidian-games-on-mac/pull/1"]);
    assert([[linkAt(notes, @"ISSUE#2") absoluteString] isEqual:@"https://github.com/lazuee/obsidian-games-on-mac/issues/2"]);
    assert(!linkAt(notes, @"Fixed") && !linkAt(notes, @"bold"));
    assert(find(content, NSButton.class, @"Skip This Version") && find(content, NSButton.class, @"Install Update"));
    [(NSButton *)find(content, NSButton.class, @"Skip This Version") performClick:nil];
    assert(!alert && !downloads && !opened);

    // Install Update, then Cancel: the download stops and nothing else appears.
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v2.0.0", @"")];
    drain();
    [(NSButton *)find(panel.contentView, NSButton.class, @"Install Update") performClick:nil];
    assert(downloads == 1 && [downloadURL isEqual:@"https://github.com/lazuee/obsidian-games-on-mac/releases/download/v2.0.0/Obsidian-Games-2.0.0.zip"]);
    assert([panel.title isEqual:@"Updating Obsidian Games"]);
    TestUpdateTask *cancelled = downloadTask;
    [(NSButton *)find(panel.contentView, NSButton.class, @"Cancel") performClick:nil];
    assert(cancelled.cancelled && !alert);
    [cancelled deliver:nil status:0];
    drain();
    assert(!alert);

    // A failed download reports the failure and installs nothing.
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v2.0.0", @"")];
    drain();
    [(NSButton *)find(panel.contentView, NSButton.class, @"Install Update") performClick:nil];
    [downloadTask deliver:nil status:404];
    drain();
    assert([alert.messageText isEqual:@"Couldn’t Install the Update"] && [alert.informativeText containsString:@"download"]);

    // Progress: bytes received and the bar follow the download.
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v2.0.0", @"")];
    drain();
    [(NSButton *)find(panel.contentView, NSButton.class, @"Install Update") performClick:nil];
    downloadTask.countOfBytesExpectedToReceive = 36000000;
    downloadTask.countOfBytesReceived = 22600000;
    NSProgressIndicator *bar = (NSProgressIndicator *)find(panel.contentView, NSProgressIndicator.class, nil);
    pump(^BOOL{ return bar.doubleValue > 60; });
    assert(bar.doubleValue < 65 && shows(panel.contentView, @" of "));
    [(NSButton *)find(panel.contentView, NSButton.class, @"Cancel") performClick:nil];

    // A download that is not a zip fails at extraction; the app stays as it was.
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v2.0.0", @"")];
    drain();
    [(NSButton *)find(panel.contentView, NSButton.class, @"Install Update") performClick:nil];
    [downloadTask deliver:[NSURL fileURLWithPath:bogus] status:200];
    pump(^BOOL{ return alert != nil; });
    assert([alert.messageText isEqual:@"Couldn’t Install the Update"] && [alert.informativeText containsString:@"couldn’t be opened"]);
    assert([version(installed) isEqual:@"1.9.3"]);

    // A valid download: extract, then Install and Relaunch hands over to the helper.
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v2.0.0", @"")];
    drain();
    [(NSButton *)find(panel.contentView, NSButton.class, @"Install Update") performClick:nil];
    NSString *zipCopy = [zip stringByAppendingString:@".copy"];
    assert([fm copyItemAtPath:zip toPath:zipCopy error:NULL]);
    [downloadTask deliver:[NSURL fileURLWithPath:zipCopy] status:200];
    pump(^BOOL{ return find(panel.contentView, NSButton.class, @"Install and Relaunch") != nil; });
    assert(find(panel.contentView, NSTextField.class, @"Ready to Install"));
    assert(((NSProgressIndicator *)find(panel.contentView, NSProgressIndicator.class, nil)).doubleValue == 100);
    assert([version(installed) isEqual:@"1.9.3"] && !alert);

    quitRequests = 0;
    helperArguments = nil;
    [(NSButton *)find(panel.contentView, NSButton.class, @"Install and Relaunch") performClick:nil];
    assert(quitRequests == 1 && helperArguments.count == 8);
    NSString *pid = [NSString stringWithFormat:@"%d", getpid()];
    assert([helperArguments[3] isEqual:pid]);
    assert([helperArguments[4] hasSuffix:@"/new/Obsidian Games.app"] && [helperArguments[5] isEqual:installed]);
    assert([helperArguments[7] isEqual:@"/usr/bin/open"]);
    NSString *work = helperArguments[6];
    [panel close];

    // Run the helper as it would run: no launcher to wait for, and /usr/bin/true for open.
    // The bottle is set up, with older files in it: the helper syncs them before the app opens.
    NSString *bottle = [root stringByAppendingPathComponent:@"bottle/Contents/Resources"];
    NSString *bottlePrebuilt = [bottle stringByAppendingPathComponent:@"prebuilt"];
    assert([fm createDirectoryAtPath:bottlePrebuilt withIntermediateDirectories:YES attributes:nil error:NULL]);
    assert([@"old winemac" writeToFile:[bottlePrebuilt stringByAppendingPathComponent:@"winemac.so"] atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
    assert([@"old" writeToFile:[bottlePrebuilt stringByAppendingPathComponent:@"stale.so"] atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
    assert([@"old car" writeToFile:[bottle stringByAppendingPathComponent:@"Assets.car"] atomically:NO encoding:NSUTF8StringEncoding error:NULL]);
    NSString *calls = [root stringByAppendingPathComponent:@"calls.log"];
    setenv("OG_RESOURCES", bottle.UTF8String, 1);
    setenv("OG_STUB_LOG", calls.UTF8String, 1);

    interceptHelper = NO;
    NSMutableArray *args = [[helperArguments mutableCopy] autorelease];
    args[3] = @"2147483646";
    args[7] = @"/usr/bin/true";
    assert(runTool(@"/bin/sh", args));
    assert([version(installed) isEqual:@"2.0.0"] && ![fm fileExistsAtPath:work]);
    assert([[NSString stringWithContentsOfFile:calls encoding:NSUTF8StringEncoding error:NULL] isEqual:@"patches\ncopy-scripts\n"]);
    assert([[NSString stringWithContentsOfFile:[bottlePrebuilt stringByAppendingPathComponent:@"winemac.so"] encoding:NSUTF8StringEncoding error:NULL] isEqual:@"new winemac"]);
    assert(![fm fileExistsAtPath:[bottlePrebuilt stringByAppendingPathComponent:@"stale.so"]]);
    assert([[NSString stringWithContentsOfFile:[bottle stringByAppendingPathComponent:@"Assets.car"] encoding:NSUTF8StringEncoding error:NULL] isEqual:@"new car"]);
    unsetenv("OG_RESOURCES");
    unsetenv("OG_STUB_LOG");

    // If the copy fails, the previous app is put back and still opens.
    assert([fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:NULL]);
    args[4] = [root stringByAppendingPathComponent:@"missing/Obsidian Games.app"];
    args[5] = installed;
    args[6] = work;
    assert(runTool(@"/bin/sh", args));
    assert([version(installed) isEqual:@"2.0.0"] && ![fm fileExistsAtPath:[work stringByAppendingPathComponent:@"previous.app"]]);
    interceptHelper = YES;

    // Without the installed app, nothing is downloaded.
    NSInteger downloadsSoFar = downloads;
    setenv("WINE_MAC_UPDATE_APP", [root stringByAppendingPathComponent:@"nowhere/Obsidian Games.app"].UTF8String, 1);
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v2.0.0", @"")];
    drain();
    [(NSButton *)find(panel.contentView, NSButton.class, @"Install Update") performClick:nil];
    assert(downloads == downloadsSoFar && [alert.informativeText containsString:@"isn’t in Applications"]);
    setenv("WINE_MAC_UPDATE_APP", installed.UTF8String, 1);

    // Cancelling the check stops it, and a late reply shows nothing.
    start(item, NSAlertFirstButtonReturn);
    TestUpdateTask *cancelledCheck = checkTask;
    [(NSButton *)find(panel.contentView, NSButton.class, @"Cancel") performClick:nil];
    assert(cancelledCheck.cancelled);
    [cancelledCheck reply:200 body:release(@"v2.0.0", @"")];
    drain();
    assert(!alert && downloads == downloadsSoFar);

    // A second Check while one is open brings that window forward instead of starting another.
    start(item, NSAlertFirstButtonReturn);
    TestUpdateTask *pending = checkTask;
    assert([NSApp sendAction:item.action to:item.target from:item] && checkTask == pending);
    [pending reply:200 body:release(@"v1.8.10", @"")];
    drain();
    assert([alert.messageText isEqual:@"You’re up to date!"] && !opened);

    // Errors and bad releases: only the check's alert, never a download.
    for (NSNumber *code in @[@0, @404, @429, @500])
    {
        start(item, NSAlertFirstButtonReturn);
        [checkTask reply:code.integerValue body:release(@"v1.9.3", @"")];
        drain();
        assert([alert.messageText isEqual:@"Couldn’t check for updates"] && !opened);
    }
    for (id bad in @[@[], release(@"v1.2.3/other", @""), release(@"v2.0.0-beta", @""),
                     @{@"tag_name": @"v2.0.0", @"draft": @YES, @"prerelease": @NO},
                     @{@"tag_name": @"v2.0.0", @"draft": @NO, @"prerelease": @YES}])
    {
        start(item, NSAlertFirstButtonReturn);
        [checkTask reply:200 body:bad];
        drain();
        assert([alert.messageText isEqual:@"Couldn’t check for updates"] && !opened);
    }
    assert(downloads == downloadsSoFar);

    // Without this launcher's own version, a newer release cannot be compared.
    unsetenv("WINE_MAC_LAUNCHER_VERSION");
    start(item, NSAlertFirstButtonReturn);
    [checkTask reply:200 body:release(@"v1.9.3", @"")];
    drain();
    assert([alert.messageText isEqual:@"Couldn’t check for updates"] && !opened);
    [alert release];
    alert = nil;
    assert([fm removeItemAtPath:root error:NULL]);
}
