// BrotliHandler.cpp -- brotli (.br), read and written as one more 7-Zip
// handler: 7-Zip has no brotli. Google's brotli library does the work.
//
// A brotli stream starts with no magic number, so the handler is asked only
// about files named .br or .tbr (kByExtOnlyOpen), and opens one only when its
// start decodes. Nor does the stream carry a checksum: damage shows only where
// it breaks the decoding.

#include "StdAfx.h"

#include <memory>

#include "Common/ComTry.h"
#include "Common/MyBuffer.h"
#include "Windows/PropVariant.h"

#include "7zip/Common/RegisterArc.h"
#include "7zip/Common/StreamUtils.h"
#include "7zip/Archive/Common/DummyOutStream.h"
#include "7zip/Archive/Common/HandlerOut.h"

#include "StreamHandlerOut.h"
#include <brotli/decode.h>
#include <brotli/encode.h>

using namespace NWindows;

namespace NArchive {
namespace NBrotli {

static const size_t kBufferSize = (size_t)1 << 16;

typedef std::unique_ptr<BrotliDecoderState, void (*)(BrotliDecoderState *)> CDecoder;
typedef std::unique_ptr<BrotliEncoderState, void (*)(BrotliEncoderState *)> CEncoder;

static CDecoder NewDecoder()
{
    return CDecoder(BrotliDecoderCreateInstance(NULL, NULL, NULL), BrotliDecoderDestroyInstance);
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
    CSingleMethodProps _props;
};

static const Byte kProps[] = { kpidSize, kpidPackSize };

IMP_IInArchive_Props
IMP_IInArchive_ArcProps_NO_Table

Z7_COM7F_IMF(CHandler::GetArchiveProperty(PROPID propID, PROPVARIANT *value))
{
    NCOM::CPropVariant prop;
    switch (propID) {
        case kpidPhySize: if (_sizesDefined) prop = _packSize; break;
        case kpidUnpackSize: if (_sizesDefined) prop = _unpackSize; break;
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

/// Opens a stream whose first 64 KB decode, as far as they go.
Z7_COM7F_IMF(CHandler::Open(IInStream *stream, const UInt64 *, IArchiveOpenCallback *))
{
    COM_TRY_BEGIN
    Close();
    CByteBuffer inBuffer(kBufferSize), outBuffer(kBufferSize);
    size_t read = kBufferSize;
    RINOK(ReadStream(stream, inBuffer, &read))
    if (read == 0)
        return S_FALSE;
    CDecoder decoder = NewDecoder();
    if (!decoder)
        return E_OUTOFMEMORY;
    size_t availIn = read, availOut = kBufferSize;
    const uint8_t *nextIn = inBuffer;
    uint8_t *nextOut = outBuffer;
    if (BrotliDecoderDecompressStream(decoder.get(), &availIn, &nextIn, &availOut, &nextOut, NULL)
            == BROTLI_DECODER_RESULT_ERROR)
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

        CMyComPtr2_Create<ISequentialOutStream, CDummyOutStream> outStream;
        outStream->SetStream(realOutStream);
        outStream->Init();
        realOutStream.Release();

        RINOK(InStream_SeekToBegin(_stream))
        CDecoder decoder = NewDecoder();
        if (!decoder)
            return E_OUTOFMEMORY;
        CByteBuffer inBuffer(kBufferSize), outBuffer(kBufferSize);
        size_t availIn = 0;
        const uint8_t *nextIn = inBuffer;
        bool ended = false;
        UInt64 packSize = 0;
        BrotliDecoderResult result = BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT;
        for (;;) {
            if (result == BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT) {
                size_t read = ended ? 0 : kBufferSize;
                if (read)
                    RINOK(ReadStream(_stream, inBuffer, &read))
                if (read == 0)
                    break;
                ended = read < kBufferSize;
                availIn = read;
                nextIn = inBuffer;
            }
            const size_t before = availIn;
            size_t availOut = kBufferSize;
            uint8_t *nextOut = outBuffer;
            result = BrotliDecoderDecompressStream(decoder.get(), &availIn, &nextIn, &availOut, &nextOut, NULL);
            packSize += before - availIn;
            RINOK(WriteStream(outStream, outBuffer, kBufferSize - availOut))
            RINOK(extractCallback->SetCompleted(&packSize))
            if (result == BROTLI_DECODER_RESULT_SUCCESS || result == BROTLI_DECODER_RESULT_ERROR)
                break;
        }

        if (result == BROTLI_DECODER_RESULT_SUCCESS && availIn == 0 && !ended) {
            Byte next;
            size_t read = 1;
            RINOK(ReadStream(_stream, &next, &read))
            availIn = read;
        }
        _dataAfterEnd = result == BROTLI_DECODER_RESULT_SUCCESS && availIn != 0;
        _needMoreInput = result == BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT;
        _packSize = packSize;
        _unpackSize = outStream->GetSize();
        _sizesDefined = true;

        if (result == BROTLI_DECODER_RESULT_ERROR) opRes = NExtract::NOperationResult::kDataError;
        else if (_needMoreInput) opRes = NExtract::NOperationResult::kUnexpectedEnd;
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

/// Writes the one item as a brotli stream.
Z7_COM7F_IMF(CHandler::UpdateItems(ISequentialOutStream *outStream, UInt32 numItems,
    IArchiveUpdateCallback *updateCallback))
{
    COM_TRY_BEGIN
    CMyComPtr<ISequentialInStream> inStream;
    UInt64 size;
    RINOK(GetStreamItem(numItems, updateCallback, inStream, size))

    // 7-Zip's levels in brotli's qualities: Normal (5) is 6, and Ultra (9)
    // its highest, 11, the brotli command line's default
    static const UInt32 kQualities[10] = { 1, 1, 3, 4, 5, 6, 8, 9, 10, 11 };
    CEncoder encoder(BrotliEncoderCreateInstance(NULL, NULL, NULL), BrotliEncoderDestroyInstance);
    if (!encoder)
        return E_OUTOFMEMORY;
    if (!BrotliEncoderSetParameter(encoder.get(), BROTLI_PARAM_QUALITY, kQualities[MyMin(_props.GetLevel(), 9)])
        || !BrotliEncoderSetParameter(encoder.get(), BROTLI_PARAM_SIZE_HINT, (UInt32)MyMin(size, (UInt64)1 << 30)))
        return E_FAIL;

    CByteBuffer inBuffer(kBufferSize), outBuffer(kBufferSize);
    size_t availIn = 0;
    const uint8_t *nextIn = inBuffer;
    bool ended = false;
    UInt64 done = 0;
    while (!BrotliEncoderIsFinished(encoder.get())) {
        if (availIn == 0 && !ended) {
            size_t read = kBufferSize;
            RINOK(ReadStream(inStream, inBuffer, &read))
            ended = read < kBufferSize;
            availIn = read;
            nextIn = inBuffer;
            done += read;
            RINOK(updateCallback->SetCompleted(&done))
        }
        size_t availOut = kBufferSize;
        uint8_t *nextOut = outBuffer;
        if (!BrotliEncoderCompressStream(encoder.get(),
                ended ? BROTLI_OPERATION_FINISH : BROTLI_OPERATION_PROCESS,
                &availIn, &nextIn, &availOut, &nextOut, NULL))
            return E_FAIL;
        RINOK(WriteStream(outStream, outBuffer, kBufferSize - availOut))
    }
    return updateCallback->SetOperationResult(NArchive::NUpdate::NOperationResult::kOK);
    COM_TRY_END
}

Z7_COM7F_IMF(CHandler::SetProperties(const wchar_t * const *names, const PROPVARIANT *values, UInt32 numProps))
{
    return _props.SetProperties(names, values, numProps);
}

IMP_CreateArcIn
IMP_CreateArcOut

// No signature, so asked only about files named so. 0x81: an id 7-Zip leaves
// free, which takes new ones from 0xFF down.
REGISTER_ARC_R(
    "brotli", "br tbr", "* .tar", 0x81,
    0, NULL,
    0,
    NArcInfoFlags::kKeepName | NArcInfoFlags::kByExtOnlyOpen,
    0,
    CreateArc, CreateArcOut,
    NULL)

}}
