/* What lrzip's configure finds on macOS 14 and later, arm64 and x86_64 alike,
   written by hand: lrzip ships configure.ac only, and its checks are few.
   NOJIT and unix come from configure's CPPFLAGS for Darwin; they are set in
   Package.swift and the lrzip target's build settings. */

#define HAVE_ALLOCA_H 1
#define HAVE_ARPA_INET_H 1
#define HAVE_CTYPE_H 1
#define HAVE_ERRNO_H 1
#define HAVE_FCNTL_H 1
#define HAVE_GETOPT_LONG 1
#define HAVE_INTTYPES_H 1
#define HAVE_LARGE_FILES 1
#define HAVE_LIBBZ2 1
#define HAVE_LIBLZ4 1
#define HAVE_LIBLZO2 1
#define HAVE_LIBM 1
#define HAVE_LIBPTHREAD 1
#define HAVE_LIBZ 1
#define HAVE_MMAP 1
#define HAVE_PTHREAD 1
#define HAVE_PTHREAD_H 1
#define HAVE_STDINT_H 1
#define HAVE_STDIO_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRERROR 1
#define HAVE_STRINGS_H 1
#define HAVE_STRING_H 1
#define HAVE_SYS_MMAN_H 1
#define HAVE_SYS_RESOURCE_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_UNISTD_H 1
#define STDC_HEADERS 1

/* macOS has neither <endian.h> nor <sys/endian.h>, nor <malloc.h> */

/* AC_CHECK_SIZEOF: LP64 on both architectures */
#define SIZEOF_INT 4
#define SIZEOF_LONG 8
#define SIZEOF_SHORT 2

/* AC_C___ATTRIBUTE__ */
#define HAVE___ATTRIBUTE__ 1
#define __UNUSED__ __attribute__((unused))

#define LRZIP_MAJOR_VERSION 0
#define LRZIP_MINOR_VERSION 6
#define LRZIP_MINOR_SUBVERSION 60
#define PACKAGE "lrzip"
#define PACKAGE_BUGREPORT "kernel@kolivas.org"
#define PACKAGE_NAME "lrzip"
#define PACKAGE_STRING "lrzip 0.660"
#define PACKAGE_TARNAME "lrzip"
#define PACKAGE_URL ""
#define PACKAGE_VERSION "0.660"
#define VERSION "0.660"
