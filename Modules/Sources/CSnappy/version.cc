//
//  version.cc
//  Modules
//
//  snappy's version, which its library has no function for: the one its build
//  writes into snappy-stubs-public.h (config/).
//

#include "snappy-stubs-public.h"
#include "CSnappy.h"

int csnappy_version(void) { return SNAPPY_VERSION; }
