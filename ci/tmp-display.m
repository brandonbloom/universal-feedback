#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned)w height:(unsigned)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(retain) NSArray *modes; @property unsigned hiDPI;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain) NSString *name; @property unsigned maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property CGSize sizeInMillimeters; @property(retain) dispatch_queue_t queue;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(id)d; - (BOOL)applySettings:(id)s; @property(readonly) unsigned displayID;
@end
int main(void) { @autoreleasepool {
  CGVirtualDisplayDescriptor *d = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
  d.name = @"Retina"; d.maxPixelsWide = 3840; d.maxPixelsHigh = 2160; d.sizeInMillimeters = CGSizeMake(600, 340);
  d.productID = 0x1234; d.vendorID = 0x3456; d.serialNum = 1; d.queue = dispatch_get_main_queue();
  CGVirtualDisplay *v = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:d];
  CGVirtualDisplaySettings *s = [NSClassFromString(@"CGVirtualDisplaySettings") new]; s.hiDPI = 1;
  s.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:1920 height:1080 refreshRate:60]];
  NSLog(@"display %u %d", v.displayID, [v applySettings:s]);
  sleep(1);
  CGDirectDisplayID old = CGMainDisplayID(); CGDisplayConfigRef c;
  CGBeginDisplayConfiguration(&c); CGConfigureDisplayOrigin(c, v.displayID, 0, 0);
  if (old != v.displayID) CGConfigureDisplayOrigin(c, old, 1920, 0);
  NSLog(@"main %d", CGCompleteDisplayConfiguration(c, kCGConfigureForSession));
  dispatch_main();
} }
