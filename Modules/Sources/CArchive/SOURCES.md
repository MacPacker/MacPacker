# CArchive Source Curation Manifest

libarchive 3.8.11, the library macOS's own tar is built on: the libarchive
engine, which reads, writes and changes tar and iso. The submodule tracks a
release tag of https://github.com/libarchive/libarchive, unmodified. BSD
2-clause (`vendor/libarchive/COPYING`).

Every file the `CArchive` target compiles is in `libarchiveSources` in
`Package.swift`; update both together.

## config/config.h

What CMake's configure step found for the macOS SDK, deployment target 14.0,
with `-DENABLE_XATTR=ON -DENABLE_ACL=OFF` and every optional codec off. It is
the same for arm64 and x86_64 (both LP64). Extended attributes are read and
written; ACLs are neither, as MacPacker restores none. zlib and iconv come
from the SDK.

## vendor/libarchive/libarchive/ -- what tar and iso need

- `archive_acl.c`, `archive_check_magic.c`, `archive_entry*.c`,
  `archive_options.c`, `archive_random.c`, `archive_rb.c`, `archive_string*.c`,
  `archive_time.c`, `archive_umask.c`, `archive_util.c`,
  `archive_version_details.c`, `archive_virtual.c` -- the core
- `archive_read.c`, `archive_read_add_passphrase.c`, `archive_read_open_*.c`,
  `archive_read_set_options.c`, `archive_read_support_filter_none.c` -- reading
- `archive_read_support_format_tar.c` -- every tar: ustar, pax, GNU, v7
- `archive_read_support_format_iso9660.c` -- ISO 9660, Rock Ridge, Joliet
- `archive_write.c`, `archive_write_add_filter_none.c`, `archive_write_open_*.c`,
  `archive_write_set_options.c` -- writing
- `archive_write_set_format_pax.c`, `archive_write_set_format_ustar.c`,
  `archive_write_set_format_gnutar.c` -- tar
- `archive_write_set_format_iso9660.c` -- iso
- `archive_write_disk_posix.c`, `archive_write_disk_set_standard_lookup.c` --
  extracting to disk, Mac metadata included

## write_entry_filetype_unsupported.c

The one function the tar writers need from `archive_write_set_format.c`, which
holds the table of every writer libarchive has and would pull them all in. The
function is copied unchanged.

## Left out

Every other format and filter, `archive_read_disk*` (MacPacker reads its files
itself), `archive_disk_acl_*`, and the Windows files.
