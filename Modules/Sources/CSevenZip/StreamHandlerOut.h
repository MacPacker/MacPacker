// StreamHandlerOut.h -- what the handlers MacPacker adds for compressed streams
// (lzip, zstd, brotli) share when they write.

#ifndef MACPACKER_STREAM_HANDLER_OUT_H
#define MACPACKER_STREAM_HANDLER_OUT_H

#include "Common/MyCom.h"
#include "Windows/PropVariant.h"
#include "7zip/Archive/IArchive.h"

/// The one item a compressed stream holds, to write it: its data and size,
/// and the total progress counts to. A stream holds one file's data, so a
/// folder or a second item is refused, and so is old data to keep: MacPacker
/// writes a tarball whole each time.
inline HRESULT GetStreamItem(UInt32 numItems, IArchiveUpdateCallback *callback,
                             CMyComPtr<ISequentialInStream> &stream, UInt64 &size)
{
    if (numItems != 1 || !callback)
        return E_INVALIDARG;
    Int32 newData, newProps;
    UInt32 indexInArchive;
    RINOK(callback->GetUpdateItemInfo(0, &newData, &newProps, &indexInArchive))
    if (!IntToBool(newData))
        return E_NOTIMPL;
    {
        NWindows::NCOM::CPropVariant prop;
        RINOK(callback->GetProperty(0, kpidIsDir, &prop))
        if (prop.vt == VT_BOOL && prop.boolVal != VARIANT_FALSE)
            return E_INVALIDARG;
    }
    {
        NWindows::NCOM::CPropVariant prop;
        RINOK(callback->GetProperty(0, kpidSize, &prop))
        if (prop.vt != VT_UI8)
            return E_INVALIDARG;
        size = prop.uhVal.QuadPart;
    }
    RINOK(callback->SetTotal(size))
    RINOK(callback->GetStream(0, &stream))
    return stream ? S_OK : S_FALSE;
}

#endif
