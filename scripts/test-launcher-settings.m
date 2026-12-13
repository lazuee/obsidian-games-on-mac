// Exercise the actual x86_64 Mac driver without starting Wine or ordering a window onscreen.
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <assert.h>
#include <dlfcn.h>

void testLauncherUpdates(NSMenuItem *item);

// Simulate both Launch Services entry paths without putting the test process in the Dock.
@interface TestApplication : NSApplication
@property NSApplicationActivationPolicy policy;
@end

@implementation TestApplication
- (NSApplicationActivationPolicy)activationPolicy { return _policy; }
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy { _policy = policy; return YES; }
@end

// The standalone driver has no Windows resource table. Supply the missing stock
// menu titles only in this test process; leave the driver's actions and keys intact.
@implementation NSMenu (TestTitles)
- (instancetype)testInitWithTitle:(NSString *)title
{
    return [self testInitWithTitle:title ?: @"Menu"];
}
- (NSMenuItem *)testAddItemWithTitle:(NSString *)title action:(SEL)action keyEquivalent:(NSString *)key
{
    return [self testAddItemWithTitle:title ?: @"Item" action:action keyEquivalent:key];
}
@end

@implementation NSMenuItem (TestTitles)
- (void)testSetTitle:(NSString *)title { [self testSetTitle:title ?: @"Menu"]; }
@end

static void swapTitles(void)
{
    method_exchangeImplementations(class_getInstanceMethod(NSMenu.class, @selector(initWithTitle:)),
                                   class_getInstanceMethod(NSMenu.class, @selector(testInitWithTitle:)));
    method_exchangeImplementations(class_getInstanceMethod(NSMenu.class, @selector(addItemWithTitle:action:keyEquivalent:)),
                                   class_getInstanceMethod(NSMenu.class, @selector(testAddItemWithTitle:action:keyEquivalent:)));
    method_exchangeImplementations(class_getInstanceMethod(NSMenuItem.class, @selector(setTitle:)),
                                   class_getInstanceMethod(NSMenuItem.class, @selector(testSetTitle:)));
}

@interface NSObject (WineController)
+ (id)sharedController;
- (void)transformProcessToForeground:(BOOL)activate;
@end

static NSMenu *buildMenu(NSApplicationActivationPolicy policy)
{
    TestApplication *app = (TestApplication *)NSApp;
    id controller = [NSClassFromString(@"WineApplicationController") sharedController];
    app.policy = policy;
    app.windowsMenu = nil;
    NSMenu *placeholder = [[[NSMenu alloc] init] autorelease];
    NSMenuItem *item = [placeholder addItemWithTitle:@"Launcher" action:NULL keyEquivalent:@""];
    item.submenu = [[[NSMenu alloc] init] autorelease];
    app.mainMenu = placeholder;

    [controller transformProcessToForeground:NO];
    assert(app.activationPolicy == NSApplicationActivationPolicyRegular);
    assert(app.windowsMenu && app.mainMenu != placeholder);
    NSMenu *installed = app.mainMenu;
    [controller transformProcessToForeground:NO]; // ordering another window must not rebuild the menus
    assert(app.mainMenu == installed);
    return installed.itemArray.firstObject.submenu;
}

@interface NSWindow (LauncherSettings)
- (instancetype)initWithPath:(NSString *)path contents:(NSString *)contents;
- (void)saveSettings:(id)sender;
@end

static NSString *readConfig(NSString *path)
{
    return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
}

int main(int argc, char **argv)
{
    @autoreleasepool
    {
        assert(argc == 3 || argc == 4);
        if (!dlopen(argv[1], RTLD_LAZY | RTLD_LOCAL))
        {
            fprintf(stderr, "%s\n", dlerror());
            return 1;
        }
        [TestApplication sharedApplication];
        Class settings = NSClassFromString(@"WineLauncherSettings");
        assert(settings);
        BOOL reopen = argc == 4 && !strcmp(argv[3], "reopen");
        swapTitles();
        if (!reopen)
        {
            unsetenv("WINE_MAC_LAUNCHER_CONFIG");
            NSMenu *stock = buildMenu(NSApplicationActivationPolicyAccessory);
            assert(![stock itemWithTitle:@"Settings…"] && ![stock itemWithTitle:@"Check for Updates…"]);
        }
        setenv("WINE_MAC_LAUNCHER_CONFIG", argv[2], 1);
        NSMenu *menu = buildMenu(reopen ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory);
        if (reopen)
        {
            assert([menu itemWithTitle:@"Settings…"] && [menu itemWithTitle:@"Check for Updates…"]);
            // Replacing the main menu can leave AppKit's previous windowsMenu behind.
            menu = buildMenu(NSApplicationActivationPolicyRegular);
        }
        swapTitles();
        if (argc == 4 && !strcmp(argv[3], "no-menu"))  // Same environment, different executable.
        {
            assert(![menu itemWithTitle:@"Settings…"] && ![menu itemWithTitle:@"Check for Updates…"]);
            return 0;
        }

        NSMenuItem *update = [menu itemAtIndex:0];
        assert([update.title isEqual:@"Check for Updates…"] && !update.keyEquivalent.length);
        assert([update.target respondsToSelector:update.action]);
        if (argc == 4 && !strcmp(argv[3], "updates"))
        {
            testLauncherUpdates(update);
            return 0;
        }
        NSMenuItem *item = [menu itemAtIndex:1];
        assert([item.title isEqual:@"Settings…"] && [item.keyEquivalent isEqual:@","]);
        assert(item.keyEquivalentModifierMask == NSEventModifierFlagCommand);
        assert(item.target == settings && [item.target respondsToSelector:item.action]);
        NSString *path = item.representedObject;
        NSString *original = readConfig(path);
        assert(original);
        unsetenv("WINE_MAC_CUSTOM_MTLD3D");
        NSWindow *window = [[settings alloc] initWithPath:path contents:original];
        NSComboBox *fps = [window valueForKey:@"fps"];
        NSButton *hdr = [window valueForKey:@"hdr"];
        NSButton *msync = [window valueForKey:@"msync"];
        NSPopUpButton *logging = [window valueForKey:@"logging"];
        assert([logging.selectedItem.representedObject isEqual:@"-all,ros64.exe:+seh"]);
        if (reopen)
        {
            assert([fps.stringValue isEqual:@"0"] && !hdr.state && !msync.state);
            [window close];
            return 0;
        }
        NSTextField *notice = [window valueForKey:@"notice"];
        if (argc == 4 && !strcmp(argv[3], "display"))
        {
            assert([fps.stringValue isEqual:@"42"] && hdr.state && msync.state);
            assert(![notice.stringValue containsString:@"Restart"]);
            [hdr performClick:nil];
            assert([notice.stringValue containsString:@"only the game"]);
            [msync performClick:nil];
            assert([notice.stringValue containsString:@"launcher and game"]);
            [msync performClick:nil];
            [hdr performClick:nil];
            assert(![notice.stringValue containsString:@"Restart"]);
            fps.stringValue = @"117";
            [[NSNotificationCenter defaultCenter] postNotificationName:NSControlTextDidChangeNotification object:fps];
            assert([notice.stringValue containsString:@"only the game"]);
            [hdr performClick:nil];
            [window saveSettings:nil];
            return 0;
        }
        assert([fps.stringValue isEqual:@"117"] && !hdr.state && msync.state);

        for (NSString *invalid in @[@"", @"-1", @"3.5", @"60; exit 1", @"999999999999"])
        {
            fps.stringValue = invalid;
            [window saveSettings:nil];
            assert([original isEqual:readConfig(path)]);
        }
        fps.stringValue = @"0";
        [msync performClick:nil];
        assert([notice.stringValue containsString:@"launcher and game"]);
        [window saveSettings:nil];

        NSString *saved = readConfig(path);
        // A window opened before an external edit must not overwrite the new file.
        window = [[settings alloc] initWithPath:path contents:original];
        [[window valueForKey:@"fps"] setStringValue:@"120"];
        [window saveSettings:nil];
        assert([saved isEqual:readConfig(path)]);
        [window close];

        setenv("WINE_MAC_CUSTOM_MTLD3D", "1", 1);
        window = [[settings alloc] initWithPath:path contents:saved];
        assert(![[window valueForKey:@"fps"] isEnabled] && ![[window valueForKey:@"hdr"] isEnabled]);
        assert([[[window valueForKey:@"fps"] stringValue] isEqual:@"0"]);
        logging = [window valueForKey:@"logging"];
        [logging selectItemAtIndex:1];
        [logging sendAction:logging.action to:logging.target];
        assert([[[window valueForKey:@"notice"] stringValue] containsString:@"launcher and game"]);
        [window close];  // Cancel.
        assert([saved isEqual:readConfig(path)]);
    }
    return 0;
}
