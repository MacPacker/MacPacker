//
//  UniversalDetector.h
//  MacPacker
//
//  Stands in for MacPaw's UniversalDetector, which XADMaster imports from a
//  sibling folder (`../UniversalDetector/UniversalDetector.h`). MacPacker
//  detects file-name encodings itself (ArchiveNameEncoding), so XAD needs no
//  detector of its own: `init` returns nil, and XADStringSource then falls
//  back to its default encoding, as it does when the library is missing.
//  This keeps the XADMaster submodule untouched.
//

#import <Foundation/Foundation.h>

@interface UniversalDetector : NSObject
+ (UniversalDetector *)detector;
+ (NSArray *)possibleMIMECharsets;
- (void)analyzeData:(NSData *)data;
- (void)analyzeBytes:(const char *)data length:(int)len;
- (void)reset;
- (BOOL)done;
- (NSString *)MIMECharset;
- (float)confidence;
- (NSStringEncoding)encoding;
@end
