// LzipHandler.cpp -- lzip (.lz), read and written as one more 7-Zip handler.
// Not part of 7-Zip: 7-Zip's own LZMA coder does the work, this file the
// framing around it.
//
// A file is one member or more. A member is "LZIP", version 1, the coded
// dictionary size, an LZMA stream (lc 3, lp 0, pb 2) closed by its end marker,
// then the CRC32 and size of the data and the size of the member, little-endian.
// https://www.nongnu.org/lzip/manual/lzip_manual.html#File-format

#include "StdAfx.h"

#include "C/CpuArch.h"

#include "Common/ComTry.h"
#include "Windows/PropVariant.h"

#include "7zip/Common/ProgressUtils.h"
#include "7zip/Common/RegisterArc.h"
#include "7zip/Common/StreamObjects.h"
#include "7zip/Common/StreamUtils.h"
#include "7zip/Compress/LzmaDecoder.h"
#include "7zip/Compress/LzmaEncoder.h"
#include "7zip/Archive/Common/HandlerOut.h"
#include "7zip/Archive/Common/InStreamWithCRC.h"
#include "7zip/Archive/Common/OutStreamWithCRC.h"

using namespace NWindows;

namespace NArchive {
namespace NLzip {

static const unsigned kHeaderSize = 6;
static const unsigned kTrailerSize = 20;
static const UInt32 kMinDictSize = (UInt32)1 << 12;
static const UInt32 kMaxDictSize = (UInt32)1 << 29;
// lc 3, lp 0, pb 2: the only properties lzip has
static const Byte kLzmaProps = (2 * 5 + 0) * 9 + 3;

/// The dictionary size a member header gives, 0 for no lzip header.
static UInt32 DictSize(const Byte *header)
{
    if (memcmp(header, "LZIP", 4) != 0 || header[4] != 1)
        return 0;
    const unsigned bits = header[5] & 0x1F;
    if (bits < 12 || bits > 29)
        return 0;
    UInt32 size = (UInt32)1 << bits;
    size -= (size >> 4) * (header[5] >> 5);
    return size < kMinDictSize ? 0 : size;
}

/// `size` coded for a header: the smallest size the byte can say that holds
/// it, as lzip codes it.
static Byte CodedDictSize(UInt32 size)
{
    unsigned bits = 12;
    while (((UInt32)1 << bits) < size)
        bits++;
    const UInt32 base = (UInt32)1 << bits;
    for (unsigned i = 7; i >= 1; i--)
        if (base - i * (base >> 4) >= size)
            return (Byte)(bits | (i << 5));
    return (Byte)bits;
}

Z7_CLASS_IMP_CHandler_IInArchive_2(
    IOutArchive,
    ISetProperties
)
    CMyComPtr<IInStream> _stream;
    bool _isArc;
    bool _dataAfterEnd;
    bool _needMoreInput;
    bool _sizesDefined;
    UInt64 _packSize;
    UInt64 _unpackSize;
    UInt64 _numMembers;
    CSingleMethodProps _props;
};

static const Byte kProps[] = { kpidSize, kpidPackSize };
static const Byte kArcProps[] = { kpidNumStreams };

IMP_IInArchive_Props
IMP_IInArchive_ArcProps

Z7_COM7F_IMF(CHandler::GetArchiveProperty(PROPID propID, PROPVARIANT *value))
{
    NCOM::CPropVariant prop;
    switch (propID) {
        case kpidPhySize: if (_sizesDefined) prop = _packSize; break;
        case kpidUnpackSize: if (_sizesDefined) prop = _unpackSize; break;
        case kpidNumStreams: if (_sizesDefined) prop = _numMembers; break;
        case kpidErrorFlags: {
            UInt32 v = 0;
            if (!_isArc) v |= kpv_ErrorFlags_IsNotArc;
            if (_needMoreInput) v |= kpv_ErrorFlags_UnexpectedEnd;
            if (_dataAfterEnd) v |= kpv_ErrorFlags_DataAfterEnd;
            prop = v;
            break;
        }
        default: break;
    }
    prop.Detach(value);
    return S_OK;
}

Z7_COM7F_IMF(CHandler::GetNumberOfItems(UInt32 *numItems))
{
    *numItems = 1;
    return S_OK;
}

Z7_COM7F_IMF(CHandler::GetProperty(UInt32 /* index */, PROPID propID, PROPVARIANT *value))
{
    NCOM::CPropVariant prop;
    switch (propID) {
        case kpidPackSize: if (_sizesDefined) prop = _packSize; break;
        case kpidSize: if (_sizesDefined) prop = _unpackSize; break;
        default: break;
    }
    prop.Detach(value);
    return S_OK;
}

Z7_COM7F_IMF(CHandler::Open(IInStream *stream, const UInt64 *, IArchiveOpenCallback *))
{
    COM_TRY_BEGIN
    Close();
    Byte header[kHeaderSize];
    RINOK(ReadStream_FALSE(stream, header, kHeaderSize))
    if (DictSize(header) == 0)
        return S_FALSE;
    _isArc = true;
    _stream = stream;
    return S_OK;
    COM_TRY_END
}

Z7_COM7F_IMF(CHandler::Close())
{
    _isArc = false;
    _dataAfterEnd = false;
    _needMoreInput = false;
    _sizesDefined = false;
    _stream.Release();
    return S_OK;
}

Z7_COM7F_IMF(CHandler::Extract(const UInt32 *indices, UInt32 numItems,
    Int32 testMode, IArchiveExtractCallback *extractCallback))
{
    COM_TRY_BEGIN
    if (numItems == 0)
        return S_OK;
    if (numItems != (UInt32)(Int32)-1 && (numItems != 1 || indices[0] != 0))
        return E_INVALIDARG;

    UInt64 fileSize;
    RINOK(InStream_GetSize_SeekToEnd(_stream, fileSize))
    RINOK(extractCallback->SetTotal(fileSize))

    Int32 opRes;
    {
        CMyComPtr<ISequentialOutStream> realOutStream;
        const Int32 askMode = testMode ? NExtract::NAskMode::kTest : NExtract::NAskMode::kExtract;
        RINOK(extractCallback->GetStream(0, &realOutStream, askMode))
        if (!testMode && !realOutStream)
            return S_OK;
        RINOK(extractCallback->PrepareOperation(askMode))

        CMyComPtr2_Create<ISequentialOutStream, COutStreamWithCRC> outStream;
        outStream->SetStream(realOutStream);
        realOutStream.Release();

        CMyComPtr2_Create<ICompressProgressInfo, CLocalProgress> lps;
        lps->Init(extractCallback, true);

        RINOK(InStream_SeekToBegin(_stream))
        // Read through the decoder, which buffers ahead: what follows a
        // member's end marker, its trailer and the next member, is in there.
        CMyComPtr2_Create<ICompressCoder, NCompress::NLzma::CDecoder> decoder;
        decoder->FinishStream = true;
        RINOK(decoder->SetInStream(_stream))

        UInt64 unpackSize = 0;
        UInt64 numMembers = 0;
        bool dataError = false, crcError = false;

        for (;;) {
            lps->InSize = decoder->GetInputProcessedSize();
            lps->OutSize = unpackSize;
            RINOK(lps->SetCur())

            const UInt64 memberStart = decoder->GetInputProcessedSize();
            Byte header[kHeaderSize];
            UInt32 processed;
            RINOK(decoder->ReadFromInputStream(header, kHeaderSize, &processed))
            if (processed == 0 && numMembers != 0)
                break;
            const UInt32 dictSize = processed == kHeaderSize ? DictSize(header) : 0;
            if (dictSize == 0) {
                // lzip leaves out what follows its last member, and says so
                _dataAfterEnd = numMembers != 0;
                break;
            }

            Byte props[5] = { kLzmaProps };
            SetUi32(props + 1, dictSize)
            RINOK(decoder->SetDecoderProperties2(props, 5))
            outStream->Init();
            const HRESULT res = decoder->CodeResume(outStream, NULL, lps);
            if (res != S_OK && res != S_FALSE)
                return res;
            unpackSize += outStream->GetSize();
            if (res == S_FALSE || !decoder->CheckFinishStatus(true)) {
                _needMoreInput = decoder->NeedsMoreInput();
                dataError = !_needMoreInput;
                break;
            }

            Byte trailer[kTrailerSize];
            RINOK(decoder->ReadFromInputStream(trailer, kTrailerSize, &processed))
            if (processed != kTrailerSize) {
                _needMoreInput = true;
                break;
            }
            numMembers++;
            if (GetUi32(trailer) != outStream->GetCRC()
                || GetUi64(trailer + 4) != outStream->GetSize()
                || GetUi64(trailer + 12) != decoder->GetInputProcessedSize() - memberStart) {
                crcError = true;
                break;
            }
        }

        _packSize = decoder->GetInputProcessedSize();
        _unpackSize = unpackSize;
        _numMembers = numMembers;
        _sizesDefined = true;

        if (numMembers == 0 && !_needMoreInput && !dataError) {
            _isArc = false;
            opRes = NExtract::NOperationResult::kIsNotArc;
        }
        else if (_needMoreInput) opRes = NExtract::NOperationResult::kUnexpectedEnd;
        else if (dataError) opRes = NExtract::NOperationResult::kDataError;
        else if (crcError) opRes = NExtract::NOperationResult::kCRCError;
        else if (_dataAfterEnd) opRes = NExtract::NOperationResult::kDataAfterEnd;
        else opRes = NExtract::NOperationResult::kOK;
    }
    return extractCallback->SetOperationResult(opRes);
    COM_TRY_END
}

Z7_COM7F_IMF(CHandler::GetFileTimeType(UInt32 *timeType))
{
    *timeType = GET_FileTimeType_NotDefined_for_GetFileTimeType;
    return S_OK;
}

/// Writes the one item as a one-member lzip file. Only new data: MacPacker
/// writes a tarball whole each time.
Z7_COM7F_IMF(CHandler::UpdateItems(ISequentialOutStream *outStream, UInt32 numItems,
    IArchiveUpdateCallback *updateCallback))
{
    COM_TRY_BEGIN
    if (numItems != 1 || !updateCallback)
        return E_INVALIDARG;

    Int32 newData, newProps;
    UInt32 indexInArchive;
    RINOK(updateCallback->GetUpdateItemInfo(0, &newData, &newProps, &indexInArchive))
    if (!IntToBool(newData))
        return E_NOTIMPL;
    {
        NCOM::CPropVariant prop;
        RINOK(updateCallback->GetProperty(0, kpidIsDir, &prop))
        if (prop.vt == VT_BOOL && prop.boolVal != VARIANT_FALSE)
            return E_INVALIDARG;
    }
    UInt64 size;
    {
        NCOM::CPropVariant prop;
        RINOK(updateCallback->GetProperty(0, kpidSize, &prop))
        if (prop.vt != VT_UI8)
            return E_INVALIDARG;
        size = prop.uhVal.QuadPart;
    }
    RINOK(updateCallback->SetTotal(size))

    CMyComPtr<ISequentialInStream> fileInStream;
    RINOK(updateCallback->GetStream(0, &fileInStream))
    if (!fileInStream)
        return S_FALSE;

    CMyComPtr2_Create<ICompressCoder, NCompress::NLzma::CEncoder> encoder;
    CMethodProps props = _props;
    props.AddProp32(NCoderPropID::kLitContextBits, 3);
    props.AddProp32(NCoderPropID::kLitPosBits, 0);
    props.AddProp32(NCoderPropID::kPosStateBits, 2);
    props.AddProp_EndMarker_if_NotFound(true);
    // the size lets the encoder take a smaller dictionary for a small file
    RINOK(props.SetCoderProps(encoder.ClsPtr(), &size))

    // the dictionary the encoder settled on, for the header
    CMyComPtr2_Create<ISequentialOutStream, CDynBufSeqOutStream> lzmaProps;
    RINOK(encoder->WriteCoderProperties(lzmaProps))
    if (lzmaProps->GetSize() != 5 || lzmaProps->GetBuffer()[0] != kLzmaProps)
        return E_INVALIDARG;
    const UInt32 dictSize = GetUi32(lzmaProps->GetBuffer() + 1);
    if (dictSize > kMaxDictSize)
        return E_INVALIDARG;
    const Byte header[kHeaderSize] = { 'L', 'Z', 'I', 'P', 1, CodedDictSize(dictSize) };
    RINOK(WriteStream(outStream, header, kHeaderSize))

    CMyComPtr2_Create<ISequentialInStream, CSequentialInStreamWithCRC> inStream;
    inStream->SetStream(fileInStream);
    inStream->Init();
    CMyComPtr2_Create<ISequentialOutStream, CSequentialOutStreamSizeCount> counted;
    counted->SetStream(outStream);
    counted->Init();
    CMyComPtr2_Create<ICompressProgressInfo, CLocalProgress> lps;
    lps->Init(updateCallback, true);
    RINOK(encoder.Interface()->Code(inStream, counted, NULL, NULL, lps))

    Byte trailer[kTrailerSize];
    SetUi32(trailer, inStream->GetCRC())
    SetUi64(trailer + 4, inStream->GetSize())
    SetUi64(trailer + 12, kHeaderSize + counted->GetSize() + kTrailerSize)
    RINOK(WriteStream(outStream, trailer, kTrailerSize))
    return updateCallback->SetOperationResult(NArchive::NUpdate::NOperationResult::kOK);
    COM_TRY_END
}

Z7_COM7F_IMF(CHandler::SetProperties(const wchar_t * const *names, const PROPVARIANT *values, UInt32 numProps))
{
    return _props.SetProperties(names, values, numProps);
}

static const Byte k_Signature[] = { 'L', 'Z', 'I', 'P', 1 };

// 0x80: an id 7-Zip leaves free, which takes new ones from 0xFF down
REGISTER_ARC_IO(
    "lzip", "lz tlz", "* .tar", 0x80,
    k_Signature,
    0,
    NArcInfoFlags::kKeepName,
    0,
    NULL)

}}
