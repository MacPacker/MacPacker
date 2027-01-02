//
//  XADTestEntry.m
//  MacPacker
//
//  Decodes a single XADArchive entry in memory to verify its password and
//  checksum without writing anything to disk. Compiled with -fno-objc-arc.
//

#import "include/XADMaster.h"

XADError XADTestEntry(XADArchive *archive, int index) {
    if (!archive || index < 0 || index >= [archive numberOfEntries]) {
        return XADBadParametersError;
    }

    @autoreleasepool {
        XADError error = XADNoError;
        CSHandle *handle = nil;
        if ([archive dataForkParserDictionaryForEntry:index] != nil) {
            handle = [archive handleForEntry:index error:&error];
        } else if ([archive entryHasResourceFork:index]) {
            handle = [archive resourceHandleForEntry:index error:&error];
        } else {
            return XADNoError;
        }

        if (!handle) {
            return error != XADNoError ? error : XADDecrunchError;
        }

        @try {
            uint8_t buffer[65536];
            int actual;
            do {
                actual = [handle readAtMost:(int)sizeof(buffer) toBuffer:buffer];
            } while (actual != 0);

            if ([handle hasChecksum] && ![handle isChecksumCorrect]) {
                return XADChecksumError;
            }
            return XADNoError;
        } @catch (id e) {
            XADError parsed = [XADException parseException:e];
            return parsed != XADNoError ? parsed : XADUnknownError;
        }
    }
}
