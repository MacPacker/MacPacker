//
//  XADMaster.h
//  MacPacker
//
//  Umbrella header for the XADMaster submodule, built from source. The
//  submodule's own umbrella imports <XADMaster/…> framework paths, which a
//  SwiftPM target does not have; these are the same headers.
//

#import <Foundation/Foundation.h>
#import "../XADMaster/XADArchive.h"
#import "../XADMaster/XADPlatform.h"
#import "../XADMaster/XADException.h"
#import "../XADMaster/XADPrefixCode.h"
#import "../XADMaster/XADSimpleUnarchiver.h"
#import "../XADMaster/XADArchiveParserDescriptions.h"
#import "../XADMaster/CSMemoryHandle.h"

/// Decodes a single entry in memory and checks its password and checksum,
/// writing nothing to disk. Returns XADNoError on success or an XADError code.
XADError XADTestEntry(XADArchive *archive, int index);
