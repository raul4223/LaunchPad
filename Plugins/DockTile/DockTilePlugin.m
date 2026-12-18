#import <Cocoa/Cocoa.h>
#import <os/log.h>

// Runs in the Dock's plug-in host, including while LaunchPad is an accessory app.
// Only reads preferences/resources; never modifies the signed application bundle.
@interface LaunchPadDockTilePlugin : NSObject <NSDockTilePlugIn>
@property(nonatomic, strong) NSDockTile *tile;
@end

@implementation LaunchPadDockTilePlugin
- (void)setDockTile:(NSDockTile *)dockTile {
    NSDistributedNotificationCenter *center = NSDistributedNotificationCenter.defaultCenter;
    [center removeObserver:self];
    self.tile = dockTile;
    if (!dockTile) return;
    [center addObserver:self selector:@selector(refresh:) name:@"dev.raul.launchpad.iconChanged" object:nil];
    [center addObserver:self selector:@selector(refresh:) name:@"AppleInterfaceThemeChangedNotification" object:nil];
    [self refresh:nil];
}

- (void)refresh:(NSNotification *)notification {
    CFPreferencesAppSynchronize(CFSTR("dev.raul.launchpad"));
    id data = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("settings.v1"), CFSTR("dev.raul.launchpad")));
    NSDictionary *settings = [data isKindOfClass:NSData.class]
        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSString *style = settings[@"logoStyle"] ?: @"classic";
    NSString *appearance = settings[@"iconAppearance"] ?: @"system";
    BOOL dark = [appearance isEqualToString:@"dark"] ||
        ([appearance isEqualToString:@"system"] &&
         [[NSUserDefaults.standardUserDefaults stringForKey:@"AppleInterfaceStyle"] isEqualToString:@"Dark"]);
    NSString *resource = [style isEqualToString:@"purple"] ? @"LogoPurple" :
        [style isEqualToString:@"colorful"] ? (dark ? @"LogoColorDark" : @"LogoColorLight") :
        (dark ? @"AppIconDark" : @"AppIconLight");
    NSURL *appURL = [NSBundle bundleForClass:self.class].bundleURL;
    for (int i = 0; i < 3; i++) appURL = appURL.URLByDeletingLastPathComponent;
    NSBundle *app = [NSBundle bundleWithURL:appURL];
    NSImage *image = [[NSImage alloc] initWithContentsOfURL:[app URLForResource:resource withExtension:@"png"]];
    if (!image) return;
    NSImageView *view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, self.tile.size.width, self.tile.size.height)];
    view.imageScaling = NSImageScaleProportionallyUpOrDown;
    view.image = image;
    self.tile.contentView = view;
    [self.tile display];
    os_log(OS_LOG_DEFAULT, "LaunchPad Dock icon: %{public}@", resource);
}

- (void)dealloc { [NSDistributedNotificationCenter.defaultCenter removeObserver:self]; }
@end
