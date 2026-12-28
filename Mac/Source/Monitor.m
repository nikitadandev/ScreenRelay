#import "Monitor.h"

// CGVirtualDisplay is undocumented. Resolve it at runtime so that a change
// in the OS cannot prevent the app from launching in regular capture mode.
@protocol SRDescriptor <NSObject>
@property(copy) NSString *name;
@property(strong) dispatch_queue_t queue;
@property unsigned int vendorID, productID, serialNum;
@property unsigned int maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@property CGPoint redPrimary, greenPrimary, bluePrimary, whitePoint;
@end
@protocol SRMode <NSObject>
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)hz;
@end
@protocol SRSettings <NSObject>
@property unsigned int hiDPI;
@property(copy) NSArray *modes;
@end
@protocol SRDisplay <NSObject>
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@property(readonly) unsigned int displayID;
@end

@implementation SRMonitor {
    id<SRDisplay> _display;
}
- (CGDirectDisplayID)displayID { return _display.displayID; }
- (BOOL)createDisplay {
    NSAssert(NSThread.isMainThread, @"Main thread required");
    if (_display) return NO;
    @try {
        id<SRDescriptor> descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        id<SRSettings> settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        id<SRMode> mode = [(id<SRMode>)[NSClassFromString(@"CGVirtualDisplayMode") alloc]
                           initWithWidth:1920 height:1080 refreshRate:60.0];
        if (!descriptor || !settings || !mode) return NO;
        descriptor.name = @"ScreenRelay TV";
        descriptor.queue = dispatch_get_main_queue();
        descriptor.vendorID = 0x5352;
        descriptor.productID = 0x1080;
        descriptor.serialNum = 0x53520001;
        descriptor.maxPixelsWide = 1920;
        descriptor.maxPixelsHigh = 1080;
        descriptor.sizeInMillimeters = CGSizeMake(708,398);
        descriptor.redPrimary = CGPointMake(0.64, 0.33);
        descriptor.greenPrimary = CGPointMake(0.30, 0.60);
        descriptor.bluePrimary = CGPointMake(0.15, 0.06);
        descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
        settings.hiDPI = 0;
        settings.modes = @[mode];
        id<SRDisplay> display = [(id<SRDisplay>)[NSClassFromString(@"CGVirtualDisplay") alloc]
                                  initWithDescriptor:descriptor];
        if (!display || ![display applySettings:settings] || display.displayID == 0) return NO;
        _display = display;
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}
- (void)close { _display = nil; }
@end
