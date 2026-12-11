//
//  UniversalDetector.m
//  MacPacker
//
//  See UniversalDetector.h: a detector that never exists.
//

#import "UniversalDetector.h"

@implementation UniversalDetector

+ (UniversalDetector *)detector { return nil; }
+ (NSArray *)possibleMIMECharsets { return @[]; }

- (instancetype)init
{
    // XADStringSource treats a nil detector as "no detection available".
    [self release];
    return nil;
}

- (void)analyzeData:(NSData *)data {}
- (void)analyzeBytes:(const char *)data length:(int)len {}
- (void)reset {}
- (BOOL)done { return YES; }
- (NSString *)MIMECharset { return nil; }
- (float)confidence { return 0; }
- (NSStringEncoding)encoding { return 0; }

@end
