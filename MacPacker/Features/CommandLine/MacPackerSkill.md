---
name: macpacker
description: Open, list, extract, test and create archives on macOS with the `macpacker` command-line tool (MacPacker). Use whenever a task involves an archive or disk image — zip, 7z, rar, tar.gz and other tarballs, xz, zst, bz2, iso, dmg, cab, lha/lzh, Amiga lzx, StuffIt sit/sea, split archives (.zip.001, .z01, .7z.001), encrypted archives — or creating and changing archives: zip, 7z, tar, tar.gz and other tarballs, wim, iso, and dmg, a zip or 7z possibly with a password or split into volumes.
---
<!-- Installed by MacPacker, which updates and removes this file. -->

# macpacker

`macpacker` is MacPacker's command-line tool: the same engines (7-Zip, XAD,
libarchive and others) and format detection as the app, without a window. It leaves
existing files alone: a name that is taken gets a free one (`name 2`), unless
`-y` asks to extract over it.

Check it is installed with `macpacker --version`. If it is missing, MacPacker
installs it from Settings ▸ CLI.

## Commands

| Task | Command |
|---|---|
| What is in an archive | `macpacker list <archive> --json` |
| What kind of archive, which engine, encrypted? | `macpacker info <archive> --json` |
| Extract everything | `macpacker extract <archive> -o <folder>` |
| Extract a few entries | `macpacker extract <archive> -i <path-in-archive> -i <other> -o <folder>` |
| Check for damage, writing nothing | `macpacker test <archive>... --json` |
| Create an archive | `macpacker create <new.zip\|new.7z\|new.tar.gz> <files or folders>...` |
| Add to an existing archive | `macpacker create <existing archive> <files>...` |
| Remove entries from an archive | `macpacker delete <archive> <path-in-archive>...` |
| Checksums of files (CRC-32, MD5, SHA-1, SHA-256, SHA-512) | `macpacker checksum <file>... --json` |
| Supported formats | `macpacker formats --json` |

Prefer `--json` whenever you read the output. Paths inside an archive use `/`
and are relative to its top level, exactly as `list --json` prints them.
`extract`, `create` and `delete` print one object per archive: `result` (`ok`,
`error` or `cancelled`), `error`, and what was written as it really is named:
`extracted`, `volumes` of a split archive, `added`, `removed`. `checksum`
prints one object per file: `file`, `result`, `error`, and the checksums in
lowercase hex as `crc32`, `md5`, `sha1`, `sha256` and `sha512`.

## Extracting

- Default: into the current folder, and with *smart extraction*: if the
  archive holds more than one item at its top level, they go into a new folder
  named after the archive. `--no-smart` puts them straight into the output
  folder; `--to-folder` always makes that folder; `--here` extracts next to
  the archive.
- `-i` entries keep the folders they are in: `-i docs/a.txt` writes
  `<folder>/docs/a.txt`.
- `-y` extracts over what is there: files are replaced, folders
  merged into. A link there is replaced, never followed.
- Split archives: pass any volume; the others are found next to it.
- Tarballs (`.tar.gz`, `.tar.xz`, …) extract in one step.

## Passwords

Never put a password into a command line that is logged or shown. Prefer the
environment: `MACPACKER_PASSWORD='…' macpacker extract secret.7z -o out`.
Without a terminal, a missing password fails at once with exit code 2 and
"password needed", a wrong one with "Wrong password" — ask the user for the
password, never guess. `--ask-password` needs a terminal, so it fails too.
Each archive of a command is tried with the password given; one it does not
fit fails on its own and the others still go through.

## Creating

`create` options: `-t zip|7z|tar.gz|…` (default from the extension, else zip), `-l 0-9` level,
`-m` method, `-p`/`MACPACKER_PASSWORD` to encrypt (zip uses AES-256),
`--encrypt-names` (7z: hide file names), `--volume-size 100m` to split,
`--for-windows` (zip without Mac-specific data), `--exclude-mac-data`,
`--each` (one archive per input, with `-o <folder>`), `--contents` (a folder's
contents without the folder itself). MacPacker writes zip, 7z, tar, the tarballs
tar.gz, tar.bz2, tar.xz, tar.lz, tar.zst, tar.br, tar.lz4, tar.sz and tar.lrz, wim,
iso and dmg, and adds to and removes from all of them but dmg; only zip and 7z
take a password or volumes. Adding to
an existing archive keeps its format and applies the options to what is added;
an encrypted archive needs its password for that too.

## Exit codes

0 ok · 1 warning (some entries could not be checked) · 2 error (unreadable,
damaged, wrong or missing password) · 7 command-line error · 255 cancelled
(Ctrl-C stops the archive being written, removes what it wrote, and starts no
further archive).

## Short forms

`macpacker x a.7z -oOut -pPW`, `macpacker a -tzip -mx=9 b.zip dir`,
`macpacker l`, `macpacker t` and `macpacker h` work too. Prefer the long
forms above in anything you write for the user.
