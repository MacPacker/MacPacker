// ZstdWriteHandler.cpp -- writes zstd (.zst), which 7-Zip reads but does not
// write. libzstd compresses. This handler opens nothing, so 7-Zip's own zstd
// handler, of the same name, keeps reading.

#include "StdAfx.h"

#include <memory>

#include "Common/ComTry.h"
#include "Common/MyBuffer.h"

#include "7zip/Common/RegisterArc.h"
#include "7zip/Common/StreamUtils.h"
#include "7zip/Archive/Common/HandlerOut.h"

#include "StreamHandlerOut.h"
#include "vendor/zstd/lib/zstd.h"

namespace NArchive {
namespace NZstdOut {

Z7_CLASS_IMP_CHandler_IInArchive_2(
    IOutArchive,
    ISetProperties
)
    CSingleMethodProps _props;
};

static const Byte kProps[] = { kpidSize };

IMP_IInArchive_Props
IMP_IInArchive_ArcProps_NO

// Opens nothing: what this opened, 7-Zip's reader would not get to.
Z7_COM7F_IMF(CHandler::Open(IInStream *, const UInt64 *, IArchiveOpenCallback *)) { return S_FALSE; }
Z7_COM7F_IMF(CHandler::Close()) { return S_OK; }
Z7_COM7F_IMF(CHandler::GetNumberOfItems(UInt32 *numItems)) { *numItems = 0; return S_OK; }
Z7_COM7F_IMF(CHandler::GetProperty(UInt32, PROPID, PROPVARIANT *value)) { value->vt = VT_EMPTY; return S_OK; }
Z7_COM7F_IMF(CHandler::Extract(const UInt32 *, UInt32, Int32, IArchiveExtractCallback *)) { return E_NOTIMPL; }

Z7_COM7F_IMF(CHandler::GetFileTimeType(UInt32 *timeType))
{
    *timeType = GET_FileTimeType_NotDefined_for_GetFileTimeType;
    return S_OK;
}

/// Writes the one item as one zstd frame, with its size and a checksum, as
/// the zstd command line writes it.
Z7_COM7F_IMF(CHandler::UpdateItems(ISequentialOutStream *outStream, UInt32 numItems,
    IArchiveUpdateCallback *updateCallback))
{
    COM_TRY_BEGIN
    CMyComPtr<ISequentialInStream> inStream;
    UInt64 size;
    RINOK(GetStreamItem(numItems, updateCallback, inStream, size))

    // 7-Zip's levels in zstd's: Normal (5) is its default, 3, and Ultra (9) its
    // highest without --ultra, 19
    static const int kLevels[10] = { 1, 1, 2, 2, 3, 3, 7, 12, 16, 19 };
    const int level = kLevels[MyMin(_props.GetLevel(), 9)];

    std::unique_ptr<ZSTD_CCtx, size_t (*)(ZSTD_CCtx *)> context(ZSTD_createCCtx(), ZSTD_freeCCtx);
    if (!context)
        return E_OUTOFMEMORY;
    if (ZSTD_isError(ZSTD_CCtx_setParameter(context.get(), ZSTD_c_compressionLevel, level))
        || ZSTD_isError(ZSTD_CCtx_setParameter(context.get(), ZSTD_c_checksumFlag, 1))
        || ZSTD_isError(ZSTD_CCtx_setPledgedSrcSize(context.get(), size)))
        return E_FAIL;

    CByteBuffer inBuffer(ZSTD_CStreamInSize());
    CByteBuffer outBuffer(ZSTD_CStreamOutSize());
    UInt64 done = 0;
    for (bool last = false; !last;) {
        size_t read = inBuffer.Size();
        RINOK(ReadStream(inStream, inBuffer, &read))
        last = read < inBuffer.Size();
        ZSTD_inBuffer input = { inBuffer, read, 0 };
        for (;;) {
            ZSTD_outBuffer output = { outBuffer, outBuffer.Size(), 0 };
            const size_t left = ZSTD_compressStream2(context.get(), &output, &input,
                                                     last ? ZSTD_e_end : ZSTD_e_continue);
            if (ZSTD_isError(left))
                return E_FAIL;
            RINOK(WriteStream(outStream, outBuffer, output.pos))
            if (last ? left == 0 : input.pos == input.size)
                break;
        }
        done += read;
        RINOK(updateCallback->SetCompleted(&done))
    }
    return updateCallback->SetOperationResult(NArchive::NUpdate::NOperationResult::kOK);
    COM_TRY_END
}

Z7_COM7F_IMF(CHandler::SetProperties(const wchar_t * const *names, const PROPVARIANT *values, UInt32 numProps))
{
    return _props.SetProperties(names, values, numProps);
}

static const Byte k_Signature[] = { 0x28, 0xB5, 0x2F, 0xFD };

// The name of 7-Zip's reader, which writes none: the bridge finds a writer by
// its name among the handlers that write. 0x82: an id 7-Zip leaves free.
REGISTER_ARC_IO(
    "zstd", "zst tzst", "* .tar", 0x82,
    k_Signature,
    0,
    NArcInfoFlags::kKeepName,
    0,
    NULL)

}}
