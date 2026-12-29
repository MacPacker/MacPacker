// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

// Source files curated from the 7zip submodule.
// Derived from Sources/CSevenZip/SOURCES.md -- update both together.
// swiftlint:disable:next blanket_disable_command
// swiftlint:disable file_length
let cSevenZipSources: [String] = [
    // C/ -- Base C utilities
    "vendor/7zip/C/7zCrc.c",
    "vendor/7zip/C/7zCrcOpt.c",
    "vendor/7zip/C/Alloc.c",
    "vendor/7zip/C/CpuArch.c",
    "vendor/7zip/C/Delta.c",
    "vendor/7zip/C/LzmaDec.c",
    "vendor/7zip/C/Lzma2Dec.c",
    "vendor/7zip/C/Lzma2DecMt.c",
    "vendor/7zip/C/LzmaEnc.c",
    "vendor/7zip/C/Lzma2Enc.c",
    "vendor/7zip/C/LzFind.c",
    "vendor/7zip/C/LzFindMt.c",
    "vendor/7zip/C/LzFindOpt.c",
    "vendor/7zip/C/7zAlloc.c",
    "vendor/7zip/C/7zArcIn.c",
    "vendor/7zip/C/7zBuf.c",
    "vendor/7zip/C/7zBuf2.c",
    "vendor/7zip/C/7zDec.c",
    "vendor/7zip/C/7zFile.c",
    "vendor/7zip/C/7zStream.c",
    "vendor/7zip/C/Aes.c",
    "vendor/7zip/C/AesOpt.c",
    "vendor/7zip/C/Bcj2.c",
    "vendor/7zip/C/Bcj2Enc.c",
    "vendor/7zip/C/Blake2s.c",
    "vendor/7zip/C/Bra.c",
    "vendor/7zip/C/Bra86.c",
    "vendor/7zip/C/BraIA64.c",
    "vendor/7zip/C/BwtSort.c",
    "vendor/7zip/C/DllSecur.c",
    "vendor/7zip/C/HuffEnc.c",
    "vendor/7zip/C/Lzma86Dec.c",
    "vendor/7zip/C/Lzma86Enc.c",
    "vendor/7zip/C/LzmaLib.c",
    "vendor/7zip/C/Md5.c",
    "vendor/7zip/C/MtCoder.c",
    "vendor/7zip/C/MtDec.c",
    "vendor/7zip/C/Ppmd7.c",
    "vendor/7zip/C/Ppmd7aDec.c",
    "vendor/7zip/C/Ppmd7Dec.c",
    "vendor/7zip/C/Ppmd7Enc.c",
    "vendor/7zip/C/Ppmd8.c",
    "vendor/7zip/C/Ppmd8Dec.c",
    "vendor/7zip/C/Ppmd8Enc.c",
    "vendor/7zip/C/Sha1.c",
    "vendor/7zip/C/Sha1Opt.c",
    "vendor/7zip/C/Sha256.c",
    "vendor/7zip/C/Sha256Opt.c",
    "vendor/7zip/C/Sha3.c",
    "vendor/7zip/C/Sha512.c",
    "vendor/7zip/C/Sha512Opt.c",
    "vendor/7zip/C/SwapBytes.c",
    "vendor/7zip/C/Sort.c",
    "vendor/7zip/C/Threads.c",
    "vendor/7zip/C/Xxh64.c",
    "vendor/7zip/C/Xz.c",
    "vendor/7zip/C/XzCrc64.c",
    "vendor/7zip/C/XzCrc64Opt.c",
    "vendor/7zip/C/XzDec.c",
    "vendor/7zip/C/XzEnc.c",
    "vendor/7zip/C/XzIn.c",
    "vendor/7zip/C/ZstdDec.c",

    // CPP/Common/ -- Core C++ utilities
    "vendor/7zip/CPP/Common/CRC.cpp",
    "vendor/7zip/CPP/Common/CrcReg.cpp",
    "vendor/7zip/CPP/Common/IntToString.cpp",
    "vendor/7zip/CPP/Common/MyString.cpp",
    "vendor/7zip/CPP/Common/MyVector.cpp",
    "vendor/7zip/CPP/Common/MyXml.cpp",
    "vendor/7zip/CPP/Common/MyMap.cpp",
    "vendor/7zip/CPP/Common/NewHandler.cpp",
    "vendor/7zip/CPP/Common/StringConvert.cpp",
    "vendor/7zip/CPP/Common/UTFConvert.cpp",
    "vendor/7zip/CPP/Common/Wildcard.cpp",
    "vendor/7zip/CPP/Common/MyWindows.cpp",
    "vendor/7zip/CPP/Common/DynLimBuf.cpp",
    "vendor/7zip/CPP/Common/StringToInt.cpp",
    "vendor/7zip/CPP/Common/C_FileIO.cpp",
    "vendor/7zip/CPP/Common/Sha256Prepare.cpp",
    "vendor/7zip/CPP/Common/Sha1Prepare.cpp",
    "vendor/7zip/CPP/Common/Sha512Prepare.cpp",
    "vendor/7zip/CPP/Common/Sha1Reg.cpp",
    "vendor/7zip/CPP/Common/Sha256Reg.cpp",
    "vendor/7zip/CPP/Common/Sha3Reg.cpp",
    "vendor/7zip/CPP/Common/Sha512Reg.cpp",
    "vendor/7zip/CPP/Common/Md5Reg.cpp",
    "vendor/7zip/CPP/Common/CksumReg.cpp",
    "vendor/7zip/CPP/Common/XzCrc64Init.cpp",
    "vendor/7zip/CPP/Common/XzCrc64Reg.cpp",
    "vendor/7zip/CPP/Common/Xxh64Reg.cpp",
    "vendor/7zip/CPP/Common/LzFindPrepare.cpp",

    // CPP/Windows/ -- Windows API stubs for POSIX
    "vendor/7zip/CPP/Windows/FileDir.cpp",
    "vendor/7zip/CPP/Windows/FileFind.cpp",
    "vendor/7zip/CPP/Windows/FileIO.cpp",
    "vendor/7zip/CPP/Windows/FileName.cpp",
    "vendor/7zip/CPP/Windows/PropVariant.cpp",
    "vendor/7zip/CPP/Windows/PropVariantConv.cpp",
    "vendor/7zip/CPP/Windows/PropVariantUtils.cpp",
    "vendor/7zip/CPP/Windows/Synchronization.cpp",
    "vendor/7zip/CPP/Windows/System.cpp",
    "vendor/7zip/CPP/Windows/SystemInfo.cpp",
    "vendor/7zip/CPP/Windows/TimeUtils.cpp",
    "vendor/7zip/CPP/Windows/FileLink.cpp",
    "vendor/7zip/CPP/Windows/FileSystem.cpp",
    "vendor/7zip/CPP/Windows/ErrorMsg.cpp",
    "vendor/7zip/CPP/Windows/DLL.cpp",

    // CPP/7zip/Common/ -- Stream interfaces
    "vendor/7zip/CPP/7zip/Common/CreateCoder.cpp",
    "vendor/7zip/CPP/7zip/Common/CWrappers.cpp",
    "vendor/7zip/CPP/7zip/Common/FileStreams.cpp",
    "vendor/7zip/CPP/7zip/Common/FilterCoder.cpp",
    "vendor/7zip/CPP/7zip/Common/InBuffer.cpp",
    "vendor/7zip/CPP/7zip/Common/InOutTempBuffer.cpp",
    "vendor/7zip/CPP/7zip/Common/LimitedStreams.cpp",
    "vendor/7zip/CPP/7zip/Common/MethodId.cpp",
    "vendor/7zip/CPP/7zip/Common/MethodProps.cpp",
    "vendor/7zip/CPP/7zip/Common/OffsetStream.cpp",
    "vendor/7zip/CPP/7zip/Common/OutBuffer.cpp",
    "vendor/7zip/CPP/7zip/Common/ProgressUtils.cpp",
    "vendor/7zip/CPP/7zip/Common/PropId.cpp",
    "vendor/7zip/CPP/7zip/Common/StreamObjects.cpp",
    "vendor/7zip/CPP/7zip/Common/StreamUtils.cpp",
    "vendor/7zip/CPP/7zip/Common/UniqBlocks.cpp",
    "vendor/7zip/CPP/7zip/Common/VirtThread.cpp",
    "vendor/7zip/CPP/7zip/Common/FilePathAutoRename.cpp",
    "vendor/7zip/CPP/7zip/Common/LockedStream.cpp",
    "vendor/7zip/CPP/7zip/Common/MemBlocks.cpp",
    "vendor/7zip/CPP/7zip/Common/MultiOutStream.cpp",
    "vendor/7zip/CPP/7zip/Common/OutMemStream.cpp",
    "vendor/7zip/CPP/7zip/Common/ProgressMt.cpp",
    "vendor/7zip/CPP/7zip/Common/StreamBinder.cpp",

    // CPP/7zip/Archive/ -- Format handlers
    "vendor/7zip/CPP/7zip/Archive/ArchiveExports.cpp",
    "vendor/7zip/CPP/7zip/Archive/DllExports2.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/CoderMixer2.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/DummyOutStream.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/FindSignature.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/HandlerOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/InStreamWithCRC.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/ItemNameUtils.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/MultiStream.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/OutStreamWithCRC.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/OutStreamWithSha1.cpp",
    "vendor/7zip/CPP/7zip/Archive/Common/ParseProperties.cpp",

    // 7z format
    "vendor/7zip/CPP/7zip/Archive/7z/7zDecode.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zExtract.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zHeader.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zRegister.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zProperties.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zSpecStream.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zCompressionMode.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zEncode.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zFolderInStream.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zHandlerOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/7z/7zUpdate.cpp",

    // Zip format
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipHandlerOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipItem.cpp",
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipRegister.cpp",
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipAddCommon.cpp",
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/Zip/ZipUpdate.cpp",

    // GZip, BZip2, Xz
    "vendor/7zip/CPP/7zip/Archive/GzHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Bz2Handler.cpp",
    "vendor/7zip/CPP/7zip/Archive/XzHandler.cpp",

    // Tar format
    "vendor/7zip/CPP/7zip/Archive/Tar/TarHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Tar/TarHeader.cpp",
    "vendor/7zip/CPP/7zip/Archive/Tar/TarHandlerOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/Tar/TarIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/Tar/TarOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/Tar/TarRegister.cpp",
    "vendor/7zip/CPP/7zip/Archive/Tar/TarUpdate.cpp",

    // Rar format
    "vendor/7zip/CPP/7zip/Archive/Rar/RarHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Rar/Rar5Handler.cpp",

    // Other archive handlers
    "vendor/7zip/CPP/7zip/Archive/LzmaHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/SplitHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/PpmdHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/HandlerCont.cpp",
    "vendor/7zip/CPP/7zip/Archive/DeflateProps.cpp",
    "vendor/7zip/CPP/7zip/Archive/ZHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ZstdHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Cab/CabBlockInStream.cpp",
    "vendor/7zip/CPP/7zip/Archive/Cab/CabHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Cab/CabHeader.cpp",
    "vendor/7zip/CPP/7zip/Archive/Cab/CabIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/Cab/CabRegister.cpp",
    "vendor/7zip/CPP/7zip/Archive/Iso/IsoHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Iso/IsoHeader.cpp",
    "vendor/7zip/CPP/7zip/Archive/Iso/IsoIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/Iso/IsoRegister.cpp",
    "vendor/7zip/CPP/7zip/Archive/Nsis/NsisDecode.cpp",
    "vendor/7zip/CPP/7zip/Archive/Nsis/NsisHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Nsis/NsisIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/Nsis/NsisRegister.cpp",
    "vendor/7zip/CPP/7zip/Archive/Udf/UdfHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Udf/UdfIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/Wim/WimHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Wim/WimHandlerOut.cpp",
    "vendor/7zip/CPP/7zip/Archive/Wim/WimIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/Wim/WimRegister.cpp",
    "vendor/7zip/CPP/7zip/Archive/XarHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ArHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ArjHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Base64Handler.cpp",
    "vendor/7zip/CPP/7zip/Archive/CpioHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/CramfsHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/DmgHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ElfHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ExtHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/FatHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/FlvHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/GptHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/HfsHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/IhexHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/LzhHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/MachoHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/MbrHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/MslzHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/MubHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/NtfsHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/PeHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/QcowHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/RpmHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/SquashfsHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/SwfHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/VdiHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/VhdHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/VhdxHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/VmdkHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ApfsHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ApmHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/AvbHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/ComHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Chm/ChmHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/Chm/ChmIn.cpp",
    "vendor/7zip/CPP/7zip/Archive/LpHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/LvmHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/SparseHandler.cpp",
    "vendor/7zip/CPP/7zip/Archive/UefiHandler.cpp",

    // CPP/7zip/Compress/ -- Codecs
    "vendor/7zip/CPP/7zip/Compress/Bcj2Coder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Bcj2Register.cpp",
    "vendor/7zip/CPP/7zip/Compress/BcjCoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/BcjRegister.cpp",
    "vendor/7zip/CPP/7zip/Compress/BitlDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/BranchMisc.cpp",
    "vendor/7zip/CPP/7zip/Compress/BranchRegister.cpp",
    "vendor/7zip/CPP/7zip/Compress/ByteSwap.cpp",
    "vendor/7zip/CPP/7zip/Compress/BZip2Crc.cpp",
    "vendor/7zip/CPP/7zip/Compress/BZip2Decoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/BZip2Encoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/BZip2Register.cpp",
    "vendor/7zip/CPP/7zip/Compress/CodecExports.cpp",
    "vendor/7zip/CPP/7zip/Compress/CopyCoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/CopyRegister.cpp",
    "vendor/7zip/CPP/7zip/Compress/Deflate64Register.cpp",
    "vendor/7zip/CPP/7zip/Compress/DeflateDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/DeflateEncoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/DeflateRegister.cpp",
    "vendor/7zip/CPP/7zip/Compress/DeltaFilter.cpp",
    "vendor/7zip/CPP/7zip/Compress/ImplodeDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/ImplodeHuffmanDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzfseDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzhDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Lzma2Decoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Lzma2Encoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Lzma2Register.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzmaDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzmaEncoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzmaRegister.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzmsDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzOutWindow.cpp",
    "vendor/7zip/CPP/7zip/Compress/LzxDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/PpmdDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/PpmdEncoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/PpmdRegister.cpp",
    "vendor/7zip/CPP/7zip/Compress/PpmdZip.cpp",
    "vendor/7zip/CPP/7zip/Compress/QuantumDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Rar1Decoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Rar2Decoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Rar3Decoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/Rar3Vm.cpp",
    "vendor/7zip/CPP/7zip/Compress/Rar5Decoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/RarCodecsRegister.cpp",
    "vendor/7zip/CPP/7zip/Compress/ShrinkDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/XpressDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/XzDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/XzEncoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/ZDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/ZlibDecoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/ZlibEncoder.cpp",
    "vendor/7zip/CPP/7zip/Compress/ZstdDecoder.cpp",

    // CPP/7zip/Crypto/ -- Crypto codecs
    "vendor/7zip/CPP/7zip/Crypto/7zAes.cpp",
    "vendor/7zip/CPP/7zip/Crypto/7zAesRegister.cpp",
    "vendor/7zip/CPP/7zip/Crypto/HmacSha1.cpp",
    "vendor/7zip/CPP/7zip/Crypto/HmacSha256.cpp",
    "vendor/7zip/CPP/7zip/Crypto/MyAes.cpp",
    "vendor/7zip/CPP/7zip/Crypto/MyAesReg.cpp",
    "vendor/7zip/CPP/7zip/Crypto/Pbkdf2HmacSha1.cpp",
    "vendor/7zip/CPP/7zip/Crypto/RandGen.cpp",
    "vendor/7zip/CPP/7zip/Crypto/Rar20Crypto.cpp",
    "vendor/7zip/CPP/7zip/Crypto/Rar5Aes.cpp",
    "vendor/7zip/CPP/7zip/Crypto/RarAes.cpp",
    "vendor/7zip/CPP/7zip/Crypto/WzAes.cpp",
    "vendor/7zip/CPP/7zip/Crypto/ZipCrypto.cpp",
    "vendor/7zip/CPP/7zip/Crypto/ZipStrong.cpp",
]

// Library sources of the XADMaster submodule: LIBRARY_OBJC_FILES and
// LIBRARY_C_FILES of its Makefile.common -- update both together.
let xadMasterSources: [String] = [
    "XADMaster/CarrylessRangeCoder.m",
    "XADMaster/Checksums.m",
    "XADMaster/CRC.m",
    "XADMaster/CSBlockStreamHandle.m",
    "XADMaster/CSByteStreamHandle.m",
    "XADMaster/CSBzip2Handle.m",
    "XADMaster/CSFileHandle.m",
    "XADMaster/CSHandle.m",
    "XADMaster/CSHexDump.m",
    "XADMaster/CSInputBuffer.m",
    "XADMaster/CSMemoryHandle.m",
    "XADMaster/CSMultiFileHandle.m",
    "XADMaster/CSMultiHandle.m",
    "XADMaster/CSSegmentedHandle.m",
    "XADMaster/CSStreamHandle.m",
    "XADMaster/CSSubHandle.m",
    "XADMaster/CSZlibHandle.m",
    "XADMaster/NSDateXAD.m",
    "XADMaster/NumberParsing.m",
    "XADMaster/Progress.m",
    "XADMaster/StuffItXUtilities.m",
    "XADMaster/XAD7ZipAESHandle.m",
    "XADMaster/XAD7ZipBCJ2Handle.m",
    "XADMaster/XAD7ZipBranchHandles.m",
    "XADMaster/XAD7ZipParser.m",
    "XADMaster/XADALZipParser.m",
    "XADMaster/XADAppleDouble.m",
    "XADMaster/XADAppleSingleParser.m",
    "XADMaster/XADArParser.m",
    "XADMaster/XADArchiveParser.m",
    "XADMaster/XADArchiveParserDescriptions.m",
    "XADMaster/XADARCCrunchHandle.m",
    "XADMaster/XADARCCrushHandle.m",
    "XADMaster/XADARCDistillHandle.m",
    "XADMaster/XADARCParser.m",
    "XADMaster/XADARJFastestHandle.m",
    "XADMaster/XADARJParser.m",
    "XADMaster/XADBinHexParser.m",
    "XADMaster/XADBlockHandle.m",
    "XADMaster/XADBzip2Parser.m",
    "XADMaster/XADCABBlockHandle.m",
    "XADMaster/XADCABBlockReader.m",
    "XADMaster/XADCABParser.m",
    "XADMaster/XADCFBFParser.m",
    "XADMaster/XADChecksumHandle.m",
    "XADMaster/XADCompactProLZHHandle.m",
    "XADMaster/XADCompactProParser.m",
    "XADMaster/XADCompactProRLEHandle.m",
    "XADMaster/XADCompressHandle.m",
    "XADMaster/XADCompressParser.m",
    "XADMaster/XADCpioParser.m",
    "XADMaster/XADCRCHandle.m",
    "XADMaster/XADCRCSuffixHandle.m",
    "XADMaster/XADCrunchHandles.m",
    "XADMaster/XADCrunchParser.m",
    "XADMaster/XADDeflateHandle.m",
    "XADMaster/XADDeltaHandle.m",
    "XADMaster/XADDiskDoublerADnHandle.m",
    "XADMaster/XADDiskDoublerDDnHandle.m",
    "XADMaster/XADDiskDoublerMethod2Handle.m",
    "XADMaster/XADDiskDoublerParser.m",
    "XADMaster/XADException.m",
    "XADMaster/XADFastLZSSHandle.m",
    "XADMaster/XADGzipParser.m",
    "XADMaster/XADISO9660Parser.m",
    "XADMaster/XADLArcHandles.m",
    "XADMaster/XADLBRParser.m",
    "XADMaster/XADLibXADIOHandle.m",
    "XADMaster/XADLibXADParser.m",
    "XADMaster/XADLZHDynamicHandle.m",
    "XADMaster/XADLZHOldHandles.m",
    "XADMaster/XADLZHParser.m",
    "XADMaster/XADLZHSFXParsers.m",
    "XADMaster/XADLZHStaticHandle.m",
    "XADMaster/XADLZMA2Handle.m",
    "XADMaster/XADLZMAAloneParser.m",
    "XADMaster/XADLZMAHandle.m",
    "XADMaster/XADLZSSHandle.m",
    "XADMaster/XADLZXHandle.m",
    "XADMaster/XADLZXParser.m",
    "XADMaster/XADMacArchiveParser.m",
    "XADMaster/XADMacBinaryParser.m",
    "XADMaster/XADMD5Handle.m",
    "XADMaster/XADMSLZXHandle.m",
    "XADMaster/XADMSZipHandle.m",
    "XADMaster/XADNDSParser.m",
    "XADMaster/XADNowCompressHandle.m",
    "XADMaster/XADNowCompressParser.m",
    "XADMaster/XADNSAParser.m",
    "XADMaster/XADNSISBzip2Handle.m",
    "XADMaster/XADNSISParser.m",
    "XADMaster/XADPackItParser.m",
    "XADMaster/XADPaddedBlockHandle.m",
    "XADMaster/XADPath.m",
    "XADMaster/XADPDFParser.m",
    "XADMaster/XADPMArc1Handle.m",
    "XADMaster/XADPNGWriter.m",
    "XADMaster/XADPowerPackerParser.m",
    "XADMaster/XADPPMdHandles.m",
    "XADMaster/XADPPMdParser.m",
    "XADMaster/XADPrefixCode.m",
    "XADMaster/XADQuantumHandle.m",
    "XADMaster/XADRARAESHandle.m",
    "XADMaster/XADRAR13CryptHandle.m",
    "XADMaster/XADRAR15CryptHandle.m",
    "XADMaster/XADRAR15Handle.m",
    "XADMaster/XADRAR20CryptHandle.m",
    "XADMaster/XADRAR20Handle.m",
    "XADMaster/XADRAR30Handle.m",
    "XADMaster/XADRAR50Handle.m",
    "XADMaster/XADRARFilters.m",
    "XADMaster/XADRARInputHandle.m",
    "XADMaster/XADRAR5Parser.m",
    "XADMaster/XADRARParser.m",
    "XADMaster/XADRARVirtualMachine.m",
    "XADMaster/XADRC4Handle.m",
    "XADMaster/XADRegex.m",
    "XADMaster/XADResourceFork.m",
    "XADMaster/XADRLE90Handle.m",
    "XADMaster/XADRPMParser.m",
    "XADMaster/XADSARParser.m",
    "XADMaster/XADSHA1Handle.m",
    "XADMaster/XADSimpleUnarchiver.m",
    "XADMaster/XADSkipHandle.m",
    "XADMaster/XADSplitFileParser.m",
    "XADMaster/XADSqueezeHandle.m",
    "XADMaster/XADSqueezeParser.m",
    "XADMaster/XADStacLZSHandle.m",
    "XADMaster/XADString.m",
    "XADMaster/XADStuffIt13Handle.m",
    "XADMaster/XADStuffIt5Parser.m",
    "XADMaster/XADStuffItArsenicHandle.m",
    "XADMaster/XADStuffItDESHandle.m",
    "XADMaster/XADStuffItHuffmanHandle.m",
    "XADMaster/XADStuffItOldHandles.m",
    "XADMaster/XADStuffItParser.m",
    "XADMaster/XADStuffItSplitParser.m",
    "XADMaster/XADStuffItXBlendHandle.m",
    "XADMaster/XADStuffItXBlockHandle.m",
    "XADMaster/XADStuffItXCyanideHandle.m",
    "XADMaster/XADStuffItXDarkhorseHandle.m",
    "XADMaster/XADStuffItXEnglishHandle.m",
    "XADMaster/XADStuffItXIronHandle.m",
    "XADMaster/XADStuffItXX86Handle.m",
    "XADMaster/XADStuffItXParser.m",
    "XADMaster/XADSWFGeometry.m",
    "XADMaster/XADSWFParser.m",
    "XADMaster/XADSWFTagParser.m",
    "XADMaster/XADTarParser.m",
    "XADMaster/XADTarSparseHandle.m",
    "XADMaster/XADUnarchiver.m",
    "XADMaster/XADWARCParser.m",
    "XADMaster/XADWinZipAESHandle.m",
    "XADMaster/XADWinZipJPEGHandle.m",
    "XADMaster/XADWinZipWavPackHandle.m",
    "XADMaster/XADXARParser.m",
    "XADMaster/XADXORHandle.m",
    "XADMaster/XADXORSumHandle.m",
    "XADMaster/XADXZHandle.m",
    "XADMaster/XADXZParser.m",
    "XADMaster/XADZipCryptHandle.m",
    "XADMaster/XADZipImplodeHandle.m",
    "XADMaster/XADZipParser.m",
    "XADMaster/XADZipSFXParsers.m",
    "XADMaster/XADZipShrinkHandle.m",
    "XADMaster/XADZooParser.m",
    "XADMaster/PDF/CCITTHandle.m",
    "XADMaster/PDF/LZWHandle.m",
    "XADMaster/PDF/NSDictionaryNumberExtension.m",
    "XADMaster/PDF/PDFEncryptionHandler.m",
    "XADMaster/PDF/PDFEncryptionUtils.m",
    "XADMaster/PDF/PDFParser.m",
    "XADMaster/PDF/PDFStream.m",
    "XADMaster/BWT.c",
    "XADMaster/LZSS.c",
    "XADMaster/LZW.c",
    "XADMaster/StuffItXEnglishDictionary.c",
    "XADMaster/RARAudioDecoder.c",
    "XADMaster/RARBug.c",
    "XADMaster/RARVirtualMachine.c",
    "XADMaster/Crypto/aes_modes.c",
    "XADMaster/Crypto/aescrypt.c",
    "XADMaster/Crypto/aeskey.c",
    "XADMaster/Crypto/aestab.c",
    "XADMaster/Crypto/des.c",
    "XADMaster/Crypto/hmac_sha1.c",
    "XADMaster/Crypto/hmac_sha256.c",
    "XADMaster/Crypto/md5.c",
    "XADMaster/Crypto/pbkdf2_hmac_sha256.c",
    "XADMaster/Crypto/sha.c",
    "XADMaster/libxad/all.c",
    "XADMaster/libxad/clients.c",
    "XADMaster/libxad/unix/emulation.c",
    "XADMaster/libxad/unix/init.c",
    "XADMaster/lzma/LzmaDec.c",
    "XADMaster/lzma/BraIA64.c",
    "XADMaster/lzma/Bra86.c",
    "XADMaster/lzma/Bra.c",
    "XADMaster/lzma/Lzma2Dec.c",
    "XADMaster/PPMd/Context.c",
    "XADMaster/PPMd/RangeCoder.c",
    "XADMaster/PPMd/SubAllocatorBrimstone.c",
    "XADMaster/PPMd/SubAllocatorVariantG.c",
    "XADMaster/PPMd/SubAllocatorVariantH.c",
    "XADMaster/PPMd/SubAllocatorVariantI.c",
    "XADMaster/PPMd/VariantG.c",
    "XADMaster/PPMd/VariantH.c",
    "XADMaster/PPMd/VariantI.c",
    "XADMaster/WinZipJPEG/ArithmeticDecoder.c",
    "XADMaster/WinZipJPEG/Decompressor.c",
    "XADMaster/WinZipJPEG/JPEG.c",
]

// Not in Makefile.common, which leaves them to the platform: the macOS
// archive API and platform layer, and the WavPack decoder XADMaster bundles
// (zipx's WavPack method); upstream's Xcode project compiles these too.
let xadMasterMacSources: [String] = [
    "XADMaster/XADArchive.m",
    "XADMaster/XADPlatformMacOSX.m",
    "XADMaster/XADStringCFString.m",
    "XADMaster/Scanning.m",
    "XADMaster/wavpack/common_utils.c",
    "XADMaster/wavpack/decorr_utils.c",
    "XADMaster/wavpack/entropy_utils.c",
    "XADMaster/wavpack/open_legacy.c",
    "XADMaster/wavpack/open_utils.c",
    "XADMaster/wavpack/read_words.c",
    "XADMaster/wavpack/tags.c",
    "XADMaster/wavpack/unpack.c",
    "XADMaster/wavpack/unpack_floats.c",
    "XADMaster/wavpack/unpack_seek.c",
    "XADMaster/wavpack/unpack_utils.c",
]

// Meta's zstd, from the zstd submodule: the Zstandard engine. Listed in
// Sources/CZstd/SOURCES.md too.
let zstdSources: [String] = [
    "vendor/zstd/lib/common/debug.c",
    "vendor/zstd/lib/common/entropy_common.c",
    "vendor/zstd/lib/common/error_private.c",
    "vendor/zstd/lib/common/fse_decompress.c",
    "vendor/zstd/lib/common/pool.c",
    "vendor/zstd/lib/common/threading.c",
    "vendor/zstd/lib/common/xxhash.c",
    "vendor/zstd/lib/common/zstd_common.c",
    "vendor/zstd/lib/compress",
    "vendor/zstd/lib/decompress/huf_decompress.c",
    "vendor/zstd/lib/decompress/zstd_ddict.c",
    "vendor/zstd/lib/decompress/zstd_decompress.c",
    "vendor/zstd/lib/decompress/zstd_decompress_block.c",
]

// Google's brotli, from the brotli submodule: the Brotli engine. Listed in
// Sources/CBrotli/SOURCES.md too.
let brotliSources: [String] = [
    "vendor/brotli/c/common/constants.c",
    "vendor/brotli/c/common/context.c",
    "vendor/brotli/c/common/dictionary.c",
    "vendor/brotli/c/common/platform.c",
    "vendor/brotli/c/common/shared_dictionary.c",
    "vendor/brotli/c/common/transform.c",
    "vendor/brotli/c/dec/bit_reader.c",
    "vendor/brotli/c/dec/decode.c",
    "vendor/brotli/c/dec/huffman.c",
    "vendor/brotli/c/dec/prefix.c",
    "vendor/brotli/c/dec/state.c",
    "vendor/brotli/c/dec/static_init.c",
    "vendor/brotli/c/enc/backward_references.c",
    "vendor/brotli/c/enc/backward_references_hq.c",
    "vendor/brotli/c/enc/bit_cost.c",
    "vendor/brotli/c/enc/block_splitter.c",
    "vendor/brotli/c/enc/brotli_bit_stream.c",
    "vendor/brotli/c/enc/cluster.c",
    "vendor/brotli/c/enc/command.c",
    "vendor/brotli/c/enc/compound_dictionary.c",
    "vendor/brotli/c/enc/compress_fragment.c",
    "vendor/brotli/c/enc/compress_fragment_two_pass.c",
    "vendor/brotli/c/enc/dictionary_hash.c",
    "vendor/brotli/c/enc/encode.c",
    "vendor/brotli/c/enc/encoder_dict.c",
    "vendor/brotli/c/enc/entropy_encode.c",
    "vendor/brotli/c/enc/fast_log.c",
    "vendor/brotli/c/enc/histogram.c",
    "vendor/brotli/c/enc/literal_cost.c",
    "vendor/brotli/c/enc/memory.c",
    "vendor/brotli/c/enc/metablock.c",
    "vendor/brotli/c/enc/static_dict.c",
    "vendor/brotli/c/enc/static_dict_lut.c",
    "vendor/brotli/c/enc/static_init.c",
    "vendor/brotli/c/enc/utf8_util.c",
]

// libarchive, from the libarchive submodule: the libarchive engine, tar and
// iso only. Listed in Sources/CArchive/SOURCES.md too.
let libarchiveSources: [String] = [
    "vendor/libarchive/libarchive/archive_acl.c",
    "vendor/libarchive/libarchive/archive_check_magic.c",
    "vendor/libarchive/libarchive/archive_entry.c",
    "vendor/libarchive/libarchive/archive_entry_copy_stat.c",
    "vendor/libarchive/libarchive/archive_entry_link_resolver.c",
    "vendor/libarchive/libarchive/archive_entry_sparse.c",
    "vendor/libarchive/libarchive/archive_entry_stat.c",
    "vendor/libarchive/libarchive/archive_entry_strmode.c",
    "vendor/libarchive/libarchive/archive_entry_xattr.c",
    "vendor/libarchive/libarchive/archive_options.c",
    "vendor/libarchive/libarchive/archive_random.c",
    "vendor/libarchive/libarchive/archive_rb.c",
    "vendor/libarchive/libarchive/archive_read.c",
    "vendor/libarchive/libarchive/archive_read_add_passphrase.c",
    "vendor/libarchive/libarchive/archive_read_open_fd.c",
    "vendor/libarchive/libarchive/archive_read_open_filename.c",
    "vendor/libarchive/libarchive/archive_read_open_memory.c",
    "vendor/libarchive/libarchive/archive_read_set_options.c",
    "vendor/libarchive/libarchive/archive_read_support_filter_none.c",
    "vendor/libarchive/libarchive/archive_read_support_format_iso9660.c",
    "vendor/libarchive/libarchive/archive_read_support_format_tar.c",
    "vendor/libarchive/libarchive/archive_string.c",
    "vendor/libarchive/libarchive/archive_string_sprintf.c",
    "vendor/libarchive/libarchive/archive_time.c",
    "vendor/libarchive/libarchive/archive_umask.c",
    "vendor/libarchive/libarchive/archive_util.c",
    "vendor/libarchive/libarchive/archive_version_details.c",
    "vendor/libarchive/libarchive/archive_virtual.c",
    "vendor/libarchive/libarchive/archive_write.c",
    "vendor/libarchive/libarchive/archive_write_add_filter_none.c",
    "vendor/libarchive/libarchive/archive_write_disk_posix.c",
    "vendor/libarchive/libarchive/archive_write_disk_set_standard_lookup.c",
    "vendor/libarchive/libarchive/archive_write_open_fd.c",
    "vendor/libarchive/libarchive/archive_write_open_filename.c",
    "vendor/libarchive/libarchive/archive_write_open_memory.c",
    "vendor/libarchive/libarchive/archive_write_set_format_gnutar.c",
    "vendor/libarchive/libarchive/archive_write_set_format_iso9660.c",
    "vendor/libarchive/libarchive/archive_write_set_format_pax.c",
    "vendor/libarchive/libarchive/archive_write_set_format_ustar.c",
    "vendor/libarchive/libarchive/archive_write_set_options.c",
]

// lrzip's own program, with the LZMA SDK it compresses with, and LZ4 from
// CLz4: lrzip has no library, and its code ends the process on any error, so
// it runs as a program of its own. NOJIT: libzpaq's JIT writes x86 code to
// run, which the hardened runtime forbids. commoncrypto.c stands in for
// lrzip's md5.c, aes.c and sha4.c, and nolzo.c for LZO, left out until its App
// Store permission is in (#228). Listed in Sources/CLrzip/SOURCES.md too.
let lrzipSources: [String] = [
    "commoncrypto.c",
    "lrzip_main.c",
    "nolzo.c",
    "vendor/lrzip/filters.c",
    "vendor/lrzip/gcm.c",
    "vendor/lrzip/libzpaq/libzpaq.cpp",
    "vendor/lrzip/libzpaq/zpaq_lrzip.cpp",
    "vendor/lrzip/lrzip.c",
    "vendor/lrzip/lzma/C/7zCrc.c",
    "vendor/lrzip/lzma/C/7zCrcOpt.c",
    "vendor/lrzip/lzma/C/Alloc.c",
    "vendor/lrzip/lzma/C/Bra.c",
    "vendor/lrzip/lzma/C/Bra86.c",
    "vendor/lrzip/lzma/C/CpuArch.c",
    "vendor/lrzip/lzma/C/Delta.c",
    "vendor/lrzip/lzma/C/LzFind.c",
    "vendor/lrzip/lzma/C/LzFindMt.c",
    "vendor/lrzip/lzma/C/LzFindOpt.c",
    "vendor/lrzip/lzma/C/LzmaDec.c",
    "vendor/lrzip/lzma/C/LzmaEnc.c",
    "vendor/lrzip/lzma/C/LzmaLib.c",
    "vendor/lrzip/lzma/C/Threads.c",
    "vendor/lrzip/runzip.c",
    "vendor/lrzip/rzip.c",
    "vendor/lrzip/stream.c",
    "vendor/lrzip/util.c",
]

// lrzip 0.660, the lrzip that writes the files older lrzip versions read, as
// Keka's and most Linux distributions' do: lrzip 0.7 writes a format they
// can't read. MacPacker reads with 0.7.3, which reads both: 0.660 can't
// decompress on macOS (upstream 0a20786, first released in 0.7.2). Listed in
// Sources/CLrzip06/SOURCES.md too.
let lrzip06Sources: [String] = [
    "commoncrypto.c",
    "lrzip_main.c",
    "nolzo.c",
    "vendor/lrzip/libzpaq/libzpaq.cpp",
    "vendor/lrzip/lrzip.c",
    "vendor/lrzip/lzma/C/7zCrc.c",
    "vendor/lrzip/lzma/C/Alloc.c",
    "vendor/lrzip/lzma/C/LzFind.c",
    "vendor/lrzip/lzma/C/LzFindMt.c",
    "vendor/lrzip/lzma/C/LzmaDec.c",
    "vendor/lrzip/lzma/C/LzmaEnc.c",
    "vendor/lrzip/lzma/C/LzmaLib.c",
    "vendor/lrzip/lzma/C/Threads.c",
    "vendor/lrzip/runzip.c",
    "vendor/lrzip/rzip.c",
    "vendor/lrzip/stream.c",
    "vendor/lrzip/util.c",
]

// configure's defines for Darwin, and the headers' folders, the same for
// both lrzip versions
let lrzipSettings: [String] = ["HAVE_CONFIG_H", "NDEBUG", "NOJIT", "unix", "_REENTRANT", "_LARGEFILE_SOURCE"]
let lrzipHeaderPaths: [String] = [
    "config", "vendor/lrzip", "vendor/lrzip/lzma/C", "../CLrzip/nolzo", "../CLz4/vendor/lz4/lib",
]
let lrzipCSettings: [CSetting] = lrzipSettings.map { .define($0) }
    + [.define("_FILE_OFFSET_BITS", to: "64"), .define("main", to: "lrzip_main")]
    + lrzipHeaderPaths.map { .headerSearchPath($0) } + [.unsafeFlags(["-w", "-fno-modules"])]
let lrzipCxxSettings: [CXXSetting] = lrzipSettings.map { .define($0) }
    + [.define("_FILE_OFFSET_BITS", to: "64"), .define("main", to: "lrzip_main")]
    + lrzipHeaderPaths.map { .headerSearchPath($0) } + [.unsafeFlags(["-w", "-fno-modules"])]

// LZ4's own library, from the lz4 submodule: the LZ4 engine reads .lz4 files
// with its frame API, lrzip compresses with its block API. Listed in
// Sources/CLz4/SOURCES.md too.
let lz4Sources: [String] = [
    "vendor/lz4/lib/lz4.c",
    "vendor/lz4/lib/lz4frame.c",
    "vendor/lz4/lib/lz4hc.c",
    "vendor/lz4/lib/xxhash.c",
]

// lzlib, the lzip format's own library: the lzlib engine. lzlib.c includes
// the rest. Listed in Sources/CLzlib/SOURCES.md too.
let lzlibSources: [String] = [
    "vendor/lzlib/lzlib.c",
]

// zlib, from the zlib submodule: deflate for the gzip writer, a block per core
// as pigz does. Listed in Sources/CZlib/SOURCES.md too.
let zlibSources: [String] = [
    "vendor/zlib/adler32.c",
    "vendor/zlib/crc32.c",
    "vendor/zlib/deflate.c",
    "vendor/zlib/trees.c",
    "vendor/zlib/zutil.c",
    "gzip_blocks.c",
]

// Google's snappy, from the snappy submodule: the Snappy engine, with the
// CRC-32C its framing format needs and its version. Listed in
// Sources/CSnappy/SOURCES.md too.
let snappySources: [String] = [
    "vendor/snappy/snappy.cc",
    "vendor/snappy/snappy-c.cc",
    "vendor/snappy/snappy-sinksource.cc",
    "vendor/snappy/snappy-stubs-internal.cc",
    "crc32c.c",
    "version.cc",
]

let package = Package(
    name: "Modules",
    defaultLocalization: "en",
    platforms: [ .macOS(.v14) ],
    products: [
        .library(name: "Core", targets: ["Core"]),
        .library(name: "ArchiveUI", targets: ["ArchiveUI"]),
        .library(name: "FinderMenu", targets: ["FinderMenu"]),
        // The command-line tool: the same Core the app runs, without a window.
        .executable(name: "macpacker", targets: ["MacPackerCommandLine"]),
        // linked into the app's lrzip programs
        .library(name: "CLrzip", targets: ["CLrzip"]),
        .library(name: "CLrzip06", targets: ["CLrzip06"]),
        //.library(name: "SevenZipBridge", targets: ["SevenZipBridge"])
    ],
    dependencies: [
        .package(url: "https://github.com/tsolomko/BitByteData.git", from: "2.0.0"),
        .package(url: "https://github.com/tsolomko/SWCompression.git", from: "4.8.0"),
        .package(url: "https://github.com/tailbeat/TailBeatKit.git", from: "0.13.0"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0")
    ],
    targets: [
        .target(
            name: "Core",
            dependencies: [
                "XADMaster",
                "BitByteData",
                "SWCompression",
                .product(name: "tb", package: "TailBeatKit"),
                "Swift7zip",
                "CArchive",
                "CBrotli",
                "CLz4",
                "CLzlib",
                "CSnappy",
                "CZlib",
                "CZstd",
            ],
            resources: [
                .copy("Formats/Catalog.json")
            ]
        ),
        // Shared by the app and the Finder extension. Stays dependency-free on
        // purpose: the extension must not link Core, which drags 7-Zip and
        // XADMaster into a process Finder loads.
        .target(
            name: "FinderMenu",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .target(
            name: "ArchiveUI",
            dependencies: [
                "Core",
                .product(name: "tb", package: "TailBeatKit")
            ]
        ),
        // XADMaster built from source (submodule, LGPL-2.1). Manual reference
        // counting, as upstream builds it. UniversalDetector/ is MacPacker's
        // stand-in for the library XADMaster imports from a sibling folder.
        .target(
            name: "XADMaster",
            path: "Sources/XADMaster",
            sources: xadMasterSources + xadMasterMacSources + ["UniversalDetector/UniversalDetector.m"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("XADMaster"),
                .headerSearchPath("XADMaster/libxad/include"),
                // XADMaster bundles an older LZMA SDK than 7-Zip's, with the
                // same function names but other struct layouts: renamed here,
                // so each keeps its own (it was hidden in XAD's dylib before).
                .define("Lzma2Dec_Allocate", to: "XAD_Lzma2Dec_Allocate"),
                .define("Lzma2Dec_AllocateProbs", to: "XAD_Lzma2Dec_AllocateProbs"),
                .define("Lzma2Dec_DecodeToBuf", to: "XAD_Lzma2Dec_DecodeToBuf"),
                .define("Lzma2Dec_DecodeToDic", to: "XAD_Lzma2Dec_DecodeToDic"),
                .define("Lzma2Dec_Init", to: "XAD_Lzma2Dec_Init"),
                .define("Lzma2Decode", to: "XAD_Lzma2Decode"),
                .define("LzmaDec_Allocate", to: "XAD_LzmaDec_Allocate"),
                .define("LzmaDec_AllocateProbs", to: "XAD_LzmaDec_AllocateProbs"),
                .define("LzmaDec_DecodeToBuf", to: "XAD_LzmaDec_DecodeToBuf"),
                .define("LzmaDec_DecodeToDic", to: "XAD_LzmaDec_DecodeToDic"),
                .define("LzmaDec_Free", to: "XAD_LzmaDec_Free"),
                .define("LzmaDec_FreeProbs", to: "XAD_LzmaDec_FreeProbs"),
                .define("LzmaDec_Init", to: "XAD_LzmaDec_Init"),
                .define("LzmaDec_InitDicAndState", to: "XAD_LzmaDec_InitDicAndState"),
                .define("LzmaDecode", to: "XAD_LzmaDecode"),
                .define("LzmaProps_Decode", to: "XAD_LzmaProps_Decode"),
                // Upstream builds with `char` unsigned (GCC_CHAR_IS_UNSIGNED_CHAR)
                // and its byte comparisons rely on it (XADMasterBuildTests).
                .unsafeFlags(["-fno-objc-arc", "-w", "-funsigned-char"]),
            ],
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedLibrary("bz2"),
                .linkedFramework("Foundation"),
            ]
        ),
        .target(
            name: "CSevenZip",
            path: "Sources/CSevenZip",
            sources: cSevenZipSources + [
                "sevenzip_bridge.cpp",
                "sevenzip_bridge_write.cpp",
            ],
            publicHeadersPath: "include",
            cSettings: [
                .define("_7ZIP_ST"),
                .define("Z7_NO_LARGE_PAGES"),
                .define("_FILE_OFFSET_BITS", to: "64"),
                .headerSearchPath("vendor/7zip"),
                .headerSearchPath("vendor/7zip/CPP"),
                .headerSearchPath("vendor/7zip/CPP/Common"),
                .headerSearchPath("vendor/7zip/CPP/Windows"),
                .headerSearchPath("vendor/7zip/CPP/7zip"),
                .headerSearchPath("vendor/7zip/CPP/7zip/Common"),
                .headerSearchPath("vendor/7zip/CPP/7zip/Archive"),
                .headerSearchPath("vendor/7zip/C"),
                .headerSearchPath("."),
                // Xcode turns on CLANG_ENABLE_MODULES, under which the x86
                // intrinsics headers stop exporting __m128i transitively and
                // AesOpt.c/Sha*Opt.c fail to compile for the x86_64 slice of a
                // Release build. Nothing vendored here wants modules.
                .unsafeFlags(["-w", "-fno-modules"]),
            ],
            cxxSettings: [
                .define("MY_UTF8_RAW_NON_UTF8_SUPPORTED"),
                .define("_7ZIP_ST"),
                .define("Z7_NO_LARGE_PAGES"),
                .define("_FILE_OFFSET_BITS", to: "64"),
                .headerSearchPath("vendor/7zip"),
                .headerSearchPath("vendor/7zip/CPP"),
                .headerSearchPath("vendor/7zip/CPP/Common"),
                .headerSearchPath("vendor/7zip/CPP/Windows"),
                .headerSearchPath("vendor/7zip/CPP/7zip"),
                .headerSearchPath("vendor/7zip/CPP/7zip/Common"),
                .headerSearchPath("vendor/7zip/CPP/7zip/Archive"),
                .headerSearchPath("vendor/7zip/C"),
                .headerSearchPath("."),
                .unsafeFlags(["-w"]),
            ],
            linkerSettings: [
                .linkedLibrary("c++"),
            ]
        ),
        // One engine each: every library is its own target, named after it.
        .target(
            name: "CArchive",
            path: "Sources/CArchive",
            sources: libarchiveSources + ["write_entry_filetype_unsupported.c"],
            publicHeadersPath: "include",
            cSettings: [
                // the build settings CMake found for macOS, in config/config.h
                .define("HAVE_CONFIG_H"),
                .headerSearchPath("config"),
                .headerSearchPath("vendor/libarchive/libarchive"),
                .unsafeFlags(["-w", "-fno-modules"]),
            ],
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedLibrary("iconv"),
            ]
        ),
        .target(
            name: "CBrotli",
            path: "Sources/CBrotli",
            sources: brotliSources,
            publicHeadersPath: "vendor/brotli/c/include",
            cSettings: [
                .unsafeFlags(["-w", "-fno-modules"]),
            ]
        ),
        // lrzip's program, its `main` renamed `lrzip_main`: lrzip ends the
        // process on any error, so it runs as a process of its own (`LrzipCodec`)
        .target(
            name: "CLrzip",
            dependencies: ["CLz4"],
            path: "Sources/CLrzip",
            sources: lrzipSources,
            cSettings: lrzipCSettings,
            cxxSettings: lrzipCxxSettings,
            linkerSettings: [.linkedLibrary("z"), .linkedLibrary("bz2")]
        ),
        // the program the tests run; the app builds its own from CLrzip
        .executableTarget(name: "lrzip", dependencies: ["CLrzip"], path: "Sources/lrzip"),
        // lrzip 0.660's program, the same way: it writes what older lrzip
        // versions read
        .target(
            name: "CLrzip06",
            dependencies: ["CLz4"],
            path: "Sources/CLrzip06",
            sources: lrzip06Sources,
            cSettings: lrzipCSettings,
            cxxSettings: lrzipCxxSettings,
            linkerSettings: [.linkedLibrary("z"), .linkedLibrary("bz2")]
        ),
        .executableTarget(name: "lrzip06", dependencies: ["CLrzip06"], path: "Sources/lrzip06"),
        .target(
            name: "CLz4",
            path: "Sources/CLz4",
            sources: lz4Sources,
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-w", "-fno-modules"]),
            ]
        ),
        .target(
            name: "CLzlib",
            path: "Sources/CLzlib",
            sources: lzlibSources,
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-w", "-fno-modules"]),
            ]
        ),
        .target(
            name: "CZlib",
            path: "Sources/CZlib",
            sources: zlibSources,
            publicHeadersPath: "include",
            cSettings: [
                // zlib's names prefixed: the system's zlib, which libarchive and
                // XADMaster link, stays theirs
                .define("Z_PREFIX"),
                .headerSearchPath("vendor/zlib"),
                .unsafeFlags(["-w", "-fno-modules"]),
            ]
        ),
        .target(
            name: "CSnappy",
            path: "Sources/CSnappy",
            sources: snappySources,
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-w", "-fno-modules"]),
            ],
            cxxSettings: [
                // config.h and snappy-stubs-public.h, which snappy's build writes
                .headerSearchPath("config"),
                .define("HAVE_CONFIG_H", to: "1"),
                .unsafeFlags(["-w", "-fno-modules", "-fno-exceptions", "-fno-rtti"]),
            ]
        ),
        .target(
            name: "CZstd",
            path: "Sources/CZstd",
            sources: zstdSources,
            publicHeadersPath: "include",
            cSettings: [
                // Each source sets ZSTD_STATIC_LINKING_ONLY before zstd.h, which a
                // module built from the public header would ignore: -fno-modules.
                // no x86-64 assembly: one decoder path, in C, for both slices
                .define("ZSTD_DISABLE_ASM"),
                // compression on every core (ZSTD_c_nbWorkers)
                .define("ZSTD_MULTITHREAD"),
                .headerSearchPath("vendor/zstd/lib"),
                .headerSearchPath("vendor/zstd/lib/common"),
                .unsafeFlags(["-w", "-fno-modules"]),
            ]
        ),
        .target(
            name: "Swift7zip",
            dependencies: ["CSevenZip"],
            path: "Sources/Swift7zip",
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .executableTarget(
            name: "MacPackerCommandLine",
            dependencies: [
                "Core",
                "Swift7zip",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
                .product(name: "tb", package: "TailBeatKit")
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ],
            linkerSettings: [
                // The format catalog, linked in: the tool is one file that the
                // app's "Install command-line tool" copies anywhere.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__mp_catalog",
                              "-Xlinker", "Sources/Core/Formats/Catalog.json"]),
                // The agent skill `macpacker skill install` writes; the app
                // bundles the same file for Settings ▸ CLI.
                .unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__mp_skill",
                              "-Xlinker", "../MacPacker/Features/CommandLine/MacPackerSkill.md"]),
            ]
        ),
        // The command-line tool: its parsing in-process, and every command run
        // as the built `macpacker`, which `swift test` builds next to the tests.
        .testTarget(
            name: "MacPackerCommandLineTests",
            dependencies: [
                "MacPackerCommandLine",
                "Core",
                "Swift7zip"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ]
        ),
        .testTarget(
            name: "CoreTests",
            dependencies: [
                "Core",
                "ArchiveUI",
                "FinderMenu",
                // the CRC-32C, checked on its own
                "CSnappy",
                // zstd's worker threads, checked on their own
                "CZstd",
                .product(name: "tb", package: "TailBeatKit")
            ],
            resources: [
                // A few formats kept in this repository, so every clone tests them.
                .copy("SmokeArchives"),
                // The MacPacker-TestArchives submodule, as one folder: where it is
                // not checked out, the folder is empty, and the tests that need it
                // (`subdirectory: "TestArchives"`) are skipped (`testArchivesAvailable`).
                .copy("TestArchives")
            ]
        )
    ]
)
