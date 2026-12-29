#import "VirtualMonitor.h"
#import <CoreGraphics/CoreGraphics.h>

// These CoreGraphics classes are undocumented. Resolve them at runtime so
// ordinary Screen Sharing still works if they are missing or change.
@protocol MRDescriptor
@property(copy) NSString *name;
@property uint32_t vendorID, productID, serialNum, maxPixelsWide, maxPixelsHigh;
@property CGSize sizeInMillimeters;
@property(strong) dispatch_queue_t queue;
@end

@protocol MRMode
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)rate;
@end

@protocol MRSettings
@property(copy) NSArray *modes;
@property uint32_t hiDPI;
@end

@protocol MRDisplay
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@property(readonly) CGDirectDisplayID displayID;
@end

@implementation MRVirtualMonitor {
    id<MRDisplay> _display;
}

- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height {
    self = [super init];
    if (!self) return nil;
    @try {
        id<MRDescriptor> descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        if (!descriptor) return nil;
        descriptor.name = @"MacRemote";
        descriptor.queue = dispatch_get_main_queue();
        descriptor.vendorID = 0x4D52;
        descriptor.productID = 1;
        descriptor.serialNum = 1;
        descriptor.maxPixelsWide = 4096;
        descriptor.maxPixelsHigh = 4096;
        descriptor.sizeInMillimeters = CGSizeMake(width * 0.24, height * 0.24);
        id<MRDisplay> instance = [NSClassFromString(@"CGVirtualDisplay") alloc];
        _display = [instance initWithDescriptor:descriptor];
        if (!_display || ![self resizeToWidth:width height:height]) return nil;
        _displayID = _display.displayID;
        if (!_displayID) return nil;
    } @catch (NSException *exception) {
        return nil;
    }
    return self;
}

- (BOOL)resizeToWidth:(uint32_t)width height:(uint32_t)height {
    @try {
        id<MRMode> instance = [NSClassFromString(@"CGVirtualDisplayMode") alloc];
        id mode = [instance initWithWidth:width height:height refreshRate:60];
        id<MRSettings> settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        if (!mode || !settings) return NO;
        settings.hiDPI = 0;
        settings.modes = @[mode];
        return [_display applySettings:settings];
    } @catch (NSException *exception) {
        return NO;
    }
}
@end
