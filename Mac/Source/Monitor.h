#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

@interface SRMonitor : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (BOOL)createDisplay;
- (void)close;
@end
